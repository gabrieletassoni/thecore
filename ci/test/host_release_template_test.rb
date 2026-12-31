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
  CHECKS = %w[atom-ci-conformance atom-ci-host-test atom-ci-pins atom-ci-practices atom-ci-security atom-ci-security-summary
              secret_detection semgrep-sast].freeze
  # The release file brings two checks of its own, which run at every moment.
  RELEASE_CHECKS = (CHECKS + %w[atom-ci-licences atom-ci-sbom]).sort.freeze
  NIGHTLY = %w[atom-ci-nightly-security-reports].freeze
  VALIDATION = "atom-ci-release-tag"
  BUILD = "atom-ci-rc-build"
  EVIDENCE = "atom-ci-rc-evidence"
  DEPLOY = "atom-ci-rc-deploy"
  RELEASE = [BUILD, EVIDENCE, DEPLOY].freeze
  PROMOTE = "atom-ci-promote"
  PRODUCTION = "atom-ci-production-deploy"
  TARGETS = %w[version vendor/deploytargets/labs/docker_dev_host vendor/deploytargets/labs/app.env].freeze
  WITH_PRODUCTION = [*TARGETS, "vendor/deploytargets/cloud/docker_host", "vendor/deploytargets/cloud/app.env"].freeze
  LINE = %w[host-security.yml host-test.yml host-release.yml].freeze
  STAGES = "stages: [test, build, deploy]\n"
  # What the host apps have in their .gitlab-ci.yml before they adopt the release file.
  NO_TAGS = "#{STAGES}workflow:\n  rules:\n    - if: $CI_COMMIT_TAG\n      when: never\n    - when: always\n".freeze

  BRANCH = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_BRANCH" => "release/3" }.freeze
  SCHEDULE = { "CI_PIPELINE_SOURCE" => "schedule", "CI_COMMIT_BRANCH" => "release/3" }.freeze

  def tag(name) = { "CI_PIPELINE_SOURCE" => "push", "CI_COMMIT_TAG" => name }

  def pipeline(variables, files: LINE, host: STAGES, repository: TARGETS)
    GitlabPipeline.new(files, variables, host: host, repository: repository)
  end

  def job_names(...) = pipeline(...).jobs.keys.sort

  def test_a_branch_and_a_nightly_have_the_checks_without_the_validation
    assert_equal RELEASE_CHECKS, job_names(BRANCH)
    assert_equal (RELEASE_CHECKS + NIGHTLY).sort, job_names(SCHEDULE)
  end

  # A new version merged into release/3 is a push like any other: nothing builds, stores or deploys.
  def test_only_a_release_candidate_publishes
    publishing = lambda do |variables|
      pipeline(variables).jobs.select { |_name, job| job["script"].to_a.join("\n").match?(%r{ci/bin/(rc-|gitlab-release|promote|production)|app-compile|docker-deploy}) }.keys.sort
    end

    [BRANCH, SCHEDULE, BRANCH.merge("CI_PIPELINE_SOURCE" => "web"), tag("3.4.0")].each { |variables| assert_empty publishing.call(variables) }
    assert_equal [*RELEASE, PROMOTE].sort, publishing.call(tag("3.4.0-rc.1"))
  end

  def test_a_release_candidate_has_the_validation_every_check_and_the_release_jobs
    assert_equal (RELEASE_CHECKS + RELEASE + [VALIDATION, PROMOTE]).sort, job_names(tag("3.4.0-rc.1"))
  end

  # The pipeline exists so that the validation can say what is wrong. GitLab makes none with .pre jobs
  # only, so the checks are in it and the red validation skips them.
  def test_a_malformed_candidate_has_a_pipeline_that_stops_at_the_validation
    %w[3.4.0-rc1 3.4.0-rc.0 3.4.0-rc v3.4.0-rc.1 3.4-rc.1 3.4.0-RC.1 3.4.0rc1 3.4.0+rc.1 3.4.0-rcv1 release-3.4.0-rc.1].each do |name|
      status = pipeline(tag(name)).run(failing: [VALIDATION])

      assert_equal :failed, status.delete(VALIDATION), name
      assert_equal (RELEASE_CHECKS + RELEASE + [PROMOTE]).sort.to_h { |job| [job, :skipped] }, status.sort.to_h, name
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
    status = pipeline(tag("3.4.0-rc.1")).run.except(PROMOTE)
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
      allowed = pipeline(variables).jobs.except(PROMOTE).select { |_name, body| body["allow_failure"] }.keys.sort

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

  # --- the image, its evidence and the test server (thecore#70) ---

  def test_no_image_is_built_while_a_blocking_check_is_red
    blocking = RELEASE_CHECKS - %w[atom-ci-security-summary semgrep-sast] + [VALIDATION]

    blocking.each do |check|
      status = pipeline(tag("3.4.0-rc.1")).run(failing: [check])
      assert_equal [:skipped], RELEASE.map { |job| status[job] }.uniq, check
    end
  end

  def test_a_report_only_check_does_not_stop_the_image
    status = pipeline(tag("3.4.0-rc.1")).run(failing: %w[semgrep-sast atom-ci-security-summary])

    assert_equal [:success], RELEASE.map { |job| status[job] }.uniq
  end

  def test_a_red_check_of_the_host_stops_the_image_too
    host = <<~YAML
      #{STAGES}
      rubocop:
        stage: test
        rules:
          - !reference [.atom-ci-release-candidate, rules]
        script: [rubocop]
    YAML
    status = pipeline(tag("3.4.0-rc.1"), host: host).run(failing: ["rubocop"])

    assert_equal [:skipped], RELEASE.map { |job| status[job] }.uniq
  end

  def test_each_release_job_waits_for_the_one_before
    { BUILD => %i[failed skipped skipped], EVIDENCE => %i[success failed skipped], DEPLOY => %i[success success failed] }.each do |job, expected|
      status = pipeline(tag("3.4.0-rc.1")).run(failing: [job])
      assert_equal expected, RELEASE.map { |name| status[name] }, job
    end
  end

  # Red is red: none of them may fail quietly or wait for a click.
  def test_a_red_release_job_makes_the_pipeline_red
    jobs = pipeline(tag("3.4.0-rc.1")).jobs.slice(*RELEASE)

    assert_equal [[false, "on_success"]], jobs.values.map { |job| [job.fetch("allow_failure", false), job["when"]] }.uniq
  end

  def test_the_release_jobs_run_the_lines_commands
    jobs = pipeline(tag("3.4.0-rc.1")).jobs

    assert_equal ".atom-ci/ci/bin/rc-image", jobs[BUILD]["script"].last
    assert_equal ".atom-ci/ci/bin/gitlab-release store --once --tag \"$CI_COMMIT_TAG\"", jobs[EVIDENCE]["script"].last
    assert_equal [".atom-ci/ci/bin/rc-deploy"], jobs[DEPLOY]["script"]
  end

  # The files the evidence is made of come from the jobs that write them.
  def test_the_evidence_job_has_the_artifacts_of_every_report
    jobs = pipeline(tag("3.4.0-rc.1")).jobs
    needs = jobs[EVIDENCE]["needs"]

    assert_equal %w[atom-ci-host-test atom-ci-licences atom-ci-rc-build atom-ci-sbom atom-ci-security secret_detection semgrep-sast], needs.sort
    assert_equal %w[sbom/ security-reports/], jobs[BUILD].dig("artifacts", "paths")
    assert_equal ["sbom/"], jobs["atom-ci-sbom"].dig("artifacts", "paths")
    assert_equal ["licences/"], jobs["atom-ci-licences"].dig("artifacts", "paths")
  end

  def test_the_nightly_reports_have_the_licences_of_the_line
    needs = pipeline(SCHEDULE).jobs[NIGHTLY.first]["needs"]

    assert_includes needs, { "job" => "atom-ci-licences", "optional" => true }
  end

  # --- what the host app gives ---

  def test_a_host_app_gives_only_its_name_licence_and_supplier
    host = <<~YAML
      variables:
        ATOM_CI_SBOM_APP_NAME: demo-app
        ATOM_CI_SBOM_APP_LICENCE: LicenseRef-Demo-Proprietary
        ATOM_CI_SBOM_SUPPLIER: Demo
    YAML
    status = pipeline(tag("3.4.0-rc.1"), host: host).run.except(PROMOTE)

    assert_equal (RELEASE_CHECKS + RELEASE + [VALIDATION]).sort, status.keys.sort
    assert_equal [:success], status.values.uniq
    assert_equal :skipped, pipeline(tag("3.4.0-rc.1"), host: host).run(failing: ["atom-ci-host-test"])[BUILD]
  end

  # Two pipelines of one tag must not both find no image and build it.
  def test_one_candidate_builds_and_one_deploys_at_a_time
    jobs = pipeline(tag("3.4.0-rc.1")).jobs

    assert_equal ["atom-ci-rc-$CI_COMMIT_TAG", "atom-ci-test-server"], jobs.values_at(BUILD, DEPLOY).map { |job| job["resource_group"] }
  end

  # --- the promotion (thecore#71) ---

  # Allowed to fail, so a finished candidate's pipeline is green and waits for nobody.
  def test_the_promotion_is_started_by_hand_and_holds_nothing_back
    jobs = pipeline(tag("3.4.0-rc.1")).jobs

    assert_equal ["manual", true], jobs[PROMOTE].values_at("when", "allow_failure")
    assert_equal :manual, pipeline(tag("3.4.0-rc.1")).run[PROMOTE]
    assert_empty(jobs.select { |_name, job| job["needs"].to_a.any? { |need| [need, need["job"]].include?(PROMOTE) } })
  end

  def test_the_promotion_cannot_start_before_every_release_job_is_green
    RELEASE.each { |job| assert_equal :skipped, pipeline(tag("3.4.0-rc.1")).run(failing: [job])[PROMOTE], job }
  end

  # One name for the whole project, not one per version.
  def test_promotions_run_one_at_a_time
    job = pipeline(tag("3.4.0-rc.1")).jobs[PROMOTE]

    assert_equal ["atom-ci-promote", [".atom-ci/ci/bin/promote"]], job.values_at("resource_group", "script")
  end

  # --- the production deploy (thecore#72) ---

  def test_a_stable_tag_of_an_app_with_a_production_target_has_the_production_deploy_only
    jobs = pipeline(tag("3.4.0"), repository: WITH_PRODUCTION).jobs

    assert_equal [PRODUCTION], jobs.keys
    assert_equal ["manual", [".atom-ci/ci/bin/production-deploy"]], jobs[PRODUCTION].values_at("when", "script")
  end

  def test_without_an_active_production_target_a_stable_tag_runs_nothing
    [[], TARGETS, [*TARGETS, "vendor/deploytargets/cloud/docker_host.disabled", "vendor/deploytargets/cloud/app.env"],
     %w[docker_host vendor/deploytargets/docker_host vendor/deploytargets/cloud/old/docker_host]].each do |repository|
      assert_empty job_names(tag("3.4.0"), repository: repository), repository
    end
  end

  def test_the_production_deploy_is_on_no_branch_candidate_nightly_or_other_tag
    others = %w[3.4.0-rc.1 3.4.0-rc1 v3.4.0 3.4 3.4.0.1 3.4.0-beta.1 archive/3.4.0].map { |name| tag(name) }
    [BRANCH, BRANCH.merge("CI_PIPELINE_SOURCE" => "web"), SCHEDULE, *others].each do |variables|
      refute_includes job_names(variables, repository: WITH_PRODUCTION), PRODUCTION, variables
    end
  end

  # Nothing else is in that pipeline, so a deploy that fails must make it red.
  def test_a_failed_production_deploy_is_red_and_two_never_run_together
    job = pipeline(tag("3.4.0"), repository: WITH_PRODUCTION).jobs[PRODUCTION]

    assert_equal [false, "atom-ci-production"], [job.fetch("allow_failure", false), job["resource_group"]]
  end

  def test_the_licence_gate_blocks
    assert_equal "blocking", pipeline(BRANCH).jobs["atom-ci-licences"].dig("variables", "ATOM_CI_LICENCE_GATE")
  end

  def test_a_hosts_own_preparation_runs_before_the_image
    host = "#{STAGES}.atom-ci-rc-build-prepare:\n  script: [bin/fetch-fonts, bin/fetch-client]\n"

    assert_equal %w[bin/fetch-fonts bin/fetch-client .atom-ci/ci/bin/rc-image], pipeline(tag("3.4.0-rc.1"), host: host).jobs[BUILD]["script"]
  end

  # --- a host app that does not include the release file ---

  def test_without_the_release_file_nothing_changes
    files = LINE - ["host-release.yml"]

    [STAGES, NO_TAGS].each do |host|
      assert_equal CHECKS, job_names(BRANCH, files: files, host: host)
      assert_equal (CHECKS + NIGHTLY).sort, job_names(SCHEDULE, files: files, host: host)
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
    # Only the default of a host without `stages`: a host's own list replaces it.
    assert_equal %w[test build deploy], template["stages"]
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
