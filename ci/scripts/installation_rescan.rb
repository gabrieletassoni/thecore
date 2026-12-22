# frozen_string_literal: true

# Nightly re-scan of an installer's latest Installation SBOM (ADR 0016 "Nightly re-scan of stored
# SBOMs", private ticket 7554). Used by the nightly jobs of ci/gitlab/installer-ci.yml around the pinned Trivy:
#
#   ruby installation_rescan.rb fetch --name NAME [--installation INSTALLATION] [--out DIR]
#       Finds the installer's latest GitLab Release, downloads its Installation SBOM from the Generic
#       package `sbom` <tag> (checked against its .sha256) and every image SBOM it links (the
#       release's own copy, else the link; checked against the SHA-256 of the link), into DIR/sbom/.
#       Writes DIR/scan.txt ("<file> <image>" lines, for Trivy), DIR/release.txt (the tag) and a copy
#       of the Installation SBOM.
#       With --installation (an Installer with several Installations, ci/gitlab/installations-ci.yml):
#       the latest Release tagged <INSTALLATION>-v<version>, whose Installation SBOM is
#       <NAME>-<INSTALLATION>-<version>.cdx.json.
#   ruby installation_rescan.rb verdict --reports DIR [--scan FILE] [--ignorefile FILE]
#       Reads the Trivy JSON reports in DIR (the nightly's Security reports) and exits 1 when one
#       has a HIGH or CRITICAL finding with a fixed version (the gate of thecore_devcontainer's
#       nightly Trivy), when an image of the scan list has no report, or when an entry of the ignore
#       file has no `expired_at`. Findings an ignore entry accepts are not in a report's
#       Vulnerabilities (Trivy lists them as suppressed); Trivy drops expired entries, so an expired
#       ignore makes its finding block again.
#
# GitLab: CI_API_V4_URL and CI_PROJECT_ID, with CI_JOB_TOKEN (or ATOM_CI_GITLAB_TOKEN as
# PRIVATE-TOKEN), sent only to that GitLab's API. Exit 2 on a usage error.
require "date"
require "digest"
require "fileutils"
require "json"
require "net/http"
require "optparse"
require "uri"
require "yaml"

