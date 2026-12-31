# frozen_string_literal: true

# Tests ci/gitlab/host-release.yml together with the line's other files of a host app, read as GitLab
# reads them (support/gitlab_pipeline.rb): the jobs that exist, and which of them run, on a branch, a
# release candidate, a stable tag, another tag and a nightly (thecore#69).
require "minitest/autorun"
require "open3"
require "tmpdir"
require "yaml"
require_relative "support/gitlab_pipeline"
require_relative "../scripts/rc_tag"

class HostReleaseTemplateTest < Minitest::Test
  CHECKS = %w[atom-ci-host-test atom-ci-pins atom-ci-practices atom-ci-security atom-ci-security-summary
              secret_detection semgrep-sast].freeze
  NIGHTLY = (CHECKS + %w[atom-ci-nightly-security-reports]).sort.freeze
  VALIDATION = "atom-ci-release-tag"
  LINE = %w[host-security.yml host-test.yml host-release.yml].freeze
  STAGES = "stages: [test, build]\n"
  # What the host apps have in their .gitlab-ci.yml before they adopt the release file.
  NO_TAGS = "#{STAGES}workflow:\n  rules:\n    - if: $CI_COMMIT_TAG\n      when: never\n    - when: always\n".freeze

  BRANCH = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "release/3" }.freeze
  SCHEDULE = { "CI_PIPELINE_SOURCE" => "schedule", "CI_COMMIT_BRANCH" => "release/3" }.freeze

  def tag(name) = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_TAG" => name }

  def pipeline(variables, files: LINE, host: STAGES) = GitlabPipeline.new(files, variables, host: host)

  def job_names(...) = pipeline(...).jobs.keys.sort

  def test_a_branch_and_a_nightly_have_the_checks_without_the_validation
    assert_equal CHECKS, job_names(BRANCH)
    assert_equal NIGHTLY, job_names(SCHEDULE)
  end

  def test_a_release_candidate_has_the_validation_and_every_check
    assert_equal (CHECKS + [VALIDATION]).sort, job_names(tag("3.4.0-rc.1"))
  end

  # The pipeline exists so that the validation can say what is wrong. GitLab makes none with .pre jobs
  # only, so the checks are in it and the red validation skips them.
  def test_a_malformed_candidate_has_a_pipeline_that_stops_at_the_validation
    %w[3.4.0-rc1 3.4.0-rc.0 3.4.0-rc v3.4.0-rc.1 3.4-rc.1 3.4.0-RC.1 3.4.0rc1 3.4.0+rc.1 3.4.0-rcv1 release-3.4.0-rc.1].each do |name|
      status = pipeline(tag(name)).run(failing: [VALIDATION])

      assert_equal :failed, status.delete(VALIDATION), name
      assert_equal CHECKS.to_h { |check| [check, :skipped] }, status.sort.to_h, name
    end
  end

  def test_a_stable_tag_and_any_other_tag_run_nothing
    %w[3.4.0 v3.4.0 3.4.0-beta.1 archive/old search-fix 3.4.0-arc.1 archive-rc-notes rc 3.4.0-rcov].each { |name| assert_empty job_names(tag(name)), name }
  end

  def test_every_well_formed_candidate_matches_the_pattern_of_the_file
    %w[0.0.1-rc.1 3.4.0-rc.1 10.20.30-rc.15].each do |name|
      assert_match RC_TAG, name
      assert_includes job_names(tag(name)), VALIDATION
    end
  end

  def test_no_check_starts_before_the_validation_is_green
    status = pipeline(tag("3.4.0-rc.1")).run
    jobs = pipeline(tag("3.4.0-rc.1")).jobs

    assert_equal [:success], status.values.uniq
    assert_equal [".pre", ["ci/bin/release-tag"], false],
                 [jobs[VALIDATION]["stage"], jobs[VALIDATION]["script"].map { |s| s.delete_prefix(".atom-ci/") },
                  jobs[VALIDATION].fetch("allow_failure", false)]
  end

  # On a candidate a red secret_detection skips the summary, so that a refused tag runs nothing; on a
  # branch the summary still runs to say where the secret is.
  def test_the_blocking_rules_of_a_branch_hold_on_a_candidate
    [BRANCH, tag("3.4.0-rc.1")].each do |variables|
      allowed = pipeline(variables).jobs.select { |_name, body| body["allow_failure"] }.keys.sort

      assert_equal %w[atom-ci-security-summary semgrep-sast], allowed
    end
    assert_equal :success, pipeline(BRANCH).run(failing: ["secret_detection"])["atom-ci-security-summary"]
  end

  # A host's own checks and image come after the validation, through .atom-ci-release-candidate.
  def test_a_host_job_joins_the_candidate_with_the_shared_rule
    host = <<~YAML
      #{STAGES}
      licences:
        stage: test
        rules:
          - !reference [.atom-ci-release-candidate, rules]
          - if: $CI_COMMIT_BRANCH
        script: [licences]
    YAML

    assert_includes job_names(tag("3.4.0-rc.1"), host: host), "licences"
    assert_includes job_names(BRANCH, host: host), "licences"
    assert_equal :skipped, pipeline(tag("3.4.0-rc1"), host: host).run(failing: [VALIDATION])["licences"]
  end

  # --- a host app that does not include the release file ---

  def test_without_the_release_file_nothing_changes
    files = LINE - ["host-release.yml"]

    [STAGES, NO_TAGS].each do |host|
      assert_equal CHECKS, job_names(BRANCH, files: files, host: host)
      assert_equal NIGHTLY, job_names(SCHEDULE, files: files, host: host)
      %w[3.4.0-rc.1 3.4.0-rc1 3.4.0].each { |name| assert_empty job_names(tag(name), files: files, host: host) }
    end
  end

  # Without the file the checks start at once, as `needs: []` made them do.
  def test_without_the_release_file_the_checks_wait_for_nothing
    jobs = pipeline(BRANCH, files: LINE - ["host-release.yml"]).jobs
    needs = (CHECKS - ["atom-ci-security-summary"]).flat_map { |name| jobs[name].fetch("needs") }

    assert_equal [{ "job" => VALIDATION, "optional" => true }], needs.uniq
  end

  # --- the file itself ---

  def template = YAML.safe_load_file(File.expand_path("../gitlab/host-release.yml", __dir__))

  def test_it_shares_no_job_or_hidden_key_with_the_other_files
    %w[host-security.yml host-test.yml].each do |file|
      assert_empty template.keys & YAML.safe_load_file(File.expand_path("../gitlab/#{file}", __dir__)).keys, file
    end
    refute_includes template.keys, "stages"
  end

  def fetch_line(caller)
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "git"), "#!/usr/bin/env bash\necho \"$*\" >> #{dir}/git.log\n")
      File.chmod(0o755, File.join(dir, "git"))
      File.write(File.join(dir, ".gitlab-ci.yml"), caller)
      script = pipeline(tag("3.4.0-rc.1")).jobs[VALIDATION].fetch("before_script").join("\n")
      out, status = Open3.capture2e({ "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "CI_CONFIG_PATH" => nil }, "bash", "-e", "-c", script, chdir: dir)
      [File.exist?("#{dir}/git.log") ? File.read("#{dir}/git.log") : "", out, status.exitstatus]
    end
  end

  def test_it_fetches_the_line_at_the_ref_of_its_own_include
    base = "https://raw.githubusercontent.com/gabrieletassoni/thecore"
    log, out, code = fetch_line("include:\n  - remote: #{base}/atom-ci/v3/ci/versions.yml\n  - remote: #{base}/atom-ci/v3-wip-69/ci/gitlab/host-release.yml\n")

    assert_equal 0, code, out
    assert_includes log, "fetch --quiet --depth 1 https://github.com/gabrieletassoni/thecore.git atom-ci/v3-wip-69"
  end

  def test_a_host_without_the_include_fails_before_fetching
    log, out, code = fetch_line("include: []\n")

    refute_equal 0, code
    assert_includes out, "ci/gitlab/host-release.yml"
    refute_includes log, "fetch"
  end
end
