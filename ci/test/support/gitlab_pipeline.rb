# frozen_string_literal: true

require "yaml"

# The pipeline GitLab makes of a host app's .gitlab-ci.yml that includes some of the line's files: the
# files merged in order, `extends` and `!reference` resolved, `workflow` and each job's `rules`
# evaluated with the pipeline's variables. #jobs is what exists in it, name => the job with the
# `when` its rule gave; empty when the workflow makes no pipeline or, as on GitLab, when only .pre and
# .post jobs are left. Knows only the rules the line uses: `if` with ==, !=, =~, && and ||, `exists`,
# `when`, `allow_failure`.
class GitlabPipeline
  Reference = Struct.new(:path)

  LINE = File.expand_path("../../gitlab", __dir__)
  GLOBAL = %w[include variables stages workflow default image cache].freeze

  # files: names in ci/gitlab; host: YAML of the host's own file, merged last; variables: the
  # pipeline's predefined ones; repository: the paths of the files in the app's repository.
  def initialize(files, variables, host: "{}", repository: [])
    sources = files.map { |file| File.read(File.join(LINE, file)) } + [host]
    @config = sources.map { |yaml| load(yaml) }.reduce { |a, b| deep_merge(a, b) }
    @variables = @config.fetch("variables", {}).merge(variables)
    @repository = repository
  end

  def jobs
    return {} unless allowed?

    names = @config.keys.reject { |name| name.start_with?(".") || GLOBAL.include?(name) }
    found = names.filter_map { |name| (body = in_pipeline(job(name))) && [name, body] }.to_h
    found.values.all? { |body| %w[.pre .post].include?(body["stage"]) } ? {} : found
  end

  # What GitLab runs when these jobs fail, everything else that runs being green: a job of `when`
  # on_success needs its needs green (or allowed to fail) or, without `needs`, the stages before it;
  # `always` runs whatever happened, and `manual` waits for a person (:manual), holding back what comes
  # after it unless it is allowed to fail.
  def run(failing: [])
    all = jobs
    status = {}
    pending = all.keys
    until pending.empty?
      name = pending.find { |n| (before(n, all) & pending).empty? } or raise "circular needs: #{pending}"
      pending.delete(name)
      blocked = before(name, all).any? { |n| status[n] == :skipped || (%i[failed manual].include?(status[n]) && !all[n]["allow_failure"]) }
      status[name] = if blocked && all[name]["when"] != "always" then :skipped
                     elsif all[name]["when"] == "manual" then :manual
                     elsif failing.include?(name) then :failed
                     else :success
                     end
    end
    status
  end

  private

  def load(yaml)
    document = YAML.parse(yaml)
    document ? convert(document.root) : {}
  end

  # Plain YAML with `!reference [a, b]` kept apart from an ordinary list.
  def convert(node)
    case node
    when Psych::Nodes::Mapping then node.children.each_slice(2).to_h { |k, v| [k.value, convert(v)] }
    when Psych::Nodes::Sequence
      list = node.children.map { |child| convert(child) }
      node.tag == "!reference" ? Reference.new(list) : list
    else node.to_ruby
    end
  end

  def deep_merge(a, b) = a.merge(b) { |_k, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }

  def job(name)
    body = @config.fetch(name)
    Array(body["extends"]).map { |parent| job(parent) }.reduce({}) { |a, b| deep_merge(a, b) }
                          .then { |base| deep_merge(base, body.except("extends")) }
                          .then { |merged| merged.merge(merged.slice("before_script", "script").transform_values { |v| commands(v) }) }
  end

  # A script's lines, with the `!reference`s to other jobs' scripts in their place.
  def commands(value)
    case value
    when Reference then commands(@config.dig(*value.path) || raise("no #{value.path}"))
    when Array then value.flat_map { |line| commands(line) }
    else [value]
    end
  end

  def rules(value)
    case value
    when Reference then rules(@config.dig(*value.path) || raise("no #{value.path}"))
    when Array then value.flat_map { |rule| rule.is_a?(Reference) ? rules(rule) : [rule] }
    end
  end

  def allowed?
    list = rules(@config.dig("workflow", "rules")) or return true
    rule = matching(list)
    !rule.nil? && rule["when"] != "never"
  end

  def in_pipeline(body)
    list = rules(body["rules"]) or return body
    rule = matching(list)
    return if rule.nil? || rule["when"] == "never"

    body.merge("when" => rule["when"] || body["when"] || "on_success").merge(rule.slice("allow_failure"))
  end

  def matching(list)
    list.find { |rule| (rule["if"].nil? || true?(rule["if"])) && (rule["exists"].nil? || exists?(rule["exists"])) }
  end

  # With the flags of GitLab's own Rules::Rule::Clause::Exists.
  def exists?(globs)
    flags = File::FNM_PATHNAME | File::FNM_DOTMATCH | File::FNM_EXTGLOB
    globs.any? { |glob| @repository.any? { |path| File.fnmatch?(glob, path, flags) } }
  end

  def true?(expression)
    expression.split("||").any? { |any| any.split("&&").all? { |part| holds?(part.strip) } }
  end

  def holds?(part)
    left, operator, right = part.match(/\A(\S+)(?:\s+(==|!=|=~)\s+(.+))?\z/)&.captures
    raise "rule not understood: #{part}" unless left

    case operator
    when nil then !value(left).to_s.empty?
    when "==" then value(left) == value(right)
    when "!=" then value(left) != value(right)
    when "=~"
      pattern = value(right) or return false
      source, flags = pattern.match(%r{\A/(.*)/(i?)\z}).captures
      value(left).to_s.match?(Regexp.new(source, flags == "i" ? Regexp::IGNORECASE : 0))
    end
  end

  def value(token)
    case token
    when /\A\$(\w+)\z/ then @variables[Regexp.last_match(1)]
    when /\A"(.*)"\z/ then Regexp.last_match(1)
    when "null" then nil
    else token
    end
  end

  # The jobs a job waits for: its needs that exist or, without `needs`, those of the stages before.
  def before(name, all)
    needs = all[name]["needs"]
    if needs
      return needs.filter_map do |need|
        need = { "job" => need } if need.is_a?(String)
        next need["job"] if all.key?(need["job"])

        raise "#{name} needs #{need['job']}, not in this pipeline" unless need["optional"]
      end
    end
    all.keys.select { |other| stage(all[other]) < stage(all[name]) }
  end

  def stage(body) = [".pre", *(@config["stages"] || %w[build test deploy]), ".post"].index(body["stage"] || "test")
end
