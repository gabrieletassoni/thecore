# frozen_string_literal: true

# Installation SBOM of an installer release (ADR 0016): one CycloneDX JSON 1.7 file with a
# `container` component per image the installer runs, each with its digest and a link to that
# image's own SBOM (linked, not merged). Used by the line's installer template
# (ci/gitlab/installer-ci.yml) in two steps around the pinned Trivy:
#
#   ruby installation_sbom.rb plan  --compose FILE[,FILE] --env-files GLOB[,GLOB] [--out DIR]
#   ruby installation_sbom.rb plan  --stacks "FILE[,FILE]=[GLOB[,GLOB]];..." [--out DIR]
#       Reads the images of every service from the compose files, once per env file (a Site; a service
#       under `profiles` only for the env files whose COMPOSE_PROFILES activates it, as Compose does), or,
#       with --stacks, each stack's compose files only with that stack's env files (none: images
#       hard-coded; the Site is then the stack's directory, as for an env file named `.env`), and
#       writes DIR/plan.json. An image whose registry is the GitLab registry ($CI_REGISTRY, or
#       --registry) and whose host project published its image SBOM (package `sbom`, version <tag>,
#       file image-<repo>-<tag>.cdx.json, thecore_devcontainer scripts/image-sbom.sh) is downloaded
#       into DIR/published/. Every other image is listed in DIR/generate.txt ("<ref> <file>" lines)
#       for Trivy to write sbom/<file>. Fails (exit 1) on an image without an exact tag: `latest`
#       without a digest, no tag at all, or a variable left unset.
#   ruby installation_sbom.rb write --name NAME --version VERSION [--tag TAG] [--out DIR] [--sbom-dir DIR]
#       Writes sbom/<NAME>-<VERSION>.cdx.json and a .sha256 next to it and to every generated image
#       SBOM, linked from the package `sbom` <TAG> (default VERSION: the release's tag, where
#       ci/bin/gitlab-release stores them). Each published image SBOM is copied into sbom/ too, with
#       a .sha256, so the Release stores and links it (the Installation SBOM links the host's copy). Fails (exit 1) when an image's SBOM is missing or records
#       no digest (Trivy could not pull or scan it).
#
# Env files are read only for the variables the `image:` lines use; no value is ever printed.
# GitLab: CI_API_V4_URL with CI_JOB_TOKEN (or ATOM_CI_GITLAB_TOKEN as PRIVATE-TOKEN). Exit 2 on a
# usage error.
require "digest"
require "fileutils"
require "json"
require "net/http"
require "optparse"
require "securerandom"
require "time"
require "uri"
require "yaml"

