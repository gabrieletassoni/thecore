# frozen_string_literal: true

# The GitLab container registry of the job's project, as the line's release commands use it: digests,
# and a manifest given a second tag (the distribution API, a Bearer token from the service a 401 names). Environment: CI_REGISTRY,
# CI_REGISTRY_IMAGE, CI_REGISTRY_USER and CI_REGISTRY_PASSWORD; the password is never printed.
# HTTPS, except for a registry on 127.0.0.1 (as Docker does).
require "digest"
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
    response = call(Net::HTTP::Head, name, tag, { "Accept" => MANIFEST_TYPES })
    return if response.is_a?(Net::HTTPNotFound)

    digest_of(success(response, name, tag), name, tag)
  end

  # Gives the image <name>@<digest> the tag <tag> too, by pushing its manifest's own bytes: no layer
  # moves, and the digest stays the same.
  def add_tag(name, digest, tag)
    manifest = success(call(Net::HTTP::Get, name, digest, { "Accept" => MANIFEST_TYPES }), name, digest)
    body = manifest.body.to_s
    raise Failure, "the registry's manifest of #{name}@#{digest} is not that digest's" unless digest == "sha256:#{Digest::SHA256.hexdigest(body)}"

    success(call(Net::HTTP::Put, name, tag, { "Content-Type" => manifest["Content-Type"] }, body), name, tag)
  end

  private

  def call(klass, name, reference, headers, body = nil)
    uri = URI("#{@host.start_with?('127.0.0.1:') ? 'http' : 'https'}://#{@host}/v2/#{@project}/#{name}/manifests/#{reference}")
    response = send_request(uri, manifest_request(klass, uri, headers, body))
    return response unless response.is_a?(Net::HTTPUnauthorized)

    send_request(uri, manifest_request(klass, uri, headers.merge("Authorization" => "Bearer #{token(response)}"), body))
  end

  def manifest_request(klass, uri, headers, body)
    klass.new(uri, headers).tap { |request| request.body = body if body }
  end

  def success(response, name, reference)
    return response if response.is_a?(Net::HTTPSuccess)

    raise Failure, "the registry answered HTTP #{response.code} for #{name}:#{reference}"
  end

  def digest_of(response, name, tag)
    response["Docker-Content-Digest"] or raise Failure, "the registry gave no digest for #{name}:#{tag}"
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
