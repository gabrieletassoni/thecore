# frozen_string_literal: true

# Tests ci/bin/practices, the job both CIs run on ATOMs and host apps (thecore ADR 0020), as a
# command line, with a fake `gem` that installs a stand-in for thecore_generators: the pinned
# version is the one asked for, the check reads the repo alone, and its exit status is the job's.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "yaml"

class PracticesJobTest < Minitest::Test
  JOB = File.expand_path("../bin/practices", __dir__)
  VERSIONS = YAML.safe_load_file(File.expand_path("../versions.yml", __dir__)).fetch("variables")
  VERSION = VERSIONS.fetch("ATOM_CI_THECORE_GENERATORS_VERSION")

  def setup
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    # `gem install ... thecore_generators:VERSION` into GEM_HOME; FAKE_CHECK is the check's body.
    File.write(File.join(@bin, "gem"), <<~'SH')
      #!/usr/bin/env bash
      echo "$*" >> "$GEM_LOG"
      [ "${FAKE_GEM:-}" = missing ] && { echo "ERROR:  Could not find a valid gem" >&2; exit 2; }
      [ -n "${FAKE_CHECK:-}" ] || exit 0
      last="${@: -1}"
      dir="$GEM_HOME/gems/thecore_generators-${last##*:}/lib/thecore_generators"
      mkdir -p "$dir"
      printf '%s\n' "$FAKE_CHECK" > "$dir/reloadable_extensions.rb"
    SH
    File.chmod(0o755, File.join(@bin, "gem"))
  end

  def teardown = [@dir, @bin].each { |dir| FileUtils.rm_rf(dir) }

  def run_job(check, extra = {})
    env = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "GEM_LOG" => File.join(@bin, "log"), "FAKE_CHECK" => check,
            "ATOM_CI_THECORE_GENERATORS_VERSION" => nil }.merge(extra)
    out, status = Open3.capture2e(env, JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def test_runs_the_pinned_generators_check_alone_on_the_repo
    out, status = run_job('puts "checked #{ARGV.first}"')

    assert_equal 0, status, out
    assert_includes out, "checked ."
    log = File.read(File.join(@bin, "log"))
    assert_includes log, "thecore_generators:#{VERSION}"
    assert_includes log, "--ignore-dependencies"
  end

  def test_a_version_from_the_included_versions_file_wins
    run_job("exit 0", "ATOM_CI_THECORE_GENERATORS_VERSION" => "9.9.9")

    assert_includes File.read(File.join(@bin, "log")), "thecore_generators:9.9.9"
  end

  def test_the_job_fails_with_the_check
    assert_equal 1, run_job("exit 1").last
    assert_equal 2, run_job("exit 2").last
  end

  def test_a_version_that_is_not_published_is_told_apart_from_a_violation
    out, status = run_job("exit 0", "FAKE_GEM" => "missing")

    assert_equal 3, status
    assert_match(/thecore_generators #{VERSION} could not be installed: nothing was checked/, out)
  end

  def test_a_check_that_did_not_install_is_a_failure
    refute_equal 0, run_job("").last
  end
end

# The job in the two GitLab templates and the GitHub workflow: same script, blocking (every
# ATOM and host app is clean since private ticket 7868), and nothing is published while it is red.
class PracticesTemplatesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def test_both_gitlab_templates_run_it_blocking_at_every_branch_pipeline
    { "atom-ci.yml" => ".atom-ci", "host-security.yml" => ".atom-ci-host" }.each do |file, base|
      job = YAML.safe_load_file(File.join(ROOT, "ci/gitlab", file)).fetch("atom-ci-practices")
      assert_equal [base, "test", [".atom-ci/ci/bin/practices"]], job.values_at("extends", "stage", "script"), file
      refute job.key?("allow_failure"), file
      refute job.key?("rules"), "#{file}: the base's rules, every branch pipeline"
    end
  end

  def test_the_github_workflow_runs_it_blocking
    job = github_jobs.fetch("practices")
    step = job.fetch("steps").find { |s| s["run"] == ".atom-ci/ci/bin/practices" }
    refute step.key?("continue-on-error")
    refute job.key?("continue-on-error")
  end

  def test_a_gem_is_published_only_when_it_is_green
    gitlab = YAML.safe_load_file(File.join(ROOT, "ci/gitlab/atom-ci.yml"))
    assert_includes gitlab.fetch("atom-ci-publish").fetch("needs"), "atom-ci-practices"
    assert_includes github_jobs.fetch("publish").fetch("needs"), "practices"
  end

  private

  def github_jobs
    YAML.safe_load_file(File.join(ROOT, ".github/workflows/atom-ci.yml"), aliases: true).fetch("jobs")
  end
end
