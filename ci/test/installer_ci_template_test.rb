# frozen_string_literal: true

# Tests ci/gitlab/installer-ci.yml as GitLab reads it: which jobs a push, a tag and the nightly
# schedule get (private ticket 7554: the nightly only re-scans the latest release, it never re-plans or
# releases), and where the nightly keeps its Security reports for the Nightly watcher.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class InstallerCiTemplateTest < Minitest::Test
  TEMPLATE = File.expand_path("../gitlab/installer-ci.yml", __dir__)

  def template = YAML.safe_load(File.read(TEMPLATE))

  def job_names = template.keys.reject { |k| k.start_with?(".") || %w[stages variables include].include?(k) }

  def job(name)
    body = template.fetch(name)
    Array(body["extends"]).map { |parent| job(parent) }.reduce({}) { |acc, h| deep_merge(acc, h) }
                          .then { |base| deep_merge(base, body.except("extends")) }
  end

  def deep_merge(a, b) = a.merge(b) { |_k, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }

  # Evaluates a job's rules for a pipeline, as GitLab does for the subset of expressions the
  # template uses: the first matching rule decides; no match means the job is left out.
  def runs?(name, pipeline)
    rules(name).each do |rule|
      next unless matches?(rule.fetch("if", "true"), pipeline)

      return rule["when"] != "never"
    end
    false
  end

  # A job's rules, a `!reference [job, rules]` (read by Psych as its two-string target) resolved.
  def rules(name)
    value = Array(job(name)["rules"])
    value.size == 2 && value.all?(String) ? template.fetch(value[0]).fetch(value[1]) : value
  end

  def matches?(expression, vars)
    expression.split("&&").all? do |clause|
      clause = clause.strip
      if (m = clause.match(/\A\$(\w+) == "([^"]*)"\z/)) then vars[m[1]] == m[2]
      elsif (m = clause.match(/\A\$(\w+) != "([^"]*)"\z/)) then vars[m[1]] != m[2]
      elsif (m = clause.match(/\A\$(\w+)\z/)) then !vars[m[1]].to_s.empty?
      else raise "unsupported rule expression #{clause}"
      end
    end
  end

  PUSH = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "main" }.freeze
  TAG = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_TAG" => "1.0.0" }.freeze
  NIGHTLY = { "CI_PIPELINE_SOURCE" => "schedule", "CI_COMMIT_BRANCH" => "main" }.freeze
  NIGHTLY_JOBS = %w[installer-ci-nightly-sboms installer-ci-nightly-rescan installer-ci-nightly-verdict].freeze

  def jobs_for(pipeline) = job_names.select { |name| runs?(name, pipeline) }.sort

  def test_the_nightly_schedule_runs_only_the_rescan_of_the_latest_release
    assert_equal NIGHTLY_JOBS.sort, jobs_for(NIGHTLY)
  end

  def test_push_and_tag_pipelines_keep_their_jobs_and_never_rescan
    assert_equal %w[installer-ci-image-sboms installer-ci-installation-sbom installer-ci-plan], jobs_for(PUSH)
    assert_equal %w[installer-ci-image-sboms installer-ci-installation-sbom installer-ci-plan installer-ci-release],
                 jobs_for(TAG)
  end

  def test_the_rescan_runs_the_pinned_trivy_and_keeps_its_reports_even_when_red
    rescan = job("installer-ci-nightly-rescan")

    assert_equal "$ATOM_CI_TRIVY_IMAGE", rescan.dig("image", "name")
    assert_equal ["installer-ci-nightly-sboms"], rescan["needs"]
    script = rescan["script"].join("\n")
    assert_includes script, "trivy sbom"
    assert_includes script, "--scanners vuln"
    assert_includes script, "security-reports/"
    assert_equal "always", rescan.dig("artifacts", "when")
    assert_equal ["security-reports/"], rescan.dig("artifacts", "paths")
  end

  def test_the_verdict_judges_the_reports_of_the_rescan
    verdict = job("installer-ci-nightly-verdict")

    assert_equal ["installer-ci-nightly-sboms", "installer-ci-nightly-rescan"], verdict["needs"]
    script = verdict["script"].join("\n")
    assert_includes script, "installation-rescan verdict"
    assert_includes script, "--reports security-reports"
  end

  # Runs installer-ci-plan's script with a fake ci/bin/installation-sbom that prints its arguments.
  def plan_arguments(variables)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, ".atom-ci/ci/bin")
      FileUtils.mkdir_p(bin)
      File.write(File.join(bin, "installation-sbom"), "#!/usr/bin/env bash\nprintf '<%s>' \"$@\"\n")
      File.chmod(0o755, File.join(bin, "installation-sbom"))
      env = template.fetch("variables").merge(variables)
      out, status = Open3.capture2e(env, "sh", "-e", "-c", job("installer-ci-plan").fetch("script").join("\n"), chdir: dir)
      assert status.success?, out
      out
    end
  end

  def test_the_plan_reads_compose_and_env_files_or_the_stacks_when_an_installer_names_them
    assert_equal "<plan><--compose><docker-compose.yml><--env-files><sites/*.env><--out><installation>",
                 plan_arguments("INSTALLER_ENV_FILES" => "sites/*.env")

    stacks = "a/docker-compose.yml=a/.env;proxy/docker-compose.yml="
    assert_equal "<plan><--stacks><#{stacks}><--out><installation>", plan_arguments("INSTALLER_STACKS" => stacks)
  end

end
