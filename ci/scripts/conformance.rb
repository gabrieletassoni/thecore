# frozen_string_literal: true

# Conformance check of a host app (thecore#73, ADR 0021): it releases only through the line's
# ci/gitlab/host-release.yml, so it includes that file and no job of its own builds or pushes the image,
# creates Releases or version tags, or deploys.
#
#   ruby conformance.rb [--settings FILE]   (in the app's checkout; default settings: ci/conformance.yml)
#
# Reads the app's .gitlab-ci.yml (or CI_CONFIG_PATH), the files of the repo that it includes or starts as a
# child pipeline, and the shell scripts its jobs run; release_commands.rb says what counts. A file of another project or
# server is named as not checked.
#
#   the app includes the release file      red on any job of its own that releases
#   it does not                            report only, or red when the setting block_every_app is on
#
# Exit 0 conforms, or report only; 1 it does not; 2 the configuration can't be read: nothing was checked.
require "date"
require "optparse"
require "yaml"
require_relative "rc_tag"
require_relative "release_commands"

# The jobs of a pipeline's configuration file as GitLab merges them from it and its includes.
class PipelineConfig
  class Unreadable < StandardError; end

  LINE = File.expand_path("../gitlab", __dir__)
  LINE_FILE = %r{\Ahttps://raw\.githubusercontent\.com/gabrieletassoni/thecore/.+/ci/(?:gitlab/)?([\w-]+\.yml)\z}
  RELEASE_FILE = "host-release.yml"
  PREPARE = ".atom-ci-rc-build-prepare" # A hidden key that the line's build runs.
  # The jobs of the release file that a host completes with a script of its own; the others are the release.
  CHECKS = %w[atom-ci-sbom atom-ci-licences].freeze
  RELEASE_JOBS = (YAML.safe_load_file(File.join(LINE, RELEASE_FILE)).select { |name, body| !name.start_with?(".") && body.is_a?(Hash) && body["script"] }
                      .keys - CHECKS).freeze
  GLOBAL = %w[include variables stages workflow image services cache spec].freeze
  SCRIPTS = %w[before_script script after_script].freeze
  REFERENCE = "!reference"

  # unread: the includes that are not in the repo; children: the paths of child pipelines in it.
  attr_reader :unread, :children

  def initialize(path, root)
    @root = root
    @unread = []
    @children = []
    @line_files = []
    @files = []
    @host = read(path)
    @line = @line_files.uniq.map { |file| parse(File.join(LINE, file)) }.reduce({}) { |a, b| deep_merge(a, b) }
    @all = deep_merge(@line, @host)
    find_children
  end

  def release_file? = @line_files.include?(RELEASE_FILE)

  # The names of what the app itself defines and GitLab runs.
  def names
    @host.keys.reject { |name| GLOBAL.include?(name) || (name.start_with?(".") && name != PREPARE) }
  end

  def replaces_release_job?(name) = RELEASE_JOBS.include?(name) && SCRIPTS.any? { |key| job(name).key?(key) }

  # A job with what it extends; of one of the line's, only what the app adds to it.
  def job(name) = resolve(@host[name].is_a?(Hash) ? @host[name] : { "script" => @host[name] })

  # The shell lines of a job (of the pipeline's own before_script or after_script, a name too).
  def lines(name) = SCRIPTS.flat_map { |key| flatten(job(name)[key]) }

  private

  def read(path)
    return {} if @files.include?(path)

    @files << path
    config = parse(path)
    includes(config["include"]).map { |file| read(file) }.push(config).reduce { |a, b| deep_merge(a, b) }
  end

  # The repo's files among these includes; the others are noted.
  def includes(value)
    entries = value.is_a?(Array) ? value : [value].compact
    entries.flat_map do |entry|
      entry = { entry.to_s.match?(%r{\Ahttps?://}) ? "remote" : "local" => entry } unless entry.is_a?(Hash)
      if entry["remote"].to_s.match?(LINE_FILE)
        file = entry["remote"][LINE_FILE, 1]
        @line_files << file if File.file?(File.join(LINE, file))
        []
      elsif entry["local"] then local(entry["local"].to_s)
      else
        name = entry.values_at("remote", "project", "component", "artifact").compact.first
        @unread << name if name
        []
      end
    end
  end

  def local(path)
    found = Dir.glob(path.delete_prefix("/"), base: @root).map { |file| File.join(@root, file) }.select { |file| File.file?(file) }
    @unread << path if found.empty?
    found
  end

  def find_children
    @host.each_value do |body|
      trigger = body["trigger"] if body.is_a?(Hash)
      @children += includes(trigger["include"]) if trigger.is_a?(Hash)
    end
  end

  # `!reference [a, b]` becomes { "!reference" => [a, b] }: a plain load would make it an ordinary list.
  def parse(path)
    stream = YAML.parse_stream(File.read(path, encoding: "UTF-8"))
    stream.each { |node| node.children&.map! { |child| child.tag == REFERENCE ? reference(child) : child } }
    config = YAML.safe_load(stream.to_yaml, aliases: true, permitted_classes: [Date, Time, Symbol])
    config.is_a?(Hash) ? config.transform_keys(&:to_s) : raise(Unreadable, "#{path} is not a CI configuration")
  rescue SystemCallError, Psych::Exception, ArgumentError => e
    raise Unreadable, "#{path} can't be read (#{e.message})"
  end

  def reference(node)
    node.tag = nil
    Psych::Nodes::Mapping.new.tap { |mapping| mapping.children.push(Psych::Nodes::Scalar.new(REFERENCE, nil, nil, false, true), node) }
  end

  def resolve(body)
    parents = Array(body["extends"]).filter_map { |name| @all[name] if @all[name].is_a?(Hash) }
    parents.map { |parent| resolve(parent) }.push(body).reduce { |a, b| deep_merge(a, b) }
  end

  def flatten(value)
    case value
    when Array then value.flat_map { |item| flatten(item) }
    when Hash then value.key?(REFERENCE) ? flatten(referenced(value[REFERENCE])) : []
    else [value].compact
    end
  end

  # GitLab looks in the job with what it extends.
  def referenced((name, *keys))
    found = @all[name.to_s]
    found = resolve(found) if found.is_a?(Hash)
    keys.reduce(found) { |node, key| node.is_a?(Hash) ? node[key] : nil }
  end

  def deep_merge(a, b) = a.merge(b) { |_key, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }
end

class Conformance
  WHAT = { image: "builds or pushes an image", evidence: "stores the evidence of a release", release: "creates a Release or a version tag", deploy: "deploys",
           replaced: "replaces the script of the line's own job" }.freeze
  REMEDY = {
    image: "Delete it: atom-ci-rc-build builds the image, once, from a release candidate's tag. What the image needs first goes in " \
           "#{PipelineConfig::PREPARE}.",
    evidence: "Delete it: atom-ci-rc-evidence stores the evidence of a release candidate, and atom-ci-promote copies it to X.Y.Z.",
    release: "Delete it: atom-ci-promote creates the tag X.Y.Z and its Release, from the release candidate that the testers accepted.",
    deploy: "Delete it: atom-ci-rc-deploy installs a release candidate on the test targets of vendor/deploytargets, " \
            "atom-ci-production-deploy a stable version on the production ones.",
    replaced: "Delete its script. What the image needs first goes in #{PipelineConfig::PREPARE}."
  }.freeze

  def initialize(path, root: Dir.pwd)
    @commands = ReleaseCommands.new(root)
    @configs = []
    add(File.expand_path(path, root), root)
  end

  def release_file? = @configs.first.release_file?

  def unread = @configs.flat_map(&:unread).uniq

  # One line and its remedy for each way each job of the app releases.
  def violations
    @configs.flat_map do |config|
      config.names.flat_map { |name| findings(config, name).group_by(&:kind).map { |kind, found| violation(name, kind, found) } }
    end
  end

  private

  def add(path, root)
    return if (@paths ||= []).include?(path)

    @paths << path
    @configs << (config = PipelineConfig.new(path, root))
    config.children.each { |child| add(child, root) }
  end

  def findings(config, name)
    if PipelineConfig::RELEASE_JOBS.include?(name)
      return config.replaces_release_job?(name) ? [ReleaseCommands::Finding.new(:replaced, "script")] : []
    end

    keywords(config.job(name)) + @commands.findings(config.lines(name))
  end

  # GitLab's own keywords for a Release and a deploy.
  def keywords(job)
    environment = job["environment"]
    action = environment.is_a?(Hash) ? environment.fetch("action", "start") : "start"
    [(ReleaseCommands::Finding.new(:release, "the keyword release") if job["release"]),
     (ReleaseCommands::Finding.new(:deploy, "the keyword environment") if environment && action == "start")].compact
  end

  def violation(name, kind, found)
    "- #{name} #{WHAT[kind]}: #{found.map(&:what).uniq.join(', ')}\n  #{REMEDY[kind]}"
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  settings = File.expand_path("../conformance.yml", __dir__)
  OptionParser.new { |options| options.on("--settings FILE") { |file| settings = file } }.parse!
  block_every_app = YAML.safe_load_file(settings).fetch("block_every_app")
  # Another project's or a URL (path@group/project) is not in this checkout, and stops here.
  config = ENV.fetch("CI_CONFIG_PATH", "").then { |path| path.empty? ? ".gitlab-ci.yml" : path }

  begin
    check = Conformance.new(config)
    violations = check.violations
  rescue PipelineConfig::Unreadable => e
    warn "#{e.message}: nothing was checked."
    exit 2
  end

  puts "Included from elsewhere, not checked: #{check.unread.join(', ')}." if check.unread.any?
  if check.release_file? && violations.empty?
    puts "This host app releases only through the line."
    exit 0
  end

  if check.release_file?
    puts "This host app includes ci/gitlab/host-release.yml, and still releases on its own:"
  else
    puts "This host app does not include ci/gitlab/host-release.yml: it does not release through the line."
    puts "Include ci/gitlab/host-release.yml from the ref of the other files, and leave the release to it#{violations.any? ? ':' : '.'}"
  end
  puts violations, "Guide: #{RELEASE_GUIDE}"
  exit 1 if check.release_file? || block_every_app

  puts "This is a report only: the app's pipeline stays green until every host app has moved."
end
