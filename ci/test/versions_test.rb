# frozen_string_literal: true

# Tests the pins of ci/versions.yml as callers read them (ci/bin/versions-to-output, the same keys
# GitLab includes): tools that run as images are pinned by digest, never by a movable tag alone.
require "minitest/autorun"
require "open3"

class VersionsTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/versions-to-output", __dir__)

  def versions
    out, err, status = Open3.capture3(SCRIPT)
    assert status.success?, err
    out.lines(chomp: true).to_h { |line| line.split("=", 2) }
  end

  def test_trivy_version_is_an_exact_release
    assert_match(/\A\d+\.\d+\.\d+\z/, versions["ATOM_CI_TRIVY_VERSION"].to_s)
  end

  # thecore#37: after the March 2026 Trivy supply-chain compromise (GHSA-69fq-xp46-6x23) a tag is
  # not enough, the image is pinned by the digest of its multi-arch index.
  def test_trivy_image_is_pinned_by_digest_with_its_version_as_tag
    v = versions

    assert_match(/\Aaquasec\/trivy:#{Regexp.escape(v["ATOM_CI_TRIVY_VERSION"].to_s)}@sha256:\h{64}\z/,
                 v["ATOM_CI_TRIVY_IMAGE"].to_s)
  end

  # The image of installations-ci-check (private ticket 7571): the Docker CLI alone runs `docker compose
  # config`, pinned like Trivy by an exact version and the digest of its index.
  def test_docker_cli_image_is_pinned_by_digest_with_an_exact_cli_tag
    assert_match(/\Adocker:\d+\.\d+\.\d+-cli@sha256:\h{64}\z/, versions["ATOM_CI_DOCKER_CLI_IMAGE"].to_s)
  end
end
