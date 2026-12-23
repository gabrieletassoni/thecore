# frozen_string_literal: true

require "json"
require "open3"
require "uri"

# The check of ci/bin/npm-scope (private ticket 7904): every package of the private npm scope comes from the
# scope's own registry. Reads the files of HEAD.
class NpmScopeCheck
  # A file that is missing or can't be parsed: nothing was checked.
  class Unreadable < StandardError; end

  # npm reads the first one it finds.
  LOCKFILES = %w[npm-shrinkwrap.json package-lock.json].freeze
  DEPENDENCY_KEYS = %w[dependencies devDependencies optionalDependencies peerDependencies overrides].freeze

  def initialize(scope:, host:)
    @scope = scope
    @host = host
  end

  def violations
    return [] unless scope_used?

    lockfile_violations + npmrc_violations
  end

  def scope_used? = manifest_uses_scope? || lockfile_mentions_scope?

  def scoped_entries = lock.fetch("packages", {}).select { |path, entry| scoped?(path, entry) }

  private

  # --- package.json ---

  def manifest_uses_scope?
    raise Unreadable, "No package.json in the commit" unless committed("package.json")

    manifests.any? { |manifest| DEPENDENCY_KEYS.any? { |key| mentions_scope?(manifest[key]) } }
  end

  # The root's and, in a repo with workspaces, theirs: any committed package.json counts.
  def manifests
    root = parse("package.json")
    return [root] unless root["workspaces"]

    [root] + git("ls-tree", "-r", "-z", "--name-only", "HEAD").to_s.split("\0").grep(%r{/package\.json\z}).map { |file| parse(file) }
  end

  # As a name, or behind an alias ("npm:@dev/alpha@^3"); overrides are nested.
  def mentions_scope?(node)
    case node
    when Hash then node.any? { |name, value| name.start_with?("#{@scope}/") || mentions_scope?(value) }
    when String then node.start_with?("npm:#{@scope}/")
    else false
    end
  end

  # --- lockfile ---

  def lockfile = @lockfile ||= LOCKFILES.find { |file| committed(file) }

  def lock = @lock ||= lockfile ? parse(lockfile) : {}

  def lockfile_mentions_scope? = scoped_entries.any? || (old_lockfile? && mentions_scope?(lock["dependencies"]))

  # lockfileVersion 1 (npm 6): no `packages`, and npm 7+ rewrites it.
  def old_lockfile? = !lockfile.nil? && !lock.key?("packages")

  # An installed package (under node_modules/) whose installed name, real name (an alias keeps it in
  # `name`) or registry URL is in the scope. The repo itself, its workspaces and links to local folders are not fetched.
  def scoped?(path, entry)
    return false if entry["link"] || !path.include?("node_modules/")

    [path.split("node_modules/").last, entry["name"].to_s].any? { |name| name.start_with?("#{@scope}/") } ||
      entry["resolved"].to_s.match?(%r{/(@|%40)#{Regexp.escape(@scope.delete_prefix('@'))}(/|%2f)}i)
  end

  def lockfile_violations
    if lockfile.nil?
      return ["package.json uses #{@scope}/* but package-lock.json is not committed: npm would choose the packages at " \
              "every install. Run `npm install` with the .npmrc line below and commit package-lock.json."]
    end
    if old_lockfile?
      return ["#{lockfile} has lockfileVersion #{lock['lockfileVersion'].inspect}, without `packages`: it can't be checked. " \
              "Run `npm install` with npm 7 or later and commit it."]
    end

    scoped_entries.flat_map { |path, entry| entry_violations(path, entry) }
  end

  def entry_violations(path, entry)
    name = "#{lockfile}: #{path} #{entry['version']}"
    fix = "Check the .npmrc line, delete this entry from #{lockfile}, run `npm install` and commit the lockfile."
    found = []
    if entry["resolved"].to_s.empty?
      found << "#{name} has no `resolved`: the lockfile doesn't say where it comes from. #{fix}"
    elsif !ours?(entry["resolved"])
      found << "#{name} comes from #{without_credentials(entry['resolved'])}, not from https://#{@host}/. #{fix}"
    end
    found << "#{name} has no `integrity`: npm can't tell if the package was changed. #{fix}" if entry["integrity"].to_s.empty?
    found
  end

  # --- .npmrc ---

  def npmrc_violations
    registry = committed(".npmrc") && npmrc_registry
    return [] if registry && ours?(registry)

    # Only the host: a registry URL can hold credentials.
    state = if committed(".npmrc").nil? then "is not committed"
            elsif registry.nil? then "has no #{@scope}:registry line"
            else "doesn't clearly send #{@scope}/* to https://#{@host}/ (#{host_of(registry) || 'no valid URL, a [section] or a quoted key'})"
            end
    [".npmrc #{state}. Commit it with this line, and never a token (yours goes in ~/.npmrc):\n" \
     "    #{@scope}:registry=https://#{@host}/api/v4/packages/npm/"]
  end

  # The registry of the scope's line; nil without one, "" when the file has syntax npm reads in its
  # own way (sections, quoted keys, arrays, a key without value) or lines that disagree: not trusted.
  def npmrc_registry
    lines = committed(".npmrc").lines.map(&:strip).reject { |line| line.empty? || line.start_with?(";", "#") }
    return "" if lines.any? { |line| line.start_with?("[", '"', "'") }

    values = lines.select { |line| line.start_with?("#{@scope}:registry") }.map do |line|
      line[/\A#{Regexp.escape(@scope)}:registry\s*=([^;#]*)/, 1].to_s.strip.gsub(/\A(["'])(.*)\1\z/, '\2')
    end
    values.find { |value| !ours?(value) } || values.last
  end

  # --- common ---

  def ours?(url) = url.start_with?("https://") && host_of(url) == @host

  def host_of(url)
    URI.parse(url).host
  rescue URI::InvalidURIError
    nil
  end

  def without_credentials(url) = url.sub(%r{//[^/]*@}, "//***@")

  def parse(file)
    JSON.parse(committed(file))
  rescue JSON::ParserError
    raise Unreadable, "#{file} is not valid JSON"
  end

  # The file in HEAD, nil when it isn't there. The working tree can be another job's.
  def committed(file)
    @committed ||= {}
    @committed.fetch(file) do
      @committed[file] = git("show", "HEAD:./#{file}")
    end
  end

  # Its output, nil when it fails.
  def git(*args)
    content, _err, status = Open3.capture3("git", "-c", "safe.directory=*", *args)
    content.force_encoding(Encoding::UTF_8) if status.success?
  end
end

if $PROGRAM_NAME == __FILE__
  scope = ENV.fetch("ATOM_CI_NPM_SCOPE", "@dev")
  host = ENV.fetch("ATOM_CI_NPM_HOST", "devops.bancolini.com")
  check = NpmScopeCheck.new(scope: scope, host: host)
  begin
    violations = check.violations
  rescue NpmScopeCheck::Unreadable => e
    warn "#{e.message}: nothing was checked."
    exit 2
  end
  if violations.any?
    puts "#{scope}/* packages must come only from https://#{host}/ (private ticket 7904):", violations.map { |v| "- #{v}" }
    exit 1
  end
  puts check.scope_used? ? "#{check.scoped_entries.size} #{scope}/* packages, all from https://#{host}/." : "No #{scope}/* packages used."
end
