# frozen_string_literal: true

# Tests ci/bin/release-tag (ci/scripts/release_tag.rb), the first job of a release candidate's
# pipeline, as the job runs it: the host app's checkout, GitLab's variables and a fake GitLab.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "support/fake_gitlab"

class ReleaseTagTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/release-tag", __dir__)
  GUIDE = "https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/host-app-release.md"

  def setup
    @gitlab = FakeGitlab.new
    @gitlab.branches["release/3"] = ["deadbeef"]
    @dir = Dir.mktmpdir
    File.write(File.join(@dir, "version"), "3.4.0\n")
  end

  def teardown
    @gitlab.stop
    FileUtils.remove_entry(@dir)
  end

  def validate(tag, env = {}, args: [])
    base = { "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "CI_COMMIT_SHA" => "deadbeef", "CI_COMMIT_TAG" => tag, "ATOM_CI_GITLAB_TOKEN" => nil,
             "ATOM_CI_SBOM_APP_VERSION_FILE" => nil, "ATOM_CI_RETRY_SLEEP" => "0" }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, *args, chdir: @dir)
    refute_includes out, "job-secret"
    [out, status.exitstatus]
  end

  # Every refusal: exit 1, what is wrong, how to fix it, the guide page.
  def assert_refused(tag, *messages, env: {})
    out, code = validate(tag, env)

    assert_equal 1, code, out
    (messages + [GUIDE]).each { |message| assert_includes out, message }
    out
  end

  def test_a_right_tag_is_accepted
    %w[3.4.0-rc.1 3.4.0-rc.12].each do |tag|
      out, code = validate(tag)

      assert_equal 0, code, out
      assert_includes out, "#{tag} is a release candidate of 3.4.0"
    end
  end

  def test_a_malformed_tag_is_refused_with_an_example_of_a_right_one
    %w[3.4.0-rc1 3.4.0-rc.0 3.4.0-rc.01 3.4.0-rc v3.4.0-rc.1 3.4-rc.1 3.4.0-RC.1 03.4.0-rc.1 3.4.0-rc.1.2].each do |tag|
      assert_refused tag, "`#{tag}` is not a release candidate tag", "3.4.0-rc.1", "Delete the tag"
    end
  end

  # The example is of the version in the file only when the file has one.
  def test_a_malformed_tag_gets_an_example_even_without_a_version
    FileUtils.rm(File.join(@dir, "version"))

    assert_refused "3.4.0-rc1", "for example 3.4.0-rc.1"
  end

  def test_a_commit_not_on_the_release_branch_is_refused
    @gitlab.branches["feature/x"] = ["cafe"]

    out = assert_refused "3.4.0-rc.1", "commit cafe is not on release/3", "Merge it into release/3", env: { "CI_COMMIT_SHA" => "cafe" }
    refute_includes out, "version file"
  end

  # GitLab lists the branches of a commit in pages.
  def test_the_release_branch_is_found_among_many
    @gitlab.branches.clear
    150.times { |n| @gitlab.branches["feature/#{n}"] = ["deadbeef"] }
    @gitlab.branches["release/3"] = ["deadbeef"]
    out, code = validate("3.4.0-rc.1")

    assert_equal 0, code, out
  end

  def test_a_version_file_different_from_the_tag_is_refused
    assert_refused "3.5.0-rc.1", "the version file says 3.4.0, the tag 3.5.0", "3.4.0-rc.N"
  end

  def test_a_missing_version_file_is_refused
    FileUtils.rm(File.join(@dir, "version"))

    assert_refused "3.4.0-rc.1", "no version in the file `version`"
  end

  def test_the_version_file_can_have_another_name
    File.write(File.join(@dir, "VERSION.txt"), "3.9.0")
    out, code = validate("3.9.0-rc.1", { "ATOM_CI_SBOM_APP_VERSION_FILE" => "VERSION.txt" })

    assert_equal 0, code, out
  end

  # As ci/bin/sbom-subject reads the same variable.
  def test_an_empty_version_file_variable_is_the_default
    out, code = validate("3.4.0-rc.1", { "ATOM_CI_SBOM_APP_VERSION_FILE" => "" })

    assert_equal 0, code, out
  end

  def test_an_already_stable_version_is_refused
    @gitlab.tags["3.4.0"] = "deadbeef"

    assert_refused "3.4.0-rc.2", "3.4.0 is already a stable release", "a new version"
  end

  def test_every_reason_is_given_at_once
    @gitlab.tags["3.5.0"] = "deadbeef"

    assert_refused "3.5.0-rc.1", "is not on release/3", "the version file says", "already a stable", env: { "CI_COMMIT_SHA" => "cafe" }
  end

  # Not checked is not accepted, and is not the tag's fault either.
  def test_a_gitlab_that_does_not_answer_the_question_is_red_without_blaming_the_tag
    @gitlab.refuse = 403
    out, code = validate("3.4.0-rc.1")

    assert_equal 1, code
    assert_includes out, "HTTP 403"
    assert_includes out, "could not be checked"
    refute_includes out, "Delete the tag"
  end

  # A TLS fault, or a page of a proxy with status 200.
  def test_an_answer_that_is_not_gitlabs_is_not_checked_either
    @gitlab.refuse = 200
    @gitlab.refusal_body = "<html>maintenance</html>"
    tls = { "CI_API_V4_URL" => @gitlab.url.sub("http:", "https:") }
    [{}, tls].each do |env|
      out, code = validate("3.4.0-rc.1", env)

      assert_equal 1, code
      assert_includes out, "could not be checked"
      refute_includes out, "release_tag.rb:", "a backtrace"
    end
  end

  def test_outside_a_tag_pipeline_it_is_a_usage_error
    [[nil, []], ["", []], ["3.4.0-rc.1", ["extra"]]].each do |tag, args|
      out, code = validate(tag, args: args)

      assert_equal 2, code, out
      assert_includes out, "CI_COMMIT_TAG"
    end
  end
end
