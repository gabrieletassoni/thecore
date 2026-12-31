# frozen_string_literal: true

require "json"
require "uri"
require_relative "fake_http_server"

# The part of GitLab's REST API the line's commands use, for any project id: generic packages,
# Releases, tags and the branches a commit is on. A test sets the state up in the accessors and
# reads it back from them.
class FakeGitlab < FakeHttpServer
  attr_reader :packages, :releases, :branches, :tags
  # refuse_duplicates: the project's "Duplicate packages" setting is off; refuse: an HTTP status
  # every request gets instead of an answer (401 for a token GitLab does not accept),
  # with refusal_body when set.
  attr_accessor :refuse_duplicates, :refuse, :refusal_body

  def initialize
    @packages = {} # "pkg/version/file" => body
    @releases = {} # tag => release hash
    @branches = {} # branch => the commits on it
    @tags = {} # tag => commit
    super
  end

  def url = "#{origin}/api/v4"

  private

  def route(method, path, query, _headers, body)
    return [refuse, refusal_body || JSON.generate("message" => "#{refuse} refused")] if refuse

    case [method, path]
    in ["PUT", %r{/packages/generic/(.+)$}]
      key = Regexp.last_match(1)
      return [403, '{"message":"Duplicate package is not allowed"}'] if refuse_duplicates && @packages.key?(key)

      @packages[key] = body
      [201, '{"message":"201 Created"}']
    in ["GET", %r{/packages/generic/(.+)$}]
      @packages.key?(Regexp.last_match(1)) ? [200, @packages[Regexp.last_match(1)]] : [404, "{}"]
    in ["GET", %r{/releases/([^/]+)$}]
      release = @releases[Regexp.last_match(1)]
      release ? [200, JSON.generate(release)] : [404, '{"message":"404 Not Found"}']
    in ["POST", %r{/releases$}]
      release = JSON.parse(body)
      @releases[release["tag_name"]] = release
      [201, JSON.generate(release)]
    in ["POST", %r{/releases/([^/]+)/assets/links$}]
      @releases[Regexp.last_match(1)]["assets"]["links"] << JSON.parse(body)
      [201, body]
    in ["GET", %r{/repository/tags/([^/]+)$}]
      name = URI.decode_www_form_component(Regexp.last_match(1))
      return [404, '{"message":"404 Tag Not Found"}'] unless @tags.key?(name)

      [200, JSON.generate("name" => name, "target" => @tags[name], "commit" => { "id" => @tags[name] })]
    in ["GET", %r{/repository/commits/([^/]+)/refs$}]
      commit_refs(Regexp.last_match(1), URI.decode_www_form(query).to_h)
    else
      [404, "{}"]
    end
  end

  # Paginated as GitLab does: 20 a page unless asked, the next page's number in X-Next-Page (empty on
  # the last one).
  def commit_refs(sha, params)
    refs = []
    refs += @branches.filter_map { |name, shas| { "type" => "branch", "name" => name } if shas.include?(sha) } unless params["type"] == "tag"
    refs += @tags.filter_map { |name, target| { "type" => "tag", "name" => name } if target == sha } unless params["type"] == "branch"
    per_page = params.fetch("per_page", "20").to_i
    page = params.fetch("page", "1").to_i
    more = refs.size > page * per_page
    [200, JSON.generate(refs.slice((page - 1) * per_page, per_page) || []), { "X-Next-Page" => more ? page + 1 : "" }]
  end
end
