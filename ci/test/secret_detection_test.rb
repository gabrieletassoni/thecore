# frozen_string_literal: true

# Tests the blocking secret_detection job of the two GitLab templates (private ticket 7825) as the runner runs
# it: its `script` in a POSIX sh, as in the analyzer's image (Alpine: no bash, jq or ruby), with a
# fake /analyzer that writes the report the real one writes (secrets 7.44.1) and exits 0 whatever it
# finds, as on GitLab CE.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "yaml"

class SecretDetectionTest < Minitest::Test
  TEMPLATES = %w[atom-ci.yml host-security.yml].freeze
  VALUE = "not-a-real-token-1234"
  FINDING = { "category" => "secret_detection", "name" => "GitLab personal access token",
              "raw_source_code_extract" => VALUE, "location" => { "file" => "config/app.yml", "start_line" => 3 } }.freeze

  def job(template, name = "secret_detection")
    YAML.safe_load(File.read(File.expand_path("../gitlab/#{template}", __dir__))).fetch(name)
  end

  # Runs the job's script; report: the analyzer's JSON, nil when it writes none.
  def scan(template, report, analyzer_exit: 0, tag: nil)
    Dir.mktmpdir do |dir|
      File.write("#{dir}/report", report) if report
      File.write("#{dir}/analyzer", "#!/bin/sh\n[ \"$1\" = run ] || exit 9\n[ ! -f report ] || cp report gl-secret-detection-report.json\nexit #{analyzer_exit}\n")
      File.chmod(0o755, "#{dir}/analyzer")
      script = job(template).fetch("script").join("\n").gsub("/analyzer", "#{dir}/analyzer")
      out, status = Open3.capture2e({ "CI_COMMIT_TAG" => tag }, "sh", "-e", "-c", script, chdir: dir)
      return [out, status.exitstatus]
    end
  end

  def test_the_two_templates_run_the_same_script
    assert_equal(*TEMPLATES.map { |template| job(template)["script"] })
  end

  TEMPLATES.each do |template|
    name = template.delete_suffix(".yml").tr("-", "_")

    define_method("test_#{name}_no_finding_is_green") do
      ['{"version":"15.2.1","vulnerabilities":[]}', JSON.pretty_generate("vulnerabilities" => [], "scan" => {})].each do |report|
        out, code = scan(template, report)

        assert_equal 0, code, out
      end
    end

    define_method("test_#{name}_a_finding_is_red_and_its_value_is_not_printed") do
      [JSON.generate("vulnerabilities" => [FINDING]), JSON.pretty_generate("vulnerabilities" => [FINDING])].each do |report|
        out, code = scan(template, report)

        assert_equal 1, code, out
        assert_includes out, "atom-ci-security-summary"
        refute_includes out, VALUE
      end
    end

    define_method("test_#{name}_no_report_is_red") do
      out, code = scan(template, nil)

      assert_equal 1, code, out
      assert_includes out, "nothing was checked"
    end

    define_method("test_#{name}_a_failed_scanner_is_red") do
      _, code = scan(template, '{"vulnerabilities":[]}', analyzer_exit: 3)

      refute_equal 0, code
    end

    # A red secret_detection must not skip the job its message sends to; on a tag, where it does, the
    # message says where else to look.
    define_method("test_#{name}_the_summary_runs_after_a_red_scan") do
      assert_equal [{ "if" => "$CI_COMMIT_TAG", "when" => "never" }, { "if" => "$CI_COMMIT_BRANCH", "when" => "always" }],
                   job(template, "atom-ci-security-summary")["rules"].last(2)
      finding = JSON.generate("vulnerabilities" => [FINDING])

      assert_includes scan(template, finding, tag: "3.4.0-rc.1").first, "this job's artifact gl-secret-detection-report.json"
      refute_includes scan(template, finding).first, "artifact"
    end

    define_method("test_#{name}_blocks_and_keeps_its_report_when_red") do
      assert_equal false, job(template)["allow_failure"]
      assert_equal "always", job(template).dig("artifacts", "when")
    end
  end
end
