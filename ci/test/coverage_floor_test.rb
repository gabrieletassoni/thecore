# frozen_string_literal: true

# Tests ci/scripts/coverage_floor.rb as a command line: files in, report and exit code out.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"

class CoverageFloorTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/coverage_floor.rb", __dir__)

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def last_run(result)
    path = File.join(@dir, ".last_run.json")
    File.write(path, JSON.generate("result" => result))
    path
  end

  def floor(text)
    path = File.join(@dir, ".coverage-floor.yml")
    File.write(path, text)
    path
  end

  def run_check(*args)
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, *args)
    [out, status.exitstatus]
  end

  def test_without_a_floor_file_it_reports_coverage_and_passes
    out, code = run_check(last_run("line" => 85.0, "branch" => 60.0), File.join(@dir, "missing.yml"))

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 85.00%"
    assert_includes out, "Branch coverage: 60.00%"
  end

  def test_coverage_below_the_floor_fails_naming_the_metric
    out, code = run_check(last_run("line" => 79.5, "branch" => 60.0), floor("line: 80\nbranch: 50\n"))

    assert_equal 1, code, out
    assert_includes out, "Line coverage: 79.50% is below the floor of 80.00%"
  end

  def test_coverage_at_or_above_the_floor_passes
    out, code = run_check(last_run("line" => 80.0, "branch" => 51.0), floor("line: 80\nbranch: 50.5\n"))

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 80.00% (floor 80.00%)"
    assert_includes out, "Branch coverage: 51.00% (floor 50.50%)"
  end

  def test_missing_coverage_data_fails
    out, code = run_check(File.join(@dir, "none.json"), File.join(@dir, "missing.yml"))

    assert_equal 2, code, out
    assert_includes out, "No coverage data"
  end

  def test_coverage_data_without_branch_coverage_fails
    out, code = run_check(last_run("line" => 90.0), File.join(@dir, "missing.yml"))

    assert_equal 2, code, out
    assert_includes out, "No coverage data"
  end

  def test_a_floor_file_with_an_unknown_key_fails
    out, code = run_check(last_run("line" => 90.0, "branch" => 90.0), floor("lines: 80\n"))

    assert_equal 2, code, out
    assert_includes out, "Invalid floor file"
  end

  def test_a_floor_file_with_a_non_numeric_floor_fails
    out, code = run_check(last_run("line" => 90.0, "branch" => 90.0), floor("line: high\n"))

    assert_equal 2, code, out
    assert_includes out, "Invalid floor file"
  end
end
