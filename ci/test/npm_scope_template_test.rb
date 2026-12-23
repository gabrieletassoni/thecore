# frozen_string_literal: true

# Tests ci/gitlab/npm-scope.yml, what a frontend gets by including it (private ticket 7904): one job, in every
# pipeline, blocking, that needs nothing of the frontend's own `default:`. The line fetch runs as a
# shell with a fake `git`, so the fetched ref is checked without the network.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

class NpmScopeTemplateTest < Minitest::Test
  TEMPLATE = File.expand_path("../gitlab/npm-scope.yml", __dir__)

  def template = YAML.safe_load_file(TEMPLATE)

  def job = template.fetch("atom-ci-npm-scope")

  def test_it_brings_one_job_and_nothing_else
    assert_equal ["atom-ci-npm-scope"], template.keys
    assert_equal [".atom-ci/ci/bin/npm-scope"], job.fetch("script")
  end

  # Merge requests, pushes, nightly and the tags some frontends release from: a rule without `if`
  # matches them all. No rules at all would leave merge requests out.
  def test_it_runs_in_every_pipeline
    assert_equal [{ "when" => "on_success" }], job.fetch("rules")
  end

  def test_it_blocks_the_later_stages
    refute job["allow_failure"]
    assert_equal "test", job.fetch("stage")
    assert_equal [], job.fetch("needs")
  end

  # A frontend's `default:` has an Alpine image and a before_script that installs Node.
  def test_it_does_not_inherit_the_frontend_image_cache_or_before_script
    assert_equal "$ATOM_CI_JOB_IMAGE", job.fetch("image")
    assert_equal [], job.fetch("cache")
    assert job.key?("before_script")
  end

  def test_it_fetches_the_line_at_the_ref_of_the_include
    ["atom-ci/v3", "atom-ci/v3-wip-7904", "a6615cb0123456789"].each do |ref|
      out, status, log = fetch_line("  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/#{ref}/ci/gitlab/npm-scope.yml")

      assert status.success?, out
      assert_includes log, "https://github.com/gabrieletassoni/thecore.git #{ref}\n"
    end
  end

  def test_without_its_include_line_it_fails
    out, status, = fetch_line("stages: [build]")

    refute status.success?
    assert_includes out, "npm-scope.yml"
  end

  private

  def fetch_line(ci_file)
    Dir.mktmpdir do |dir|
      Dir.mkdir(File.join(dir, "bin"))
      File.write(File.join(dir, "bin/git"), "#!/bin/sh\necho \"$*\" >> \"$GIT_LOG\"\n")
      File.chmod(0o755, File.join(dir, "bin/git"))
      File.write(File.join(dir, ".gitlab-ci.yml"), "include:\n#{ci_file}\n")
      log = File.join(dir, "log")
      env = { "PATH" => "#{dir}/bin:#{ENV.fetch('PATH')}", "GIT_LOG" => log, "CI_CONFIG_PATH" => nil }
      out, status = Open3.capture2e(env, "bash", "-eo", "pipefail", "-c", job.fetch("before_script").join("\n"), chdir: dir)
      [out, status, File.exist?(log) ? File.read(log) : ""]
    end
  end
end
