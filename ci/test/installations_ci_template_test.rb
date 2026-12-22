# frozen_string_literal: true

# Tests ci/gitlab/installations-ci.yml (an Installer with several Installations, private ticket 7571) as
# GitLab reads it, for the subset of GitLab the template uses: the `installations` input, the
# parallel:matrix instances, rules with matrix variables, 1:1 needs through $[[ matrix.X ]] and
# !reference. Which jobs a push, a tag and the nightly schedule get, and what the script shared by
# every job makes of the Installation and the version.
require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "yaml"

class InstallationsCiTemplateTest < Minitest::Test
  TEMPLATE = File.expand_path("../gitlab/installations-ci.yml", __dir__)
  INSTALLATIONS = %w[initech stark].freeze

  # The template after GitLab's input interpolation: an array input taking a whole value becomes
  # that array, inside a longer string it becomes its JSON.
  def template(installations = INSTALLATIONS)
    header, body = File.read(TEMPLATE).split(/^---\s*$/, 2)
    assert_equal "array", YAML.safe_load(header).dig("spec", "inputs", "installations", "type")
    body = body.gsub(/^(\s*-?\s*\w+: )\$\[\[ inputs\.installations \]\]\s*$/) { "#{Regexp.last_match(1)}#{JSON.generate(installations)}" }
               .gsub("$[[ inputs.installations ]]", JSON.generate(installations).gsub(",", ", "))
    YAML.safe_load(body)
  end

  def doc = @doc ||= template

  def job_names = doc.keys.reject { |k| k.start_with?(".") || %w[stages variables include spec].include?(k) }

  def job(name)
    body = doc.fetch(name)
    Array(body["extends"]).map { |parent| job(parent) }.reduce({}) { |acc, h| deep_merge(acc, h) }
                          .then { |base| deep_merge(base, body.except("extends")) }
  end

  def deep_merge(a, b) = a.merge(b) { |_k, x, y| x.is_a?(Hash) && y.is_a?(Hash) ? deep_merge(x, y) : y }

  # !reference [job, key] reads as its two-string target: resolved here, inside rules and scripts.
  def resolve(value)
    return doc.fetch(value[0]).fetch(value[1]) if value.is_a?(Array) && value.size == 2 && value.all?(String) && value[0].start_with?(".")
    return value.flat_map { |v| (r = resolve(v)).is_a?(Array) && v.is_a?(Array) ? r : [r] } if value.is_a?(Array)

    value
  end

  def script(name) = resolve(job(name).fetch("script")).join("\n")

  # The instances of a job: "name: [value]" for each matrix value, with that variable set.
  def instances(name)
    matrix = job(name).dig("parallel", "matrix")
    return [[name, {}]] unless matrix

    matrix.flat_map do |entry|
      key, values = entry.first
      Array(values).map { |v| ["#{name}: [#{v}]", { key => v }] }
    end
  end

  def runs?(name, pipeline)
    Array(resolve(job(name)["rules"])).each do |rule|
      next unless matches?(rule.fetch("if", "true"), pipeline)

      return rule["when"] != "never"
    end
    false
  end

  def matches?(expression, vars)
    expression.split("&&").all? do |clause|
      clause = clause.strip
      if (m = clause.match(/\A\$(\w+) == "([^"]*)"\z/)) then vars[m[1]] == m[2]
      elsif (m = clause.match(/\A\$(\w+) != "([^"]*)"\z/)) then vars[m[1]] != m[2]
      elsif (m = clause.match(/\A\$(\w+)\z/)) then !vars[m[1]].to_s.empty?
      else raise "unsupported rule expression #{clause}"
      end
    end
  end

  def pipeline_jobs(pipeline)
    job_names.flat_map { |name| instances(name) }
             .select { |instance, vars| runs?(instance.sub(/: \[.*/, ""), pipeline.merge(vars)) }
             .map(&:first).sort
  end

  # The instances a job instance needs, $[[ matrix.X ]] resolved for that instance.
  def needs(instance)
    name, value = instance.match(/\A(.*?)(?:: \[(.*)\])?\z/).captures
    Array(job(name)["needs"]).map do |need|
      next need if need.is_a?(String)

      matrix = need.dig("parallel", "matrix")&.first
      matrix ? "#{need['job']}: [#{matrix.values.first.sub(/\$\[\[ matrix\.\w+ \]\]/, value)}]" : need["job"]
    end
  end

  PUSH = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "main" }.freeze
  TAG = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_TAG" => "initech-v2.0.0" }.freeze
  NIGHTLY = { "CI_PIPELINE_SOURCE" => "schedule", "CI_COMMIT_BRANCH" => "main" }.freeze
  EACH = %w[check plan image-sboms installation-sbom].freeze

  def test_a_push_runs_one_chain_per_installation_and_checks_the_list
    expected = INSTALLATIONS.flat_map { |i| EACH.map { |j| "installations-ci-#{j}: [#{i}]" } } + ["installations-ci-listed"]

    assert_equal expected.sort, pipeline_jobs(PUSH)
  end

  def test_each_chain_needs_only_its_own_installation
    assert_equal ["installations-ci-plan: [stark]"], needs("installations-ci-image-sboms: [stark]")
    assert_equal ["installations-ci-plan: [stark]", "installations-ci-image-sboms: [stark]"],
                 needs("installations-ci-installation-sbom: [stark]")
  end

  def test_a_tag_runs_one_chain_without_matrix_and_releases
    assert_equal %w[installations-ci-listed installations-ci-release installations-ci-tag-check
                    installations-ci-tag-image-sboms installations-ci-tag-installation-sbom installations-ci-tag-plan
                    installations-ci-tag-scan],
                 pipeline_jobs(TAG)
    assert_equal %w[installations-ci-listed installations-ci-tag-check installations-ci-tag-installation-sbom installations-ci-tag-scan],
                 needs("installations-ci-release").sort, "nothing is released past a red check, nor without its reports"
  end

  def test_the_nightly_re_scans_each_installation_and_nothing_else
    expected = INSTALLATIONS.flat_map { |i| %w[nightly-sboms nightly-rescan nightly-verdict].map { |j| "installations-ci-#{j}: [#{i}]" } }

    assert_equal expected.sort, pipeline_jobs(NIGHTLY)
    assert_equal ["installations-ci-nightly-sboms: [initech]", "installations-ci-nightly-rescan: [initech]"],
                 needs("installations-ci-nightly-verdict: [initech]")
  end

  # The Security reports the Nightly watcher reads: the rescan's artifact, kept even when red.
  def test_the_rescan_keeps_its_reports_even_when_red
    rescan = job("installations-ci-nightly-rescan")

    assert_equal "$ATOM_CI_TRIVY_IMAGE", rescan.dig("image", "name")
    assert_equal "always", rescan.dig("artifacts", "when")
    assert_equal ["security-reports/"], rescan.dig("artifacts", "paths")
    assert_includes script("installations-ci-nightly-rescan"), "trivy sbom"
  end

  # Runs a job's script in a scratch folder: ci/bin is replaced by stubs printing their arguments.
  # `after` gets the folder once the script ran (its files are gone with it afterwards).
  def run_script(name, vars = {}, after: nil, **more)
    vars = vars.merge(more)
    Dir.mktmpdir do |dir|
      bin = File.join(dir, ".atom-ci/ci/bin")
      FileUtils.mkdir_p(bin)
      %w[installation-sbom installation-rescan gitlab-release sbom-validate].each do |tool|
        File.write(File.join(bin, tool), "#!/bin/sh\nprintf '%s<%s>' #{tool} \"$*\"; echo\n")
        File.chmod(0o755, File.join(bin, tool))
      end
      File.write(File.join(dir, "gem"), "#!/bin/sh\nexit 0\n")
      File.chmod(0o755, File.join(dir, "gem"))
      INSTALLATIONS.each { |i| FileUtils.mkdir_p(File.join(dir, "installations", i, "deployments")) }
      env = doc.fetch("variables").merge("CI_PROJECT_NAME" => "thecore-installer", "CI_COMMIT_SHORT_SHA" => "abc1234",
                                         "CI_COMMIT_TAG" => nil, "INSTALLATION" => nil,
                                         "ATOM_CI_JSON_SCHEMER_VERSION" => "2.5.0",
                                         "PATH" => "#{dir}:#{ENV.fetch('PATH')}").merge(vars)
      yield dir if block_given?
      Open3.capture2e(env, "sh", "-e", "-c", script(name), chdir: dir).tap { after&.call(dir) }
    end
  end

  def test_the_tag_names_the_installation_and_the_version
    out, status = run_script("installations-ci-tag-plan", "CI_COMMIT_TAG" => "initech-v2.0.0-rc.1")

    assert status.success?, out
    assert_includes out, "installation-sbom<plan --compose docker-compose.yml --env-files installations/initech/deployments/*.env --out installation>"
    out, status = run_script("installations-ci-tag-installation-sbom", "CI_COMMIT_TAG" => "initech-v2.0.0-rc.1")
    assert status.success?, out
    assert_includes out, "installation-sbom<write --name thecore-installer-initech --version 2.0.0-rc.1 --tag initech-v2.0.0-rc.1 --out installation>",
                    "the image SBOMs are linked from the package of the tag"
    out, status = run_script("installations-ci-release", "CI_COMMIT_TAG" => "initech-v2.0.0-rc.1") { |dir| write_reports(dir) }
    assert status.success?, out
    assert_includes out, "--name thecore-installer-initech --version 2.0.0-rc.1 --tag initech-v2.0.0-rc.1"
  end

  # --- the reports of an Installation's Release (private ticket 7589) ------------------------------------

  # What the tag's jobs leave for the release: the check's output, the Trivy scans, the Installer's JUnit.
  def write_reports(dir, skip: nil)
    FileUtils.mkdir_p(File.join(dir, "security-reports"))
    FileUtils.mkdir_p(File.join(dir, "junit"))
    File.write(File.join(dir, "security-reports/check-config.txt"), "OK\n") unless skip == :check
    File.write(File.join(dir, "security-reports/trivy-image-postgres-18.json"), "{}") unless skip == :trivy
    File.write(File.join(dir, "junit/check-config.xml"), "<testsuite/>") unless skip == :junit
  end

  def test_the_release_stores_and_links_the_three_reports_with_their_sha256
    out, status = run_script("installations-ci-release", "CI_COMMIT_TAG" => "initech-v2.0.0") { |dir| write_reports(dir) }

    assert status.success?, out
    %w[store release].each do |command|
      line = out.lines.find { |l| l.start_with?("gitlab-release<#{command} ") }
      assert line, out
      assert_includes line, "--junit-dir junit --security-dir security-reports --report-checksums"
    end
  end

  def test_the_release_refuses_to_go_without_any_of_its_reports
    { check: /check-config\.txt/, trivy: /Trivy/, junit: /JUnit/ }.each do |missing, message|
      out, status = run_script("installations-ci-release", "CI_COMMIT_TAG" => "initech-v2.0.0") { |dir| write_reports(dir, skip: missing) }

      refute status.success?, "#{missing}: #{out}"
      assert_match message, out
      refute_includes out, "gitlab-release<"
    end
  end

  def check(tag, kept = nil)
    run_script("installations-ci-tag-check", { "CI_COMMIT_TAG" => tag, "INSTALLER_CHECK" => "./check-stub", "INSTALLER_CHECK_PACKAGES" => "x" },
               after: ->(dir) { kept&.replace(File.read(File.join(dir, "security-reports/check-config.txt"))) }) do |dir|
      stub(dir, "apk", "exit 0")
      stub(dir, "check-stub", 'echo "AVVISO: checked $1"; [ "$1" = initech ]')
    end
  end

  def test_the_check_keeps_its_output_as_a_report_and_its_exit_status
    kept = +""
    out, status = check("initech-v2.0.0", kept)

    assert status.success?, out
    assert_equal "AVVISO: checked initech\n", kept
    assert_includes out, "AVVISO: checked initech", "the output still shows in the job log"
    assert_includes job("installations-ci-tag-check").dig("artifacts", "paths"), "security-reports/"

    out, status = check("stark-v2.0.0")
    refute status.success?, out
    assert_includes out, "AVVISO: checked stark"
  end

  def stub(dir, name, body)
    File.write(File.join(dir, name), "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, File.join(dir, name))
  end

  # Every image of the release is scanned once from its SBOM in sbom/, the generated and the published
  # ones (the Installation SBOM job copies those there, private ticket 7573), not the Installation SBOM itself,
  # with the Installation's ignore file like the nightly.
  def test_the_scan_writes_a_trivy_report_per_image_sbom
    reports = []
    out, status = run_script("installations-ci-tag-scan", { "CI_COMMIT_TAG" => "initech-v2.0.0" },
                             after: ->(dir) { reports.concat(Dir.children(File.join(dir, "security-reports")).sort) }) do |dir|
      stub(dir, "trivy", 'echo "trivy $*"; out=""; while [ $# -gt 0 ]; do [ "$1" = --output ] && out=$2; shift; done; [ -z "$out" ] || echo "{}" > "$out"')
      FileUtils.mkdir_p(File.join(dir, "sbom"))
      FileUtils.mkdir_p(File.join(dir, "installation/published"))
      %w[thecore-installer-initech-2.0.0.cdx.json image-postgres-18.cdx.json].each { |f| File.write(File.join(dir, "sbom", f), "{}") }
      File.write(File.join(dir, "installation/published/image-backend-3.9.5.cdx.json"), "{}")
      File.write(File.join(dir, "sbom/image-backend-3.9.5.cdx.json"), "{}")
      File.write(File.join(dir, "installations/initech/.trivyignore.yaml"), "vulnerabilities: []\n")
    end
    assert status.success?, out
    assert_match(%r{trivy sbom .*--ignorefile installations/initech/\.trivyignore\.yaml --show-suppressed .*--format json --output security-reports/trivy-image-postgres-18\.json sbom/image-postgres-18\.cdx\.json}, out)
    assert_match(%r{--output security-reports/trivy-image-backend-3\.9\.5\.json sbom/image-backend-3\.9\.5\.cdx\.json}, out)
    assert_equal 2, out.scan(/^trivy sbom /).size, "each image SBOM once"
    refute_match(/trivy-thecore-installer-initech/, out, "the Installation SBOM is not an image")
    assert_equal %w[trivy-image-backend-3.9.5.json trivy-image-postgres-18.json], reports
    scan = job("installations-ci-tag-scan")
    assert_equal "$ATOM_CI_TRIVY_IMAGE", scan.dig("image", "name")
    assert_equal ["security-reports/"], scan.dig("artifacts", "paths")
    assert_equal ["installations-ci-tag-installation-sbom"], needs("installations-ci-tag-scan")
  end

  def test_a_scan_that_fails_stops_the_release
    out, status = run_script("installations-ci-tag-scan", "CI_COMMIT_TAG" => "initech-v2.0.0") do |dir|
      stub(dir, "trivy", 'case "$*" in *--output*) exit 1;; esac')
      FileUtils.mkdir_p(File.join(dir, "sbom"))
      File.write(File.join(dir, "sbom/image-postgres-18.cdx.json"), "{}")
    end
    refute status.success?, out
    assert_match(/Trivy could not scan/, out)
  end

  def test_a_branch_writes_a_dry_run_of_its_matrix_installation
    out, status = run_script("installations-ci-installation-sbom", "INSTALLATION" => "stark")

    assert status.success?, out
    assert_includes out, "installation-sbom<write --name thecore-installer-stark --version dry-run-abc1234 --out installation>"
  end

  def test_a_tag_of_no_listed_installation_fails_before_anything
    ["1.0.0", "umbrella-v2.0.0", "initech-2.0.0", "initech-vnext"].each do |tag|
      out, status = run_script("installations-ci-tag-plan", "CI_COMMIT_TAG" => tag)

      refute status.success?, "#{tag}: #{out}"
      assert_match(/not an Installation tag/, out)
      refute_includes out, "installation-sbom<"
    end
  end

  def test_an_installation_folder_missing_from_the_list_or_a_listed_one_without_folder_fails
    out, status = run_script("installations-ci-listed", {})
    assert status.success?, out

    out, status = run_script("installations-ci-listed", {}) { |dir| FileUtils.mkdir_p(File.join(dir, "installations/acme")) }
    refute status.success?, out
    assert_match(/acme.*not listed/, out)

    out, status = run_script("installations-ci-listed", {}) { |dir| FileUtils.rm_rf(File.join(dir, "installations/stark")) }
    refute status.success?, out
    assert_match(/stark.*no folder/, out)
  end

  # The nightly reads installations/<i>/.trivyignore.yaml: one at the root would be silently ignored.
  def test_an_ignore_file_at_the_root_fails_the_list
    out, status = run_script("installations-ci-listed", {}) { |dir| File.write(File.join(dir, ".trivyignore.yaml"), "x") }

    refute status.success?, out
    assert_match(%r{\.trivyignore\.yaml.*installations/<installation>/}, out)
  end

  def test_the_nightly_fetches_the_latest_release_of_its_installation
    out, status = run_script("installations-ci-nightly-sboms", "INSTALLATION" => "initech")

    assert status.success?, out
    assert_includes out, "installation-rescan<fetch --name thecore-installer --installation initech --out nightly>"
  end

  def test_the_check_runs_the_installers_check_for_its_installation
    check = job("installations-ci-check")

    assert_equal "$ATOM_CI_DOCKER_CLI_IMAGE", check["image"]
    assert_includes script("installations-ci-check"), '$INSTALLER_CHECK "$INSTALLATION"'
  end
end
