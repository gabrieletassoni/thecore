# frozen_string_literal: true

# Tests the publish job of .github/workflows/atom-ci.yml: how it gets the gem server's credential
# (thecore_devcontainer#101). To RubyGems it always proves its identity (trusted publishing) and
# never uses an API key; to any other gem server it pushes with the key the caller passes. The step
# scripts are taken from the workflow and run as GitHub runs them (bash -eo pipefail) in an ATOM's
# checkout, with `curl` and `gem` stand-ins on the PATH; the rest is what the workflow declares.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "yaml"

class PublishJobTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/atom-ci.yml", __dir__)
  # RubyGems' official action, pinned by commit (v2.2.0).
  CREDENTIAL_ACTION = "rubygems/configure-rubygems-credentials@c6ca7f4bac0e29c9bde8eeae0a0a986b27efa05f"

  def setup
    @dir = Dir.mktmpdir
    @atom = File.join(@dir, "atom")
    @bin = File.join(@dir, "bin")
    @env = File.join(@dir, "github.env")
    @calls = File.join(@dir, "calls")
    FileUtils.mkdir_p([@atom, @bin])
    File.write(File.join(@atom, "demo_atom.gemspec"), "")
    # curl -sS --retry 3 -o /dev/null -w '%{http_code}' URL: prints only the status code.
    stub("curl", %(echo "curl $*" >> "$CALLS"; printf '%s' "${RUBYGEMS_ANSWER:-404}"))
    # gem build / gem push: records the call and the key it would use.
    stub("gem", %(echo "gem $* key=${GEM_HOST_API_KEY:-none}" >> "$CALLS"; [ "$1" != build ] || touch demo_atom-3.1.0.gem))
  end

  def teardown = FileUtils.rm_rf(@dir)

  def stub(name, body)
    path = File.join(@bin, name)
    File.write(path, "#!/bin/bash\n#{body}\n")
    File.chmod(0o755, path)
  end

  def workflow = YAML.load_file(WORKFLOW)
  def job = workflow.dig("jobs", "publish")
  def steps = job.fetch("steps")
  def step(name) = steps.find { |s| s["name"] == name } || flunk("no step '#{name}' in the publish job")

  # Runs a step's script with these variables (the job's and the earlier steps' GITHUB_ENV).
  # Out: what it wrote to GITHUB_ENV, its output, its status.
  def run_step(name, env)
    File.write(@env, "")
    full = { "GITHUB_ENV" => @env, "CALLS" => @calls, "PATH" => "#{@bin}:#{ENV.fetch('PATH')}" }.merge(env)
    out, status = Open3.capture2e(full, "bash", "-eo", "pipefail", "-c", step(name).fetch("run"), chdir: @atom)
    [File.readlines(@env, chomp: true).to_h { |line| line.split("=", 2) }, out, status]
  end

  def calls = File.exist?(@calls) ? File.readlines(@calls, chomp: true) : []

  def choose(target:, answer: "404")
    run_step("Choose how to publish",
             { "PUBLISH_TARGET" => target, "version" => "3.1.0", "RUBYGEMS_ANSWER" => answer })
  end

  # --- Choosing the path ---

  def test_rubygems_publishes_through_trusted_publishing
    env, out, status = choose(target: "rubygems")
    assert status.success?, out
    assert_equal({ "gem_name" => "demo_atom", "publish_with" => "trusted" }, env)
  end

  def test_another_gem_server_publishes_with_its_key_and_asks_rubygems_nothing
    env, out, status = choose(target: "https://gems.example.com/")
    assert status.success?, out
    assert_equal({ "gem_name" => "demo_atom", "publish_with" => "server" }, env)
    assert_empty calls
  end

  def test_a_version_already_on_rubygems_is_not_pushed_again
    env, out, status = choose(target: "rubygems", answer: "200")
    assert status.success?, out
    assert_equal({ "gem_name" => "demo_atom", "publish_with" => "none" }, env)
    assert_includes out, "demo_atom 3.1.0 is already on RubyGems: not pushing it again"
    assert_equal ["curl -sS --retry 3 -o /dev/null -w %{http_code} " \
                  "https://rubygems.org/api/v2/rubygems/demo_atom/versions/3.1.0.json"], calls
  end

  # --- Pushing the gem ---

  # server_key: the caller's RUBYGEMS_AUTH_TOKEN; credential: what the credential step exported.
  def push(publish_with:, target:, server_key: "", credential: nil)
    env = { "publish_with" => publish_with, "PUBLISH_TARGET" => target, "SERVER_KEY" => server_key,
            "GEM_HOST_API_KEY" => credential }
    run_step("Publish the gem", env)
  end

  def test_rubygems_pushes_with_the_short_lived_credential_even_if_a_key_is_passed
    _env, out, status = push(publish_with: "trusted", target: "rubygems", server_key: "rubygems_old",
                             credential: "rubygems_short_lived")
    assert status.success?, out
    assert_includes calls, "gem push ./demo_atom-3.1.0.gem key=rubygems_short_lived"
    refute_includes calls.join("\n"), "rubygems_old"
  end

  def test_another_gem_server_is_pushed_to_its_host_with_the_callers_key
    _env, out, status = push(publish_with: "server", target: "https://gems.example.com/", server_key: "server-key")
    assert status.success?, out
    assert_includes calls, "gem push --host https://gems.example.com/ ./demo_atom-3.1.0.gem key=server-key"
  end

  # GitHub refuses the whole run of a caller that passes a secret the line does not declare, so the
  # secret stays: other gem servers need it, and a stale caller to RubyGems still starts.
  def test_the_callers_key_stays_an_optional_secret_and_reaches_only_the_push
    secrets = (workflow["on"] || workflow[true]).dig("workflow_call", "secrets")
    assert_equal ["RUBYGEMS_AUTH_TOKEN"], secrets.keys
    assert_equal false, secrets.dig("RUBYGEMS_AUTH_TOKEN", "required")
    using = steps.select { |s| s.to_s.include?("secrets.RUBYGEMS_AUTH_TOKEN") }
    assert_equal ["Publish the gem"], using.map { |s| s["name"] }
    assert_equal({ "SERVER_KEY" => "${{ secrets.RUBYGEMS_AUTH_TOKEN }}" }, step("Publish the gem")["env"],
                 "GEM_HOST_API_KEY set here would hide the credential step's one")
  end

  def test_nothing_is_pushed_when_rubygems_already_has_the_version
    assert_includes step("Publish the gem")["if"], "env.publish_with != 'none'"
  end

  # --- The credential ---

  def test_only_the_trusted_path_asks_rubygems_for_a_credential_with_its_official_action_pinned
    credential = step("Get a RubyGems credential")
    assert_equal CREDENTIAL_ACTION, credential["uses"]
    assert_equal "env.version_exists == 'false' && env.publish_with == 'trusted'", credential["if"]
    assert_equal({ "owner" => "${{ inputs.rubygems-owner }}" }, credential["with"],
                 "otherwise default inputs: trusted publishing on https://rubygems.org")
    names = steps.map { |s| s["name"] }
    assert_operator names.index("Choose how to publish"), :<, names.index("Get a RubyGems credential")
    assert_operator names.index("Get a RubyGems credential"), :<, names.index("Publish the gem")
  end

  def test_a_refused_credential_says_what_to_register
    help = step("Say what to register on RubyGems")
    assert_equal "failure() && steps.credential.outcome == 'failure'", help["if"]
    _env, out, status = run_step(help["name"], { "gem_name" => "demo_atom", "REPOSITORY" => "someone/demo_atom" })
    assert status.success?, "it explains; the credential step is the red one: #{out}"
    assert_match(/\A::error title=No trusted publisher for demo_atom on RubyGems::/, out)
    ["https://rubygems.org/gems/demo_atom/trusted_publishers", "repository someone/demo_atom",
     "workflow repository gabrieletassoni/thecore", "workflow file atom-ci.yml", "no environment",
     "nothing was pushed or tagged"].each { |value| assert_includes out, value }
  end

  # A gem never published is created through a pending trusted publisher only when the workflow names
  # the RubyGems.org account that will own it (rubygems.org Pusher#missing_pending_owner?): the action's
  # `owner` input, sent only when it is not empty (configure-rubygems-credentials v2.2.0).
  def test_the_caller_may_name_the_account_that_owns_a_new_gem
    input = workflow.dig("on", "workflow_call", "inputs", "rubygems-owner") ||
            workflow.dig(true, "workflow_call", "inputs", "rubygems-owner")
    refute_nil input, "expected an optional rubygems-owner input"
    assert_equal({ "type" => "string", "required" => false, "default" => "" }, input.slice("type", "required", "default"))
    assert_match(/pending trusted publisher/, input["description"])
  end

  def test_a_refused_credential_tells_a_new_gem_to_name_its_owner
    _env, out, = run_step("Say what to register on RubyGems",
                          { "gem_name" => "demo_atom", "REPOSITORY" => "someone/demo_atom" })
    assert_includes out, "rubygems-owner"
  end

  # A re-run uses the caller as it was at the failed run's commit, so an added input needs a new push.
  def test_a_refused_credential_says_when_to_push_and_when_to_re_run
    _env, out, = run_step("Say what to register on RubyGems",
                          { "gem_name" => "demo_atom", "REPOSITORY" => "someone/demo_atom" })
    assert_includes out, "add it and push to release/3, which starts the release (a re-run would use the old caller)"
    assert_includes out, "Otherwise re-run this workflow"
  end

  # --- A new gem refused at the push: its pending publisher is registered, its owner is not named ---

  def explain_refused_push(owner: "", answer: "404")
    run_step("Say how a new gem names its owner",
             { "gem_name" => "demo_atom", "OWNER" => owner, "RUBYGEMS_ANSWER" => answer })
  end

  def test_a_new_gem_refused_at_the_push_is_told_to_name_its_owner_and_push
    _env, out, status = explain_refused_push
    assert status.success?, "it explains; the push is the red step: #{out}"
    assert_match(/\A::error title=demo_atom is new on RubyGems and its caller names no owner::/, out)
    ["rubygems-owner", "https://rubygems.org/profile/oidc/pending_trusted_publishers",
     "push to release/3, which starts the release (a re-run would use the old caller)",
     "nothing was pushed or tagged"].each { |value| assert_includes out, value }
    assert_includes calls.first, "https://rubygems.org/api/v1/gems/demo_atom.json"
  end

  def test_any_other_refused_push_gets_no_misleading_advice
    [{ answer: "200" }, { answer: "000" }, { owner: "12345" }].each do |cause|
      _env, out, status = explain_refused_push(**cause)
      assert status.success?, out
      refute_includes out, "::error", cause.inspect
    end
  end

  def test_the_advice_follows_only_a_refused_trusted_push
    push = step("Publish the gem")
    help = step("Say how a new gem names its owner")
    assert_equal "failure() && steps.#{push.fetch('id')}.outcome == 'failure' && env.publish_with == 'trusted'", help["if"]
    assert_equal({ "OWNER" => "${{ inputs.rubygems-owner }}" }, help["env"])
    assert_equal steps.index(push) + 1, steps.index(help)
  end

  # --- A version already tagged ---

  # A run that failed between the tag and the release's publication left the release a draft.
  def test_a_run_on_a_tagged_version_only_finishes_its_release
    tagged = steps.reject { |s| s["if"].to_s.include?("env.version_exists == 'false'") || s["if"].to_s.include?("failure()") }
    assert_equal ["Finish a release left as a draft"], tagged.filter_map { |s| s["name"] } - ["Check if version already exists"]
    finish = step("Finish a release left as a draft")
    assert_equal "env.version_exists == 'true'", finish["if"]
    assert_equal '.atom-ci/ci/bin/github-release finish "$version"', finish["run"].strip
    assert_equal({ "GH_TOKEN" => "${{ github.token }}" }, finish["env"])
    line = tagged.find { |s| s.dig("with", "path") == ".atom-ci" }
    refute_nil line, "the line's scripts are checked out on a tagged version too"
    assert_operator steps.index(line), :<, steps.index(finish)
  end

  def test_a_refused_credential_leaves_no_version_tag
    names = steps.map { |s| s["name"] }
    assert_operator names.index("Get a RubyGems credential"), :<, names.index("Set git tag")
    ["Set git tag", "Publish the release"].each do |name|
      refute_match(/always\(\)|failure\(\)|cancelled\(\)/, step(name)["if"], "#{name} runs only after green steps")
    end
  end

  # --- Permissions ---

  def test_only_the_publish_job_asks_for_the_identity_token
    assert_equal({ "contents" => "read" }, workflow["permissions"])
    assert_equal({ "contents" => "write", "id-token" => "write" }, job["permissions"])
    others = workflow["jobs"].reject { |name, _| name == "publish" }.select { |_, j| j.key?("permissions") }
    assert_empty others.keys
  end

  def test_the_publish_job_runs_only_at_the_release_moment
    assert_equal "github.event_name == 'push' && github.ref == 'refs/heads/release/3'", job["if"]
  end
end
