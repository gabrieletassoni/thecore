# frozen_string_literal: true

# Permanent release evidence on GitLab (ADR 0016), the equivalent of the GitHub release the line's
# publish job creates: the SBOM, its .sha256, the JUnit report and the Security reports of a
# published version go to the project's Generic package registry, which never expires, and a GitLab
# Release tagged with the version links them as its assets.
#
#   ruby gitlab_release.rb store   [options]   upload the files (package `sbom` for the SBOM and
#                                              its .sha256, plus every other *.cdx.json of the
#                                              SBOM dir with its .sha256 under their own names, e.g.
#                                              a host's image SBOM; package `test-reports` for JUnit,
#                                              package `security-reports` for the Security reports)
#   ruby gitlab_release.rb release [options]   create the Release <tag> (tag created on
#                                              --ref when missing) with a link per stored file,
#                                              or add the missing links to an existing one
#
#   --name NAME --version VERSION   what is released (default: ci/bin/sbom-subject in the cwd)
#   --tag TAG                       the Release's tag and the packages' version, default VERSION
#                                   (an Installation of an Installer: <installation>-v<version>)
#   --sbom-dir DIR                  default sbom
#   --junit-dir DIR                 default $ATOM_CI_JUNIT_DIR or tmp/junit; missing or empty is
#                                   fine (an ATOM or app without a JUnit reporter)
#   --security-dir DIR              default security-reports: every file in it is a Security report
#                                   (thecore#53), stored as <name>-<version>-<file>; missing or empty
#                                   is fine (a caller that writes none)
#   --ref REF                       commit the tag is created on, default $CI_COMMIT_SHA
#   --description TEXT              the Release's description
#   --report-checksums              every JUnit and Security report also gets <stored name>.sha256
#                                   in its package, linked from the Release (an Installation's
#                                   Release, private ticket 7589); the SBOMs always have theirs
#
# Both commands are safe to re-run: a file the package already has with the same sha256 is not
# uploaded again, an existing Release only gets the links it lacks. GitLab: CI_API_V4_URL, CI_PROJECT_ID
# and CI_JOB_TOKEN; outside a job (a backfill by hand) ATOM_CI_GITLAB_TOKEN, a token with the api
# scope, is sent as PRIVATE-TOKEN instead. Tokens are never printed. ATOM_CI_PUBLISH_DRY_RUN set:
# `store` uploads to `sbom-dry-run` / `test-reports-dry-run` / `security-reports-dry-run` and
# `release` does nothing.
#
# Exit 0 done, 1 GitLab refused or a file is missing, 2 usage error.
require "digest"
require "json"
require "net/http"
require "open3"
require "optparse"
require "uri"

