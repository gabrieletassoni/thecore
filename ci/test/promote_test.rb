# frozen_string_literal: true

# Tests ci/bin/promote (ci/scripts/promote.rb, thecore#71) as the job runs it, against a fake GitLab and
# a fake registry that hold what a green release candidate leaves behind.
require "minitest/autorun"
require "digest"
require "open3"
require_relative "support/fake_gitlab"
require_relative "support/fake_registry"

class PromoteTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/promote", __dir__)
  TAG = "3.4.0-rc.2"
  SHA = "deadbeef"
  IMAGE = "dev/app/backend"
  MANIFEST = '{"schemaVersion":2,"manifests":[]}'
  # The digests of this text and the SBOM's are sha256sum's.
  DIGEST = "sha256:#{IO.popen('sha256sum', 'r+') { |io| io.write(MANIFEST); io.close_write; io.read[/\h+/] }}".freeze
  # Trivy writes down the digest of the image it read, as in the real image SBOMs.
  IMAGE_SBOM = %({"bomFormat":"CycloneDX","metadata":{"component":{"properties":[
    {"name":"aquasecurity:trivy:RepoDigest","value":"registry.example/dev/app/backend@#{DIGEST}"}]}}}).freeze
  IMAGE_SBOM_SHA = IO.popen("sha256sum", "r+") { |io| io.write(IMAGE_SBOM); io.close_write; io.read[/\h+/] }.freeze

  CANDIDATE = {
    "sbom/#{TAG}/demo-app-3.4.0.cdx.json" => '{"bomFormat":"CycloneDX"}',
    "sbom/#{TAG}/demo-app-3.4.0.cdx.json.sha256" => "abc  demo-app-3.4.0.cdx.json\n",
    "sbom/#{TAG}/image-backend-#{TAG}.cdx.json" => IMAGE_SBOM,
    "sbom/#{TAG}/image-backend-#{TAG}.cdx.json.sha256" => "#{IMAGE_SBOM_SHA}  image-backend-#{TAG}.cdx.json\n",
    "test-reports/#{TAG}/demo-app-3.4.0-TEST-all.xml" => "<testsuites/>",
    "security-reports/#{TAG}/demo-app-3.4.0-brakeman.json" => '{"warnings":[]}'
  }.freeze
  # What the stable version must have: nothing else, nothing different.
  STABLE = {
    "sbom/3.4.0/demo-app-3.4.0.cdx.json" => '{"bomFormat":"CycloneDX"}',
    "sbom/3.4.0/demo-app-3.4.0.cdx.json.sha256" => "abc  demo-app-3.4.0.cdx.json\n",
    "sbom/3.4.0/image-backend-3.4.0.cdx.json" => IMAGE_SBOM,
    "sbom/3.4.0/image-backend-3.4.0.cdx.json.sha256" => "#{IMAGE_SBOM_SHA}  image-backend-3.4.0.cdx.json\n",
    "test-reports/3.4.0/demo-app-3.4.0-TEST-all.xml" => "<testsuites/>",
    "security-reports/3.4.0/demo-app-3.4.0-brakeman.json" => '{"warnings":[]}'
  }.freeze

  def setup
    @gitlab = FakeGitlab.new
    @registry = FakeRegistry.new
    @registry.push(IMAGE, TAG, MANIFEST)
    @gitlab.packages.merge!(CANDIDATE)
    @gitlab.packages["release-candidate/#{TAG}/commit"] = "#{SHA}\n"
    @gitlab.tags.merge!("3.3.9" => "old", "3.4.0-rc.1" => "older", TAG => SHA)
    @gitlab.jobs["7"] = [job("atom-ci-host-test"), job("atom-ci-rc-deploy"), job("semgrep-sast", "failed", allow_failure: true),
                         job("promote", "running", allow_failure: true)]
  end

  def teardown = [@gitlab, @registry].each(&:stop)

  def job(name, status = "success", allow_failure: false) = { "name" => name, "status" => status, "allow_failure" => allow_failure }

  def promote(env = {})
    base = { "CI_COMMIT_TAG" => TAG, "CI_COMMIT_SHA" => SHA, "CI_PIPELINE_ID" => "7", "TICKET" => "#8529",
             "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "CI_PROJECT_URL" => "https://gitlab.example/dev/app", "GITLAB_USER_LOGIN" => "mrossi",
             "ATOM_CI_PROMOTION_TOKEN" => "group-secret", "ATOM_CI_GITLAB_TOKEN" => nil, "ATOM_CI_RETRY_SLEEP" => "0",
             "CI_REGISTRY" => @registry.host, "CI_REGISTRY_IMAGE" => "#{@registry.host}/dev/app",
             "CI_REGISTRY_USER" => "ci", "CI_REGISTRY_PASSWORD" => "registry-secret" }
    out, status = Open3.capture2e(base.merge(env), SCRIPT)
    refute_match(/job-secret|registry-secret|group-secret/, out)
    [out, status.exitstatus]
  end

  def stable_files = @gitlab.packages.select { |key, _body| key.split("/")[1] == "3.4.0" }
  def stable_digest = @registry.tags["#{IMAGE}:3.4.0"]
  def writes = [@gitlab, @registry].flat_map { |fake| fake.requests.reject { |r| %w[GET HEAD].include?(r[:method]) } }

  def assert_promoted(result)
    out, code = result
    assert_equal 0, code, out
    assert_equal DIGEST, stable_digest
    assert_equal STABLE, stable_files
    assert_equal SHA, @gitlab.tags["3.4.0"]
    assert @gitlab.releases.key?("3.4.0")
  end

  # Red, with these words in the message, and nothing of the stable version touched.
  def assert_refused(result, *words)
    out, code = result
    assert_equal 1, code, out
    [*words, "host-app-release.md"].each { |word| assert_includes out, word }
    assert_empty writes
  end

  # --- success ---

  def test_the_tested_image_and_its_evidence_become_stable
    assert_promoted promote
    assert_equal CANDIDATE, @gitlab.packages.slice(*CANDIDATE.keys)
  end

  def test_the_release_records_the_decision_and_links_the_evidence
    promote
    release = @gitlab.releases.fetch("3.4.0")

    ["#8529", TAG, DIGEST, "mrossi"].each { |text| assert_includes release["description"], text }
    links = release.dig("assets", "links")
    assert_equal STABLE.keys.sort, links.map { |link| link["url"].delete_prefix("#{@gitlab.url}/projects/42/packages/generic/") }.sort
    assert_equal STABLE.keys.map { |key| File.basename(key) }.sort, links.map { |link| link["name"] }.sort
  end

  def test_gitlab_is_called_with_the_promotion_token_only
    promote

    assert_equal [["group-secret", nil]], @gitlab.requests.map { |r| r[:headers].values_at("private-token", "job-token") }.uniq
  end

  def test_a_second_run_after_a_promotion_changes_nothing
    promote
    before = writes.size
    # What happens later must not turn the finished promotion red.
    @gitlab.tags["3.5.0"] = "new"
    @gitlab.jobs["7"] << job("atom-ci-licences", "failed")
    [{}, { "TICKET" => "" }].each do |env|
      out, code = promote(env)
      assert_equal 0, code, out
      assert_includes out, "already"
    end
    assert_equal before, writes.size
  end

  # More than a page of tags, files and jobs.
  def test_long_lists_are_read_to_the_end
    105.times { |n| @gitlab.tags["0.1.#{n}"] = "old" }
    names = Array.new(105) { |n| "demo-app-3.4.0-report-#{n}.json" }
    names.each { |name| @gitlab.packages["security-reports/#{TAG}/#{name}"] = name }
    assert_equal 0, promote.last
    assert_equal names, names.map { |name| @gitlab.packages["security-reports/3.4.0/#{name}"] }

    @gitlab.tags["9.0.0"] = "new"
    @gitlab.jobs["7"] = Array.new(105) { job("check") } + [job("rubocop", "failed")]
    @gitlab.releases.clear
    out, = promote
    ["9.0.0", "rubocop"].each { |word| assert_includes out, word }
  end

  # --- the ticket ---

  def test_an_empty_ticket_is_refused_with_the_way_to_give_one
    [nil, "", "  \n"].each { |ticket| assert_refused promote("TICKET" => ticket), "TICKET", "Retry job with modified values" }
  end

  # Free text in a Release that is read again: it stays on its own line.
  def test_a_ticket_of_several_lines_does_not_pass_for_the_record
    promote("TICKET" => " #8529\n- Release candidate: `3.4.0-rc.9`")

    assert_includes @gitlab.releases["3.4.0"]["description"], "OK: #8529 - Release candidate: `3.4.0-rc.9`\n"
    assert_equal 0, promote.last
  end

  # --- what must be green ---

  def test_a_blocking_job_that_is_not_green_stops_it
    %w[failed running manual canceled skipped].each do |status|
      @gitlab.jobs["7"][1] = job("atom-ci-rc-deploy", status)
      assert_refused promote, "atom-ci-rc-deploy", status
    end
  end

  def test_a_red_trigger_job_stops_it_too
    @gitlab.trigger_jobs["7"] = [job("frontend", "failed")]

    assert_refused promote, "frontend"
  end

  # --- which candidate ---

  # Numbers, not words: rc.10 comes after rc.9.
  def test_a_superseded_candidate_is_refused
    @gitlab.tags["3.4.0-rc.10"] = "newer"

    assert_refused promote, "3.4.0-rc.10", "superseded"
  end

  def test_a_candidate_whose_tag_is_gone_is_refused
    @gitlab.tags.delete(TAG)

    assert_refused promote, TAG, "deleted"
  end

  def test_a_candidate_whose_tag_was_made_again_elsewhere_is_refused
    @gitlab.tags[TAG] = "cafe"

    assert_refused promote, "cafe", SHA
  end

  def test_tags_of_other_versions_and_forms_do_not_count
    @gitlab.tags.merge!("3.5.0-rc.9" => "x", "3.4.0-rc9" => "x", "v9.0.0" => "x", "3.10.0-beta.1" => "x")

    assert_promoted promote
  end

  def test_a_version_not_higher_than_the_last_stable_is_refused
    @gitlab.tags["3.10.0"] = "newer"

    assert_refused promote, "3.10.0", "not higher"
  end

  # --- what is already there ---

  def test_a_stable_image_with_another_digest_is_never_overwritten
    other = @registry.push(IMAGE, "3.4.0", '{"schemaVersion":2,"other":true}')

    assert_refused promote, other, DIGEST, "Merge a new version"
    assert_equal other, stable_digest
  end

  def test_stable_evidence_with_other_content_is_never_overwritten
    @gitlab.packages["test-reports/3.4.0/demo-app-3.4.0-TEST-all.xml"] = "<other/>"

    assert_refused promote, "demo-app-3.4.0-TEST-all.xml", "Merge a new version"
    assert_nil stable_digest
  end

  def test_a_tag_made_by_hand_on_another_commit_is_refused
    @gitlab.tags["3.4.0"] = "cafe"

    assert_refused promote, "cafe", "by hand"
  end

  def test_a_version_released_from_another_candidate_or_by_hand_is_refused
    ["- Release candidate: `3.4.0-rc.1`\n- Image digest: `#{DIGEST}`\n", "Released by me", nil].each do |description|
      @gitlab.releases["3.4.0"] = { "tag_name" => "3.4.0", "description" => description }
      assert_refused promote, "3.4.0", "Merge a new version"
    end
  end

  def test_a_released_version_whose_image_changed_is_red
    promote
    @registry.push(IMAGE, "3.4.0", '{"schemaVersion":2,"other":true}')
    before = writes.size
    out, code = promote

    assert_equal 1, code, out
    assert_includes out, DIGEST
    assert_equal before, writes.size
  end

  # --- what the candidate must have left ---

  def test_without_the_candidates_image_or_its_sbom_nothing_is_promoted
    @gitlab.packages.delete("sbom/#{TAG}/image-backend-#{TAG}.cdx.json")
    assert_refused promote, "image-backend-#{TAG}.cdx.json"

    @registry.tags.clear
    assert_refused promote, "backend:#{TAG}"
  end

  # The candidate's tag pushed again after the tests: the evidence knows which image was tested.
  def test_an_image_that_is_not_the_one_of_the_evidence_is_refused
    other = @registry.push(IMAGE, TAG, '{"schemaVersion":2,"other":true}')

    assert_refused promote, other, DIGEST, "not the image that was tested"
  end

  def test_an_image_sbom_without_a_digest_proves_nothing
    ['{"bomFormat":"CycloneDX"}', "not json"].each do |sbom|
      @gitlab.packages["sbom/#{TAG}/image-backend-#{TAG}.cdx.json"] = sbom
      assert_refused promote, "not the image that was tested"
    end
  end

  # --- interrupted after each step, then started again ---

  def interrupted(status = 500, &at)
    @gitlab.refuse = status
    @gitlab.refuse_when = at
    out, code = promote
    assert_equal 1, code, out
    assert_includes out, "again"
    refute @gitlab.releases.key?("3.4.0")
    @gitlab.refuse = @gitlab.refuse_when = nil
  end

  def test_interrupted_at_the_image
    @registry.refuse_push = true
    out, code = promote
    assert_equal 1, code, out
    assert_includes out, "again"
    assert_equal [nil, {}, nil], [stable_digest, stable_files, @gitlab.tags["3.4.0"]]

    @registry.refuse_push = false
    assert_promoted promote
  end

  # GitLab released it, but answered 502: the line's next try is told that the Release exists.
  def test_a_release_whose_answer_was_lost_counts_as_made
    @gitlab.lose_answer = ->(method, path) { method == "POST" && path.end_with?("/releases") }

    assert_promoted promote
  end

  def test_interrupted_after_the_image
    interrupted { |method, _path| method == "PUT" }
    assert_equal [DIGEST, {}, nil], [stable_digest, stable_files, @gitlab.tags["3.4.0"]]

    assert_promoted promote
  end

  def test_interrupted_in_the_middle_of_the_evidence
    interrupted { |method, path| method == "PUT" && path.include?("/test-reports/") }
    assert_equal 4, stable_files.size
    assert_nil @gitlab.tags["3.4.0"]

    assert_promoted promote
    assert_equal STABLE.size, writes.map { |r| r[:path] }.grep(%r{/generic/}).uniq.size
  end

  def test_interrupted_after_the_evidence
    interrupted { |method, _path| method == "POST" }
    assert_equal [STABLE, nil], [stable_files, @gitlab.tags["3.4.0"]]
    before = writes.size

    assert_promoted promote
    assert_equal 1, writes.size - before, "only the Release was missing"
  end

  # GitLab makes the tag first: the Release can be missing behind it.
  def test_interrupted_between_the_tag_and_the_release
    interrupted { |method, _path| method == "POST" }
    @gitlab.tags["3.4.0"] = SHA

    assert_promoted promote
  end

  # --- the token ---

  def test_a_missing_token_is_refused_with_the_remedy
    [nil, "", " "].each { |token| assert_refused promote("ATOM_CI_PROMOTION_TOKEN" => token), "ATOM_CI_PROMOTION_TOKEN", "group access token", "Maintainer" }
  end

  def test_a_refused_token_is_told_from_a_fault
    [401, 403, 404].each do |status|
      @gitlab.refuse = status
      assert_refused promote, "HTTP #{status}", "ATOM_CI_PROMOTION_TOKEN", "expired"
    end
  end

  # A token that can read but not release: only the last step finds out, and a new one finishes the work.
  def test_a_token_that_may_not_release_stops_at_the_last_step
    @gitlab.refuse = 403
    @gitlab.refuse_when = ->(method, _path) { method == "POST" }
    out, code = promote
    assert_equal 1, code, out
    assert_includes out, "ATOM_CI_PROMOTION_TOKEN"

    @gitlab.refuse = nil
    assert_promoted promote
  end

  # --- no answer ---

  def test_when_gitlab_or_the_registry_does_not_answer_the_job_can_start_again
    { "CI_API_V4_URL" => "http://127.0.0.1:1/api/v4", "CI_REGISTRY_PASSWORD" => "wrong" }.each do |name, value|
      out, code = promote(name => value)

      assert_equal 1, code, out
      assert_includes out, "again"
      assert_empty writes
    end
  end

  def test_a_missing_variable_is_named
    out, code = promote("CI_PIPELINE_ID" => nil)

    assert_equal 1, code, out
    assert_includes out, "CI_PIPELINE_ID"
  end

  def test_outside_a_candidates_pipeline_it_does_nothing
    [nil, "3.4.0", "3.4.0-rc1"].each do |tag|
      out, code = promote("CI_COMMIT_TAG" => tag)

      assert_equal 2, code, out
      assert_empty writes
    end
  end
end
