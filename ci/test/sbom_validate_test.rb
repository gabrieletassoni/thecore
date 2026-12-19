# frozen_string_literal: true

# Tests ci/bin/sbom-validate: CycloneDX JSON 1.7 schema validation (the schemas vendored in
# ci/schemas/cyclonedx-1.7) of the Installation SBOM and the image SBOMs it links (ADR 0016).
# Needs the json_schemer gem at ATOM_CI_JSON_SCHEMER_VERSION (ci/versions.yml).
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require_relative "../scripts/installation_sbom"

class SbomValidateTest < Minitest::Test
  VALIDATE = File.expand_path("../bin/sbom-validate", __dir__)
  FIXTURES = File.expand_path("fixtures/installation", __dir__)

  def validate(*files)
    out, status = Open3.capture2e(VALIDATE, *files)
    [out, status.exitstatus]
  end

  def test_trivy_image_sboms_are_valid
    out, code = validate(File.join(FIXTURES, "trivy-redis.cdx.json"), File.join(FIXTURES, "published/image-backend-3.9.5.cdx.json"))

    assert_equal 0, code, out
    assert_match(/trivy-redis.cdx.json: valid CycloneDX 1.7/, out)
  end

  def test_an_installation_sbom_written_by_the_line_is_valid
    Dir.mktmpdir do |dir|
      sbom = File.join(dir, "sbom")
      FileUtils.mkdir_p(sbom)
      File.write(File.join(dir, "plan.json"), JSON.generate([{ "ref" => "redis:7.4-bookworm", "services" => ["cache"],
                                                               "sites" => ["north"],
                                                               "sbom" => { "source" => "generated", "path" => "sbom/image-redis-7.4-bookworm.cdx.json" } }]))
      FileUtils.cp(File.join(FIXTURES, "trivy-redis.cdx.json"), File.join(sbom, "image-redis-7.4-bookworm.cdx.json"))
      path = InstallationSbom::Writer.new(name: "installer", version: "1.0.0", plan_dir: dir, sbom_dir: sbom,
                                          packages_url: "https://gitlab.example.com/api/v4/projects/1/packages/generic/sbom/1.0.0").write

      out, code = validate(path)

      assert_equal 0, code, out
    end
  end

  def test_an_invalid_sbom_fails_naming_the_file_and_what_is_wrong
    out, code = validate(File.join(FIXTURES, "trivy-redis.cdx.json"), File.join(FIXTURES, "invalid.cdx.json"))

    assert_equal 1, code
    assert_match(%r{invalid.cdx.json: /serialNumber}, out)
    assert_match(%r{invalid.cdx.json: /components/0/hashes/0/alg}, out)
  end

  def test_a_file_that_is_not_json_fails
    Dir.mktmpdir do |dir|
      bad = File.join(dir, "bad.cdx.json")
      File.write(bad, "{")

      out, code = validate(bad)

      assert_equal 1, code
      assert_match(/bad.cdx.json: not JSON/, out)
    end
  end

  def test_no_file_is_a_usage_error
    _out, code = validate

    assert_equal 2, code
  end
end