class GitlabRelease
  class Failure < StandardError; end
  class Retryable < StandardError; end

  DEFAULT_DESCRIPTION = "Lint, test suite and SBOM green on the ATOM CI line atom-ci/v3."

  attr_reader :name, :version, :tag

  def initialize(name:, version:, sbom_dir:, junit_dir:, ref:, description:, security_dir: "security-reports",
                 tag: nil, report_checksums: false, env: ENV, out: $stdout)
    @name = name
    @version = version
    @tag = tag || version
    @sbom_dir = sbom_dir
    @junit_dir = junit_dir
    @security_dir = security_dir
    @ref = ref
    @description = description
    @report_checksums = report_checksums
    @env = env
    @out = out
    @api = env.fetch("CI_API_V4_URL") { raise Failure, "CI_API_V4_URL is not set" }.chomp("/")
    @project = env.fetch("CI_PROJECT_ID") { raise Failure, "CI_PROJECT_ID is not set" }
  end

  def dry_run? = !@env.fetch("ATOM_CI_PUBLISH_DRY_RUN", "").empty?

  # [package, source, file name in the package]; a source answers #read with the bytes to store: a
  # LocalFile, or the Checksum of a report.
  LocalFile = Struct.new(:path) { def read = File.binread(path) }
  Checksum = Struct.new(:body) { def read = body }

  def assets
    sbom = "#{name}-#{version}.cdx.json"
    files = [sbom, "#{sbom}.sha256"].map do |f|
      path = File.join(@sbom_dir, f)
      raise Failure, "#{path} is missing: run ci/bin/sbom first" unless File.size?(path)

      [package("sbom"), LocalFile.new(path), f]
    end
    files += other_sboms(sbom)
    junit = Dir[File.join(@junit_dir, "*.xml")].select { |f| File.size?(f) }.sort
    security = Dir[File.join(@security_dir, "*")].select { |f| File.file?(f) && File.size?(f) }.sort
    reports = junit.map { |path| [package("test-reports"), LocalFile.new(path), asset_name(path)] } +
              security.map { |path| [package("security-reports"), LocalFile.new(path), asset_name(path)] }
    files + (@report_checksums ? reports.flat_map { |report| [report, checksum(*report)] } : reports)
  end

  # A report's name in its package and on the Release: <name>-<version>-<file>.
  def asset_name(path) = "#{name}-#{version}-#{File.basename(path)}"

  def store
    assets.each do |pkg, source, file|
      url = package_url(pkg, file)
      body = source.read
      if same_file_stored?(url, body)
        @out.puts "Already stored: #{file} in package #{pkg} #{tag}"
        next
      end
      response = request(Net::HTTP::Put, url, body, { "Content-Type" => "application/octet-stream" })
      raise Failure, "Upload of #{file} refused: HTTP #{response.code} #{response.body.to_s[0, 300]}" unless response.is_a?(Net::HTTPSuccess)

      @out.puts "Stored #{file} in package #{pkg} #{tag}"
    end
    @out.puts "Packages: #{@env.fetch('CI_PROJECT_URL', '<project>')}/-/packages"
  end

  def release
    if dry_run?
      @out.puts "ATOM_CI_PUBLISH_DRY_RUN set: no Release."
      return
    end
    links = assets.map do |pkg, _source, file|
      { "name" => file, "url" => package_url(pkg, file), "direct_asset_path" => "/#{file}", "link_type" => "other" }
    end
    encoded = URI.encode_www_form_component(tag)
    existing = request(Net::HTTP::Get, "#{project_url}/releases/#{encoded}")
    case existing
    when Net::HTTPNotFound then create_release(links)
    when Net::HTTPSuccess then add_links(JSON.parse(existing.body), links)
    else raise Failure, "Reading Release #{tag} failed: HTTP #{existing.code} #{existing.body.to_s[0, 300]}"
    end
    @out.puts "Release: #{@env.fetch('CI_PROJECT_URL', '<project>')}/-/releases/#{encoded}"
  end

  private

  # Every other CycloneDX file in the SBOM dir (a host app's image SBOM, from thecore_devcontainer's
  # docker-build.sh) with its .sha256, both under their own names: the .sha256 names its file.
  def other_sboms(gem_sbom)
    Dir[File.join(@sbom_dir, "*.cdx.json")].reject { |p| File.basename(p) == gem_sbom }.sort.flat_map do |path|
      [path, "#{path}.sha256"].map do |p|
        raise Failure, "#{p} is missing" unless File.size?(p)

        [package("sbom"), LocalFile.new(p), File.basename(p)]
      end
    end
  end

  # The .sha256 of a stored report, in sha256sum's format, naming the report as stored.
  def checksum(pkg, source, file)
    [pkg, Checksum.new("#{Digest::SHA256.hexdigest(source.read)}  #{file}\n"), "#{file}.sha256"]
  end

  def package(base) = dry_run? ? "#{base}-dry-run" : base

  def project_url = "#{@api}/projects/#{URI.encode_www_form_component(@project)}"

  def package_url(pkg, file) = "#{project_url}/packages/generic/#{pkg}/#{tag}/#{file}"

  def create_release(links)
    raise Failure, "No --ref (CI_COMMIT_SHA) to create tag #{tag} on" if @ref.to_s.empty?

    payload = { "tag_name" => tag, "ref" => @ref, "name" => tag, "description" => @description,
                "assets" => { "links" => links } }
    response = request(Net::HTTP::Post, "#{project_url}/releases", JSON.generate(payload), json_header)
    raise Failure, "Creating Release #{tag} failed: HTTP #{response.code} #{response.body.to_s[0, 300]}" unless response.is_a?(Net::HTTPSuccess)

    @out.puts "Created Release #{tag} with #{links.size} assets"
  end

  def add_links(release, links)
    have = release.dig("assets", "links").to_a.map { |l| l["name"] }
    missing = links.reject { |l| have.include?(l["name"]) }
    missing.each do |link|
      response = request(Net::HTTP::Post, "#{project_url}/releases/#{URI.encode_www_form_component(tag)}/assets/links", JSON.generate(link), json_header)
      raise Failure, "Adding #{link['name']} to Release #{tag} failed: HTTP #{response.code} #{response.body.to_s[0, 300]}" unless response.is_a?(Net::HTTPSuccess)
    end
    @out.puts "Release #{tag} exists: #{missing.size} asset links added, #{links.size - missing.size} already there"
  end

  def same_file_stored?(url, body)
    response = request(Net::HTTP::Get, url)
    response.is_a?(Net::HTTPSuccess) && Digest::SHA256.hexdigest(response.body.to_s) == Digest::SHA256.hexdigest(body)
  end

  def json_header = { "Content-Type" => "application/json" }

  def auth_header
    token = @env.fetch("ATOM_CI_GITLAB_TOKEN", "")
    return { "PRIVATE-TOKEN" => token } unless token.empty?

    job_token = @env.fetch("CI_JOB_TOKEN", "")
    raise Failure, "Neither CI_JOB_TOKEN nor ATOM_CI_GITLAB_TOKEN is set" if job_token.empty?

    { "JOB-TOKEN" => job_token }
  end

  def request(klass, url, body = nil, headers = {}, attempts: 3, redirects: 3)
    uri = URI(url)
    req = klass.new(uri)
    auth_header.merge(headers).each { |k, v| req[k] = v }
    req.body = body if body
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 120) do |http|
      http.request(req)
    end
    # A package file download may redirect to object storage, which must not get the token.
    if response.is_a?(Net::HTTPRedirection) && klass == Net::HTTP::Get && redirects.positive?
      return Net::HTTP.get_response(URI(response["location"]))
    end
    raise Retryable, "HTTP #{response.code}" if response.is_a?(Net::HTTPServerError) && attempts > 1

    response
  rescue Retryable, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, IOError
    raise if (attempts -= 1) < 1

    sleep(@env.fetch("ATOM_CI_RETRY_SLEEP", "5").to_f)
    retry
  end
