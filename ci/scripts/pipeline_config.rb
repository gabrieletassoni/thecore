# frozen_string_literal: true

require "date"
require "yaml"

# The configuration of a host app's pipeline as GitLab merges it: a file of the checkout, the files of the repo
# that it includes and the line's own; `extends`, `!reference` and anchors resolved (conformance.rb).
class PipelineConfig
  class Unreadable < StandardError; end

  LINE_DIRECTORY = File.expand_path("../gitlab", __dir__)
  LINE_INCLUDE = %r{\Ahttps://raw\.githubusercontent\.com/gabrieletassoni/thecore/.+/ci/(?:gitlab/)?([\w-]+\.yml)\z}
  # What is not a job. `default` and the global scripts are kept: they run in the app's jobs.
  NOT_JOBS = %w[include variables stages workflow image services cache spec].freeze
  # A hidden key that the line's build runs.
  PREPARE = ".atom-ci-rc-build-prepare"
  SCRIPTS = %w[before_script script after_script].freeze
  REFERENCE = "!reference"

  # A file of the line, as GitLab reads it.
  def self.line_file(name) = YAML.safe_load_file(File.join(LINE_DIRECTORY, name))

  # unread: the includes that are not in the repo; children: the paths of its child pipelines.
  attr_reader :unread, :children

  def initialize(path, root)
    @root = root
    @unread = []
    @line_files = []
    @files = []
    @app = read(path)
    line = @line_files.uniq.map { |file| parse(File.join(LINE_DIRECTORY, file)) }.reduce({}) { |a, b| deep_merge(a, b) }
    @merged = deep_merge(line, @app)
    @children = @app.each_value.flat_map { |body| body.is_a?(Hash) && body["trigger"].is_a?(Hash) ? includes(body["trigger"]["include"]) : [] }
  end

  def includes_line_file?(name) = @line_files.include?(name)

  # The names of what the app's own files give GitLab to run.
  def own_jobs = @app.keys.reject { |name| NOT_JOBS.include?(name) || (name.start_with?(".") && name != PREPARE) }

  # A job with what it extends; of one of the line's, only what the app adds to it.
  def job(name)
    body = @app[name].is_a?(Hash) ? resolve(@app[name]) : { "script" => @app[name] }
    body.transform_values { |value| value.is_a?(Hash) && value.key?(REFERENCE) ? referenced(value[REFERENCE]) : value }
  end

  # The shell lines of a job, in the order they run.
  def lines(name, keys = SCRIPTS) = job(name).then { |body| keys.flat_map { |key| flatten(body[key]) } }

  private

  def read(path)
    return {} if @files.include?(path)

    @files << path
    config = parse(path)
    includes(config["include"]).map { |file| read(file) }.push(config).reduce { |a, b| deep_merge(a, b) }
  end

  # The repo's files among these includes; the others are noted.
  def includes(value)
    (value.is_a?(Array) ? value : [value].compact).flat_map do |entry|
      entry = { entry.to_s.match?(%r{\Ahttps?://}) ? "remote" : "local" => entry } unless entry.is_a?(Hash)
      next local_files(entry["local"].to_s) if entry["local"]

      file = entry["remote"].to_s[LINE_INCLUDE, 1]
      if file && File.file?(File.join(LINE_DIRECTORY, file)) then @line_files << file
      elsif file.nil? then @unread += entry.values_at("remote", "project", "component", "artifact").compact.map { |name| without_secrets(name.to_s) }
      end
      []
    end
  end

  def local_files(path)
    found = Dir.glob(path.delete_prefix("/"), base: @root).map { |file| File.join(@root, file) }.select { |file| File.file?(file) }
    @unread << path if found.empty?
    found
  end

  def without_secrets(url) = url.sub(%r{//[^/]*@}, "//").sub(/\?.*/, "")

  # `!reference [a, b]` becomes { "!reference" => [a, b] }: a plain load would make it an ordinary list.
  def parse(path)
    stream = YAML.parse_stream(File.read(path, encoding: "BOM|UTF-8"))
    stream.children.replace(stream.children.last(1)) # A `spec:` header comes first, in a document of its own.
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
    parents = Array(body["extends"]).filter_map { |name| @merged[name] if @merged[name].is_a?(Hash) }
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
    found = @merged[name.to_s]
    found = resolve(found) if found.is_a?(Hash)
    keys.reduce(found) { |node, key| node.is_a?(Hash) ? node[key] : nil }
  end

  def deep_merge(a, b) = a.merge(b) { |_key, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }
end