module InstallationSbom
  class Failure < StandardError; end

  Image = Struct.new(:ref, :services, :sites, :sbom, :parsed, keyword_init: true) do
    def to_h = { "ref" => ref, "services" => services, "sites" => sites, "sbom" => sbom }
  end

  # The images an installer runs, across its Sites.
  class Plan
    attr_reader :images

    # Either compose_files + env_files (every compose with every env file, one Site per env file)
    # or stacks: [[compose_files, env_files], ...], each compose read only with its own stack's env
    # files (no env file: the images are hard-coded). A Site is named after its env file, or after
    # its directory when the file is `.env` or missing.
    def self.build(registry:, packages:, out_dir:, compose_files: nil, env_files: nil, stacks: nil)
      stacks ||= [[compose_files, env_files]]
      new(registry: registry, packages: packages, out_dir: out_dir).tap { |p| p.collect_stacks(stacks) }
    end

    def initialize(registry:, packages:, out_dir:)
      @registry = registry
      @packages = packages
      @out_dir = out_dir
      @images = []
    end

    def collect_stacks(stacks)
      by_ref = {}
      stacks.each do |compose_files, env_files|
        sources = env_files.empty? ? [[nil, compose_files.first]] : env_files.sort.map { |e| [e, e] }
        sources.each do |env_file, named_after|
          site = site_name(named_after, from_env: !env_file.nil?)
          vars = env_file ? EnvFile.read(env_file) : {}
          profiles = vars.fetch("COMPOSE_PROFILES", "").split(",").map(&:strip).reject(&:empty?)
          compose_files.each do |compose|
            services(compose, profiles).each do |service, image|
              where = "#{compose} service #{service}#{" with #{File.basename(env_file)}" if env_file}"
              ref = Interpolation.expand(image, vars, where)
              entry = (by_ref[ref] ||= Image.new(ref: ref, services: [], sites: [], parsed: ImageRef.parse(ref)))
              entry.services |= [service]
              entry.sites |= [site]
            end
          end
        end
      end
      @images = by_ref.values
      @images.each { |image| image.sbom = published_sbom(image.parsed) || generated_sbom(image.parsed) }
      save
    end

    private

    def site_name(path, from_env:)
      name = from_env ? File.basename(path).delete_suffix(".env") : ""
      name = File.basename(File.dirname(File.expand_path(path))) if name.empty? && File.dirname(path) != "."
      name.empty? ? "default" : name
    end

    def save
      FileUtils.mkdir_p(@out_dir)
      File.write(File.join(@out_dir, "plan.json"), "#{JSON.pretty_generate(@images.map(&:to_h))}\n")
      generate = @images.select { |i| i.sbom["source"] == "generated" }
                        .map { |i| "#{i.ref} #{File.basename(i.sbom['path'])}\n" }
      File.write(File.join(@out_dir, "generate.txt"), generate.join)
    end

    def generated_sbom(image)
      suffix = image.tag && image.tag != "latest" ? image.tag : image.digest.sub(":", "-")[0, 19]
      { "source" => "generated", "path" => "sbom/image-#{image.path.tr('/', '-')}-#{suffix}.cdx.json" }
    end

    # The host project's image SBOM as thecore_devcontainer's image-sbom.sh stores it: package
    # `sbom`, version <tag>, image-<last path segment>-<tag>.cdx.json, in the project whose path is
    # the longest prefix of the image path that has it.
    def published_sbom(image)
      return nil unless image.tag && image.registry == @registry

      file = "image-#{image.path.split('/').last}-#{image.tag}.cdx.json"
      segments = image.path.split("/")
      segments.size.downto(1) do |n|
        project = segments.first(n).join("/")
        body = @packages.package_file(project, "sbom", image.tag, file)
        next unless body

        verify_sha256(image, body, @packages.package_file(project, "sbom", image.tag, "#{file}.sha256"))
        path = File.join(@out_dir, "published", file)
        FileUtils.mkdir_p(File.dirname(path))
        if File.exist?(path) && File.binread(path) != body
          raise Failure, "#{image.ref}: another image's published SBOM has the same name #{file}: " \
                         "both cannot be linked and released"
        end
        File.write(path, body)
        return { "source" => "published", "path" => path, "url" => @packages.package_url(project, "sbom", image.tag, file) }
      end
      nil
    end

    def verify_sha256(image, body, sha_file)
      expected = sha_file.to_s.split.first
      return if expected == Digest::SHA256.hexdigest(body)

      raise Failure, "#{image.ref}: the published image SBOM does not match its .sha256"
    end

    # [name, image] of every service that runs with +profiles+ (COMPOSE_PROFILES of the env file), as
    # Docker Compose decides: a service under `profiles` only when one of them is active (or "*").
    def services(compose, profiles = [])
      doc = YAML.safe_load(File.read(compose), aliases: true) || {}
      doc.fetch("services", {}).filter_map do |name, service|
        own = service.is_a?(Hash) ? Array(service["profiles"]).map(&:to_s) : []
        next unless own.empty? || profiles.include?("*") || own.intersect?(profiles)

        image = service.is_a?(Hash) ? service["image"] : nil
        raise Failure, "#{compose}: service #{name} has no image (an installer never builds)" if image.to_s.empty?

        [name, image.to_s]
      end
    end
  end

  # The Installation SBOM from a plan whose image SBOMs are all there.
  class Writer
    SUPPLIER = "Bancolini"
    LICENCE = "LicenseRef-Bancolini-Proprietary"
    TOOL_NAME = "thecore installation_sbom"

    def initialize(name:, version:, plan_dir:, sbom_dir:, packages_url:, supplier: SUPPLIER, licence: LICENCE,
                   tool_version: "atom-ci/v3")
      @name = name
      @version = version
      @plan_dir = plan_dir
      @sbom_dir = sbom_dir
      @packages_url = packages_url.chomp("/")
      @supplier = supplier
      @licence = licence
      @tool_version = tool_version
    end

    # Returns the path of the Installation SBOM. Nothing is written unless every image has an SBOM
    # with a digest.
    def write
      images = JSON.parse(File.read(File.join(@plan_dir, "plan.json")))
      generated = images.select { |i| i.dig("sbom", "source") == "generated" }.map { |i| generated_path(i) }
      generated.each { |file| drop_exact_duplicates(file) }
      components = images.map { |image| container(image) }
      released = images.select { |i| i.dig("sbom", "source") == "published" }.map { |i| release_published(i) }
      own_ref = "#{@name}@#{@version}"
      bom = {
        "$schema" => "http://cyclonedx.org/schema/bom-1.7.schema.json",
        "bomFormat" => "CycloneDX",
        "specVersion" => "1.7",
        "serialNumber" => "urn:uuid:#{SecureRandom.uuid}",
        "version" => 1,
        "metadata" => {
          "timestamp" => Time.now.utc.iso8601,
          "lifecycles" => [{ "phase" => "build" }],
          "tools" => { "components" => [{ "type" => "application", "name" => TOOL_NAME, "version" => @tool_version }] },
          "supplier" => { "name" => @supplier },
          "component" => { "type" => "application", "bom-ref" => own_ref, "supplier" => { "name" => @supplier },
                           "name" => @name, "version" => @version, "licenses" => [{ "expression" => @licence }] }
        },
        "components" => components,
        "dependencies" => [{ "ref" => own_ref, "dependsOn" => components.map { |c| c["bom-ref"] } }]
      }
      path = File.join(@sbom_dir, "#{@name}-#{@version}.cdx.json")
      File.write(path, "#{JSON.pretty_generate(bom)}\n")
      (generated + released + [path]).each { |file| write_sha256(file) }
      path
    end

    private

    # A published host image SBOM goes into the SBOM dir as the host published it, so the Release
    # stores and links it like a generated one (private ticket 7573: the Releases of umbrella/stark rc.1 had
    # the backend's Trivy scan but not its SBOM). A generated image SBOM there under the same name
    # (an image whose dashed path is the host's last path segment, same tag) would be overwritten:
    # refused. Two published SBOMs with one name never get here: published_sbom refuses them at plan.
    def release_published(image)
      source = image.dig("sbom", "path")
      target = File.join(@sbom_dir, File.basename(source))
      if File.exist?(target) && !FileUtils.compare_file(source, target)
        raise Failure, "#{image['ref']}: #{File.basename(target)} is already the SBOM of another image " \
                       "in #{@sbom_dir}: two images would be released under the same SBOM name"
      end
      FileUtils.cp(source, target) unless File.exist?(target)
      target
    end

    def generated_path(image) = File.join(@sbom_dir, File.basename(image.dig("sbom", "path")))

    def container(image)
      ref = image["ref"]
      published = image.dig("sbom", "source") == "published"
      path = published ? image.dig("sbom", "path") : generated_path(image)
      raise Failure, "#{ref}: no SBOM (#{path}): Trivy could not pull or scan the image" unless File.size?(path)

      bom = JSON.parse(File.read(path))
      meta = bom.dig("metadata", "component") || {}
      repo_digest = meta.fetch("properties", []).find { |p| p["name"] == "aquasecurity:trivy:RepoDigest" }&.dig("value")
      digest = repo_digest.to_s[/@sha256:(\h{64})\z/, 1]
      raise Failure, "#{ref}: its SBOM records no digest (#{path}): the image was not scanned from a registry" unless digest

      url = published ? image.dig("sbom", "url") : "#{@packages_url}/#{File.basename(path)}"
      tag = ImageRef.parse(ref).tag
      entry = { "type" => "container", "bom-ref" => ref, "name" => ref }
      entry["version"] = tag if tag
      entry["purl"] = meta["purl"] if meta["purl"]
      entry["hashes"] = [{ "alg" => "SHA-256", "content" => digest }]
      entry["externalReferences"] = [
        { "type" => "bom", "url" => "urn:cdx:#{bom['serialNumber'].to_s.delete_prefix('urn:uuid:')}/#{bom['version'] || 1}" },
        { "type" => "bom", "url" => url, "hashes" => [{ "alg" => "SHA-256", "content" => Digest::SHA256.file(path).hexdigest }] }
      ]
      entry["properties"] = [
        { "name" => "thecore:installation:sbom-source", "value" => image.dig("sbom", "source") },
        { "name" => "thecore:installation:digest", "value" => repo_digest },
        *image["services"].map { |s| { "name" => "thecore:installation:service", "value" => s } },
        *image["sites"].map { |s| { "name" => "thecore:installation:site", "value" => s } }
      ]
      entry
    end

    # Trivy 0.75.0 can list a package twice, item for item (the Rust crates of a gem): the CycloneDX
    # schema wants unique `components` and `dependencies`. Only identical items go; the file is
    # rewritten only when there was one, before its hash is taken.
    def drop_exact_duplicates(file)
      return unless File.size?(file)

      bom = JSON.parse(File.read(file))
      changed = false
      %w[components dependencies].each do |key|
        next unless bom[key].is_a?(Array)

        unique = bom[key].uniq
        changed ||= unique.size != bom[key].size
        bom[key] = unique
      end
      File.write(file, "#{JSON.pretty_generate(bom)}\n") if changed
    end

    def write_sha256(file)
      File.write("#{file}.sha256", "#{Digest::SHA256.file(file).hexdigest}  #{File.basename(file)}\n")
    end
  end

  # An image reference: [registry/]path[:tag][@sha256:digest]. Exact means a tag other than
  # `latest`, or a digest (pinned more tightly than any tag), `latest` included next to it.
  ImageRef = Struct.new(:ref, :registry, :path, :tag, :digest, keyword_init: true) do
    def self.parse(ref)
      name, digest = ref.split("@", 2)
      slash = name.rindex("/")
      colon = name.rindex(":")
      tag = colon && (slash.nil? || colon > slash) ? name[(colon + 1)..] : nil
      name = name[0...colon] if tag
      first, rest = name.split("/", 2)
      registry = rest && (first.include?(".") || first.include?(":") || first == "localhost") ? first : nil
      path = registry ? rest : name
      raise Failure, "#{ref}: `latest` is not an exact tag; pin a version (or a digest)" if tag == "latest" && digest.nil?
      raise Failure, "#{ref}: no tag; pin a version (or a digest)" if tag.nil? && digest.nil?

      new(ref: ref, registry: registry, path: path, tag: tag, digest: digest)
    end
  end

  # KEY=VALUE lines of a compose env file: comments, `export` and quotes as Docker Compose reads them.
  module EnvFile
    def self.read(path)
      File.readlines(path, chomp: true).each_with_object({}) do |line, vars|
        line = line.strip
        next if line.empty? || line.start_with?("#")

        key, value = line.delete_prefix("export ").split("=", 2)
        next if value.nil?

        value = value.strip
        value = value[1..-2] if value.length >= 2 && %w[" '].include?(value[0]) && value[-1] == value[0]
        vars[key.strip] = value
      end
    end
  end

  # Compose variable interpolation: $$, $VAR, ${VAR}, ${VAR:-default}, ${VAR-default},
  # ${VAR:?error}, ${VAR?error}.
  module Interpolation
    PATTERN = /\$(?:\$|\{(\w+)(?:(:?[-?])([^}]*))?\}|(\w+))/

    def self.expand(text, vars, where)
      text.gsub(PATTERN) do |match|
        next "$" if match == "$$"

        name = Regexp.last_match(1) || Regexp.last_match(4)
        op = Regexp.last_match(2)
        arg = Regexp.last_match(3)
        value = vars[name]
        unset = op&.start_with?(":") ? value.to_s.empty? : value.nil?
        case op
        when ":-", "-" then unset ? arg : value
        when ":?", "?"
          raise Failure, "#{where}: #{name} is not set (#{arg})" if unset

          value
        else
          raise Failure, "#{where}: #{name} is not set" if value.nil?

          value
        end
      end
    end
  end
