# frozen_string_literal: true

# Tests ci/bin/security-reports, run by the publish job on both CIs before the reports are kept:
# the security job's security-reports/ gains the other check results of the same pipeline (the
# licence report; on GitLab the SAST and Secret Detection reports), each in its own format.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"

class SecurityReportsTest < Minitest::Test
  JOB = File.expand_path("../bin/security-reports", __dir__)

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write(path, body)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), body)
  end

  def run_job
    out, status = Open3.capture2e(JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def reports = Dir.children(File.join(@dir, "security-reports")).sort

  def test_every_check_of_the_pipeline_joins_the_security_reports
    write("security-reports/brakeman.json", "{}")
    write("security-reports/bundler-audit.json", "{}")
    write("licences/report.txt", "Licence gate: blocking\n")
    write("gl-sast-report.json", '{"vulnerabilities":[]}')
    write("gl-secret-detection-report.json", '{"vulnerabilities":[]}')
    out, code = run_job

    assert_equal 0, code, out
    assert_equal %w[brakeman.json bundler-audit.json gl-sast-report.json gl-secret-detection-report.json licences.txt], reports
    assert_equal "Licence gate: blocking\n", File.read(File.join(@dir, "security-reports/licences.txt"))
  end

  def test_checks_that_did_not_run_are_left_out
    write("security-reports/bundler-audit.json", "{}")
    write("licences/report.txt", "Licence gate: report-only\n")
    out, code = run_job

    assert_equal 0, code, out
    assert_equal %w[bundler-audit.json licences.txt], reports
    assert_includes out, "licences.txt"
  end

  def test_nothing_to_keep_creates_an_empty_directory
    out, code = run_job

    assert_equal 0, code, out
    assert_empty reports
  end
end
