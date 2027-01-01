# frozen_string_literal: true

# GitLab's REST API as the line's release commands call it, for the project CI_PROJECT_ID: the job's
# own, unless the command gives another.
# Environment: CI_API_V4_URL, CI_PROJECT_ID and CI_JOB_TOKEN; ATOM_CI_GITLAB_TOKEN, when set, is sent
# as PRIVATE-TOKEN instead of the job token. Tokens are never printed. A server error or a broken
# connection is tried 3 times, ATOM_CI_RETRY_SLEEP seconds apart (default 5).
require "json"
require "net/http"
require "uri"

class GitlabApi
  class Failure < StandardError; end
  # GitLab does not accept the token for this. It says 404, not 403, of what a token may not even see.
  class Denied < Failure; end
  class Retryable < StandardError; end

  def initialize(env = ENV)
    @env = env
    @api = env.fetch("CI_API_V4_URL") { raise Failure, "CI_API_V4_URL is not set" }.chomp("/")
    @project = env.fetch("CI_PROJECT_ID") { raise Failure, "CI_PROJECT_ID is not set" }
  end

  # For what is not the project's: the token's own user.
  def api_url = @api
  def project_url = "#{@api}/projects/#{URI.encode_www_form_component(@project)}"

  # A file of the project's Generic package registry.
  def package_url(package, version, file) = "#{project_url}/packages/generic/#{package}/#{version}/#{file}"

  # The bytes of a package file, nil when GitLab has none; any other answer is a Failure.
  def package_file(package, version, file)
    response = request(Net::HTTP::Get, package_url(package, version, file))
    return if response.is_a?(Net::HTTPNotFound)
    check(response, "Reading #{file} in package #{package} #{version}").body.to_s.b
  end

  # Stores a package file; GitLab keeps a second one under the same name and serves the newest, so the
  # caller looks first.
  def store_package_file(package, version, file, body)
    response = request(Net::HTTP::Put, package_url(package, version, file), body, { "Content-Type" => "application/octet-stream" })
    check(response, "Storing #{file} in package #{package} #{version}")
  end

  # Every item of a paginated list of the project; path starts with "/".
  def list(path)
    items = []
    page = "1"
    until page.to_s.empty?
      response = request(Net::HTTP::Get, "#{project_url}#{path}#{path.include?('?') ? '&' : '?'}per_page=100&page=#{page}")
      check(response, "GET #{path}")
      found = JSON.parse(response.body)
      raise Failure, "GET #{path} failed: the answer is not a list" unless found.is_a?(Array) && found.all?(Hash)

      items += found
      page = response["X-Next-Page"]
    end
    items
  end

  # The response when GitLab did what was asked, otherwise a Failure that says what.
  def check(response, what)
    return response if response.is_a?(Net::HTTPSuccess)

    raise %w[401 403 404].include?(response.code) ? Denied : Failure, "#{what} failed: HTTP #{response.code} #{response.body.to_s[0, 300]}"
  end

  def request(klass, url, body = nil, headers = {}, attempts: 3, redirects: 3)
    uri = URI(url)
    req = klass.new(uri)
    auth_header.merge(headers).each { |k, v| req[k] = v }
    req.body = body if body
    response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 120) do |http|
      http.request(req)
    end
    # A package file download may redirect to object storage, which must not get the token.
    if response.is_a?(Net::HTTPRedirection) && klass == Net::HTTP::Get && redirects.positive?
      return Net::HTTP.get_response(URI(response["location"]))
    end
    raise Retryable, "HTTP #{response.code}" if response.is_a?(Net::HTTPServerError) && attempts > 1

    response
  rescue Retryable, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, IOError
    raise if (attempts -= 1) < 1

    sleep(@env.fetch("ATOM_CI_RETRY_SLEEP", "5").to_f)
    retry
  end

  private

  def auth_header
    token = @env.fetch("ATOM_CI_GITLAB_TOKEN", "")
    return { "PRIVATE-TOKEN" => token } unless token.empty?

    job_token = @env.fetch("CI_JOB_TOKEN", "")
    raise Failure, "Neither CI_JOB_TOKEN nor ATOM_CI_GITLAB_TOKEN is set" if job_token.empty?

    { "JOB-TOKEN" => job_token }
  end
end
