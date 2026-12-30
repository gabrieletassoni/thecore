# frozen_string_literal: true

# Tests ci/bin/github-release, the GitHub publish job's release evidence (ADR 0016, thecore#53):
# `draft` creates the GitHub release <version> as a draft with every asset BEFORE the gem is pushed,
# so a refused upload stops the release; `publish` turns that draft into the release after the gem
# and the tag are pushed; `finish`, on a re-run, publishes the draft a failed run left after the tag.
# `gh` is a fake that behaves like gh 2.x: `release create` fails when an asset file is missing or the
# upload is refused, `api --jq` runs the filter on the repository's releases (FAKE_GH_RELEASES).
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "json"
require_relative "support/git_checkout"

class GithubReleaseTest < Minitest::Test
  include GitCheckout

  SCRIPT = File.expand_path("../bin/github-release", __dir__)

  FAKE_GH = <<~'SH'
    #!/usr/bin/env bash
    # One line per call, arguments separated by tabs.
    (IFS=$'\t'; echo "$*") >> "$FAKE_GH_LOG"
    case "$1 $2" in
      "release create")
        shift 2
        files=()
        while [ $# -gt 0 ]; do
          case "$1" in
            --title|--notes|--target) shift 2 ;;
            --*) shift ;;
            *) files+=("$1"); shift ;;
          esac
        done
        for f in "${files[@]:1}"; do
          [ -f "$f" ] || { echo "open $f: no such file or directory" >&2; exit 1; }
          basename "$f" >> "$FAKE_GH_UPLOADS"
        done
        exit "${FAKE_GH_CREATE_EXIT:-0}" ;;
      "api repos/"*)
        while [ $# -gt 0 ]; do
          if [ "$1" = "--jq" ]; then jq -r "$2" <<< "${FAKE_GH_RELEASES:-[]}"; exit; fi
          shift
        done
        exit 0 ;;
    esac
    exit 0
  SH

  def setup
    @dir = Dir.mktmpdir
    @bin = Dir.mktmpdir
    File.write(File.join(@bin, "gh"), FAKE_GH)
    File.chmod(0o755, File.join(@bin, "gh"))
    @log = File.join(@bin, "calls.log")
    @uploads = File.join(@bin, "uploads.log")
    write("thecore_demo.gemspec", "")
    write("sbom/thecore_demo-3.1.0.cdx.json", "{}")
    write("sbom/thecore_demo-3.1.0.cdx.json.sha256", "abc  thecore_demo-3.1.0.cdx.json\n")
    write("test-reports/tmp/junit/TEST-Demo.xml", "<testsuite/>")
    write("security-reports/brakeman.json", "{}")
    write("security-reports/licences.txt", "ok\n")
  end

  def teardown
    FileUtils.remove_entry(@dir)
    FileUtils.remove_entry(@bin)
  end

  def write(path, body)
    FileUtils.mkdir_p(File.dirname(File.join(@dir, path)))
    File.write(File.join(@dir, path), body)
  end

  def run_script(*args, **env)
    full_env = {
      "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "FAKE_GH_LOG" => @log, "FAKE_GH_UPLOADS" => @uploads,
      "GITHUB_REPOSITORY" => "gabrieletassoni/thecore_demo", "GITHUB_SHA" => "0123abc"
    }.merge(env.transform_keys(&:to_s))
    out, status = Open3.capture2e(full_env, SCRIPT, *args, chdir: @dir)
    [out, status.exitstatus]
  end

  def calls = File.exist?(@log) ? File.readlines(@log, chomp: true).map { |l| l.split("\t") } : []

  def uploads = File.exist?(@uploads) ? File.readlines(@uploads, chomp: true).sort : []

  def releases(*list) = JSON.generate(list)

  def draft(id, version, target: "0123abc")
    { "id" => id, "tag_name" => version, "draft" => true, "target_commitish" => target }
  end

  # The ids of the releases it published.
  def published = calls.select { |c| c.include?("PATCH") && c.include?("draft=false") }.map { |c| c.grep(/releases/).first[/\d+\z/].to_i }

  # The ATOM's checkout with the version tagged, as a failed run leaves it. Out: the tagged commit.
  def tag(version)
    git(@dir, "init", "--quiet")
    git(@dir, "commit", "--quiet", "--allow-empty", "-m", "release")
    git(@dir, "tag", "-a", version, "-m", "Version #{version}")
    git(@dir, "rev-parse", "HEAD").strip
  end

  def test_draft_creates_a_draft_release_with_every_asset_named_after_the_version
    out, code = run_script("draft", "3.1.0")

    assert_equal 0, code, out
    create = calls.find { |c| c[0..1] == %w[release create] }
    assert create, out
    assert_equal "3.1.0", create[2]
    assert_includes create, "--draft"
    assert_equal "0123abc", create[create.index("--target") + 1]
    assert_equal %w[
      thecore_demo-3.1.0-TEST-Demo.xml thecore_demo-3.1.0-brakeman.json thecore_demo-3.1.0-licences.txt
      thecore_demo-3.1.0.cdx.json thecore_demo-3.1.0.cdx.json.sha256
    ], uploads
  end

  def test_a_refused_upload_fails_the_draft
    out, code = run_script("draft", "3.1.0", FAKE_GH_CREATE_EXIT: "1")

    refute_equal 0, code, out
  end

  def test_no_sbom_no_draft
    FileUtils.rm(File.join(@dir, "sbom/thecore_demo-3.1.0.cdx.json.sha256"))
    out, code = run_script("draft", "3.1.0")

    refute_equal 0, code, out
    assert_empty calls.select { |c| c[0..1] == %w[release create] }
  end

  def test_draft_without_junit_or_security_reports_carries_the_sbom
    FileUtils.rm_rf(File.join(@dir, "test-reports"))
    FileUtils.rm_rf(File.join(@dir, "security-reports"))
    out, code = run_script("draft", "3.1.0")

    assert_equal 0, code, out
    assert_equal %w[thecore_demo-3.1.0.cdx.json thecore_demo-3.1.0.cdx.json.sha256], uploads
  end

  def test_a_rerun_deletes_the_draft_a_failed_run_left_behind
    out, code = run_script("draft", "3.1.0", FAKE_GH_RELEASES: releases(draft(42, "3.1.0")))

    assert_equal 0, code, out
    delete = calls.index { |c| c.include?("DELETE") }
    create = calls.index { |c| c[0..1] == %w[release create] }
    assert delete, out
    assert_includes calls[delete], "repos/gabrieletassoni/thecore_demo/releases/42"
    assert_operator delete, :<, create
  end

  def test_publish_turns_the_draft_into_the_release
    out, code = run_script("publish", "3.1.0", FAKE_GH_RELEASES: releases(draft(42, "3.1.0")))

    assert_equal 0, code, out
    patch = calls.find { |c| c.include?("PATCH") }
    assert patch, out
    assert_includes patch, "repos/gabrieletassoni/thecore_demo/releases/42"
    assert_includes patch, "draft=false"
  end

  def test_publish_without_a_draft_fails
    out, code = run_script("publish", "3.1.0")

    refute_equal 0, code, out
    assert_empty calls.select { |c| c.include?("PATCH") }
  end

  # Another run may have finished this release between this run's tag and its publication.
  def test_publish_accepts_a_release_already_published
    out, code = run_script("publish", "3.1.0", FAKE_GH_RELEASES: releases(draft(42, "3.1.0").merge("draft" => false)))

    assert_equal 0, code, out
    assert_empty published
  end

  # --- finish: a run whose version is already tagged ---

  def test_finish_publishes_the_draft_of_the_tagged_commit
    commit = tag("3.1.0")
    out, code = run_script("finish", "3.1.0", FAKE_GH_RELEASES: releases(draft(42, "3.1.0", target: commit)))

    assert_equal 0, code, out
    assert_equal [42], published
  end

  def test_finish_never_publishes_the_draft_of_another_version
    commit = tag("3.1.0")
    out, code = run_script("finish", "3.1.0",
                           FAKE_GH_RELEASES: releases(draft(43, "3.1.1", target: commit), draft(44, "13.1.0", target: commit)))

    assert_equal 0, code, out
    assert_empty published
  end

  # Its SBOM and reports describe other code than the tag's.
  def test_finish_leaves_a_draft_made_from_another_commit_and_says_so
    tag("3.1.0")
    out, code = run_script("finish", "3.1.0", FAKE_GH_RELEASES: releases(draft(42, "3.1.0", target: "0123abc")))

    assert_equal 0, code, out
    assert_empty published
    assert_match(/^::warning.*3\.1\.0.*0123abc/, out)
  end

  def test_finish_has_nothing_to_do_when_the_release_is_published_or_was_never_made
    tag("3.1.0")
    [releases, releases(draft(42, "3.1.0").merge("draft" => false))].each do |existing|
      out, code = run_script("finish", "3.1.0", FAKE_GH_RELEASES: existing)

      assert_equal 0, code, out
      assert_empty published
      refute_match(/::warning/, out)
    end
  end

  def test_usage_error
    _out, code = run_script("ship", "3.1.0")

    assert_equal 2, code
  end
end
