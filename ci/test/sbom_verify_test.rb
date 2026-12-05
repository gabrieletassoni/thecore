# frozen_string_literal: true

# Tests ci/bin/sbom-verify, the publish gate on the SBOM job's output (ADR 0016), for a host app:
# no gemspec, the app named by ATOM_CI_SBOM_APP_NAME and versioned by its `version` file.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"
require "digest"

class SbomVerifyTest < Minitest::Test
  GATE = File.expand_path("../bin/sbom-verify", __dir__)

  def setup
    @dir = Dir.mktmpdir
    File.write(File.join(@dir, "version"), "3.23.85\n")
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write_sbom(file, version)
    FileUtils.mkdir_p(File.join(@dir, "sbom"))
    path = File.join(@dir, "sbom", file)
    File.write(path, JSON.generate("bomFormat" => "CycloneDX",
                                   "metadata" => { "component" => { "name" => "mytask-imas", "version" => version } }))
    File.write("#{path}.sha256", "#{Digest::SHA256.file(path).hexdigest}  #{file}\n")
  end

  def run_gate(env = { "ATOM_CI_SBOM_APP_NAME" => "mytask-imas" })
    out, status = Open3.capture2e(env, GATE, chdir: @dir)
    [out, status.exitstatus]
  end

  def test_a_host_app_publishes_with_the_sbom_of_its_version_file
    write_sbom("mytask-imas-3.23.85.cdx.json", "3.23.85")
    out, code = run_gate

    assert_equal 0, code, out
    assert_equal "sbom/mytask-imas-3.23.85.cdx.json", out.strip
  end

  def test_a_host_app_without_the_sbom_of_its_version_is_blocked
    write_sbom("mytask-imas-3.23.84.cdx.json", "3.23.84")
    out, code = run_gate

    assert_equal 1, code, out
    assert_includes out, "publishing blocked"
  end

  def test_the_version_file_can_be_named
    File.write(File.join(@dir, "VERSION.txt"), "4.0.0")
    write_sbom("mytask-imas-4.0.0.cdx.json", "4.0.0")
    out, code = run_gate("ATOM_CI_SBOM_APP_NAME" => "mytask-imas", "ATOM_CI_SBOM_APP_VERSION_FILE" => "VERSION.txt")

    assert_equal 0, code, out
  end

  def test_without_a_gemspec_or_an_app_name_publishing_is_blocked
    write_sbom("mytask-imas-3.23.85.cdx.json", "3.23.85")
    out, code = run_gate({})

    assert_equal 1, code, out
    assert_includes out, "gemspec"
  end
end
