# frozen_string_literal: true

# Tests ci/scripts/security_summary.rb as a command line: GitLab SAST / Secret Detection JSON
# reports in, the findings listed and exit 1 when there are any or a report is missing.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"

class SecuritySummaryTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/security_summary.rb", __dir__)

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def report(name, vulnerabilities)
    path = File.join(@dir, name)
    File.write(path, JSON.generate("version" => "15.0.0", "vulnerabilities" => vulnerabilities))
    path
  end

  def summary(*paths)
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, *paths)
    [out, status.exitstatus]
  end

  def test_reports_without_findings_pass
    out, code = summary(report("gl-sast-report.json", []), report("gl-secret-detection-report.json", []))

    assert_equal 0, code, out
    assert_match(/0 findings\z/, out.strip)
  end

  def test_a_finding_is_listed_with_its_location_and_fails
    finding = { "severity" => "High", "name" => "SQL injection",
                "location" => { "file" => "app/models/x.rb", "start_line" => 12 } }
    out, code = summary(report("gl-sast-report.json", [finding]))

    assert_equal 1, code, out
    assert_match(%r{High\tSQL injection\tapp/models/x\.rb:12}, out)
  end

  def test_a_missing_report_fails
    out, code = summary(File.join(@dir, "gl-sast-report.json"))

    assert_equal 1, code, out
    assert_match(/gl-sast-report\.json: missing/, out)
  end
end
