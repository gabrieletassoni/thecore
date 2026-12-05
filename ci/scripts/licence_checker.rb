# frozen_string_literal: true

# Licence gate of the ATOM CI line (ADR 0015). Reads the gem SBOM written by sbom_writer.rb
# (CycloneDX JSON 1.7), applies the line's ci/licences.yml and the repo's Licence exceptions, prints
# one line per package and exits non-zero on any violation of a runtime package.
#
#   ruby licence_checker.rb --sbom FILE --policy ci/licences.yml [--exceptions FILE] [--report-only]
#
# Exit codes: 0 no violation (or --report-only), 1 violations, 2 usage error or malformed input.
require "json"
require "optparse"
require "yaml"

module LicenceChecker
  class InputError < StandardError; end

  Verdict = Struct.new(:package, :scope, :status, :licences, :detail) do
    def violation?
      status == "VIOLATION"
    end

    def gated?
      scope == "required"
    end

    def line
      "#{status} #{package} (#{scope}): #{licences} #{detail}".strip
    end
  end

  # The allowlist, first-party licences and repositories, never-excepted patterns, clarifications.
  class Policy
    def initialize(data)
      @allowed = ids(data["allowed"])
      @first_party_licences = ids(data.dig("first_party", "licences"))
      @first_party_repositories = Array(data.dig("first_party", "repositories"))
      @never_excepted = Array(data["never_excepted"])
      @clarifications = Array(data["clarifications"])
    end

    def allowed?(id, first_party:)
      key = id.downcase
      @allowed.include?(key) || (first_party && @first_party_licences.include?(key))
    end

    def first_party_repository?(url)
      @first_party_repositories.include?(url)
    end

    def never_excepted?(id)
      @never_excepted.any? { |pattern| File.fnmatch?(pattern, id, File::FNM_CASEFOLD) }
    end

    def clarification(name, version)
      @clarifications.find do |c|
        c["gem"] == name && version && Gem::Requirement.new(*c["versions"].split(",")).satisfied_by?(Gem::Version.new(version))
      end
    end

    private

    def ids(list)
      Array(list).map(&:downcase)
    end
  end

  # An SPDX expression (ids, OR, AND, WITH, parentheses), evaluated against a leaf predicate.
  # `X WITH exception` is allowed when X is.
  class Expression
    def initialize(text)
      @tokens = text.scan(/\(|\)|[^\s()]+/)
      @text = text
    end

    def ids
      @tokens.reject { |t| ["(", ")", "OR", "AND", "WITH"].include?(t.upcase) }
    end

    def evaluate(&leaf)
      @pos = 0
      @leaf = leaf
      value = parse_or
      raise InputError, "malformed SPDX expression: #{@text}" if @pos != @tokens.size

      value
    end

    private

    def parse_or
      value = parse_and
      while peek&.upcase == "OR"
        @pos += 1
        right = parse_and
        value ||= right
      end
      value
    end

    def parse_and
      value = parse_atom
      while peek&.upcase == "AND"
        @pos += 1
        right = parse_atom
        value &&= right
      end
      value
    end

    def parse_atom
      token = next_token
      if token == "("
        value = parse_or
        raise InputError, "malformed SPDX expression: #{@text}" unless next_token == ")"

        value
      else
        raise InputError, "malformed SPDX expression: #{@text}" if token.nil? || token == ")"

        if peek&.upcase == "WITH"
          @pos += 1
          raise InputError, "malformed SPDX expression: #{@text}" if next_token.nil?
        end
        @leaf.call(token)
      end
    end

    def peek
      @tokens[@pos]
    end

    def next_token
      token = @tokens[@pos]
      @pos += 1
      token
    end
  end

  # The repo's Licence exceptions: one entry per admitted gem, each with a note.
  class Exceptions
    def self.load(path)
      return new([]) unless path

      raise InputError, "#{path}: not found" unless File.exist?(path)

      data = YAML.safe_load_file(path) || {}
      entries = data.is_a?(Hash) ? data["exceptions"] : nil
      raise InputError, "#{path}: expected a top-level `exceptions:` list" unless entries.is_a?(Array)

      entries.each_with_index do |entry, i|
        unless entry.is_a?(Hash) && entry["gem"].is_a?(String) && !entry["gem"].strip.empty?
          raise InputError, "#{path}: entry #{i + 1} has no `gem`"
        end
        if entry["note"].to_s.strip.empty?
          raise InputError, "#{path}: exception for #{entry["gem"]} has no `note` (why it is admitted, how it goes away)"
        end
      end
      new(entries)
    end

    def initialize(entries)
      @entries = entries
    end

    def for(name)
      @entries.find { |e| e["gem"] == name }
    end
  end

  class Checker
    def initialize(policy:, exceptions:)
      @policy = policy
      @exceptions = exceptions
    end

    def verdicts(bom)
      atom = bom.dig("metadata", "component")
      raise InputError, "the SBOM has no metadata.component" unless atom.is_a?(Hash)

      components = bom["components"]
      raise InputError, "the SBOM has no components list" unless components.is_a?(Array)

      [verdict(atom, scope: "required", first_party: true)] +
        components.map { |c| verdict(c, scope: c["scope"] || "required", first_party: first_party?(c)) }
    end

    private

    def first_party?(component)
      repository = component["purl"].to_s[/[?&]repository_url=([^&]+)/, 1]
      !repository.nil? && @policy.first_party_repository?(repository)
    end

    def verdict(component, scope:, first_party:)
      name = component["name"]
      version = component["version"]
      package = "#{name} #{version}"
      declared = Array(component["licenses"])
      alternatives = declared.map { |entry| alternative(entry) }
      shown = declared.empty? ? "undeclared" : alternatives.map(&:first).join(" | ")

      clarification = (@policy.clarification(name, version) unless first_party)
      if clarification
        alternatives = [[clarification["licence"], :id]]
        shown = "#{shown} -> #{clarification["licence"]} (clarified: #{clarification["url"]})"
      end

      if alternatives.empty?
        return excepted_or(package, scope, shown, alternatives, name, "no licence declared")
      end

      return Verdict.new(package, scope, "ok", shown, nil) if alternatives.any? { |a| allowed?(a, first_party) }

      reason = if alternatives.all? { |_, kind| kind == :name }
                 "no SPDX licence (needs a Licence clarification or a fixed declaration)"
               else
                 "licence not allowed"
               end
      excepted_or(package, scope, shown, alternatives, name, reason)
    end

    def excepted_or(package, scope, shown, alternatives, name, reason)
      exception = @exceptions.for(name)
      if exception && !never_excepted?(alternatives)
        return Verdict.new(package, scope, "excepted", shown, "(exception: #{exception["note"]})")
      end

      reason += "; never excepted" if exception
      Verdict.new(package, scope, scope == "required" ? "VIOLATION" : "report-only", shown, "(#{reason})")
    end

    # [text, kind]: kind :id (SPDX id), :expression or :name (not an SPDX id).
    def alternative(entry)
      if entry["expression"]
        [entry["expression"], :expression]
      elsif entry.dig("license", "id")
        [entry.dig("license", "id"), :id]
      else
        [entry.dig("license", "name").to_s, :name]
      end
    end

    def allowed?(alternative, first_party)
      text, kind = alternative
      case kind
      when :expression then Expression.new(text).evaluate { |id| @policy.allowed?(id, first_party: first_party) }
      else @policy.allowed?(text, first_party: first_party)
      end
    end

    def never_excepted?(alternatives)
      ids = alternatives.flat_map { |text, kind| kind == :expression ? Expression.new(text).ids : [text] }
      !ids.empty? && ids.all? { |id| @policy.never_excepted?(id) }
    end
  end

  def self.run(argv, out: $stdout)
    options = {}
    parser = OptionParser.new do |o|
      o.banner = "usage: licence_checker.rb --sbom FILE --policy FILE [--exceptions FILE] [--report-only]"
      o.on("--sbom FILE") { |v| options[:sbom] = v }
      o.on("--policy FILE") { |v| options[:policy] = v }
      o.on("--exceptions FILE") { |v| options[:exceptions] = v }
      o.on("--report-only") { options[:report_only] = true }
    end
    parser.parse!(argv)
    unless options[:sbom] && options[:policy]
      warn parser.banner
      return 2
    end

    bom = JSON.parse(File.read(options[:sbom]))
    policy = Policy.new(YAML.safe_load_file(options[:policy]))
    checker = Checker.new(policy: policy, exceptions: Exceptions.load(options[:exceptions]))
    verdicts = checker.verdicts(bom)
    report(verdicts, out, report_only: options[:report_only])
    verdicts.any?(&:violation?) && !options[:report_only] ? 1 : 0
  rescue OptionParser::ParseError, InputError, JSON::ParserError, Psych::Exception, Errno::ENOENT, ArgumentError => e
    warn "licence_checker: #{e.message}"
    2
  end

  def self.report(verdicts, out, report_only:)
    gated, excluded = verdicts.partition(&:gated?)
    out.puts "Runtime packages (gated):"
    gated.each { |v| out.puts "  #{v.line}" }
    out.puts "Development and test packages (excluded, report-only):"
    excluded.each { |v| out.puts "  #{v.line}" }
    violations = verdicts.count(&:violation?)
    mode = report_only ? " (report-only: the gate does not block)" : ""
    out.puts "Licence gate: #{gated.size} runtime packages, #{violations} violations#{mode}"
    verdicts.select(&:violation?).each { |v| out.puts v.line }
  end
end

exit LicenceChecker.run(ARGV) if $PROGRAM_NAME == __FILE__
