# frozen_string_literal: true

# The GitLab container registry of the job's project, as the line's release commands read it (the
# distribution API, a Bearer token from the service a 401 names). Environment: CI_REGISTRY,
# CI_REGISTRY_IMAGE, CI_REGISTRY_USER and CI_REGISTRY_PASSWORD; the password is never printed.
# HTTPS, except for a registry on 127.0.0.1 (as Docker does).
require "json"
require "net/http"
require "uri"

class RegistryApi
  class Failure < StandardError; end

  MANIFEST_TYPES = %w[application/vnd.oci.image.index.v1+json application/vnd.oci.image.manifest.v1+json
                      application/vnd.docker.distribution.manifest.list.v2+json
                      application/vnd.docker.distribution.manifest.v2+json].join(", ").freeze

  def initialize(env = ENV)
    @host = env.fetch("CI_REGISTRY")
    @project = env.fetch("CI_REGISTRY_IMAGE").delete_prefix("#{@host}/")
    @user = env.fetch("CI_REGISTRY_USER")
    @password = env.fetch("CI_REGISTRY_PASSWORD")
  end

  # The digest of the project's image <name>:<tag>, nil when the registry has none.
  def digest(name, tag)
    uri = URI("#{@host.start_with?('127.0.0.1:') ? 'http' : 'https'}://#{@host}/v2/#{@project}/#{name}/manifests/#{tag}")
    response = head(uri)
    response = head(uri, token(response)) if response.is_a?(Net::HTTPUnauthorized)
    return if response.is_a?(Net::HTTPNotFound)
    raise Failure, "the registry answered HTTP #{response.code} for #{name}:#{tag}" unless response.is_a?(Net::HTTPSuccess)

    response["Docker-Content-Digest"] or raise Failure, "the registry gave no digest for #{name}:#{tag}"
  end

  private

  def head(uri, token = nil)
    request = Net::HTTP::Head.new(uri)
    request["Accept"] = MANIFEST_TYPES
    request["Authorization"] = "Bearer #{token}" if token
    send_request(uri, request)
  end

  def token(refused)
    challenge = refused["WWW-Authenticate"].to_s.scan(/(\w+)="([^"]*)"/).to_h
    raise Failure, "the registry names no token service" unless challenge["realm"]

    uri = URI(challenge["realm"])
    uri.query = URI.encode_www_form(challenge.slice("service", "scope"))
    request = Net::HTTP::Get.new(uri)
    request.basic_auth(@user, @password)
    response = send_request(uri, request)
    raise Failure, "the registry's token service answered HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

    JSON.parse(response.body).fetch("token")
  end

  def send_request(uri, request)
    Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: 30, read_timeout: 60) { |http| http.request(request) }
  end
end
