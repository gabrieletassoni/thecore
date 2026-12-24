# frozen_string_literal: true

# Tests ci/bin/host-test, a host app's test job (thecore#55), as a command line in a host checkout
# (support/git_checkout.rb) with a fake `bundle` (support/fake_bundle.rb). Out: the job's report and
# exit status, as CI shows them.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "support/fake_bundle"
require_relative "support/git_checkout"

class HostTestJobTest < Minitest::Test
  include FakeBundle
  include GitCheckout

  JOB = File.expand_path("../bin/host-test", __dir__)
  GEMFILE = "source \"https://rubygems.org\"\ngem \"rails\"\n"
  LOCK = "GEM\n  specs:\n    rails (8.1.0)\n"

  def setup
    @dir = Dir.mktmpdir
    init_work("Gemfile" => GEMFILE, "Gemfile.lock" => LOCK)
  end

  def teardown = FileUtils.rm_rf(@dir)

  # Runs the job as GitLab does on a push to `branch`.
  def run_job(coverage:, before:, branch: "release/3", test_status: 0, env: {})
    ci = ci_checkout(branch: branch)
    env = fake_bundle_env(coverage: coverage, test_status: test_status).merge(
      "CI_COMMIT_BRANCH" => branch, "CI_COMMIT_BEFORE_SHA" => before, "CI_DEFAULT_BRANCH" => "release/3",
      "ATOM_CI_FLOOR_BASE" => nil, "ATOM_CI_BEFORE_SHA" => nil, "ATOM_CI_DEFAULT_BRANCH" => nil,
      "GITHUB_REF_NAME" => nil, "GITHUB_REF_TYPE" => nil
    ).merge(env)
    out, status = Open3.capture2e(env, JOB, chdir: ci)
    [out, status.exitstatus, ci]
  end

  def test_the_suite_runs_with_the_lines_simplecov_on_top_of_the_hosts_bundle
    before = push_floor(nil)
    push_floor("line: 80\nbranch: 60\n")

    out, code, ci = run_job(coverage: { line: 85.0, branch: 61.0 }, before: before)

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 85.00% (floor 80.00%)"
    log = File.read(bundle_log)
    assert_includes log, "install"
    assert_includes log, "bin/rails db:prepare"
    assert_match %r{RUBYOPT=-rbundler/setup -r\S+/ci/coverage/start\.rb}, log
    assert_includes log, "BUNDLE_GEMFILE=#{File.realpath(ci)}/Gemfile.atom-ci DATABASE_URL= "
    # The host's own Gemfile and lock are untouched; the job's lock starts from the committed one.
    assert_equal GEMFILE, File.read(File.join(ci, "Gemfile"))
    assert_equal LOCK, File.read(File.join(ci, "Gemfile.lock"))
    assert_equal LOCK, File.read(File.join(ci, "Gemfile.atom-ci.lock"))
    assert_includes File.read(File.join(ci, "Gemfile.atom-ci")), 'gem "simplecov"'
  end

  def test_coverage_below_the_stored_floor_fails
    before = push_floor("line: 80\nbranch: 60\n")
    push_floor("line: 80\nbranch: 60\n")

    out, code, = run_job(coverage: { line: 79.0, branch: 61.0 }, before: before)

    assert_equal 1, code, out
    assert_includes out, "Line coverage: 79.00% is below the floor of 80.00%"
  end

  def test_a_lowered_floor_fails_even_with_coverage_above_it
    before = push_floor("line: 80\nbranch: 60\n")
    push_floor("line: 70\nbranch: 60\n")

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: before)

    assert_equal 1, code, out
    assert_includes out, "Line floor lowered from 80.00% to 70.00%"
  end

  # "Never lowered" holds on every push of a feature branch, not only on the one that lowers it.
  def test_a_floor_lowered_on_a_feature_branch_fails_at_its_next_push_too
    push_floor("line: 80\nbranch: 60\n")
    git(work, "checkout", "--quiet", "-b", "feature/x")
    lowered = push_floor("line: 70\nbranch: 60\n")
    push_floor("line: 70\nbranch: 60\n")

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: lowered, branch: "feature/x")

    assert_equal 1, code, out
    assert_includes out, "Line floor lowered from 80.00% to 70.00%"
  end

  def test_a_deleted_floor_fails
    before = push_floor("line: 80\nbranch: 60\n")
    push_floor(nil)

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: before)

    assert_equal 1, code, out
    assert_includes out, "Line floor lowered from 80.00% to none"
  end

  def test_a_host_without_a_floor_fails_with_the_values_to_commit
    before = push_floor(nil)
    push_floor(nil)

    out, code, = run_job(coverage: { line: 66.666, branch: 40.0 }, before: before)

    assert_equal 1, code, out
    assert_includes out, "line: 66.66\nbranch: 40.0\n"
  end

  def test_a_failing_suite_fails_the_job
    before = push_floor("line: 80\nbranch: 60\n")

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: before, test_status: 1)

    refute_equal 0, code, out
  end

  # No default branch known: nothing to compare with, never a pass.
  def test_no_base_commit_fails_the_job
    push_floor("line: 80\nbranch: 60\n")

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: "0" * 40, env: { "CI_DEFAULT_BRANCH" => nil })

    assert_equal 2, code, out
    assert_includes out, "No base commit"
  end

  def test_the_report_goes_to_the_github_step_summary
    before = push_floor("line: 80\nbranch: 60\n")
    summary = File.join(@dir, "summary.md")

    out, code, = run_job(coverage: { line: 90.0, branch: 90.0 }, before: nil,
                         env: { "ATOM_CI_FLOOR_BASE" => before, "GITHUB_STEP_SUMMARY" => summary })

    assert_equal 0, code, out
    assert_includes File.read(summary), "- Line coverage: 90.00% (floor 80.00%)"
  end
end
