# frozen_string_literal: true

# Tests ci/bin/rc-deploy (thecore#70) as the job runs it: a host app's checkout with its deploy targets,
# and a docker-deploy.sh on the PATH in place of the Thecore images' one.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"

class RcDeployTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/rc-deploy", __dir__)

  def setup
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    FileUtils.mkdir_p(File.join(@dir, "vendor/deploytargets"))
    write(@bin, "docker-deploy.sh", "#!/usr/bin/env bash\necho \"$TARGETENV $THECORE_IMAGE_TAG $PWD\" >> #{@bin}/calls\nexit ${DEPLOY_EXIT:-0}\n")
    File.chmod(0o755, File.join(@bin, "docker-deploy.sh"))
    @remote = Dir.mktmpdir
    git(@remote, "init", "--quiet")
    git(@remote, "-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "--quiet", "--allow-empty", "-m", "x")
    tags("3.4.0-rc.1", "3.4.0-rc.2")
    git(@dir, "init", "--quiet")
    git(@dir, "remote", "add", "origin", @remote)
  end

  def teardown = [@dir, @bin, @remote].each { |dir| FileUtils.rm_rf(dir) }

  def git(dir, *args)
    out, status = Open3.capture2e("git", *args, chdir: dir)
    assert status.success?, out
  end

  def tags(*names) = names.each { |name| git(@remote, "-c", "tag.gpgSign=false", "tag", name) }

  def write(base, path, body = "x\n")
    FileUtils.mkdir_p(File.dirname(File.join(base, path)))
    File.write(File.join(base, path), body)
  end

  def target(provider, host: "docker_dev_host", env: "app.env")
    write(@dir, "vendor/deploytargets/#{provider}/#{host}") if host
    write(@dir, "vendor/deploytargets/#{provider}/#{env}") if env
  end

  def deploy(env = {})
    base = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "CI_COMMIT_TAG" => "3.4.0-rc.2", "TARGETENV" => nil, "THECORE_IMAGE_TAG" => nil }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, chdir: @dir)
    [out, status.exitstatus]
  end

  def calls = File.exist?(File.join(@bin, "calls")) ? File.readlines(File.join(@bin, "calls"), chomp: true) : []

  # docker-deploy.sh itself goes through every target.
  def test_the_candidate_goes_to_every_test_target
    target("labs")
    target("uat")
    out, code = deploy

    assert_equal 0, code, out
    assert_equal ["dev 3.4.0-rc.2 #{File.realpath(@dir)}"], calls
    assert_includes out, "labs/app.env"
    assert_includes out, "uat/app.env"
  end

  def test_a_failed_deploy_is_red
    target("labs")
    out, code = deploy("DEPLOY_EXIT" => "2")

    assert_equal 1, code, out
    assert_includes out, "3.4.0-rc.2 is not installed on every test target"
    assert_includes out, "host-app-release.md"
  end

  def test_without_an_active_test_target_nothing_is_deployed_and_the_log_says_so
    [-> {}, -> { target("labs", host: "docker_dev_host.disabled") }, -> { target("customer", host: "docker_host") },
     -> { FileUtils.rm_rf(File.join(@dir, "vendor")) }].each do |arrange|
      arrange.call
      out, code = deploy

      assert_equal 0, code, out
      assert_includes out, "No deploy was made"
      assert_empty calls
    end
  end

  # A slow or retried older candidate must not replace the one the testers have.
  def test_a_superseded_candidate_is_not_deployed
    target("labs")
    tags("3.4.0-rc.10")
    out, code = deploy

    assert_equal 1, code, out
    assert_includes out, "3.4.0-rc.10"
    assert_empty calls
  end

  def test_other_versions_and_tags_do_not_supersede_a_candidate
    target("labs")
    tags("3.5.0-rc.9", "13.4.0-rc.9", "3.4.0-rc9", "3.4.0-rc.9-old", "3.3.0")
    out, code = deploy

    assert_equal 0, code, out
  end

  def test_when_the_tags_cannot_be_read_nothing_is_deployed
    target("labs")
    FileUtils.rm_rf(@remote)
    out, code = deploy

    assert_equal 1, code, out
    assert_includes out, "retry this job"
    assert_empty calls
  end

  # GitLab's runner clones as root and the job runs as another user: git then ignores the checkout. The
  # variable is git's own way to simulate it, and applies to the local "origin" too: that one is trusted.
  def test_a_checkout_of_another_user_is_deployed
    target("labs")
    write(@bin, "gitconfig", "[safe]\n\tdirectory = #{File.realpath(@remote)}/.git\n")
    out, code = deploy("GIT_TEST_ASSUME_DIFFERENT_OWNER" => "1", "GIT_CONFIG_GLOBAL" => File.join(@bin, "gitconfig"))

    assert_equal 0, code, out
    assert_equal ["dev 3.4.0-rc.2 #{File.realpath(@dir)}"], calls
  end

  # docker-deploy.sh removes a provider's files from the host after its first installation.
  def test_two_installations_of_one_provider_are_refused_before_any_deploy
    target("labs")
    target("labs", env: "second.env")
    out, code = deploy

    assert_equal 1, code, out
    assert_includes out, "vendor/deploytargets/labs has 2"
    assert_empty calls
  end

  # An active target that would install nothing is a mistake, not an app without a test server.
  def test_a_test_target_without_an_installation_is_red_before_any_deploy
    target("labs")
    target("uat", env: nil)
    out, code = deploy

    assert_equal 1, code, out
    assert_includes out, "vendor/deploytargets/uat"
    assert_empty calls
  end

  def test_outside_a_candidates_pipeline_it_deploys_nothing
    target("labs")
    [nil, "", "3.4.0", "3.4.0-rc1"].each do |tag|
      out, code = deploy("CI_COMMIT_TAG" => tag)

      assert_equal 2, code, out
      assert_empty calls
    end
  end
end
