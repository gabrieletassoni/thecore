# frozen_string_literal: true

require "base64"
require "digest"
require "json"
require "uri"
require_relative "fake_http_server"

# The part of a GitLab container registry a promotion uses: the manifests of the distribution API
# (GET, HEAD and PUT by tag or digest) behind the token service a `401` points to (Bearer, a token
# for the credentials given with Basic). A test sets up and reads #tags; blobs are not modelled.
class FakeRegistry < FakeHttpServer
  MANIFEST_TYPE = "application/vnd.oci.image.index.v1+json"
  Manifest = Struct.new(:body, :type)

  attr_reader :tags # "repository:tag" => digest
  attr_accessor :refuse_push # A fault of the registry: it reads, and answers 500 to a push.

  def initialize(user: "ci", password: "registry-secret")
    @credentials = "Basic #{Base64.strict_encode64("#{user}:#{password}")}"
    @manifests = {} # "repository@digest" => Manifest
    @tags = {}
    super()
  end

  def host = origin.delete_prefix("http://")

  # Pushes a manifest under a tag, as an image build does; returns its digest.
  def push(repository, tag, body, type: MANIFEST_TYPE)
    digest = "sha256:#{Digest::SHA256.hexdigest(body)}"
    @manifests["#{repository}@#{digest}"] = Manifest.new(body, type)
    @tags["#{repository}:#{tag}"] = digest
    digest
  end

  private

  def route(method, path, query, headers, body)
    return token(headers, query) if [method, path] == ["GET", "/jwt/auth"]
    return [404, error("NAME_UNKNOWN")] unless (match = path.match(%r{\A/v2/(.+)/manifests/([^/]+)\z}))

    repository, reference = match.captures
    action = method == "PUT" ? "push" : "pull"
    return unauthorized(repository, action) unless allowed?(headers["authorization"], repository, action)

    return [500, error("UNKNOWN")] if method == "PUT" && refuse_push

    method == "PUT" ? put(repository, reference, headers, body) : get(repository, reference)
  end

  def get(repository, reference)
    digest = reference.start_with?("sha256:") ? reference : @tags["#{repository}:#{reference}"]
    manifest = @manifests["#{repository}@#{digest}"]
    return [404, error("MANIFEST_UNKNOWN")] unless manifest

    [200, manifest.body, { "Content-Type" => manifest.type, "Docker-Content-Digest" => digest }]
  end

  def put(repository, reference, headers, body)
    digest = push(repository, reference, body, type: headers["content-type"])
    [201, "", { "Docker-Content-Digest" => digest, "Location" => "/v2/#{repository}/manifests/#{digest}" }]
  end

  # The token names what it allows, as the real one does: "repository:<name>:pull,push".
  def token(headers, query)
    return [401, error("UNAUTHORIZED")] unless headers["authorization"] == @credentials

    [200, JSON.generate("token" => Base64.urlsafe_encode64(URI.decode_www_form(query).to_h.fetch("scope", "")))]
  end

  def allowed?(authorization, repository, action)
    scope = Base64.urlsafe_decode64(authorization.to_s[/\ABearer (.+)/, 1].to_s)
    type, name, actions = scope.split(":")
    type == "repository" && name == repository && actions.to_s.split(",").include?(action)
  end

  def unauthorized(repository, action)
    scope = "repository:#{repository}:#{action == 'push' ? 'pull,push' : 'pull'}"
    [401, error("UNAUTHORIZED"),
     { "WWW-Authenticate" => %(Bearer realm="#{origin}/jwt/auth",service="container_registry",scope="#{scope}") }]
  end

  def error(code) = JSON.generate("errors" => [{ "code" => code }])
end