end

if $PROGRAM_NAME == __FILE__
  command = ARGV.shift
  options = { sbom_dir: "sbom", junit_dir: ENV.fetch("ATOM_CI_JUNIT_DIR", "tmp/junit"), ref: ENV.fetch("CI_COMMIT_SHA", ""),
              description: GitlabRelease::DEFAULT_DESCRIPTION }
  begin
    OptionParser.new do |o|
      o.on("--name NAME") { |v| options[:name] = v }
      o.on("--version VERSION") { |v| options[:version] = v }
      o.on("--tag TAG") { |v| options[:tag] = v }
      o.on("--sbom-dir DIR") { |v| options[:sbom_dir] = v }
      o.on("--junit-dir DIR") { |v| options[:junit_dir] = v }
      o.on("--security-dir DIR") { |v| options[:security_dir] = v }
      o.on("--ref REF") { |v| options[:ref] = v }
      o.on("--description TEXT") { |v| options[:description] = v }
      o.on("--report-checksums") { options[:report_checksums] = true }
    end.parse!(ARGV)
    raise OptionParser::InvalidArgument, "command must be store or release" unless %w[store release].include?(command)
  rescue OptionParser::ParseError => e
    warn "#{e.message}\nUsage: ruby #{File.basename(__FILE__)} store|release [--name N --version V] [--tag T] [--sbom-dir D] " \
         "[--junit-dir D] [--security-dir D] [--ref SHA] [--description TEXT] [--report-checksums]"
    exit 2
  end
  unless options[:name] && options[:version]
    subject, status = Open3.capture2(File.expand_path("../bin/sbom-subject", __dir__))
    exit 1 unless status.success?
    _kind, options[:name], options[:version] = subject.split
  end
  begin
    GitlabRelease.new(**options).public_send(command)
  rescue GitlabRelease::Failure, KeyError => e
    warn e.message
    exit 1
  end
end
