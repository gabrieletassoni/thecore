# frozen_string_literal: true

require "rubygems"
require_relative "rc_tag"

# The check of ci/bin/pins (thecore#54, thecore_devcontainer#67 point 7): host apps and ATOMs pin
# ATOMs one way.
#
# - Gemfile: an ATOM is `gem "NAME", "~> MAJOR.MINOR"`, from the default source or inside the
#   private server's `source "…" do … end` block; never from `path:`/`git:` (or a `path`/`git`
#   block), never exact or patch-level, never unpinned. No gem, ATOM or not, has a per-gem `source:`,
#   and a source other than rubygems.org always has a block.
# - *.gemspec: an ATOM dependency is `"~> MAJOR.MINOR"`, never open-ended.
# - On `release/<N>` only, an ATOM of major N may be `">= N.0.0.pre.1", "< N+1"` (a new major's
#   pre-release).
#
# An ATOM is a name in ci/atom-gems.txt or a gem of a private `source … do` block of the Gemfile.
# The Gemfile is evaluated with a recording DSL, as Bundler does, so its blocks are told apart from
# per-gem options; gemspecs are loaded with Gem::Specification.load. Of an `if`, only the branch this
# run takes is seen.
class PinCheck
  # A Gemfile or gemspec that can't be read: nothing was checked.
  class Unreadable < StandardError; end

  DEFAULT_SOURCES = %w[https://rubygems.org http://rubygems.org https://rubygems.org/ http://rubygems.org/].freeze
  GIT_OPTIONS = %i[git github gitlab bitbucket gist].freeze
  ONE_FORM = "write \"~> MAJOR.MINOR\""

  # One `gem` line of a Gemfile, with the blocks it is in.
  Entry = Struct.new(:name, :requirements, :options, :source_block, :local_block, :file, :line, keyword_init: true)

  # Where a gemspec declares each dependency, however it spells it: the lines by gem name, recorded
  # while Gem::Specification.load evaluates the file.
  module DependencyLines
    def dependency_lines = @dependency_lines ||= Hash.new { |lines, name| lines[name] = [] }

    %i[add_dependency add_runtime_dependency add_development_dependency].each do |name|
      define_method(name) do |gem, *requirements|
        location = caller_locations.find { |l| l.path.end_with?(".gemspec") }
        dependency_lines[gem.to_s] << location.lineno if location
        super(gem, *requirements)
      end
    end
  end
  Gem::Specification.prepend(DependencyLines)

  # Records what a Gemfile declares; any other DSL method is accepted and ignored. Kernel#gem is
  # shadowed by the DSL's.
  class Recorder
    # The `gem` lines, the "file:line" of each non-default `source` without a block, and the names of
    # the Gemfile's own git shorthands (`git_source(:forge)`).
    attr_reader :entries, :blockless_sources, :git_sources

    # True when the Gemfile reads the repo's gemspec (an ATOM's).
    def gemspec? = @gemspec

    def initialize
      @entries = []
      @blockless_sources = []
      @git_sources = []
      @source_block = nil
      @local_block = nil
    end

    def evaluate(path)
      code = File.read(path)
      @file = path
      instance_eval(code, path, 1)
    end

    def source(url, *_rest, **_opts)
      unless block_given?
        @blockless_sources << "#{File.basename(@file)}:#{current_line}" unless DEFAULT_SOURCES.include?(url.to_s)
        return
      end

      outer = @source_block
      @source_block = url.to_s
      begin
        yield
      ensure
        @source_block = outer
      end
    end

    def path(*, **, &) = local("path", &)
    def git(*, **, &) = local("git", &)
    def github(*, **, &) = local("github", &)
    def git_source(name, &) = (@git_sources << name.to_sym)

    def gem(name, *requirements, **options)
      options = requirements.pop.transform_keys(&:to_sym).merge(options) if requirements.last.is_a?(Hash)
      @entries << Entry.new(name: name.to_s, requirements: requirements.flatten.map(&:to_s), options: options,
                            source_block: @source_block, local_block: @local_block,
                            file: File.basename(@file), line: current_line)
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

    # The line of the Gemfile being evaluated that called the DSL.
    def current_line = caller_locations.find { |l| l.path == @file }&.lineno

    def local(kind)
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
    if gemfile_path.nil? && gemspecs.empty?
      raise Unreadable, "No Gemfile or *.gemspec in #{@root}: nothing was checked."
    end

    source_violations + gemfile.entries.flat_map { |e| gemfile_violations(e) } +
      gemspecs.flat_map { |file, spec| gemspec_violations(file, spec) }
  end

  private

  def gemfile_path = %w[Gemfile gems.rb].map { |f| File.join(@root, f) }.find { |f| File.file?(f) }

  # What the Gemfile declares (nothing when the repo has only gemspecs).
  def gemfile
    @gemfile ||= Recorder.new.tap { |recorder| Dir.chdir(@root) { recorder.evaluate(gemfile_path) } if gemfile_path }
  rescue ScriptError, StandardError => e
    raise Unreadable, "#{File.basename(gemfile_path)} can't be read: #{e.message}"
  end

  # The repo's gemspecs by file name.
  def gemspecs
    @gemspecs ||= Dir.glob(File.join(@root, "*.gemspec")).to_h do |path|
      spec = Dir.chdir(@root) { Gem::Specification.load(path) }
      [File.basename(path), spec || raise(Unreadable, "#{File.basename(path)} can't be loaded")]
    end
  end

  def private_names = @private_names ||= gemfile.entries.select { |e| private_block?(e.source_block) }.map(&:name)

  def gemspec_dependency_names = @gemspec_dependency_names ||= gemspecs.values.flat_map { |s| s.dependencies.map(&:name) }

  def private_block?(url) = url && !DEFAULT_SOURCES.include?(url)

  def atom?(name) = @atom_names.include?(name) || private_names.include?(name)

  # Without a block, the private gems of the source can't be told from the public ones.
  def source_violations
    gemfile.blockless_sources.map do |where|
      "#{where}: private `source` without a block; put its gems inside `source \"…\" do … end`"
    end
  end

  def gemfile_violations(entry)
    where = "#{entry.file}:#{entry.line}: gem \"#{entry.name}\""
    problems = []
    if entry.options.key?(:source)
      problems << "#{where}: per-gem `source:`; put it inside the `source \"…\" do … end` block of its server"
    end
    return problems unless atom?(entry.name) || private_block?(entry.options[:source]&.to_s)

    (GIT_OPTIONS | gemfile.git_sources | [:path]).each do |option|
      problems << "#{where}: `#{option}:`; an ATOM comes from its gem server" if entry.options.key?(option)
    end
    if entry.local_block
      problems << "#{where}: `#{entry.local_block}` block; an ATOM comes from its gem server"
    end
    pin = pin_problem(entry.requirements) unless source_only?(entry)
    problems << "#{where}: #{pin}" if pin
    problems
  end

  # In an ATOM's Gemfile (it reads the gemspec), a bare `gem "NAME"` in the private source block only
  # says where a dependency of the gemspec comes from: its version is the gemspec's.
  def source_only?(entry)
    gemfile.gemspec? && entry.requirements.empty? && private_block?(entry.source_block) &&
      gemspec_dependency_names.include?(entry.name)
  end

  def gemspec_violations(file, spec)
    lines = spec.dependency_lines.transform_values(&:dup)
    spec.dependencies.select { |d| atom?(d.name) }.filter_map do |dependency|
      line = lines[dependency.name]&.shift
      pin = pin_problem(dependency.requirement.requirements.map { |op, version| "#{op} #{version}" }, gemspec: true)
      "#{[file, line].compact.join(':')}: dependency \"#{dependency.name}\": #{pin}" if pin
    end
  end

  # nil when the requirements are the one form (or the pre-release form on its release branch).
  def pin_problem(strings, gemspec: false)
    requirements = strings.map { |s| Gem::Requirement.parse(s) }
    return nil if minor_pin?(requirements)
    return pre_release_problem(requirements) if pre_release_major(requirements)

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
  def pre_release_major(requirements)
    floor = requirements.find { |op, _| op == ">=" }
    ceiling = requirements.find { |op, _| op == "<" }
    return nil unless requirements.size == 2 && floor && ceiling

    major = floor.last.segments.first
    return nil unless floor.last.to_s == "#{major}.0.0.pre.1" && ceiling.last.to_s == (major + 1).to_s

    major
  end

  def pre_release_problem(requirements)
    major = pre_release_major(requirements)
    return nil if @branch == "release/#{major}"

    "the pre-release form \">= #{major}.0.0.pre.1\", \"< #{major + 1}\" is allowed only on the branch " \
      "release/#{major} (this is #{@branch ? "`#{@branch}`" : 'no branch'}); #{ONE_FORM}"
  end
end

if $PROGRAM_NAME == __FILE__
  unless ARGV.empty?
    warn "usage: pins (no arguments: it checks the repo in the working directory)"
    exit 2
  end

  # The branch under test: GitLab's branch pipeline (release/3 for a release candidate's tag), GitHub's pull request target or pushed branch,
  # else the local checkout's.
  def ci_branch
    present = ->(name) { (v = ENV.fetch(name, "").strip).empty? ? nil : v }
    present.("CI_COMMIT_BRANCH") || (RELEASE_BRANCH if present.("CI_COMMIT_TAG")&.match?(RC_TAG)) || present.("GITHUB_BASE_REF") ||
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
