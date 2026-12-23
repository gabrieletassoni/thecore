# frozen_string_literal: true

# Tests ci/bin/coverage-floor-base as a command line, in real git checkouts: a shallow clone of a
# local "origin", as CI checks a repo out, with the CI's variables naming the base commit. Out: the
# host's .coverage-floor.yml as it is on the base commit, which the host test job compares with
# the working tree's to refuse a lowered floor (thecore#55).
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"

class CoverageFloorBaseTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/coverage-floor-base", __dir__)
  ZEROS = "0" * 40

  def setup
    @dir = Dir.mktmpdir
    @origin = File.join(@dir, "origin")
    @work = File.join(@dir, "work")
    git(@dir, "init", "--quiet", "-b", "release/3", @work)
    git(@work, "config", "user.email", "ci@example.com")
    git(@work, "config", "user.name", "CI")
    @first = commit("line: 80\nbranch: 60\n")
    @second = commit("line: 82\nbranch: 60\n")
    git(@dir, "clone", "--quiet", "--bare", @work, @origin)
    @out = File.join(@dir, "base-floor.yml")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def git(dir, *args)
    out, status = Open3.capture2e("git", *args, chdir: dir)
    raise "git #{args.join(' ')}: #{out}" unless status.success?

    out.strip
  end

  def commit(floor)
    floor ? File.write(File.join(@work, ".coverage-floor.yml"), floor) : FileUtils.rm_f(File.join(@work, ".coverage-floor.yml"))
    File.write(File.join(@work, "app.rb"), rand.to_s)
    git(@work, "add", "-A")
    git(@work, "commit", "--quiet", "-m", "change")
    git(@work, "rev-parse", "HEAD")
  end

  # A depth-1 clone of origin's tip, as GitHub's checkout and a shallow GitLab clone leave it.
  def checkout
    ci = File.join(@dir, "ci")
    FileUtils.rm_rf(ci)
    git(@dir, "clone", "--quiet", "--depth", "1", "--branch", "release/3", "file://#{@origin}", ci)
    ci
  end

  CI_VARIABLES = %w[ATOM_CI_FLOOR_BASE CI_MERGE_REQUEST_DIFF_BASE_SHA CI_COMMIT_BEFORE_SHA CI_DEFAULT_BRANCH
                    ATOM_CI_DEFAULT_BRANCH].freeze

  def run_base(env)
    full = CI_VARIABLES.to_h { |name| [name, nil] }.merge(env)
    out, status = Open3.capture2e(full, SCRIPT, @out, chdir: checkout)
    [out, status.exitstatus]
  end

  def test_the_floor_at_the_commit_before_the_push
    out, code = run_base("CI_COMMIT_BEFORE_SHA" => @first)

    assert_equal 0, code, out
    assert_equal "line: 80\nbranch: 60\n", File.read(@out)
    assert_includes out, @first
  end

  def test_an_explicit_base_wins_over_the_platform_variables
    out, code = run_base("ATOM_CI_FLOOR_BASE" => @first, "CI_COMMIT_BEFORE_SHA" => @second)

    assert_equal 0, code, out
    assert_equal "line: 80\nbranch: 60\n", File.read(@out)
  end

  def test_a_merge_request_compares_with_its_diff_base
    out, code = run_base("CI_MERGE_REQUEST_DIFF_BASE_SHA" => @first, "CI_COMMIT_BEFORE_SHA" => ZEROS)

    assert_equal 0, code, out
    assert_equal "line: 80\nbranch: 60\n", File.read(@out)
  end

  def test_a_new_branch_falls_back_to_the_default_branch
    out, code = run_base("CI_COMMIT_BEFORE_SHA" => ZEROS, "CI_DEFAULT_BRANCH" => "release/3")

    assert_equal 0, code, out
    assert_equal "line: 82\nbranch: 60\n", File.read(@out)
  end

  def test_an_unreachable_base_falls_back_to_the_next_candidate
    out, code = run_base("CI_COMMIT_BEFORE_SHA" => "1" * 40, "ATOM_CI_DEFAULT_BRANCH" => "release/3")

    assert_equal 0, code, out
    assert_equal "line: 82\nbranch: 60\n", File.read(@out)
  end

  def test_a_base_without_a_floor_writes_nothing_and_passes
    third = commit(nil)
    commit("line: 70\nbranch: 50\n")
    git(@work, "push", "--quiet", @origin, "release/3")

    out, code = run_base("CI_COMMIT_BEFORE_SHA" => third)

    assert_equal 0, code, out
    refute_path_exists @out
    assert_includes out, "no .coverage-floor.yml"
  end

  def test_no_base_found_fails_without_writing
    out, code = run_base("CI_COMMIT_BEFORE_SHA" => ZEROS)

    assert_equal 2, code, out
    refute_path_exists @out
    assert_includes out, "No base commit"
  end
end
