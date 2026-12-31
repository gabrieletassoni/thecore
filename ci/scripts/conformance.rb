# frozen_string_literal: true

# Conformance check of a host app (thecore#73, ADR 0021): it releases only through the line's
# ci/gitlab/host-release.yml, so it includes that file and no job of its own builds or pushes the image,
# creates Releases or version tags, or deploys.
#
#   ruby conformance.rb [--settings FILE]   (in the app's checkout; default settings: ci/conformance.yml)
#
# Reads the app's .gitlab-ci.yml (or CI_CONFIG_PATH), the files of the repo that it includes or starts as a
# child pipeline (pipeline_config.rb), and the shell scripts its jobs run; release_commands.rb says what
# counts. A file of another project or server is named as not checked.
#
#   the app includes the release file      red on any job of its own that releases
#   it does not                            report only, or red when the setting block_every_app is on
#
# Exit 0 conforms, or report only; 1 it does not; 2 the configuration can't be read: nothing was checked.
require "optparse"
require "yaml"
require_relative "pipeline_config"
require_relative "rc_tag"
require_relative "release_commands"

# The jobs of a host app that release, in its pipeline and its child pipelines.
class Conformance
  Finding = ReleaseCommands::Finding

  RELEASE_FILE = "host-release.yml"
  CHECK = "atom-ci-conformance"
  # The jobs of the release file that an app may give a script of its own.
  CHECKS = %w[atom-ci-sbom atom-ci-licences].freeze
  # The line's jobs that an app may complete (tags, variables), but not change or switch off.
  LINE_JOBS = (PipelineConfig.line_file(RELEASE_FILE).select { |name, body| !name.start_with?(".") && body.is_a?(Hash) && body["script"] }
                             .keys - CHECKS + [CHECK]).freeze
  FIXED_KEYS = %w[extends before_script script rules only except when allow_failure].freeze

  # What a job does => [how the log says it, the remedy].
  KINDS = {
    image: ["builds or pushes an image",
            "Delete it: atom-ci-rc-build builds the image, once, from a release candidate's tag. What the image needs first goes in " \
            "#{PipelineConfig::PREPARE}."],
    evidence: ["stores the evidence of a release",
               "Delete it: atom-ci-rc-evidence stores the evidence of a release candidate, and atom-ci-promote copies it to X.Y.Z."],
    release: ["creates a Release or a version tag",
              "Delete it: atom-ci-promote creates the tag X.Y.Z and its Release, from the release candidate that the testers accepted."],
    deploy: ["deploys",
             "Delete it: atom-ci-rc-deploy installs a release candidate on the test targets of vendor/deploytargets, " \
             "atom-ci-production-deploy a stable version on the production ones."],
    changed: ["changes how the line's own job works",
              "Delete these keys. What the image needs first goes in #{PipelineConfig::PREPARE}."]
  }.freeze

  def initialize(path, root: Dir.pwd)
    @root = root
    @commands = ReleaseCommands.new(root)
    @pipeline = PipelineConfig.new(File.expand_path(path, root), root)
    @unread = []
    @configs = [@pipeline]
    read_children
  end

  def release_file? = @pipeline.includes_line_file?(RELEASE_FILE)

  def unread = (@unread + @configs.flat_map(&:unread)).uniq

  # One line and its remedy for each way each job of the app releases.
  def violations
    @configs.flat_map do |config|
      config.own_jobs.flat_map { |name| findings(config, name).group_by(&:kind).map { |kind, found| violation(name, kind, found) } }
    end
  end

  private

  # A child pipeline that can't be read fails its own job; the rest is still checked.
  def read_children
    paths = @pipeline.children.dup
    paths.each do |path|
      @configs << PipelineConfig.new(path, @root)
      paths.concat(@configs.last.children - paths)
    rescue PipelineConfig::Unreadable
      @unread << path.delete_prefix("#{@root}/")
    end
  end

  def findings(config, name)
    job = config.job(name)
    if LINE_JOBS.include?(name)
      return (job.keys & FIXED_KEYS).map { |key| Finding.new(:changed, key) } + @commands.findings(config.lines(name, ["after_script"]))
    end

    keywords(job) + @commands.findings(config.lines(name))
  end

  # GitLab's own keywords for a Release and a deploy, and a remote Docker.
  def keywords(job)
    environment = job["environment"]
    action = environment.is_a?(Hash) ? environment.fetch("action", "start") : "start"
    docker_host = job["variables"].is_a?(Hash) ? job["variables"]["DOCKER_HOST"] : nil
    [(Finding.new(:release, "the keyword release") if job["release"]),
     (Finding.new(:deploy, "the keyword environment") if environment && action == "start"),
     (Finding.new(:deploy, "the variable DOCKER_HOST") if docker_host.to_s.start_with?("ssh://"))].compact
  end

  def violation(name, kind, found)
    does, remedy = KINDS.fetch(kind)
    what = found.map { |finding| finding.script ? "#{finding.what} (in #{finding.script})" : finding.what }.uniq
    "- #{name} #{does}: #{what.join(', ')}\n  #{remedy}"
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
