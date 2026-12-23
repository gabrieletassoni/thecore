# frozen_string_literal: true

require "rubygems"

# The check of ci/bin/pins (thecore#54, thecore_devcontainer#67 point 7): host apps and ATOMs pin
# ATOMs one way.
#
# - Gemfile: an ATOM is `gem "NAME", "~> MAJOR.MINOR"`, from the default source or inside the
#   private server's `source "…" do … end` block; never from `path:`/`git:` (or a `path`/`git`
#   block), never exact or patch-level, never unpinned. No gem, ATOM or not, has a per-gem `source:`.
# - *.gemspec: an ATOM dependency is `"~> MAJOR.MINOR"`, never open-ended.
# - On `release/<N>` only, an ATOM of major N may be `">= N.0.0.pre.1", "< N+1"` (a new major's
#   pre-release).
#
# An ATOM is a name in ci/atom-gems.txt or a gem of a private `source … do` block of the Gemfile.
# The Gemfile is evaluated with a recording DSL, as Bundler does, so its blocks are told apart from
# per-gem options; gemspecs are loaded with Gem::Specification.load.
class PinCheck
  # A Gemfile or gemspec that can't be read: nothing was checked.
  class Unreadable < StandardError; end

  DEFAULT_SOURCES = %w[https://rubygems.org http://rubygems.org https://rubygems.org/ http://rubygems.org/].freeze
  GIT_OPTIONS = %i[git github gitlab bitbucket].freeze
  ONE_FORM = "write \"~> MAJOR.MINOR\""

  # One `gem` line of a Gemfile, with the blocks it is in.
  Entry = Struct.new(:name, :requirements, :options, :source_block, :local_block, :file, :line, keyword_init: true)

  # Records what a Gemfile declares; any other DSL method is accepted and ignored. Kernel#gem is
  # shadowed by the DSL's.
  class Recorder
    attr_reader :entries

    # True when the Gemfile reads the repo's gemspec (an ATOM's).
    def gemspec? = @gemspec

    def initialize
      @entries = []
      @source_block = nil
      @local_block = nil
    end

    def evaluate(path)
      code = File.read(path)
      @file = path
      instance_eval(code, path, 1)
    end

    def source(url, *_rest, **_opts)
      return unless block_given?

      outer = @source_block
      @source_block = url.to_s
      begin
        yield
      ensure
        @source_block = outer
      end
    end

    def path(dir, *_rest, **_opts, &) = local("path", dir, &)
    def git(url, *_rest, **_opts, &) = local("git", url, &)
    def github(repo, *_rest, **_opts, &) = local("github", repo, &)

    def gem(name, *requirements, **options)
      options = requirements.pop.transform_keys(&:to_sym).merge(options) if requirements.last.is_a?(Hash)
      location = caller_locations.find { |l| l.path == @file }
      @entries << Entry.new(name: name.to_s, requirements: requirements.flatten.map(&:to_s), options: options,
                            source_block: @source_block, local_block: @local_block,
                            file: File.basename(@file), line: location&.lineno)
    end

    def gemspec(*_args, **_opts) = (@gemspec = true)

    def eval_gemfile(path, *_rest)
      outer = @file
      evaluate(File.expand_path(path.to_s, File.dirname(@file)))
    ensure
      @file = outer
    end

    %i[group platforms platform install_if env].each do |name|
      define_method(name) { |*_args, **_opts, &block| block&.call }
    end

    def method_missing(*_args, **_opts) = nil
    def respond_to_missing?(*) = false

    private

    def local(kind, _where)
      return unless block_given?

      outer = @local_block
      @local_block = kind
      begin
        yield
      ensure
        @local_block = outer
      end
    end
  end

  def initialize(root:, atom_names:, branch:)
    @root = root
    @atom_names = atom_names
    @branch = branch
  end

  def violations
    gemfile = gemfile_path
    gemspecs = Dir.glob(File.join(@root, "*.gemspec"))
    raise Unreadable, "No Gemfile or *.gemspec in #{@root}: nothing was checked." if gemfile.nil? && gemspecs.empty?

    recorder = gemfile ? read_gemfile(gemfile) : nil
    entries = recorder ? recorder.entries : []
    @atom_gemfile = recorder&.gemspec?
    private_names = entries.select { |e| private_block?(e.source_block) }.map(&:name)
    entries.flat_map { |e| gemfile_violations(e, private_names) } +
      gemspecs.flat_map { |spec| gemspec_violations(spec, private_names) }
  end

  private

  def gemfile_path = %w[Gemfile gems.rb].map { |f| File.join(@root, f) }.find { |f| File.file?(f) }

  def read_gemfile(path)
    recorder = Recorder.new
    Dir.chdir(@root) { recorder.evaluate(path) }
    recorder
  rescue ScriptError, StandardError => e
    raise Unreadable, "#{File.basename(path)} can't be read: #{e.message}"
  end

  def private_block?(url) = url && !DEFAULT_SOURCES.include?(url)

  def atom?(name, private_names) = @atom_names.include?(name) || private_names.include?(name)

  def gemfile_violations(entry, private_names)
    where = "#{entry.file}:#{entry.line}: gem \"#{entry.name}\""
    problems = []
    if entry.options.key?(:source)
      problems << "#{where}: per-gem `source:`; put it inside the `source \"…\" do … end` block of its server"
    end
    return problems unless atom?(entry.name, private_names) || private_block?(entry.options[:source]&.to_s)

    GIT_OPTIONS.each do |option|
      problems << "#{where}: `#{option}:`; an ATOM comes from its gem server" if entry.options.key?(option)
    end
    problems << "#{where}: `path:`; an ATOM comes from its gem server" if entry.options.key?(:path)
    if entry.local_block
      problems << "#{where}: `#{entry.local_block}` block; an ATOM comes from its gem server"
    end
    pin = pin_problem(entry.requirements) unless source_only?(entry)
    problems << "#{where}: #{pin}" if pin
    problems
  end

  # In an ATOM's Gemfile (it reads the gemspec), a bare `gem "NAME"` in the private source block only
  # says where NAME comes from: its version is the gemspec's (or a dependency's) business.
  def source_only?(entry) = @atom_gemfile && entry.requirements.empty? && private_block?(entry.source_block)

  def gemspec_violations(path, private_names)
    spec = Dir.chdir(@root) { Gem::Specification.load(path) }
    raise Unreadable, "#{File.basename(path)} can't be loaded" unless spec

    text = File.read(path)
    spec.dependencies.select { |d| atom?(d.name, private_names) }.filter_map do |dependency|
      pin = pin_problem(dependency.requirement.requirements.map { |op, version| "#{op} #{version}" }, gemspec: true)
      next unless pin

      line = text.lines.index { |l| l.match?(/add_(runtime_|development_)?dependency[\s(]+["']#{Regexp.escape(dependency.name)}["']/) }
      "#{File.basename(path)}:#{line && (line + 1)}: dependency \"#{dependency.name}\": #{pin}"
    end
  end

  # nil when the requirements are the one form (or the pre-release form on its release branch).
  def pin_problem(strings, gemspec: false)
    requirements = strings.map { |s| Gem::Requirement.parse(s) }
    return nil if minor_pin?(requirements)
    return pre_release_problem(requirements) if pre_release_form(requirements)

    reason = if requirements.empty? || requirements == [[">=", Gem::Version.new("0")]]
               gemspec ? "open-ended (no version)" : "unpinned"
             elsif requirements.any? { |op, _| op == "=" }
               "exact pin"
             elsif requirements.none? { |op, _| %w[~> < <=].include?(op) }
               "open-ended"
             elsif requirements.any? { |_, v| !v.prerelease? && v.segments.size > 2 }
               "patch-level pin"
             else
               "not the one form"
             end
    [reason, strings.map(&:inspect).join(", ")].reject(&:empty?).join(" ") + "; #{ONE_FORM}"
  rescue Gem::Requirement::BadRequirementError => e
    "unreadable requirement (#{e.message}); #{ONE_FORM}"
  end

  def minor_pin?(requirements)
    return false unless requirements.size == 1

    op, version = requirements.first
    op == "~>" && version.segments.size == 2 && !version.prerelease?
  end

  # The major N of `">= N.0.0.pre.1", "< N+1"`, or nil.
  def pre_release_form(requirements)
    floor = requirements.find { |op, _| op == ">=" }
    ceiling = requirements.find { |op, _| op == "<" }
    return nil unless requirements.size == 2 && floor && ceiling

    major = floor.last.segments.first
    return nil unless floor.last.to_s == "#{major}.0.0.pre.1" && ceiling.last.to_s == (major + 1).to_s

    major
  end

  def pre_release_problem(requirements)
    major = pre_release_form(requirements)
    return nil if @branch == "release/#{major}"

    "the pre-release form \">= #{major}.0.0.pre.1\", \"< #{major + 1}\" is allowed only on the branch " \
      "release/#{major} (this is #{@branch ? "`#{@branch}`" : 'no branch'}); #{ONE_FORM}"
  end
end

if $PROGRAM_NAME == __FILE__
  # The branch under test: GitLab's branch pipeline, GitHub's pull request target or pushed branch,
  # else the local checkout's.
  def ci_branch
    present = ->(name) { (v = ENV.fetch(name, "").strip).empty? ? nil : v }
    present.("CI_COMMIT_BRANCH") || present.("GITHUB_BASE_REF") ||
      (ENV["GITHUB_REF_TYPE"] == "branch" && present.("GITHUB_REF_NAME")) ||
      `git branch --show-current 2>/dev/null`.strip.then { |s| s.empty? ? nil : s }
  rescue SystemCallError
    nil
  end

  names = File.readlines(File.expand_path("../atom-gems.txt", __dir__), chomp: true)
              .map(&:strip).reject { |l| l.empty? || l.start_with?("#") }
  begin
    found = PinCheck.new(root: Dir.pwd, atom_names: names, branch: ci_branch).violations
  rescue PinCheck::Unreadable => e
    warn e.message
    exit 2
  end
  if found.empty?
    puts "ATOM pins: one form everywhere."
    exit 0
  end
  puts "ATOM pins not in the one allowed form (thecore_devcontainer#67):"
  found.each { |v| puts "  #{v}" }
  exit 1
end
