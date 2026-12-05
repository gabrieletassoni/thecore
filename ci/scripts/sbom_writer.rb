# frozen_string_literal: true

# Gem SBOM writer of the ATOM CI line (ADR 0016): reads a bundle after `bundle install` and writes
# a CycloneDX JSON 1.7 SBOM. No network: everything comes from the Gemfile, its lock and the
# gemspecs installed in the gem paths.
#
#   ruby sbom_writer.rb --gemfile Gemfile --supplier NAME --output FILE
#                       [--gem-path DIR]... [--tool-version VERSION]
#                       [--component-name NAME --component-version VERSION [--component-licence L]...]
#
# The SBOM describes the gem the Gemfile's directory builds (its gemspec). A host app has no
# gemspec: --component-name and --component-version name it instead (an `application`, no purl),
# with its licences from --component-licence; the gemspec, if any, is then not read.
# --gem-path defaults to Gem.path (run it with `bundle exec` to read the bundle's own path).
# Shape of the output and what the licence checker can rely on: README.md, "Gem SBOM".
# Exits 2, writing nothing, on a usage error, a missing lock or a missing gemspec (without
# --component-name).
require "bundler"
require "json"
require "optparse"
require "securerandom"
require "set"
require "time"

# Reads the bundle: the Gemfile, its lock and the gemspecs installed in the gem paths.
class Bundle
  NON_RUNTIME_GROUPS = %i[development test].freeze

  attr_reader :root, :lock

  def initialize(gemfile, lockfile, gem_paths, read_gemspec: true)
    @gemfile = gemfile
    @read_gemspec = read_gemspec
    @root = File.dirname(gemfile)
    ENV["BUNDLE_GEMFILE"] = gemfile # Bundler resolves the lock's PATH sources from the Gemfile's dir.
    @lock_text = File.read(lockfile)
    @lock = Bundler::LockfileParser.new(@lock_text)
    @gem_paths = gem_paths
  end

  # The artefact itself: the gemspec the Gemfile's `gemspec` directive points at.
  def own_spec
    return unless @read_gemspec

    @own_spec ||= begin
      path = Dir[File.join(root, "*.gemspec")].first
      path && Dir.chdir(root) { Bundler.load_gemspec(path) }
    end
  end

  # The bundle as installed here: one locked spec per gem name (the installed platform variant when
  # the lock has several), reachable from the Gemfile's dependencies through those variants. A gem
  # locked only for another platform's variant is not part of it. The artefact itself is excluded.
  def locked_specs
    @locked_specs ||= begin
      reachable = reachable_from(gemfile_dependencies.map(&:name))
      chosen.values.select { |s| reachable.include?(s.name) && !(own_spec && s.name == own_spec.name) }
    end
  end

  # The Gemfile's own dependencies with their groups (the `gemspec` directive adds the artefact in
  # the default group and its development dependencies in :development).
  def gemfile_dependencies
    @gemfile_dependencies ||= Bundler::Definition.build(@gemfile, nil, nil).dependencies
  end

  # Names of the gems reachable from a dependency outside the development and test groups.
  def runtime_names
    @runtime_names ||= reachable_from(
      gemfile_dependencies.reject { |d| (d.groups - NON_RUNTIME_GROUPS).empty? }.map(&:name)
    )
  end

  # sha256 per full gem name, from the lock's CHECKSUMS section (Bundler >= 2.5, lockfile
  # checksums on). Read from the text so every Bundler version reads it the same way.
  def checksums
    @checksums ||= begin
      section = @lock_text[/^CHECKSUMS\n((?:  .*\n?)*)/, 1].to_s
      section.scan(/^  (\S+) \((\S+)\)((?: \S+)*)$/).each_with_object({}) do |(name, version, sums), all|
        sha = sums[/sha256=(\h{64})/, 1]
        all["#{name}-#{version}"] = sha if sha
      end
    end
  end

  def sha256(locked)
    checksums[full_name(locked)]
  end

  # Where a gem from a gem server other than rubygems.org came from (purl `repository_url`).
  def repository_url(locked)
    return unless locked.source.is_a?(Bundler::Source::Rubygems)

    remotes = locked.source.remotes.map(&:to_s)
    remotes.first if remotes.size == 1 && !remotes.first.match?(%r{\Ahttps?://rubygems\.org/?\z})
  end

  def installed_spec(locked)
    @installed ||= {}
    return @installed[locked] if @installed.key?(locked)

    @installed[locked] = find_installed(locked)
  end

  private

  def chosen
    @chosen ||= lock.specs.group_by(&:name).transform_values do |variants|
      variants.find { |s| installed_spec(s) } || variants.find { |s| s.platform.to_s == "ruby" } || variants.first
    end
  end

  def reachable_from(names)
    queue = names.dup
    seen = Set.new
    until queue.empty?
      name = queue.shift
      next if seen.include?(name) || !chosen.key?(name)

      seen << name
      queue.concat(chosen[name].dependencies.map(&:name))
    end
    seen
  end

  def full_name(locked)
    platform = locked.platform.to_s
    platform == "ruby" ? "#{locked.name}-#{locked.version}" : "#{locked.name}-#{locked.version}-#{platform}"
  end

  def find_installed(locked)
    case locked.source
    when Bundler::Source::Git
      sources = @gem_paths.flat_map { |dir| Dir[File.join(dir, "bundler/gems/*/{,*/}#{locked.name}.gemspec")] }
      return load_matching(sources, locked)
    when Bundler::Source::Path
      dir = File.expand_path(locked.source.path.to_s, root)
      return load_matching(Dir[File.join(dir, "{,*/}#{locked.name}.gemspec")], locked)
    end
    @gem_paths.each do |dir|
      %w[specifications specifications/default].each do |sub|
        path = File.join(dir, sub, "#{full_name(locked)}.gemspec")
        return Gem::Specification.load(path) if File.file?(path)
      end
    end
    nil
  end

  def load_matching(gemspecs, locked)
    gemspecs.each do |path|
      spec = Dir.chdir(File.dirname(path)) { Bundler.load_gemspec(path) }
      return spec if spec && spec.version == locked.version
    end
    nil
  end
end

SPDX_IDS = File.readlines(File.join(__dir__, "spdx_ids.txt"), chomp: true).grep_v(/\A#/).to_set.freeze
TOOL_NAME = "atom-ci-sbom-writer"
TOOL_VERSION = "1.0.0"

# One licenses[] item per gemspec licence entry, never merged or reinterpreted: an SPDX id is an
# `id`, an SPDX expression (operators or a LicenseRef-) an `expression`, anything else a `name`.
def licence_choice(licences)
  licences.map do |licence|
    if SPDX_IDS.include?(licence)
      { "license" => { "id" => licence } }
    elsif licence.match?(/\s(OR|AND|WITH)\s|\A(LicenseRef|DocumentRef)-/)
      { "expression" => licence }
    else
      { "license" => { "name" => licence } }
    end
  end
end

def purl(name, version, platform: "ruby", repository_url: nil)
  qualifiers = { "platform" => (platform.to_s unless platform.to_s == "ruby"), "repository_url" => repository_url }
  query = qualifiers.compact.map { |key, value| "#{key}=#{value}" }.join("&")
  "pkg:gem/#{name}@#{version}#{"?#{query}" unless query.empty?}"
end

def fail_with(message)
  warn message
  exit 2
end

options = { gem_paths: [], tool_version: TOOL_VERSION, component_licences: [] }
usage = "usage: sbom_writer.rb --gemfile Gemfile --supplier NAME --output FILE [--gem-path DIR]... " \
        "[--tool-version VERSION] [--component-name NAME --component-version VERSION [--component-licence L]...]"
begin
  OptionParser.new do |o|
    o.on("--gemfile PATH") { |v| options[:gemfile] = File.expand_path(v) }
    o.on("--gem-path DIR") { |v| options[:gem_paths] << File.expand_path(v) }
    o.on("--supplier NAME") { |v| options[:supplier] = v }
    o.on("--output PATH") { |v| options[:output] = v }
    o.on("--tool-version VERSION") { |v| options[:tool_version] = v }
    o.on("--component-name NAME") { |v| options[:component_name] = v }
    o.on("--component-version VERSION") { |v| options[:component_version] = v }
    o.on("--component-licence LICENCE") { |v| options[:component_licences] << v }
  end.parse!
rescue OptionParser::ParseError => e
  fail_with("#{e.message}\n#{usage}")
end
fail_with(usage) unless options.values_at(:gemfile, :supplier, :output).all? { |v| v && !v.empty? }
named = options.values_at(:component_name, :component_version).map { |v| v.to_s.empty? ? nil : v }
fail_with("--component-name and --component-version go together.\n#{usage}") if named.compact.size == 1
fail_with("--component-licence needs --component-name.\n#{usage}") if named.none? && options[:component_licences].any?
app_name, app_version = named
options[:gem_paths] = Gem.path if options[:gem_paths].empty?

gemfile = options[:gemfile]
fail_with("No Gemfile.lock next to #{gemfile}: run `bundle install` first.") unless File.file?("#{gemfile}.lock")
bundle = Bundle.new(gemfile, "#{gemfile}.lock", options[:gem_paths], read_gemspec: app_name.nil?)
own = bundle.own_spec
unless own || app_name
  fail_with("No gemspec in #{bundle.root}: the SBOM describes the gem it builds (a host app passes --component-name).")
end

ref_of = bundle.locked_specs.to_h do |locked|
  [locked.name, purl(locked.name, locked.version, platform: locked.platform,
                                                  repository_url: bundle.repository_url(locked))]
end
refs_of = ->(names) { names.filter_map { |name| ref_of[name] }.uniq.sort }

components = bundle.locked_specs.map do |locked|
  ref = ref_of[locked.name]
  entry = { "type" => "library", "bom-ref" => ref, "name" => locked.name, "version" => locked.version.to_s,
            "purl" => ref, "scope" => bundle.runtime_names.include?(locked.name) ? "required" : "excluded" }
  sha = bundle.sha256(locked)
  entry["hashes"] = [{ "alg" => "SHA-256", "content" => sha }] if sha
  installed = bundle.installed_spec(locked)
  if installed.nil?
    warn "#{locked.name} #{locked.version}: no installed gemspec, licences left out (was `bundle install` run?)"
  elsif installed.licenses.any?
    entry["licenses"] = licence_choice(installed.licenses)
  end
  entry
end

supplier = { "name" => options[:supplier] }
if own
  own_ref = purl(own.name, own.version)
  own_component = { "type" => "library", "bom-ref" => own_ref, "supplier" => supplier, "name" => own.name,
                    "version" => own.version.to_s, "purl" => own_ref }
  own_licences = own.licenses
  own_locked = bundle.lock.specs.find { |s| s.name == own.name }
  direct = (own_locked ? own_locked.dependencies.map(&:name) : []) +
           bundle.gemfile_dependencies.map(&:name).reject { |name| name == own.name }
else
  own_ref = "#{app_name}@#{app_version}"
  own_component = { "type" => "application", "bom-ref" => own_ref, "supplier" => supplier, "name" => app_name,
                    "version" => app_version }
  own_licences = options[:component_licences]
  direct = bundle.gemfile_dependencies.map(&:name)
end
own_component["licenses"] = licence_choice(own_licences) if own_licences.any?

bom = {
  "$schema" => "http://cyclonedx.org/schema/bom-1.7.schema.json",
  "bomFormat" => "CycloneDX",
  "specVersion" => "1.7",
  "serialNumber" => "urn:uuid:#{SecureRandom.uuid}",
  "version" => 1,
  "metadata" => {
    "timestamp" => Time.now.utc.iso8601,
    "lifecycles" => [{ "phase" => "build" }],
    "tools" => { "components" => [{ "type" => "application", "name" => TOOL_NAME,
                                     "version" => options[:tool_version] }] },
    "supplier" => supplier,
    "component" => own_component
  },
  "components" => components,
  "dependencies" => [{ "ref" => own_ref, "dependsOn" => refs_of.call(direct) }] +
    bundle.locked_specs.map do |locked|
      { "ref" => ref_of[locked.name], "dependsOn" => refs_of.call(locked.dependencies.map(&:name)) }
    end
}
File.write(options[:output], "#{JSON.pretty_generate(bom)}\n")
