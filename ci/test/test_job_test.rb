# frozen_string_literal: true

# Tests ci/bin/test, an ATOM's test job, as a command line in an ATOM's checkout with a fake
# `bundle` (support/fake_bundle.rb). Out: what the job runs, its report and its exit status.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "support/fake_bundle"

class TestJobTest < Minitest::Test
  include FakeBundle

  JOB = File.expand_path("../bin/test", __dir__)
  GEMFILE = "source \"https://rubygems.org\"\ngemspec\n"

  def setup
    @dir = Dir.mktmpdir
    @atom = File.join(@dir, "atom")
    FileUtils.mkdir_p(File.join(@atom, "test/dummy"))
    File.write(File.join(@atom, "Gemfile"), GEMFILE)
  end

  def teardown = FileUtils.rm_rf(@dir)

  def run_job(coverage: { line: 85.0, branch: 61.0 }, test_status: 0, env: {})
    out, status = Open3.capture2e(fake_bundle_env(coverage: coverage, test_status: test_status).merge(env), JOB, chdir: @atom)
    [out, status.exitstatus]
  end

  def floor(text) = File.write(File.join(@atom, ".coverage-floor.yml"), text)

  def test_the_suite_runs_with_simplecov_on_top_of_the_atoms_gemfile
    out, code = run_job

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 85.00%"
    root = File.realpath(@atom)
    seen = "BUNDLE_GEMFILE=#{root}/Gemfile.atom-ci DATABASE_URL="
    install, create, suite = File.readlines(bundle_log, chomp: true)
    assert_equal "install --jobs 4 --retry 3 | #{seen} PWD=#{root}", install
    assert_equal "exec bin/rails db:create | #{seen} PWD=#{root}/test/dummy", create
    assert_match %r{\Aexec env RUBYOPT=-rbundler/setup -r\S+/ci/coverage/start\.rb  rake test \| }, suite
    assert_equal GEMFILE, File.read(File.join(@atom, "Gemfile"))
    assert_includes File.read(File.join(@atom, "Gemfile.atom-ci")), 'gem "simplecov"'
  end

  # An ATOM's floor is optional, and there is no check against a base commit.
  def test_the_floor_gates_only_when_committed
    floor("line: 90\n")
    summary = File.join(@dir, "summary.md")
    out, code = run_job(env: { "GITHUB_STEP_SUMMARY" => summary })

    assert_equal 1, code, out
    assert_includes out, "Line coverage: 85.00% is below the floor of 90.00%"
    assert_includes File.read(summary), "### Coverage\n\n- Line coverage: 85.00% is below"
  end

  def test_a_failing_suite_fails_the_job_before_the_report
    out, code = run_job(test_status: 1)

    assert_equal 1, code, out
    refute_includes out, "Line coverage"
  end

  def test_another_ruby_than_the_lines_is_only_a_warning
    out, code = run_job(env: { "ATOM_CI_RUBY_VERSION" => "1.8.7" })

    assert_equal 0, code, out
    assert_includes out, "WARNING: Ruby #{RUBY_VERSION}, but ci/versions.yml pins 1.8.7."
  end
end
