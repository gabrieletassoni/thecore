# frozen_string_literal: true

# Tests the two callers' entry points of a host app's test job (thecore#55): the GitLab template
# ci/gitlab/host-test.yml and the reusable GitHub workflow .github/workflows/host-test.yml. Both
# are read as their platform reads them; the GitLab line fetch runs as a shell with a fake `git`,
# so the ref the job fetches is checked without the network.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"

class HostTestGitlabTemplateTest < Minitest::Test
  TEMPLATE = File.expand_path("../gitlab/host-test.yml", __dir__)

  def template = YAML.safe_load_file(TEMPLATE)

  def job(name)
    body = template.fetch(name)
    Array(body["extends"]).map { |parent| job(parent) }.reduce({}) { |acc, h| deep_merge(acc, h) }
                          .then { |base| deep_merge(base, body.except("extends")) }
  end

  def deep_merge(a, b) = a.merge(b) { |_k, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }

  def fetch_line(caller)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, "bin")
      Dir.mkdir(bin)
      log = File.join(dir, "git.log")
      File.write(File.join(bin, "git"), "#!/usr/bin/env bash\necho \"$*\" >> #{log}\n")
      File.chmod(0o755, File.join(bin, "git"))
      File.write(File.join(dir, ".gitlab-ci.yml"), caller)
      env = { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "CI_CONFIG_PATH" => nil }
      out, status = Open3.capture2e(env, "bash", "-e", "-c", job("atom-ci-host-test").fetch("before_script").join("\n"), chdir: dir)
      [File.exist?(log) ? File.read(log) : "", out, status.exitstatus]
    end
  end

  def test_the_job_fetches_the_line_at_the_ref_of_the_host_test_include
    log, out, code = fetch_line(<<~YAML)
      include:
        - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
        - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-security.yml
        - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3-wip-55/ci/gitlab/host-test.yml
    YAML

    assert_equal 0, code, out
    assert_includes log, "fetch --quiet --depth 1 https://github.com/gabrieletassoni/thecore.git atom-ci/v3-wip-55"
  end

  def test_a_host_without_the_include_fails_before_fetching
    log, out, code = fetch_line("include:\n  - remote: https://example.com/other.yml\n")

    refute_equal 0, code
    assert_includes out, "ci/gitlab/host-test.yml"
    refute_includes log, "fetch"
  end

  # Blocking, before the image (stage test), on every branch pipeline, with the line's Postgres.
  def test_the_job_runs_the_host_test_blocking_on_postgres_and_keeps_its_reports
    test = job("atom-ci-host-test")

    assert_equal [".atom-ci/ci/bin/host-test"], test["script"]
    assert_equal ["test", []], test.values_at("stage", "needs")
    refute test.fetch("allow_failure", false)
    assert_equal({ "if" => "$CI_COMMIT_TAG", "when" => "never" }, test["rules"].first)
    assert_equal "$ATOM_CI_POSTGRES_IMAGE", test.fetch("services").first.fetch("name")
    assert_equal %w[db test], test["variables"].values_at("PGHOST", "RAILS_ENV")
    assert_equal "/^Line coverage: (\\d+\\.\\d+)%/", test["coverage"]
    assert_equal ["tmp/junit/", "coverage/"], test.dig("artifacts", "paths")
    assert_equal "always", test.dig("artifacts", "when")
  end

  # Included next to host-security.yml: its hidden keys must not override that file's.
  def test_the_template_shares_no_key_with_host_security
    host_security = YAML.safe_load_file(File.expand_path("../gitlab/host-security.yml", __dir__))

    assert_empty template.keys & host_security.keys
    refute_includes template.keys, "stages"
  end
end

class HostTestGithubWorkflowTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/host-test.yml", __dir__)

  def workflow = YAML.safe_load_file(WORKFLOW)

  def test_it_is_a_reusable_workflow
    assert workflow.fetch(true).key?("workflow_call") # YAML reads the `on:` key as true
  end

  def test_the_line_ref_is_read_from_the_callers_host_test_line
    step = workflow.dig("jobs", "versions", "steps").find { |s| s["id"] == "ref" }

    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "ci.yml"),
                 "jobs:\n  test:\n    uses: gabrieletassoni/thecore/.github/workflows/host-test.yml@atom-ci/v3-wip-55\n")
      output = File.join(dir, "out")
      env = { "CALLER" => "me/app/ci.yml@refs/heads/release/3", "REPOSITORY" => "me/app", "GITHUB_OUTPUT" => output }
      out, status = Open3.capture2e(env, "bash", "-e", "-c", step.fetch("run"), chdir: dir)

      assert status.success?, out
      assert_equal "line-ref=atom-ci/v3-wip-55\n", File.read(output)
    end
  end

  def test_the_test_job_runs_the_host_test_on_postgres_with_the_floor_base
    test = workflow.dig("jobs", "test")
    runs = test.fetch("steps").map { |s| s["run"] }

    assert_includes runs, ".atom-ci/ci/bin/host-test"
    assert_equal "${{ needs.versions.outputs.postgres-image }}", test.dig("services", "postgres", "image")
    assert_equal "${{ github.event.pull_request.base.sha }}", test.dig("env", "ATOM_CI_FLOOR_BASE")
    assert_equal "${{ github.event.before }}", test.dig("env", "ATOM_CI_BEFORE_SHA")
    assert_equal "${{ github.event.repository.default_branch }}", test.dig("env", "ATOM_CI_DEFAULT_BRANCH")
    refute test.key?("continue-on-error")
  end
end
