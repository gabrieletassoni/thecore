# frozen_string_literal: true

require "json"
require "uri"
require_relative "fake_http_server"

# The part of GitLab's REST API the line's commands use, for any project id: generic packages,
# Releases, tags, the branches a commit is on, a pipeline with its jobs, the protected tags and branches and the token's
# user. A test sets the state up in the accessors and reads it back from them.
class FakeGitlab < FakeHttpServer
  attr_reader :packages, :releases, :branches, :tags, :jobs, :trigger_jobs, :pipelines, :protected_tags, :protected_branches, :projects
  # refuse_duplicates: the project's "Duplicate packages" setting is off; refuse: an HTTP status
  # every request gets instead of an answer (401 for a token GitLab does not accept),
  # with refusal_body when set; refuse_when: only the requests for which it returns true, given the
  # method and the path (a fault halfway through a command); lose_answer: the same, but the request is
  # carried out and only its answer is a 502, once.
  # user: whose token the requests carry, the same for every token.
  attr_accessor :user, :refuse_duplicates, :refuse, :refusal_body, :refuse_when, :lose_answer

  def initialize
    @packages = {} # "pkg/version/file" => body
    @releases = {} # tag => release hash
    @branches = {} # branch => the commits on it
    @tags = {} # tag => commit
    @jobs = {} # pipeline id => its jobs, { "name", "status", "allow_failure" }
    @trigger_jobs = {} # the same for its trigger jobs, which GitLab lists apart
    @pipelines = {} # pipeline id => { "source", "user" => { "id", "username" }, ... }
    @protected_tags = {} # name or wildcard => its create_access_levels, see .role and .deploy_key
    @protected_branches = {} # the same with its push_access_levels
    @projects = {} # path => a FakeGitlab with that project's own state; empty: every project is this one
    @user = { "id" => 900, "username" => "group_5_bot_ab12", "bot" => true }
    super
  end

  def url = "#{origin}/api/v4"

  # An access level as GitLab 19.7 gives it: 0 no one, 30 Developers + Maintainers, 40 Maintainers.
  def self.role(level)
    names = { 0 => "No one", 30 => "Developers + Maintainers", 40 => "Maintainers" }
    { "id" => 1, "access_level" => level, "access_level_description" => names.fetch(level), "deploy_key_id" => nil }
  end

  def self.deploy_key(title) = { "id" => 1, "access_level" => 40, "access_level_description" => title, "deploy_key_id" => 3 }

  private

  def route(method, path, query, headers, body)
    if projects.any?
      project = projects[URI.decode_www_form_component(path[%r{/projects/([^/]+)}, 1].to_s)]
      return project ? project.send(:route, method, path, query, headers, body) : [404, '{"message":"404 Project Not Found"}']
    end
    if lose_answer&.call(method, path)
      self.lose_answer = nil
      route(method, path, query, headers, body)
      return [502, "Bad Gateway"]
    end
    return [refuse, refusal_body || JSON.generate("message" => "#{refuse} refused")] if refuse && (refuse_when.nil? || refuse_when.call(method, path))

    case [method, path]
    in ["PUT", %r{/packages/generic/(.+)$}]
      key = Regexp.last_match(1)
      return [403, '{"message":"Duplicate package is not allowed"}'] if refuse_duplicates && @packages.key?(key)

      @packages[key] = body
      [201, '{"message":"201 Created"}']
    in ["GET", %r{/packages/generic/(.+)$}]
      @packages.key?(Regexp.last_match(1)) ? [200, @packages[Regexp.last_match(1)]] : [404, "{}"]
    in ["GET", %r{/projects/[^/]+/packages$}]
      paginated(package_list(URI.decode_www_form(query).to_h), query)
    in ["GET", %r{/packages/(\d+)/package_files$}]
      package = package_list({}).find { |found| found["id"] == Regexp.last_match(1).to_i }
      return [404, '{"message":"404 Not found"}'] unless package

      paginated(package_files(package), query)
    in ["GET", %r{/api/v4/user$}]
      [200, JSON.generate(user)]
    in ["GET", %r{/pipelines/(\d+)$}]
      found = @pipelines[Regexp.last_match(1)]
      found ? [200, JSON.generate(found)] : [404, '{"message":"404 Not found"}']
    in ["GET", %r{/pipelines/(\d+)/(jobs|trigger_jobs)$}]
      paginated((Regexp.last_match(2) == "jobs" ? @jobs : @trigger_jobs).fetch(Regexp.last_match(1), []), query)
    in ["GET", %r{/releases/([^/]+)$}]
      release = @releases[Regexp.last_match(1)]
      release ? [200, JSON.generate(release)] : [404, '{"message":"404 Not Found"}']
    in ["POST", %r{/releases$}]
      release = JSON.parse(body)
      return [409, '{"message":"Release already exists"}'] if @releases.key?(release["tag_name"])

      @tags[release["tag_name"]] ||= release["ref"] # The ref counts only for a tag that is not there yet.
      @releases[release["tag_name"]] = release.merge("author" => user)
      [201, JSON.generate(release)]
    in ["POST", %r{/releases/([^/]+)/assets/links$}]
      @releases[Regexp.last_match(1)]["assets"]["links"] << JSON.parse(body)
      [201, body]
    in ["GET", %r{/repository/tags$}]
      paginated(@tags.map { |name, target| { "name" => name, "commit" => { "id" => target } } }, query)
    in ["GET", %r{/repository/tags/([^/]+)$}]
      name = URI.decode_www_form_component(Regexp.last_match(1))
      return [404, '{"message":"404 Tag Not Found"}'] unless @tags.key?(name)

      [200, JSON.generate("name" => name, "target" => @tags[name], "commit" => { "id" => @tags[name] })]
    in ["GET", %r{/protected_tags$}]
      paginated(@protected_tags.map { |name, levels| { "name" => name, "create_access_levels" => levels } }, query)
    in ["GET", %r{/protected_branches$}]
      paginated(@protected_branches.map { |name, levels| { "name" => name, "push_access_levels" => levels } }, query)
    in ["GET", %r{/releases$}]
      paginated(@releases.values, query)
    in ["GET", %r{/repository/commits/([^/]+)/refs$}]
      commit_refs(Regexp.last_match(1), URI.decode_www_form(query).to_h)
    else
      [404, "{}"]
    end
  end

  # One package per name and version. The name is a fuzzy search, as in GitLab.
  def package_list(params)
    @packages.keys.map { |key| key.split("/", 3).first(2) }.uniq.each_with_index
             .map { |(name, version), index| { "id" => index + 1, "name" => name, "version" => version, "package_type" => "generic" } }
             .select { |package| package["name"].include?(params.fetch("package_name", "")) }
             .select { |package| [nil, package["version"]].include?(params["package_version"]) }
  end

  def package_files(package)
    prefix = "#{package['name']}/#{package['version']}/"
    @packages.keys.select { |key| key.start_with?(prefix) }.map { |key| { "file_name" => key.delete_prefix(prefix) } }
  end

  def commit_refs(sha, params)
    refs = []
    refs += @branches.filter_map { |name, shas| { "type" => "branch", "name" => name } if shas.include?(sha) } unless params["type"] == "tag"
    refs += @tags.filter_map { |name, target| { "type" => "tag", "name" => name } if target == sha } unless params["type"] == "branch"
    paginated(refs, URI.encode_www_form(params))
  end

  # As GitLab does: 20 a page unless asked, the next page's number in X-Next-Page (empty on the last one).
  def paginated(items, query)
    params = URI.decode_www_form(query).to_h
    per_page = params.fetch("per_page", "20").to_i
    page = params.fetch("page", "1").to_i
    more = items.size > page * per_page
    [200, JSON.generate(items.slice((page - 1) * per_page, per_page) || []), { "X-Next-Page" => more ? page + 1 : "" }]
  end
end
