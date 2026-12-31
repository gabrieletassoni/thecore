# frozen_string_literal: true

# Tests ci/gitlab/host-security.yml, the line's security jobs sized for a host app (private ticket 7553,
# thecore#50 story 20): what a host's .gitlab-ci.yml gets by including it. The jobs are read as
# GitLab reads them (YAML, `!reference` kept as its target list) and the line fetch is run as a
# shell with a fake `git`, so the ref the host's jobs fetch is checked without the network.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

class HostSecurityTemplateTest < Minitest::Test
  TEMPLATE = File.expand_path("../gitlab/host-security.yml", __dir__)

  def template = YAML.safe_load(File.read(TEMPLATE))

  def jobs = template.reject { |name, body| name.start_with?(".") || !body.is_a?(Hash) || name == "include" }

  # A job as GitLab sees it: its `extends` chain merged in (hashes deep, other keys replaced).
  def job(name)
    body = template.fetch(name)
    Array(body["extends"]).map { |parent| job(parent) }.reduce({}) { |acc, h| deep_merge(acc, h) }
                          .then { |base| deep_merge(base, body.except("extends")) }
  end

  def deep_merge(a, b) = a.merge(b) { |_k, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }

  # The commands GitLab runs before a line job's script, `!reference` entries resolved.
  def before_script(name)
    resolve(job(name).fetch("before_script"))
  end

  def resolve(list)
    list.flat_map do |entry|
      next [entry] unless reference?(entry)

      resolve(Array(template.fetch(entry[0]).fetch(entry[1])))
    end
  end

  # Runs the job's before_script in a host checkout whose .gitlab-ci.yml is `caller`, with a fake
  # git that logs its arguments; returns [log of git calls, output, exit status].
  def fetch_line(job, caller)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      Dir.mkdir(bin)
      log = File.join(dir, "git.log")
      File.write(File.join(bin, "git"), "#!/usr/bin/env bash\necho \"$*\" >> #{log}\n")
      File.chmod(0o755, File.join(bin, "git"))
      File.write(File.join(dir, ".gitlab-ci.yml"), caller)
      env = { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "CI_CONFIG_PATH" => nil }
      out, status = Open3.capture2e(env, "bash", "-e", "-c", before_script(job).join("\n"), chdir: dir)
      [File.exist?(log) ? File.read(log) : "", out, status.exitstatus]
    end
  end

  HOST_CALLER = <<~YAML
    include:
      - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
      - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3-wip-7553/ci/gitlab/host-security.yml
  YAML

  def test_the_security_job_fetches_the_line_at_the_ref_of_the_host_security_include
    log, out, code = fetch_line("atom-ci-security", HOST_CALLER)

    assert_equal 0, code, out
    assert_includes log, "fetch --quiet --depth 1 https://github.com/gabrieletassoni/thecore.git atom-ci/v3-wip-7553"
  end

  def test_a_host_without_the_include_fails_before_fetching
    log, out, code = fetch_line("atom-ci-security", "include:\n  - remote: https://example.com/other.yml\n")

    refute_equal 0, code
    assert_includes out, "ci/gitlab/host-security.yml"
    refute_includes log, "fetch"
  end

  def rules(name)
    value = job(name).fetch("rules")
    reference?(value) ? template.fetch(value[0]).fetch(value[1]) : value
  end

  def reference?(value) = value.is_a?(Array) && value.size == 2 && value.all?(String) && value[0].start_with?(".")

  # The checks wait only for a release candidate's validation; the jobs of each pipeline, tags
  # included: ci/test/host_release_template_test.rb.
  VALIDATION = [{ "job" => "atom-ci-release-tag", "optional" => true }].freeze

  # A host runs it before its build stage (the image), so a blocking finding stops the image.
  def test_the_security_job_runs_the_line_check_before_the_image_and_keeps_its_reports
    security = job("atom-ci-security")

    assert_equal [".atom-ci/ci/bin/security"], security["script"]
    assert_equal "test", security["stage"]
    assert_equal VALIDATION, security["needs"]
    refute security.fetch("allow_failure", false)
    assert_equal "always", security.dig("artifacts", "when")
    assert_equal ["security-reports/"], security.dig("artifacts", "paths")
  end

  # secret_detection's gate: ci/test/secret_detection_test.rb.
  def test_sast_reports_only_secret_detection_blocks_and_both_skip_host_build_output
    { "semgrep-sast" => true, "secret_detection" => false }.each do |name, allow_failure|
      scanner = job(name)

      assert_equal ["test", VALIDATION, allow_failure], [scanner["stage"], scanner["needs"], scanner["allow_failure"]], name
    end
    sast_excluded = job("semgrep-sast").dig("variables", "SAST_EXCLUDED_PATHS").split(/,\s*/)
    secrets_excluded = job("secret_detection").dig("variables", "SECRET_DETECTION_EXCLUDED_PATHS").split(/,\s*/)

    assert_empty %w[public/assets vendor .atom-ci tmp] - sast_excluded
    assert_empty %w[vendor/bundle .atom-ci] - secrets_excluded
  end

  def test_the_summary_lists_template_findings_without_blocking
    summary = job("atom-ci-security-summary")

    assert_equal ["ruby .atom-ci/ci/scripts/security_summary.rb gl-sast-report.json gl-secret-detection-report.json"],
                 summary["script"]
    assert summary["allow_failure"]
    assert_equal "test", summary["stage"]
    assert_equal [{ "job" => "semgrep-sast", "optional" => true }, { "job" => "secret_detection", "optional" => true }],
                 summary["needs"]
  end

  # .post exists in every pipeline and comes after every host stage, so it can need the host's own
  # licences job wherever the host puts it.
  def test_the_nightly_keeps_the_full_set_of_security_reports_even_when_a_check_is_red
    nightly = job("atom-ci-nightly-security-reports")

    assert_equal [{ "if" => "$CI_COMMIT_TAG", "when" => "never" },
                  { "if" => '$CI_PIPELINE_SOURCE == "schedule" && $CI_COMMIT_BRANCH', "when" => "always" }],
                 rules("atom-ci-nightly-security-reports")
    assert_equal ".post", nightly["stage"]
    assert_equal [".atom-ci/ci/bin/security-reports"], nightly["script"]
    assert_includes nightly["needs"], "atom-ci-security"
    assert_includes nightly["needs"], { "job" => "licences", "optional" => true }
    assert_equal ["security-reports/"], nightly.dig("artifacts", "paths")
    assert_equal "always", nightly.dig("artifacts", "when")
  end

  # A host keeps its own lint, tests, SBOM, licences, build and release: the template adds only
  # security jobs, in stages every host has.
  def test_the_template_adds_only_security_jobs
    assert_equal %w[atom-ci-conformance atom-ci-nightly-security-reports atom-ci-pins atom-ci-practices atom-ci-security atom-ci-security-summary secret_detection semgrep-sast],
                 jobs.keys.sort
    assert_empty(jobs.keys.map { |name| job(name)["stage"] } - ["test", ".post"])
    refute_includes template.keys, "stages"
  end
end
