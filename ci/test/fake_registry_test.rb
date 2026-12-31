# frozen_string_literal: true

# Holds the fake registry (support/fake_registry.rb) to what the distribution API and GitLab's token
# service document, so the commands tested against it meet the real registry's behaviour: a token
# per repository and action, the manifest's bytes and digest unchanged from one tag to another.
require "minitest/autorun"
require "json"
require "net/http"
require_relative "support/fake_registry"

class FakeRegistryTest < Minitest::Test
  def setup
    @registry = FakeRegistry.new
    @digest = @registry.push("dev/app/backend", "1.2.3-rc.1", '{"schemaVersion":2}')
  end

  def teardown = @registry.stop

  def call(klass, path, token: nil, body: nil, basic: nil)
    uri = URI("#{@registry.origin}#{path}")
    request = klass.new(uri)
    request["Authorization"] = "Bearer #{token}" if token
    request.basic_auth(*basic) if basic
    request["Content-Type"] = FakeRegistry::MANIFEST_TYPE if body
    request.body = body
    Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
  end

  # The token for what a 401 says is missing, as a registry client gets it.
  def token_for(refused, basic: %w[ci registry-secret])
    challenge = refused["WWW-Authenticate"].scan(/(\w+)="([^"]*)"/).to_h
    response = call(Net::HTTP::Get, "/jwt/auth?#{URI.encode_www_form(challenge.slice('service', 'scope'))}", basic: basic)
    response.code == "200" ? JSON.parse(response.body).fetch("token") : response.code
  end

  def test_a_manifest_gets_a_second_tag_with_the_same_digest
    source = "/v2/dev/app/backend/manifests/1.2.3-rc.1"
    target = "/v2/dev/app/backend/manifests/1.2.3"
    pulled = call(Net::HTTP::Get, source, token: token_for(call(Net::HTTP::Get, source)))
    refused = call(Net::HTTP::Put, target, body: pulled.body)
    pushed = call(Net::HTTP::Put, target, body: pulled.body, token: token_for(refused))

    assert_equal %w[200 401 201], [pulled, refused, pushed].map(&:code)
    assert_equal [@digest, @digest], [pulled, pushed].map { |r| r["Docker-Content-Digest"] }
    assert_equal @digest, @registry.tags["dev/app/backend:1.2.3"]
  end

  def test_a_pull_token_does_not_push_and_wrong_credentials_get_none
    path = "/v2/dev/app/backend/manifests/1.2.3-rc.1"
    refused = call(Net::HTTP::Head, path)

    assert_equal "401", call(Net::HTTP::Put, path, body: "{}", token: token_for(refused)).code
    assert_equal "401", token_for(refused, basic: %w[ci wrong])
  end

  def test_head_gives_the_digest_without_a_body_and_an_unknown_tag_is_404
    path = "/v2/dev/app/backend/manifests"
    token = token_for(call(Net::HTTP::Head, "#{path}/x"))
    head = call(Net::HTTP::Head, "#{path}/#{@digest}", token: token)

    assert_equal ["200", @digest, nil], [head.code, head["Docker-Content-Digest"], head.body]
    assert_equal "404", call(Net::HTTP::Get, "#{path}/9.9.9", token: token).code
  end
end
