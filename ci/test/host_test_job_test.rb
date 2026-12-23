# frozen_string_literal: true

# Tests ci/bin/host-test, a host app's test job (thecore#55), as a command line in a host checkout
# (a git clone of a local "origin"), with a fake `bundle` standing in for Bundler and the Rails
# suite: it records what it was asked to run and writes the coverage the scenario gives. Out: the
# job's report and exit status, as CI shows them.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class HostTestJobTest < Minitest::Test
  JOB = File.expand_path("../bin/host-test", __dir__)
  GEMFILE = "source \"https://rubygems.org\"\ngem \"rails\"\n"
  LOCK = "GEM\n  specs:\n    rails (8.1.0)\n"

  def setup
    @dir = Dir.mktmpdir
    @bin = File.join(@dir, "bin")
    Dir.mkdir(@bin)
    @log = File.join(@dir, "bundle.log")
    # `bundle exec ... bin/rails test` writes FAKE_COVERAGE as SimpleCov's .last_run.json and exits
    # FAKE_TEST_STATUS; every call is logged with the Gemfile and RUBYOPT it saw.
    File.write(File.join(@bin, "bundle"), <<~'SH')
      #!/usr/bin/env bash
      echo "$* | BUNDLE_GEMFILE=$BUNDLE_GEMFILE" >> "$BUNDLE_LOG"
      if [[ " $* " == *" bin/rails test "* ]]; then
        echo "RUBYOPT=${RUBYOPT:-}" >> "$BUNDLE_LOG"
        for arg in "$@"; do [[ "$arg" == RUBYOPT=* ]] && echo "$arg" >> "$BUNDLE_LOG"; done
        mkdir -p coverage
        printf '{"result":%s}' "$FAKE_COVERAGE" > coverage/.last_run.json
        exit "${FAKE_TEST_STATUS:-0}"
      fi
    SH
    File.chmod(0o755, File.join(@bin, "bundle"))

    @origin = File.join(@dir, "origin.git")
    @work = File.join(@dir, "work")
    git(@dir, "init", "--quiet", "-b", "release/3", @work)
    git(@work, "config", "user.email", "ci@example.com")
    git(@work, "config", "user.name", "CI")
    File.write(File.join(@work, "Gemfile"), GEMFILE)
    File.write(File.join(@work, "Gemfile.lock"), LOCK)
    git(@dir, "clone", "--quiet", "--bare", @work, @origin)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def git(dir, *args)
    out, status = Open3.capture2e("git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out.strip
  end

  # Commits the floor (nil: none) on release/3 and pushes it; returns the commit.
  def push_floor(floor)
    path = File.join(@work, ".coverage-floor.yml")
    floor ? File.write(path, floor) : FileUtils.rm_f(path)
    File.write(File.join(@work, "app.rb"), rand.to_s)
    git(@work, "add", "-A")
    git(@work, "commit", "--quiet", "-m", "change")
    git(@work, "push", "--quiet", @origin, "release/3")
    git(@work, "rev-parse", "HEAD")
  end

  def run_job(coverage:, before:, test_status: 0, env: {})
    ci = File.join(@dir, "ci")
    FileUtils.rm_rf(ci)
    git(@dir, "clone", "--quiet", "--depth", "1", "--branch", "release/3", "file://#{@origin}", ci)
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "BUNDLE_LOG" => @log, "FAKE_COVERAGE" => JSON.generate(coverage),
            "FAKE_TEST_STATUS" => test_status.to_s, "CI_COMMIT_BEFORE_SHA" => before, "ATOM_CI_FLOOR_BASE" => nil,
            "CI_MERGE_REQUEST_DIFF_BASE_SHA" => nil, "CI_DEFAULT_BRANCH" => "release/3", "GITHUB_STEP_SUMMARY" => nil,
            "BUNDLE_GEMFILE" => nil, "RUBYOPT" => nil }.merge(env)
    out, status = Open3.capture2e(env, JOB, chdir: ci)
    [out, status.exitstatus, ci]
  end

  def test_the_suite_runs_with_the_lines_simplecov_on_top_of_the_hosts_bundle
    before = push_floor(nil)
    push_floor("line: 80\nbranch: 60\n")

    out, code, ci = run_job(coverage: { line: 85.0, branch: 61.0 }, before: before)

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 85.00% (floor 80.00%)"
    log = File.read(@log)
    assert_includes log, "install"
    assert_includes log, "bin/rails db:prepare"
    assert_match %r{RUBYOPT=-rbundler/setup -r\S+/ci/coverage/start\.rb}, log
    assert_includes log, "BUNDLE_GEMFILE=#{File.realpath(ci)}/Gemfile.atom-ci"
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

  # Neither a commit before the push nor a default branch: nothing to compare with, never a pass.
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
