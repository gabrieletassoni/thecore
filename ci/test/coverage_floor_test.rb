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

  # Host apps (thecore#55): the floor is required and is never lowered against the base commit's.
  def base(text)
    path = File.join(@dir, "base-floor.yml")
    File.write(path, text)
    path
  end

  def test_a_required_floor_that_is_missing_fails_with_the_values_to_commit
    out, code = run_check("--required", last_run("line" => 72.456, "branch" => 51.0), File.join(@dir, "missing.yml"))

    assert_equal 1, code, out
    assert_includes out, "No coverage floor in"
    assert_includes out, "line: 72.45\nbranch: 51.0\n"
  end

  def test_a_required_floor_that_is_present_gates_as_usual
    out, code = run_check("--required", last_run("line" => 80.0, "branch" => 60.0), floor("line: 80\nbranch: 60\n"))

    assert_equal 0, code, out
    assert_includes out, "Line coverage: 80.00% (floor 80.00%)"
  end

  def test_a_required_floor_must_name_both_metrics
    out, code = run_check("--required", last_run("line" => 80.0, "branch" => 60.0), floor("line: 80\n"))

    assert_equal 1, code, out
    assert_includes out, "No branch floor in"
    assert_includes out, "\nbranch: 60.0\n"
    refute_includes out, "\nline: "
  end

  def test_a_floor_lowered_from_the_base_fails_naming_the_metric
    out, code = run_check("--base", base("line: 80\nbranch: 60\n"),
                          last_run("line" => 90.0, "branch" => 90.0), floor("line: 79.5\nbranch: 60\n"))

    assert_equal 1, code, out
    assert_includes out, "Line floor lowered from 80.00% to 79.50%: a floor is only raised"
    refute_includes out, "Branch floor lowered"
  end

  def test_a_floor_dropped_from_the_file_counts_as_lowered
    out, code = run_check("--base", base("line: 80\nbranch: 60\n"),
                          last_run("line" => 90.0, "branch" => 90.0), floor("line: 80\n"))

    assert_equal 1, code, out
    assert_includes out, "Branch floor lowered from 60.00% to none"
  end

  def test_a_floor_file_deleted_counts_as_lowered
    out, code = run_check("--base", base("line: 80\nbranch: 60\n"),
                          last_run("line" => 90.0, "branch" => 90.0), File.join(@dir, "missing.yml"))

    assert_equal 1, code, out
    assert_includes out, "Line floor lowered from 80.00% to none"
  end

  def test_a_floor_kept_or_raised_from_the_base_passes
    out, code = run_check("--base", base("line: 80\nbranch: 60\n"),
                          last_run("line" => 90.0, "branch" => 90.0), floor("line: 80\nbranch: 65\n"))

    assert_equal 0, code, out
    refute_includes out, "lowered"
  end

  def test_a_missing_base_floor_is_the_adoption_and_passes
    out, code = run_check("--required", "--base", File.join(@dir, "no-base.yml"),
                          last_run("line" => 90.0, "branch" => 90.0), floor("line: 85\nbranch: 80\n"))

    assert_equal 0, code, out
  end

  def test_below_the_floor_and_lowered_both_reported
    out, code = run_check("--base", base("line: 80\nbranch: 60\n"),
                          last_run("line" => 70.0, "branch" => 90.0), floor("line: 75\nbranch: 60\n"))

    assert_equal 1, code, out
    assert_includes out, "Line coverage: 70.00% is below the floor of 75.00%"
    assert_includes out, "Line floor lowered from 80.00% to 75.00%"
  end

  def test_an_invalid_base_floor_file_fails
    out, code = run_check("--base", base("lines: 80\n"), last_run("line" => 90.0, "branch" => 90.0), floor("line: 80\n"))

    assert_equal 2, code, out
    assert_includes out, "Invalid floor file"
  end

  def test_an_unknown_option_is_a_usage_error
    out, code = run_check("--lower-ok", last_run("line" => 90.0, "branch" => 90.0), floor("line: 80\n"))

    assert_equal 2, code, out
    assert_includes out, "usage"
  end
end