module InstallationRescan
  class Failure < StandardError; end

  Release = Struct.new(:tag, :images, keyword_init: true)

  # The latest release's SBOMs, ready for `trivy sbom`.
  class Fetch
    def initialize(gitlab:, project_id:, name:, out_dir:, installation: nil)
      @gitlab = gitlab
      @project_id = project_id
      @name = name
      @installation = installation
      @out_dir = out_dir
    end

    def run
      prefix = @installation && "#{@installation}-v"
      tag = @gitlab.latest_release(@project_id, prefix: prefix)&.fetch("tag_name", nil)
      unless tag
        raise Failure, "#{@installation} has no release yet: tag #{prefix}<version>, the nightly re-scans its latest release" if prefix
        raise Failure, "#{@name} has no release yet: tag one, the nightly re-scans the latest release's Installation SBOM"
      end

      file = prefix ? "#{@name}-#{@installation}-#{tag.delete_prefix(prefix)}.cdx.json" : "#{@name}-#{tag}.cdx.json"
      installation = installation_sbom(tag, file)
      FileUtils.mkdir_p(File.join(@out_dir, "sbom"))
      File.write(File.join(@out_dir, file), installation)
      used = {}
      images = JSON.parse(installation).fetch("components", []).select { |c| c["type"] == "container" }.map do |component|
        link = bom_link(component)
        name = unique(File.basename(URI(link["url"]).path), used)
        File.write(File.join(@out_dir, "sbom", name), image_sbom(tag, component, link))
        { "file" => name, "ref" => component["name"] }
      end
      File.write(File.join(@out_dir, "scan.txt"), images.map { |i| "#{i['file']} #{i['ref']}\n" }.join)
      File.write(File.join(@out_dir, "release.txt"), "#{tag}\n")
      Release.new(tag: tag, images: images)
    end

    private

    def installation_sbom(tag, file)
      url = @gitlab.package_url(@project_id, "sbom", tag, file)
      body = @gitlab.get(url) or raise Failure, "cannot read #{file} of release #{tag} (#{url})"
      expected = @gitlab.get("#{url}.sha256").to_s.split.first
      raise Failure, "#{file} does not match its .sha256" unless expected == Digest::SHA256.hexdigest(body)

      body
    end

    def bom_link(component)
      link = component.fetch("externalReferences", []).find { |r| r["type"] == "bom" && r["url"].to_s.match?(%r{\Ahttps?://}) }
      link or raise Failure, "#{component['name']}: no link to its SBOM in the Installation SBOM"
    end

    # The release's own copy first (installation_sbom.rb stores one of every published host SBOM), then
    # the link: the owner of the nightly's schedule may not read a private host project. Releases older
    # than the copies have only the link. Whichever is used must match the link's SHA-256.
    def image_sbom(tag, component, link)
      expected = Array(link["hashes"]).find { |h| h["alg"] == "SHA-256" }&.dig("content")
      own = @gitlab.package_url(@project_id, "sbom", tag, File.basename(URI(link["url"]).path))
      bodies = [own, link["url"]].uniq.lazy.filter_map { |url| @gitlab.get(url) }
      match = bodies.find { |body| expected == Digest::SHA256.hexdigest(body) }
      return match if match
      raise Failure, "#{component['name']}: cannot read its SBOM (#{link['url']})" if bodies.first.nil?

      raise Failure, "#{component['name']}: its SBOM does not match the SHA-256 of the Installation SBOM's link"
    end

    def unique(name, used)
      base = name.delete_suffix(".cdx.json")
      n = used[base] = used.fetch(base, 0) + 1
      n == 1 ? name : "#{base}-#{n}.cdx.json"
    end
  end

  Finding = Struct.new(:report, :id, :package, :severity, :fixed, keyword_init: true)

  # The gate on the nightly's Trivy reports.
  class Verdict
    BLOCKING = %w[HIGH CRITICAL].freeze

    def initialize(reports_dir:, ignorefile: nil)
      @reports_dir = reports_dir
      @ignorefile = ignorefile
    end

    def blocking
      Dir[File.join(@reports_dir, "*.json")].sort.flat_map do |path|
        Array(JSON.parse(File.read(path))["Results"]).flat_map do |result|
          Array(result["Vulnerabilities"]).filter_map do |v|
            next unless BLOCKING.include?(v["Severity"]) && !v["FixedVersion"].to_s.empty?

            Finding.new(report: File.basename(path), id: v["VulnerabilityID"], package: v["PkgName"],
                        severity: v["Severity"], fixed: v["FixedVersion"])
          end
        end
      end
    end

    def ignores_without_expiry
      return [] unless @ignorefile && File.exist?(@ignorefile)

      doc = YAML.safe_load(File.read(@ignorefile), permitted_classes: [Date, Time]) || {}
      doc.values.select { |v| v.is_a?(Array) }.flatten.select { |e| e.is_a?(Hash) && e["expired_at"].nil? }
         .map { |e| e["id"].to_s }
    end

    # Images of the scan list without their Trivy report (`trivy-<file without .cdx.json>.json`).
    def missing_reports(scan_file)
      return [] unless scan_file

      File.readlines(scan_file, chomp: true).reject(&:empty?).filter_map do |line|
        file, ref = line.split(" ", 2)
        ref unless File.exist?(File.join(@reports_dir, "trivy-#{file.delete_suffix('.cdx.json')}.json"))
      end
    end
  end

  # The installer's own GitLab, with the job's token.
  class Gitlab
    def initialize(env)
      @api = env.fetch("CI_API_V4_URL", "").chomp("/")
      raise Failure, "CI_API_V4_URL is not set" if @api.empty?

      token = env.fetch("ATOM_CI_GITLAB_TOKEN", "")
      @headers = token.empty? ? { "JOB-TOKEN" => env.fetch("CI_JOB_TOKEN", "") } : { "PRIVATE-TOKEN" => token }
    end

    # The newest Release, or with a prefix the newest whose tag starts with it.
    def latest_release(project_id, prefix: nil)
      (1..).each do |page|
        body = get("#{@api}/projects/#{project_id}/releases?order_by=released_at&sort=desc&per_page=#{prefix ? 100 : 1}&page=#{page}")
        releases = body ? JSON.parse(body) : []
        found = releases.find { |r| prefix.nil? || r["tag_name"].to_s.start_with?(prefix) }
        return found if found || prefix.nil? || releases.size < 100
      end
    end

    def package_url(project_id, package, version, file)
      "#{@api}/projects/#{project_id}/packages/generic/#{package}/#{version}/#{file}"
    end

    # The body, or nil when the token cannot read it. The token goes only to this GitLab's API; a
    # redirect (object storage) is followed without it.
    def get(url)
      uri = URI(url)
      request = Net::HTTP::Get.new(uri)
      @headers.each { |k, v| request[k] = v } if url.start_with?("#{@api}/")
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 120) do |http|
        http.request(request)
      end
      response = Net::HTTP.get_response(URI(response["location"])) if response.is_a?(Net::HTTPRedirection)
      response.is_a?(Net::HTTPSuccess) ? response.body : nil
    end
  end

  module Cli
    USAGE = <<~TEXT
      Usage: ruby installation_rescan.rb fetch   --name NAME [--installation INSTALLATION] [--out DIR]
             ruby installation_rescan.rb verdict --reports DIR [--scan FILE] [--ignorefile FILE]
    TEXT

    def self.run(argv, env: ENV, out: $stdout)
      command = argv.shift
      options = { out: "nightly" }
      OptionParser.new do |o|
        o.on("--name NAME") { |v| options[:name] = v }
        o.on("--installation INSTALLATION") { |v| options[:installation] = v }
        o.on("--out DIR") { |v| options[:out] = v }
        o.on("--reports DIR") { |v| options[:reports] = v }
        o.on("--scan FILE") { |v| options[:scan] = v }
        o.on("--ignorefile FILE") { |v| options[:ignorefile] = v }
      end.parse!(argv)
      case command
      when "fetch" then fetch(options, env, out)
      when "verdict" then verdict(options, out)
      else raise OptionParser::InvalidArgument, "command must be fetch or verdict"
      end
    rescue OptionParser::ParseError => e
      warn "#{e.message}\n#{USAGE}"
      2
    rescue Failure, SystemCallError, JSON::ParserError, Psych::Exception => e
      warn "ERROR: #{e.message}"
      1
    end

    def self.fetch(options, env, out)
      raise OptionParser::MissingArgument, "--name" unless options[:name]

      release = Fetch.new(gitlab: Gitlab.new(env), project_id: env.fetch("CI_PROJECT_ID", ""), name: options[:name],
                          installation: options[:installation], out_dir: options[:out]).run
      out.puts "Release #{release.tag}: #{release.images.size} image SBOMs to re-scan"
      release.images.each { |i| out.puts "  #{i['ref']}" }
      0
    end

    def self.verdict(options, out)
      raise OptionParser::MissingArgument, "--reports" unless options[:reports]

      verdict = Verdict.new(reports_dir: options[:reports], ignorefile: options[:ignorefile])
      blocking = verdict.blocking
      blocking.each { |f| out.puts "#{f.report}: #{f.id} #{f.package} #{f.severity}, fixed in #{f.fixed}" }
      missing = verdict.missing_reports(options[:scan])
      missing.each { |ref| out.puts "#{ref}: no report, Trivy did not re-scan it" }
      no_expiry = verdict.ignores_without_expiry
      no_expiry.each { |id| out.puts "#{options[:ignorefile]}: #{id} has no expired_at" }
      out.puts "#{blocking.size} blocking finding(s) (HIGH or CRITICAL with a fix), #{missing.size} missing report(s), " \
               "#{no_expiry.size} ignore(s) without expiry"
      blocking.empty? && missing.empty? && no_expiry.empty? ? 0 : 1
    end
  end
end

exit InstallationRescan::Cli.run(ARGV) if $PROGRAM_NAME == __FILE__