end

module InstallationSbom
  # Generic package files of other projects on this GitLab, read with the job's token. A project
  # the token cannot read answers like a missing file: the image's SBOM is then generated.
  class GitlabPackages
    def initialize(env)
      @api = env.fetch("CI_API_V4_URL", "").chomp("/")
      token = env.fetch("ATOM_CI_GITLAB_TOKEN", "")
      @headers = token.empty? ? { "JOB-TOKEN" => env.fetch("CI_JOB_TOKEN", "") } : { "PRIVATE-TOKEN" => token }
    end

    def package_url(project, package, version, file)
      "#{@api}/projects/#{URI.encode_www_form_component(project)}/packages/generic/#{package}/#{version}/#{file}"
    end

    def package_file(project, package, version, file)
      return nil if @api.empty?

      uri = URI(package_url(project, package, version, file))
      request = Net::HTTP::Get.new(uri)
      @headers.each { |k, v| request[k] = v }
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 120) do |http|
        http.request(request)
      end
      # A package file may redirect to object storage, which must not get the token.
      response = Net::HTTP.get_response(URI(response["location"])) if response.is_a?(Net::HTTPRedirection)
      response.is_a?(Net::HTTPSuccess) ? response.body : nil
    end
  end

  module Cli
    USAGE = <<~TEXT
      Usage: ruby installation_sbom.rb plan  --compose FILE[,FILE] --env-files GLOB[,GLOB] [--out DIR] [--registry HOST]
             ruby installation_sbom.rb plan  --stacks "FILE[,FILE]=[GLOB[,GLOB]];..." [--out DIR] [--registry HOST]
             ruby installation_sbom.rb write --name NAME --version VERSION [--tag TAG] [--out DIR] [--sbom-dir DIR]
    TEXT

    def self.run(argv, env: ENV, out: $stdout)
      command = argv.shift
      options = { out: "installation", sbom_dir: "sbom", registry: env.fetch("CI_REGISTRY", "") }
      OptionParser.new do |o|
        o.on("--compose FILES") { |v| options[:compose] = v.split(",") }
        o.on("--env-files GLOBS") { |v| options[:env_files] = v.split(",") }
        o.on("--stacks STACKS") { |v| options[:stacks] = v }
        o.on("--out DIR") { |v| options[:out] = v }
        o.on("--registry HOST") { |v| options[:registry] = v }
        o.on("--name NAME") { |v| options[:name] = v }
        o.on("--version VERSION") { |v| options[:version] = v }
        o.on("--tag TAG") { |v| options[:tag] = v }
        o.on("--sbom-dir DIR") { |v| options[:sbom_dir] = v }
      end.parse!(argv)
      case command
      when "plan" then plan(options, env, out)
      when "write" then write(options, env, out)
      else raise OptionParser::InvalidArgument, "command must be plan or write"
      end
      0
    rescue OptionParser::ParseError => e
      warn "#{e.message}\n#{USAGE}"
      2
    rescue Failure, SystemCallError, JSON::ParserError, Psych::Exception => e
      warn "ERROR: #{e.message}"
      1
    end

    def self.plan(options, env, out)
      plan = Plan.build(stacks: stacks(options), registry: options[:registry], packages: GitlabPackages.new(env),
                        out_dir: options[:out])
      plan.images.each do |image|
        out.puts "#{image.sbom['source'].ljust(9)} #{image.ref} (#{image.services.join(', ')}; Sites #{image.sites.join(', ')})"
      end
    end

    # [[compose_files, env_files], ...] from --stacks, or the one stack of --compose and --env-files.
    def self.stacks(options)
      if options[:stacks]
        return options[:stacks].split(";").map(&:strip).reject(&:empty?).map do |stack|
          compose, globs = stack.split("=", 2)
          raise OptionParser::InvalidArgument, "--stacks entry #{stack} has no `=`" if globs.nil?

          [compose.split(","), env_files(globs.split(","), required: !globs.strip.empty?)]
        end
      end
      raise OptionParser::MissingArgument, "--compose and --env-files, or --stacks" unless options[:compose] && options[:env_files]

      [[options[:compose], env_files(options[:env_files], required: true)]]
    end

    def self.env_files(globs, required:)
      files = globs.flat_map { |g| Dir.glob(g, File::FNM_DOTMATCH) }
      raise Failure, "no env file matches #{globs.join(',')}" if required && files.empty?

      files
    end

    def self.write(options, env, out)
      raise OptionParser::MissingArgument, "--name and --version" unless options[:name] && options[:version]

      packages_url = "#{env.fetch('CI_API_V4_URL', '').chomp('/')}/projects/#{env.fetch('CI_PROJECT_ID', '')}" \
                     "/packages/generic/sbom/#{options[:tag] || options[:version]}"
      path = Writer.new(name: options[:name], version: options[:version], plan_dir: options[:out],
                        sbom_dir: options[:sbom_dir], packages_url: packages_url).write
      images = JSON.parse(File.read(File.join(options[:out], "plan.json")))
      published = images.count { |i| i.dig("sbom", "source") == "published" }
      out.puts "Installation SBOM: #{path}, #{images.size} images: #{published} published, " \
               "#{images.size - published} generated"
    end
  end
end

exit InstallationSbom::Cli.run(ARGV) if $PROGRAM_NAME == __FILE__
