# frozen_string_literal: true

# Tests ci/bin/licences, the job both CIs run: the report-only / blocking switch
# (ATOM_CI_LICENCE_GATE), the repo's .licence-exceptions.yml, and the SBOM job's sbom/ dir as input.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class LicencesJobTest < Minitest::Test
  JOB = File.expand_path("../bin/licences", __dir__)

  def setup
    @dir = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, "sbom"))
    write_sbom("net-ping" => "Artistic-2.0")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write_sbom(licences)
    components = licences.map do |name, id|
      { "name" => name, "version" => "1.0.0", "scope" => "required", "purl" => "pkg:gem/#{name}@1.0.0",
        "licenses" => [{ "license" => { "id" => id } }] }
    end
    File.write(File.join(@dir, "sbom", "demo_atom-0.1.0.cdx.json"), JSON.generate(
      "metadata" => { "component" => { "name" => "demo_atom", "version" => "0.1.0",
                                       "licenses" => [{ "license" => { "id" => "MIT" } }] } },
      "components" => components
    ))
  end

  def run_job(gate = nil)
    env = { "ATOM_CI_LICENCE_GATE" => gate, "GITHUB_STEP_SUMMARY" => nil }
    out, status = Open3.capture2e(env, JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def test_by_default_violations_are_reported_and_the_job_stays_green
    out, code = run_job

    assert_equal 0, code, out
    assert_match(/^VIOLATION .*net-ping/, out)
    assert_includes File.read(File.join(@dir, "licences", "report.txt")), "net-ping"
  end

  def test_blocking_fails_the_job_on_a_violation
    out, code = run_job("blocking")

    assert_equal 1, code, out
  end

  def test_blocking_passes_when_there_is_no_violation
    write_sbom("rack" => "MIT")
    out, code = run_job("blocking")

    assert_equal 0, code, out
  end

  def test_the_repo_exceptions_file_is_applied
    File.write(File.join(@dir, ".licence-exceptions.yml"), <<~YAML)
      exceptions:
        - gem: net-ping
          note: Unused, removal tracked.
    YAML
    out, code = run_job("blocking")

    assert_equal 0, code, out
    assert_includes out, "Unused, removal tracked."
  end

  def test_an_unknown_gate_mode_is_refused
    _out, code = run_job("maybe")

    assert_equal 2, code
  end

  def test_without_the_sbom_job_output_it_fails
    FileUtils.rm_rf(File.join(@dir, "sbom"))
    _out, code = run_job

    assert_equal 1, code
  end
end
