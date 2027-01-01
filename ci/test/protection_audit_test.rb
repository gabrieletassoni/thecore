# frozen_string_literal: true

# Tests ci/bin/protection-audit (thecore#74) as a nightly scheduled job runs it: the projects as
# arguments, a token of its own and a fake GitLab.
require "minitest/autorun"
require "open3"
require_relative "support/fake_gitlab"

class ProtectionAuditTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/protection-audit", __dir__)
  APP = "dev/app"
  MAINTAINERS = [FakeGitlab.role(40)].freeze
  NO_ONE = [FakeGitlab.role(0)].freeze

  def setup
    @gitlab = FakeGitlab.new
    @gitlab.protected_tags.merge!("*" => MAINTAINERS, "*-rc.*" => MAINTAINERS)
    @gitlab.protected_branches["release/3"] = NO_ONE
  end

  def teardown = @gitlab.stop

  def audit(*projects, env: {})
    projects = [APP] if projects.empty?
    base = { "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "ATOM_CI_AUDIT_TOKEN" => "audit-secret", "ATOM_CI_GITLAB_TOKEN" => nil, "ATOM_CI_RETRY_SLEEP" => "0" }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, *projects)
    refute_match(/job-secret|audit-secret/, out)
    refute_match(/\.rb:\d+/, out, "a backtrace")
    [out, status.exitstatus]
  end

  def assert_green(*projects, env: {})
    out, code = audit(*projects, env: env)
    assert_equal 0, code, out
    out
  end

  # Red, with these words in the message.
  def assert_red(*words, projects: [], env: {})
    out, code = audit(*projects, env: env)
    assert_equal 1, code, out
    words.each { |word| assert_includes out, word }
    out
  end

  # --- protected tags ---

  def test_a_protected_project_is_green
    assert_includes assert_green, "dev/app: nothing to report"
  end

  def test_a_missing_tag_protection_is_reported
    ["*", "*-rc.*"].each do |name|
      kept = @gitlab.protected_tags.delete(name)

      assert_red "dev/app", "the tags `#{name}` are not protected", "Settings > Repository > Protected tags", "Maintainers"
      @gitlab.protected_tags[name] = kept
    end
  end

  # A rule for some tags does not take away what another one gives: GitLab applies the most permissive.
  def test_tags_that_others_than_maintainers_may_create_are_reported
    { "*" => [FakeGitlab.role(30)], "*-rc.*" => [FakeGitlab.role(40), FakeGitlab.deploy_key("release robot")],
      "3.*" => [FakeGitlab.role(30)] }.each do |name, levels|
      @gitlab.protected_tags[name] = levels

      assert_red "dev/app: the tags `#{name}` can be created by #{levels.map { |level| level['access_level_description'] }.join(', ')}",
                 "Protected tags", "Maintainers only"
      @gitlab.protected_tags[name] = MAINTAINERS
    end
  end

  # Then nobody can make a candidate, nor the promotion its stable tag.
  def test_tags_that_no_one_may_create_are_reported
    [NO_ONE, []].each do |levels|
      @gitlab.protected_tags["*"] = levels

      assert_red "the tags `*` can be created by No one"
    end
  end

  # The rules for every tag still let Maintainers create these: nothing to correct.
  def test_a_stricter_rule_for_other_tags_is_green
    @gitlab.protected_tags.merge!("archive/*" => NO_ONE, "old-*" => [])

    assert_green
  end

  # --- release/3 ---

  def test_a_release_branch_without_protection_is_reported
    @gitlab.protected_branches.replace("main" => NO_ONE, "release/4" => NO_ONE, "Release/*" => NO_ONE)

    assert_red "dev/app: the branch release/3 is not protected", "Settings > Repository > Protected branches", "\"Allowed to push and merge\": No one"
  end

  def test_a_release_branch_that_accepts_direct_pushes_is_reported
    [[FakeGitlab.role(30)], [FakeGitlab.role(40)], [FakeGitlab.role(0), FakeGitlab.deploy_key("release robot")]].each do |levels|
      @gitlab.protected_branches["release/3"] = levels

      assert_red "dev/app: the branch release/3 accepts direct pushes from #{levels.last['access_level_description']}", "rule `release/3`", "No one"
    end
  end

  # GitLab applies every rule whose name or wildcard fits, and the most permissive wins.
  def test_a_wildcard_protects_the_release_branch_or_opens_it
    @gitlab.protected_branches.replace("release/*" => NO_ONE, "main" => MAINTAINERS)
    assert_green

    @gitlab.protected_branches.replace("release/3" => NO_ONE, "rel*" => MAINTAINERS)
    assert_red "accepts direct pushes from Maintainers", "rule `rel*`"
  end

  # --- stable tags ---

  BOT = { "id" => 900, "username" => "group_5_bot_ab12" }.freeze
  PERSON = { "id" => 7, "username" => "mrossi" }.freeze

  # A tag with its Release as ci/bin/promote leaves them (ADR 0021).
  def promoted(version, author: BOT, candidate: "#{version}-rc.2")
    @gitlab.tags[version] = "deadbeef"
    @gitlab.releases[version] = { "tag_name" => version, "author" => author, "description" => <<~MARKDOWN }
      Promoted from the release candidate the testers accepted, with the same image.

      - Release candidate: `#{candidate}`
      - Image digest: `sha256:#{'a' * 64}`
      - Promoted by: `mrossi`
      - Ticket with the testers' OK: #8529
    MARKDOWN
  end

  def candidate(tag) = @gitlab.tags[tag] = "cafe"

  def test_promoted_versions_are_green
    candidate("3.9.0-rc.2")
    promoted("3.9.0")
    promoted("3.10.0")

    assert_green
  end

  def test_a_stable_tag_without_a_release_is_reported
    candidate("3.9.0-rc.1")
    @gitlab.tags["3.10.0"] = "deadbeef"

    # Perhaps an interrupted promotion, which starting it again finishes.
    assert_red "dev/app: the stable tag 3.10.0 has no Release", "start the job atom-ci-promote again", "If someone made the tag by hand, delete it"
  end

  def test_a_stable_tag_released_by_a_person_is_reported
    candidate("3.9.0-rc.1")
    promoted("3.9.0", author: PERSON)

    assert_red "the Release of the stable tag 3.9.0 was made by mrossi", "Delete the tag 3.9.0", "Code > Tags", "no higher version is stable"
  end

  # The promotion made it and someone edited it: deleting the tag would delete a genuine release.
  def test_a_release_that_lost_its_record_is_reported_without_deleting_it
    candidate("3.9.0-rc.1")
    promoted("3.9.1", candidate: "3.9.0-rc.1")
    promoted("3.9.2")
    @gitlab.releases["3.9.2"]["description"] = "Tests green"

    out = assert_red "Do not delete the tag", "- Release candidate: `3.9.2-rc.N`", "- Image digest: `sha256:"
    %w[3.9.1 3.9.2].each { |version| assert_includes out, "the Release of the stable tag #{version} does not record its promotion" }
    refute_includes out, "Delete the tag"
  end

  # The bot of a token that was replaced, or whose user GitLab deleted since: a genuine release.
  def test_a_release_of_a_former_token_is_green
    candidate("3.9.0-rc.2")
    promoted("3.9.0", author: { "id" => 800, "username" => "group_5_bot_old" })
    promoted("3.9.1", author: { "id" => 1, "username" => "ghost" })
    promoted("3.9.2", author: nil)

    assert_green
  end

  def test_versions_older_than_the_first_candidate_are_ignored
    %w[3.2.0 3.9.9 v3.11.0 archive/master].each { |tag| @gitlab.tags[tag] = "old" }
    candidate("3.10.0-rc.1")
    candidate("3.11.0-rc.1")
    assert_green

    @gitlab.tags["3.10.0"] = "deadbeef"
    assert_red "the stable tag 3.10.0"
  end

  # Without a candidate the app has not moved to the line's releases yet.
  def test_a_project_without_a_candidate_has_no_stable_tags_to_check
    %w[3.2.0 3.3.0-rc1 archive/feature-25-src-2026].each { |tag| @gitlab.tags[tag] = "old" }

    assert_includes assert_green, "no release candidate yet, so its stable tags are not checked"
  end

  def test_the_first_candidate_counts_even_when_its_tag_was_deleted
    promoted("3.9.0")
    @gitlab.tags["3.9.1"] = "deadbeef"
    candidate("3.10.0-rc.1")

    assert_red "the stable tag 3.9.1"
  end

  def test_every_page_of_the_tags_is_read
    candidate("3.0.0-rc.1")
    150.times { |patch| promoted("3.0.#{patch}") }
    assert_green

    @gitlab.tags["3.1.0"] = "deadbeef"
    assert_red "the stable tag 3.1.0"
  end

  # --- the projects ---

  # Two projects with their own settings: dev/app as set up, dev/other without any protection.
  def two_projects
    app = @gitlab
    @gitlab = FakeGitlab.new
    @gitlab.projects.merge!("dev/app" => app, "dev/other" => FakeGitlab.new)
    yield app, @gitlab.projects["dev/other"]
  ensure
    @gitlab.projects.each_value(&:stop)
  end

  def test_every_project_of_the_list_is_audited
    two_projects do
      [%w[dev/other dev/app], ["dev/other\ndev/app dev/app\n"]].each do |list|
        out = assert_red "dev/other: the tags `*`", "dev/other: the tags `*-rc.*`", "dev/other: the branch release/3", projects: list
        assert_equal 1, out.scan("dev/app: nothing to report").size, out
      end
    end
  end

  # One that cannot be read does not hide the findings of the others, nor its own found before.
  def test_a_project_that_cannot_be_audited_is_red_and_the_others_are_still_audited
    two_projects do |app, other|
      app.refuse = 500
      assert_red "dev/app: not audited", "HTTP 500", "dev/other: the tags `*`", projects: %w[dev/app dev/other]

      app.refuse = nil
      other.refuse = 500
      other.refuse_when = ->(_method, path) { path.end_with?("/protected_branches") }
      assert_red "dev/other: the tags `*`", "dev/other: not audited", "dev/app: nothing to report", projects: %w[dev/other dev/app]
    end
  end

  def test_an_access_level_without_a_value_does_not_stop_the_audit
    two_projects do |app, _other|
      app.protected_tags["*"] = [FakeGitlab.role(40).merge("access_level" => nil)]
      app.protected_branches["release/3"] = [FakeGitlab.role(0).merge("access_level" => nil)]

      assert_red "dev/app: not audited", "dev/other: the tags `*`", projects: %w[dev/app dev/other]
    end
  end

  def test_without_projects_it_is_a_usage_error
    [[" "], ["--all"], ["dev/app", "-v"]].each do |list|
      out, code = audit(*list)

      assert_equal 2, code, out
      assert_includes out, "usage: protection-audit PROJECT..."
    end
  end

  # --- the token ---

  def test_a_missing_token_is_an_error_even_with_the_jobs_other_tokens
    [nil, "", " "].each do |token|
      assert_red "ATOM_CI_AUDIT_TOKEN is not set", "Maintainer", "read_api", "host-app-release.md",
                 env: { "ATOM_CI_AUDIT_TOKEN" => token, "ATOM_CI_GITLAB_TOKEN" => "job-secret" }
    end
    assert_empty @gitlab.requests
  end

  def test_only_the_audit_token_is_sent
    assert_green env: { "ATOM_CI_AUDIT_TOKEN" => "audit-secret\n", "ATOM_CI_GITLAB_TOKEN" => "job-secret" }

    assert_equal [["audit-secret", nil]], @gitlab.requests.map { |request| request[:headers].values_at("private-token", "job-token") }.uniq
    assert_equal ["GET"], @gitlab.requests.map { |request| request[:method] }.uniq
  end

  def test_a_token_that_cannot_be_sent_is_an_error
    out = assert_red "dev/app: not audited", env: { "ATOM_CI_AUDIT_TOKEN" => "audit\nsecret" }
    refute_match(/^secret/, out)
  end

  # 401 expired; 403 a role below Maintainer; 404 a project the token may not even see.
  def test_a_refused_token_is_an_error
    [401, 403, 404].each do |status|
      @gitlab.refuse = status

      out = assert_red "dev/app: not audited", "HTTP #{status}", "Maintainer", "read_api"
      refute_includes out, "nothing to report"
    end
  end

  def test_a_token_that_may_read_only_a_part_is_an_error
    @gitlab.refuse = 403
    %w[/protected_tags /protected_branches /repository/tags /releases].each do |part|
      @gitlab.refuse_when = ->(_method, path) { path.end_with?(part) }

      refute_includes assert_red("dev/app: not audited", "HTTP 403"), "nothing to report"
    end
  end

  def test_an_answer_that_repeats_the_token_does_not_put_it_in_the_log
    @gitlab.refuse = 403
    @gitlab.refusal_body = "PRIVATE-TOKEN: audit-secret"

    assert_red "not audited", "PRIVATE-TOKEN: [token]"
  end

  # A TLS fault, a page of a proxy with status 200, or JSON that is not what was asked.
  def test_an_answer_that_is_not_gitlabs_is_an_error
    assert_red "dev/app: not audited", env: { "CI_API_V4_URL" => @gitlab.url.sub("http:", "https:") }
    @gitlab.refuse = 200
    ["<html>maintenance</html>", '{"message":"ok"}', '[{"id":1}]', "[null]"].each do |body|
      @gitlab.refusal_body = body

      refute_includes assert_red("dev/app: not audited"), "nothing to report"
    end
  end

  def test_outside_ci_it_says_which_variable_is_missing
    assert_red "CI_API_V4_URL is not set", env: { "CI_API_V4_URL" => nil }
  end
end
