# frozen_string_literal: true

# Tests ci/bin/rc-image (ci/scripts/rc_image.rb, thecore#70) as the job runs it: a host app's checkout with the
# gem SBOM of the sbom job, a fake GitLab and a fake registry, and stand-ins on the PATH for the Thecore
# images' app-compile.sh and image-sbom.sh, which write what the real ones write.
require "minitest/autorun"
require "digest"
require "fileutils"
require "json"
require "open3"
require "tmpdir"
require_relative "support/fake_gitlab"
require_relative "support/fake_registry"

class RcImageTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/rc-image", __dir__)
  TAG = "3.4.0-rc.2"
  SBOM = "sbom/image-backend-#{TAG}.cdx.json"
  SCAN = "security-reports/trivy-image-backend.json"

  def setup
    @gitlab = FakeGitlab.new
    @registry = FakeRegistry.new
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    File.write(File.join(@dir, "version"), "3.4.0\n")
    write_gem_sbom
    write_reports = <<~SH
      mkdir -p sbom security-reports
      echo "$1 sbom" > #{SBOM}
      (cd sbom && sha256sum image-backend-#{TAG}.cdx.json > image-backend-#{TAG}.cdx.json.sha256)
      echo "$1 scan" > #{SCAN}
    SH
    stub("image-tag.sh", ":") # What tells images that take the tag from the pipeline from older ones.
    stub("sudo", "[ \"$1\" = -E ] && shift\nexec \"$@\"")
    stub("app-compile.sh", "echo \"build $THECORE_IMAGE_TAG\" >> #{@bin}/calls\nls -A > #{@bin}/context\n" \
                           "[ -n \"${BUILD_FAILS:-}\" ] && exit 1\nset -- built\n#{write_reports}" \
                           "[ -n \"${PUSHES_NOTHING:-}\" ] || { touch #{@bin}/pushed; while [ -e #{@bin}/pushed ]; do sleep 0.01; done; }")
    stub("image-sbom.sh", "echo \"sbom $1\" >> #{@bin}/calls\nset -- again\n#{write_reports}")
  end

  def teardown
    [@gitlab, @registry].each(&:stop)
    [@dir, @bin].each { |dir| FileUtils.remove_entry(dir) }
  end

  def stub(name, body)
    File.write(File.join(@bin, name), "#!/usr/bin/env bash\n#{body}\n")
    File.chmod(0o755, File.join(@bin, name))
  end

  def write_gem_sbom
    FileUtils.mkdir_p(File.join(@dir, "sbom"))
    body = JSON.generate("bomFormat" => "CycloneDX", "metadata" => { "component" => { "version" => "3.4.0" } })
    File.write(File.join(@dir, "sbom/demo-app-3.4.0.cdx.json"), body)
    File.write(File.join(@dir, "sbom/demo-app-3.4.0.cdx.json.sha256"), "#{Digest::SHA256.hexdigest(body)}  demo-app-3.4.0.cdx.json\n")
  end

  # A job starts from a fresh checkout with the sbom job's artifact.
  def fresh_checkout
    FileUtils.rm_rf(%w[sbom security-reports].map { |d| File.join(@dir, d) })
    write_gem_sbom
  end

  # The stand-in's push: app-compile.sh says when, and waits for the image to be in the registry.
  def build(env = {})
    pushed = File.join(@bin, "pushed")
    watcher = Thread.new { sleep 0.005 until File.exist?(pushed); push_image; FileUtils.rm_f(pushed) }
    run_job(env)
  ensure
    watcher.kill
  end

  def run_job(env)
    base = { "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "CI_COMMIT_TAG" => TAG, "CI_COMMIT_SHA" => "deadbeef",
             "CI_API_V4_URL" => @gitlab.url, "CI_PROJECT_ID" => "42", "CI_JOB_TOKEN" => "job-secret",
             "CI_REGISTRY" => @registry.host, "CI_REGISTRY_IMAGE" => "#{@registry.host}/dev/app",
             "CI_REGISTRY_USER" => "ci", "CI_REGISTRY_PASSWORD" => "registry-secret",
             "ATOM_CI_SBOM_APP_NAME" => "demo-app", "ATOM_CI_SBOM_APP_VERSION_FILE" => nil,
             "ATOM_CI_GITLAB_TOKEN" => nil, "ATOM_CI_RETRY_SLEEP" => "0", "THECORE_IMAGE_TAG" => nil }
    out, status = Open3.capture2e(base.merge(env), SCRIPT, chdir: @dir)
    refute_match(/job-secret|registry-secret/, out)
    [out, status.exitstatus]
  end

  def push_image = @registry.push("dev/app/backend", TAG, '{"schemaVersion":2}')
  def calls = File.exist?(File.join(@bin, "calls")) ? File.readlines(File.join(@bin, "calls"), chomp: true) : []
  def read(path) = File.read(File.join(@dir, path))

  def test_the_image_is_built_under_the_candidates_tag
    out, code = build

    assert_equal 0, code, out
    assert_equal ["build #{TAG}"], calls
    assert_equal "built sbom\n", read(SBOM)
    assert_equal "built scan\n", read(SCAN)
  end

  # The CI's own files stay out of the image, and the gem SBOM out of this job's artifact.
  def test_the_build_context_has_the_app_only
    FileUtils.mkdir_p(File.join(@dir, ".atom-ci/ci"))
    build

    assert_equal ["version"], File.readlines(File.join(@bin, "context"), chomp: true)
    refute File.exist?(File.join(@dir, "sbom/demo-app-3.4.0.cdx.json"))
  end

  def test_without_the_gem_sbom_nothing_is_built
    FileUtils.rm_rf(File.join(@dir, "sbom"))
    out, code = build

    assert_equal 1, code, out
    assert_empty calls
  end

  def test_a_failed_build_is_red_and_the_job_can_run_again
    out, code = build("BUILD_FAILS" => "1")
    assert_equal 1, code, out

    fresh_checkout
    out, code = build
    assert_equal 0, code, out
    assert_equal ["build #{TAG}"] * 2, calls
  end

  def test_a_build_that_leaves_no_image_in_the_registry_is_red
    out, code = build("PUSHES_NOTHING" => "1")

    assert_equal 1, code, out
    assert_includes out, "is not in the registry"
  end

  # Older images ignore the pipeline's tag: they would push the stable X.Y.Z.
  def test_a_job_image_that_ignores_the_candidates_tag_builds_nothing
    FileUtils.rm(File.join(@bin, "image-tag.sh"))
    out, code = build

    assert_equal 1, code, out
    assert_includes out, "older than release candidates"
    assert_empty calls
  end

  def test_a_missing_variable_is_named
    out, code = build("CI_REGISTRY_USER" => nil)

    assert_equal 1, code, out
    assert_includes out, "CI_REGISTRY_USER"
    refute_includes out, "retry this job"
  end

  # --- run again when the image is already there: it may be the one under test, so it stays ---

  def test_a_pushed_image_is_never_built_again
    digest = push_image
    out, code = build

    assert_equal 0, code, out
    assert_equal ["sbom #{@registry.host}/dev/app/backend:#{TAG}"], calls
    assert_equal "again sbom\n", read(SBOM)
    assert_includes out, "already in the registry"
    assert_equal digest, @registry.tags["dev/app/backend:#{TAG}"]
  end

  # The evidence never changes: a second SBOM of the same image has another timestamp.
  def test_what_is_already_stored_of_the_image_is_taken_from_the_evidence
    push_image
    @gitlab.packages["sbom/#{TAG}/image-backend-#{TAG}.cdx.json"] = "stored sbom\n"
    @gitlab.packages["security-reports/#{TAG}/demo-app-3.4.0-trivy-image-backend.json"] = "stored scan\n"
    out, code = build

    assert_equal 0, code, out
    assert_empty calls
    assert_equal "stored sbom\n", read(SBOM)
    assert_equal "#{Digest::SHA256.hexdigest("stored sbom\n")}  image-backend-#{TAG}.cdx.json\n", read("#{SBOM}.sha256")
    assert_equal "stored scan\n", read(SCAN)
  end

  def test_only_what_is_missing_from_the_evidence_is_written_again
    push_image
    @gitlab.packages["sbom/#{TAG}/image-backend-#{TAG}.cdx.json"] = "stored sbom\n"
    out, code = build

    assert_equal 0, code, out
    assert_equal ["stored sbom\n", "again scan\n"], [read(SBOM), read(SCAN)]
    assert_equal "#{Digest::SHA256.hexdigest("stored sbom\n")}  image-backend-#{TAG}.cdx.json\n", read("#{SBOM}.sha256")
  end

  # The tag deleted and made again elsewhere: the image in the registry is not of this commit.
  def test_a_tag_made_again_on_another_commit_is_refused
    build
    fresh_checkout
    out, code = build("CI_COMMIT_SHA" => "cafe")

    assert_equal 1, code, out
    ["deadbeef", "next release candidate", "host-app-release.md"].each { |text| assert_includes out, text }
    assert_equal ["build #{TAG}"], calls
  end

  # --- answers that do not tell whether the image is there ---

  def test_when_the_registry_does_not_answer_nothing_is_built
    [{ "CI_REGISTRY_PASSWORD" => "wrong" }, { "CI_REGISTRY_IMAGE" => "127.0.0.1:1/dev/app", "CI_REGISTRY" => "127.0.0.1:1" }].each do |env|
      out, code = build(env)

      assert_equal 1, code, out
      assert_includes out, "retry this job"
      assert_empty calls
    end
  end

  def test_when_gitlab_refuses_nothing_is_built
    @gitlab.refuse = 401
    out, code = build

    assert_equal 1, code, out
    assert_empty calls
  end

  def test_outside_a_candidates_pipeline_it_builds_nothing
    [nil, "3.4.0", "3.4.0-rc1"].each do |tag|
      out, code = build("CI_COMMIT_TAG" => tag)

      assert_equal 2, code, out
      assert_empty calls
    end
  end
end
