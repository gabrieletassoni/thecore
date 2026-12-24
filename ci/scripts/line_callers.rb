# frozen_string_literal: true

require "base64"
require "open3"
require "optparse"
require "set"
require "uri"
require "yaml"

# The census of ci/bin/line-callers (thecore_devcontainer#105). A caller is a job whose `uses:` is
# this line's GitHub workflow. Callers are found two ways, because neither is enough alone:
# - code search for the workflow's name, any owner: it reads only default branches, lags, and also
#   returns archived repositories, which are skipped;
# - every workflow of every non-archived repository of the owner, on its default branch and its
#   `release/*` branches (the ones that publish), or on every branch with --all-branches.
#
# The calling job is granted what its own `permissions:` says, or else the workflow's: GitHub refuses
# the whole run when the line asks for a permission the calling job lacks.
class LineCallers
  LINE = "gabrieletassoni/thecore/.github/workflows/atom-ci.yml@"
  KEY = "RUBYGEMS_AUTH_TOKEN"
  RULES = {
    "id-token" => ["no id-token: write", ->(c) { c[:id_token] }],
    "no-key" => ["passes a key", ->(c) { !c[:key] }]
  }.freeze

  class GitHubError < StandardError; end

  def initialize(owner:, all_branches:)
    @owner = owner
    @all_branches = all_branches
  end

  def callers
    repositories.sort.flat_map do |repo|
      default, archived = gh("api", "repos/#{repo}", "--jq", '"\\(.default_branch) \\(.archived)"').split
      next [] if archived == "true" # can run no workflow

      branches(repo, default).flat_map do |branch|
        workflows(repo, branch).flat_map { |path| jobs_calling_the_line(repo, branch, path) }
      end
    end
  end

  private

  def repositories
    owned = gh("repo", "list", @owner, "--no-archived", "--limit", "1000", "--json", "nameWithOwner",
               "--jq", ".[].nameWithOwner").lines(chomp: true)
    query = URI.encode_www_form_component(%("#{LINE.chomp('@')}" path:.github/workflows))
    found = gh("api", "--paginate", "search/code?q=#{query}&per_page=100",
               "--jq", ".items[].repository.full_name").lines(chomp: true)
    (owned + found).reject(&:empty?).uniq
  end

  def branches(repo, default)
    all = gh("api", "--paginate", "repos/#{repo}/branches?per_page=100", "--jq", ".[].name").lines(chomp: true)
    chosen = @all_branches ? all : all.grep(%r{\Arelease/})
    ([default] + chosen).uniq
  end

  def workflows(repo, branch)
    listing = gh("api", contents(repo, ".github/workflows", branch),
                 "--jq", '.[] | select(.type == "file") | .path', missing: "")
    listing.lines(chomp: true).grep(/\.ya?ml\z/)
  end

  def jobs_calling_the_line(repo, branch, path)
    text = Base64.decode64(gh("api", contents(repo, path, branch), "--jq", ".content"))
    return [] unless text.include?(LINE)

    workflow = YAML.safe_load(text, aliases: true) || {}
    (workflow["jobs"] || {}).filter_map do |_name, job|
      next unless job.is_a?(Hash) && job["uses"].to_s.start_with?(LINE)

      permissions = job.key?("permissions") ? job["permissions"] : workflow["permissions"]
      { repo: repo, branch: branch, path: path, target: (job["with"] || {})["publish-target"].to_s,
        id_token: grants_id_token?(permissions), key: passes_key?(job["secrets"]) }
    end
  rescue Psych::Exception => e
    raise GitHubError, "#{repo} #{branch} #{path}: unreadable YAML (#{e.message})"
  end

  def grants_id_token?(permissions)
    permissions == "write-all" || (permissions.is_a?(Hash) && permissions["id-token"] == "write")
  end

  def passes_key?(secrets) = secrets == "inherit" || (secrets.is_a?(Hash) && secrets.key?(KEY))

  def contents(repo, path, branch)
    "repos/#{repo}/contents/#{path}?ref=#{URI.encode_www_form_component(branch)}"
  end

  # `gh` output; a 404 is `missing` when given, anything else that fails is an error.
  def gh(*args, missing: nil)
    out, err, status = Open3.capture3("gh", *args)
    return out if status.success?
    return missing if missing && err.include?("HTTP 404")

    raise GitHubError, "gh #{args.first(3).join(' ')} failed (exit #{status.exitstatus}): #{err.strip}"
  end
end

if $PROGRAM_NAME == __FILE__
  owner = "gabrieletassoni"
  all_branches = false
  rules = []
  begin
    OptionParser.new do |o|
      o.on("--owner OWNER") { |v| owner = v }
      o.on("--all-branches") { all_branches = true }
      o.on("--require RULE") do |v|
        raise OptionParser::InvalidArgument, "#{v} (known: #{LineCallers::RULES.keys.join(', ')})" unless LineCallers::RULES.key?(v)

        rules << v
      end
    end.parse!(ARGV)
    raise OptionParser::InvalidArgument, ARGV.join(" ") unless ARGV.empty?

    callers = LineCallers.new(owner: owner, all_branches: all_branches).callers
  rescue OptionParser::ParseError, LineCallers::GitHubError => e
    warn "line-callers: #{e.message}"
    exit 2
  end

  callers.each do |c|
    puts [c[:repo], c[:branch], c[:path], "publish-target=#{c[:target]}",
          "id-token=#{c[:id_token] ? 'yes' : 'no'}", "key=#{c[:key] ? 'yes' : 'no'}"].join("\t")
  end
  broken = rules.flat_map do |rule|
    message, ok = LineCallers::RULES.fetch(rule)
    callers.reject(&ok).map { |c| "#{c[:repo]}\t#{c[:branch]}\t#{c[:path]}: #{message}" }
  end
  broken.each { |line| warn line }
  warn "#{callers.size} caller#{'s' unless callers.size == 1} of the line, #{broken.size} breaking #{rules.empty? ? 'no rule given' : rules.join(', ')}"
  exit(broken.empty? ? 0 : 1)
end
