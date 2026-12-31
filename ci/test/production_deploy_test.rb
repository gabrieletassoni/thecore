# frozen_string_literal: true

# Tests ci/bin/production-deploy (thecore#72) as the job runs it: a host app's checkout with its deploy
# targets, a fake GitLab and a fake registry that hold what a promotion leaves behind, and a
# docker-deploy.sh on the PATH in place of the Thecore images' one.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "support/fake_gitlab"
require_relative "support/fake_registry"

class ProductionDeployTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/production-deploy", __dir__)
  TAG = "3.4.0"
  SHA = "deadbeef"
  IMAGE = "dev/app/backend"
  MANIFEST = '{"schemaVersion":2,"manifests":[]}'
  BOT = { "id" => 900, "username" => "group_5_bot_ab12", "bot" => true }.freeze
  PERSON = { "id" => 7, "username" => "mrossi", "bot" => false }.freeze

  def setup
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    write(@bin, "docker-deploy.sh", <<~BASH)
      #!/usr/bin/env bash
      echo "[$TARGETENV] $THECORE_IMAGE_TAG $PWD token=[$ATOM_CI_PROMOTION_TOKEN]" >> #{@bin}/calls
      exit ${DEPLOY_EXIT:-0}
    BASH
    File.chmod(0o755, File.join(@bin, "docker-deploy.sh"))
    target("cloud")
    @registry = FakeRegistry.new
    digest = @registry.push(IMAGE, TAG, MANIFEST)
    @gitlab = FakeGitlab.new
    @gitlab.user = BOT
    @gitlab.tags[TAG] = SHA
    @gitlab.pipelines["12"] = { "id" => 12, "source" => "push", "ref" => TAG, "sha" => SHA, "user" => BOT }
    @gitlab.releases[TAG] = release(digest)
  end

  def teardown
    [@gitlab, @registry].each(&:stop)
    [@dir, @bin].each { |dir| FileUtils.rm_rf(dir) }
  end

  # The record as ci/bin/promote writes it (ADR 0021).
  def release(digest)
    { "tag_name" => TAG, "author" => BOT, "description" => <<~MARKDOWN }
      Promoted from the release candidate the testers accepted, with the same image.

      - Release candidate: `3.4.0-rc.2`
      - Image digest: `#{digest}`
      - Promoted by: `mrossi`
      - Ticket with the testers' OK: #8529
    MARKDOWN
  end

  def write(base, path, body = "x\n")
    FileUtils.mkdir_p(File.dirname(File.join(base, path)))
    File.write(File.join(base, path), body)
  end

  def target(provider, host: "docker_host", env: "app.env")
    write(@dir, "vendor/deploytargets/#{provider}/#{host}")
    write(@dir, "vendor/deploytargets/#{provider}/#{env}") if env
  end

  def deploy(env = {})
    base = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "CI_COMMIT_TAG" => TAG, "CI_COMMIT_SHA" => SHA, "CI_PIPELINE_ID" => "12",
             "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "GITLAB_USER_LOGIN" => "mrossi", "ATOM_CI_PROMOTION_TOKEN" => "group-secret", "ATOM_CI_GITLAB_TOKEN" => nil,
             "ATOM_CI_RETRY_SLEEP" => "0", "CI_REGISTRY" => @registry.host, "CI_REGISTRY_IMAGE" => "#{@registry.host}/dev/app",
             "CI_REGISTRY_USER" => "ci", "CI_REGISTRY_PASSWORD" => "registry-secret", "TARGETENV" => nil, "THECORE_IMAGE_TAG" => nil }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, chdir: @dir)
    refute_match(/job-secret|registry-secret|group-secret/, out)
    [out, status.exitstatus]
  end

  def calls = File.exist?(File.join(@bin, "calls")) ? File.readlines(File.join(@bin, "calls"), chomp: true) : []

  # Red, with these words in the message, and nothing deployed or changed.
  def assert_refused(result, *words)
    out, code = result
    assert_equal 1, code, out
    [*words, "host-app-release.md"].each { |word| assert_includes out, word }
    assert_empty calls
    assert_empty([@gitlab, @registry].flat_map { |fake| fake.requests.reject { |r| %w[GET HEAD].include?(r[:method]) } })
  end

  # --- success ---

  # docker-deploy.sh reads the production targets when TARGETENV is empty, and goes through all of them.
  def test_the_promoted_image_goes_to_every_production_target
    target("second")
    target("labs", host: "docker_dev_host")
    out, code = deploy("TARGETENV" => "dev", "THECORE_IMAGE_TAG" => "9.9.9")

    assert_equal 0, code, out
    assert_equal ["[] 3.4.0 #{File.realpath(@dir)} token=[]"], calls
    ["cloud/app.env", "second/app.env"].each { |name| assert_includes out, name }
    refute_includes out, "labs/app.env"
  end

  def test_a_failed_deploy_is_red
    out, code = deploy("DEPLOY_EXIT" => "2")

    assert_equal 1, code, out
    ["3.4.0 is not installed on every production target", "host-app-release.md"].each { |word| assert_includes out, word }
  end

  # --- who created the tag ---

  def test_a_tag_a_person_made_is_refused
    @gitlab.pipelines["12"]["user"] = PERSON

    assert_refused deploy, "mrossi", "group_5_bot_ab12", "Delete the tag 3.4.0", "atom-ci-promote"
  end

  # A new token has a new user, so a genuine release looks like someone else's: its Release, the
  # record of the promotion, must not be deleted on this message's advice.
  def test_a_tag_of_a_former_token_is_refused_without_deleting_it
    [{ "id" => 800, "username" => "group_5_bot_old", "bot" => true }, nil].each do |user|
      @gitlab.pipelines["12"]["user"] = user
      out, = result = deploy
      assert_refused result, user ? "group_5_bot_old" : "a deleted user", "token was replaced", "Merge a new version"
      refute_includes out, "Delete the tag"
    end
  end

  # Whoever starts the job can give it variables: another pipeline, or a token of their own.
  def test_another_pipeline_of_the_promotion_is_refused
    { "ref" => "3.3.0", "sha" => "cafe" }.each do |field, value|
      @gitlab.pipelines["13"] = @gitlab.pipelines["12"].merge(field => value)
      assert_refused deploy("CI_PIPELINE_ID" => "13"), "is not the pipeline"
    end
  end

  def test_a_token_that_is_not_a_groups_is_refused
    [PERSON, { "id" => 8, "username" => "project_42_bot_cd", "bot" => true }, { "id" => 9, "username" => "group_5_bot_x", "bot" => false }].each do |user|
      @gitlab.user = @gitlab.pipelines["12"]["user"] = @gitlab.releases[TAG]["author"] = user
      assert_refused deploy, user["username"], "group access token"
    end
  end

  # The tag deleted and made again by hand on the same commit: the first pipeline still says the promotion.
  def test_a_release_a_person_made_is_refused
    @gitlab.releases[TAG]["author"] = PERSON

    assert_refused deploy, "mrossi", "Delete the tag 3.4.0"
  end

  # The user of a pipeline started from GitLab's page says nothing about the tag.
  def test_a_pipeline_that_the_tag_did_not_start_is_refused
    %w[web api schedule trigger].each do |source|
      @gitlab.pipelines["12"]["source"] = source
      assert_refused deploy, source, "the pipeline that the promotion started"
    end
  end

  def test_a_tag_deleted_or_moved_since_is_refused
    @gitlab.tags[TAG] = "cafe"
    assert_refused deploy, "cafe", SHA

    @gitlab.tags.delete(TAG)
    assert_refused deploy, "3.4.0", "deleted"
  end

  # --- the image ---

  def test_a_tag_without_a_release_is_refused
    @gitlab.releases.clear

    # The promotion adds the Release to the tag, which starts no new pipeline.
    assert_refused deploy, "no Release", "atom-ci-promote", "start this job again"
  end

  def test_a_release_that_records_no_digest_is_refused
    [nil, "Released by me", "- Image digest: `latest`"].each do |description|
      @gitlab.releases[TAG] = { "tag_name" => TAG, "author" => BOT, "description" => description }
      assert_refused deploy, "records no image digest"
    end
  end

  def test_an_image_that_is_not_the_one_of_the_release_is_refused
    recorded = @registry.tags["#{IMAGE}:#{TAG}"]
    other = @registry.push(IMAGE, TAG, '{"schemaVersion":2,"other":true}')
    assert_refused deploy, recorded, other, "Merge a new version"

    @registry.tags.clear
    assert_refused deploy, recorded, "none"
  end

  # --- the targets ---

  # GitLab shows the job without looking when a repository has too many files.
  def test_without_an_active_production_target_it_is_red
    FileUtils.rm_rf(File.join(@dir, "vendor"))
    target("labs", host: "docker_dev_host")
    target("cloud", host: "docker_host.disabled")

    assert_refused deploy, "no active production target", "docker_host"
  end

  # docker-deploy.sh removes a provider's files from the host after its first installation.
  def test_a_target_without_exactly_one_installation_is_refused
    target("cloud", env: "second.env")
    assert_refused deploy, "vendor/deploytargets/cloud has 2"

    FileUtils.rm_rf(File.join(@dir, "vendor"))
    target("empty", env: nil)
    assert_refused deploy, "vendor/deploytargets/empty has 0"
  end

  # Its `image` file makes docker-deploy.sh install backend-<image>, which no promotion published.
  def test_a_target_with_another_image_is_refused
    write(@dir, "vendor/deploytargets/cloud/image", "slim")

    assert_refused deploy, "vendor/deploytargets/cloud/image", "backend-slim"
  end

  # --- the token, and no answer ---

  def test_a_missing_or_refused_token_is_refused_with_the_remedy
    [nil, "", " "].each { |token| assert_refused deploy("ATOM_CI_PROMOTION_TOKEN" => token), "ATOM_CI_PROMOTION_TOKEN", "group access token" }
    [401, 403].each do |status|
      @gitlab.refuse = status
      assert_refused deploy, "HTTP #{status}", "ATOM_CI_PROMOTION_TOKEN", "expired", "rotate"
    end
  end

  def test_gitlab_is_called_with_the_promotion_token_only
    deploy

    assert_equal [["group-secret", nil]], @gitlab.requests.map { |r| r[:headers].values_at("private-token", "job-token") }.uniq
  end

  def test_when_gitlab_or_the_registry_does_not_answer_nothing_is_deployed
    { "CI_API_V4_URL" => "http://127.0.0.1:1/api/v4", "CI_REGISTRY_PASSWORD" => "wrong" }.each do |name, value|
      assert_refused deploy(name => value), "start this job again"
    end
  end

  def test_a_missing_variable_is_named
    out, code = deploy("CI_PIPELINE_ID" => nil)

    assert_equal [1, []], [code, calls], out
    assert_includes out, "CI_PIPELINE_ID"
  end

  def test_outside_a_stable_tags_pipeline_it_deploys_nothing
    [nil, "", "3.4.0-rc.2", "v3.4.0", "3.4"].each do |tag|
      out, code = deploy("CI_COMMIT_TAG" => tag)

      assert_equal [2, []], [code, calls], out
    end
  end
end
