# frozen_string_literal: true

# Tests ci/scripts/moment.rb as a command line: CI environment in, moment (push, release, nightly)
# out, the same answer on GitHub Actions and GitLab CI.
require "minitest/autorun"
require "open3"

class MomentTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/moment.rb", __dir__)
  CI_KEYS = %w[GITHUB_ACTIONS GITHUB_EVENT_NAME GITHUB_REF GITLAB_CI CI_PIPELINE_SOURCE CI_COMMIT_BRANCH CI_COMMIT_TAG].freeze

  def moment(env)
    clean = CI_KEYS.to_h { |k| [k, nil] }
    out, status = Open3.capture2e(clean.merge(env), RbConfig.ruby, SCRIPT)
    [out.strip, status.exitstatus]
  end

  def test_github_schedule_is_the_nightly
    assert_equal ["nightly", 0], moment("GITHUB_ACTIONS" => "true", "GITHUB_EVENT_NAME" => "schedule", "GITHUB_REF" => "refs/heads/release/3")
  end

  def test_github_push_to_release_3_is_the_release
    assert_equal ["release", 0], moment("GITHUB_ACTIONS" => "true", "GITHUB_EVENT_NAME" => "push", "GITHUB_REF" => "refs/heads/release/3")
  end

  def test_github_push_to_another_branch_is_a_push
    assert_equal ["push", 0], moment("GITHUB_ACTIONS" => "true", "GITHUB_EVENT_NAME" => "push", "GITHUB_REF" => "refs/heads/feature")
  end

  def test_github_pull_request_into_release_3_is_a_push
    assert_equal ["push", 0], moment("GITHUB_ACTIONS" => "true", "GITHUB_EVENT_NAME" => "pull_request", "GITHUB_REF" => "refs/pull/7/merge")
  end

  def test_github_manual_run_on_release_3_is_a_push
    assert_equal ["push", 0], moment("GITHUB_ACTIONS" => "true", "GITHUB_EVENT_NAME" => "workflow_dispatch", "GITHUB_REF" => "refs/heads/release/3")
  end

  def test_gitlab_schedule_is_the_nightly
    assert_equal ["nightly", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => "schedule", "CI_COMMIT_BRANCH" => "atom-ci-v3-trial")
  end

  def test_gitlab_push_to_release_3_is_the_release
    assert_equal ["release", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "release/3")
  end

  def test_gitlab_push_to_another_branch_is_a_push
    assert_equal ["push", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "feature")
  end

  def test_gitlab_web_pipeline_on_release_3_is_a_push
    assert_equal ["push", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => "web", "CI_COMMIT_BRANCH" => "release/3")
  end

  # However its pipeline starts: what blocks a push to release/3 blocks the candidate.
  def test_gitlab_release_candidate_is_the_release
    %w[push web api schedule].each do |source|
      assert_equal ["release", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => source, "CI_COMMIT_TAG" => "3.4.0-rc.1"), source
    end
  end

  def test_any_other_gitlab_tag_is_a_push
    %w[3.4.0 3.4.0-rc1 initech-v2.0.0].each do |tag|
      assert_equal ["push", 0], moment("GITLAB_CI" => "true", "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_TAG" => tag), tag
    end
  end

  def test_outside_ci_it_fails_instead_of_guessing
    out, code = moment({})

    assert_equal 2, code
    assert_match(/neither GitHub Actions nor GitLab CI/, out)
  end
end
