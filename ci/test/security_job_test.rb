# frozen_string_literal: true

# Tests ci/bin/security, the job both CIs run, as a command line: the CI moment comes from the
# environment, `bundle`, `gem`, brakeman and bundle-audit are fakes that behave like the pinned
# tools (brakeman 8.1.1 picks each `-o` file's format from its extension, text for anything else;
# bundle-audit 0.9.3 writes `--format json` to its `--output` file). What is checked: the Security
# reports (each tool's native JSON in security-reports/) at release and nightly, nothing new at
# push, and the job's exit status unchanged (thecore#53).
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class SecurityJobTest < Minitest::Test
  JOB = File.expand_path("../bin/security", __dir__)

  FAKE_BRAKEMAN = <<~'SH'
    #!/usr/bin/env bash
    # Fake brakeman: one report per -o, JSON for *.json, text otherwise; exit FAKE_BRAKEMAN_EXIT.
    outputs=()
    while [ $# -gt 0 ]; do
      case "$1" in
        -o) outputs+=("$2"); shift 2 ;;
        *) shift ;;
      esac
    done
    [ ${#outputs[@]} -eq 0 ] && outputs=(/dev/stdout)
    for o in "${outputs[@]}"; do
      case "$o" in
        *.json) mkdir -p "$(dirname "$o")"; echo '{"scan_info":{"brakeman_version":"8.1.1"},"warnings":[],"errors":[]}' > "$o" ;;
        *) echo "== Brakeman Report ==" > "$o" ;;
      esac
    done
    exit "${FAKE_BRAKEMAN_EXIT:-0}"
  SH

  FAKE_BUNDLE_AUDIT = <<~'SH'
    #!/usr/bin/env bash
    # Fake bundle-audit check: text on stdout, or --format json into --output; exit FAKE_AUDIT_EXIT.
    format=text output=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --format|-F) format="$2"; shift 2 ;;
        --output|-o) output="$2"; shift 2 ;;
        *) shift ;;
      esac
    done
    if [ "$format" = json ]; then
      echo '{"version":"0.9.3","created_at":"2026-12-19","results":[]}' > "$output"
    else
      echo "No vulnerabilities found"
    fi
    exit "${FAKE_AUDIT_EXIT:-0}"
  SH

  def setup
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    %w[bundle gem].each { |tool| executable(File.join(@bin, tool), "#!/usr/bin/env bash\nexit 0\n") }
    tools = File.join(@dir, ".atom-ci/security-gems/bin")
    executable(File.join(tools, "brakeman"), FAKE_BRAKEMAN)
    executable(File.join(tools, "bundle-audit"), FAKE_BUNDLE_AUDIT)
    FileUtils.mkdir_p(File.join(@dir, "app"))
  end

  def teardown
    FileUtils.remove_entry(@dir)
    FileUtils.remove_entry(@bin)
  end

  def executable(path, body)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, body)
    File.chmod(0o755, path)
  end

  MOMENTS = {
    "push" => { "GITHUB_EVENT_NAME" => "push", "GITHUB_REF" => "refs/heads/feature" },
    "release" => { "GITHUB_EVENT_NAME" => "push", "GITHUB_REF" => "refs/heads/release/3" },
    "nightly" => { "GITHUB_EVENT_NAME" => "schedule", "GITHUB_REF" => "refs/heads/release/3" }
  }.freeze

  def run_job(moment, brakeman: 0, audit: 0)
    env = MOMENTS.fetch(moment).merge(
      "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "GITHUB_ACTIONS" => "true", "GITLAB_CI" => nil,
      "GITHUB_STEP_SUMMARY" => nil, "FAKE_BRAKEMAN_EXIT" => brakeman.to_s, "FAKE_AUDIT_EXIT" => audit.to_s
    )
    out, status = Open3.capture2e(env, JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def report(name) = File.join(@dir, "security-reports", name)

  def test_release_writes_the_native_json_of_each_tool_and_keeps_the_log
    out, code = run_job("release")

    assert_equal 0, code, out
    assert_equal "8.1.1", JSON.parse(File.read(report("brakeman.json"))).dig("scan_info", "brakeman_version")
    assert_equal [], JSON.parse(File.read(report("bundler-audit.json"))).fetch("results")
    assert_includes out, "== Brakeman Report =="
    assert_includes out, "No vulnerabilities found"
  end

  def test_findings_still_block_at_release_and_nightly_with_their_reports_written
    %w[release nightly].each do |moment|
      out, code = run_job(moment, brakeman: 3, audit: 1)

      assert_equal 1, code, "#{moment}: #{out}"
      assert File.size?(report("brakeman.json")), moment
      assert File.size?(report("bundler-audit.json")), moment
    end
  end

  def test_push_writes_no_reports_and_bundler_audit_only_reports
    out, code = run_job("push", audit: 1)

    assert_equal 0, code, out
    refute File.exist?(File.join(@dir, "security-reports")), out
  end

  def test_without_app_only_bundler_audit_writes_a_report
    FileUtils.rm_rf(File.join(@dir, "app"))
    out, code = run_job("nightly")

    assert_equal 0, code, out
    assert_equal ["bundler-audit.json"], Dir.children(File.join(@dir, "security-reports"))
  end
end
