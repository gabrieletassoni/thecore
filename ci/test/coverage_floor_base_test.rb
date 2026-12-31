# frozen_string_literal: true

# Tests ci/bin/coverage-floor-base as a command line, in real git checkouts: a shallow clone of a
# local "origin", as CI checks a repo out, with the CI's variables naming the branch and the push.
# Out: the host's .coverage-floor.yml as it is on the base commit, which the host test job compares
# with the working tree's to refuse a lowered floor (thecore#55).
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require_relative "support/git_checkout"

class CoverageFloorBaseTest < Minitest::Test
  include GitCheckout

  SCRIPT = File.expand_path("../bin/coverage-floor-base", __dir__)
  ZEROS = "0" * 40
  CI_VARIABLES = %w[ATOM_CI_FLOOR_BASE ATOM_CI_BEFORE_SHA ATOM_CI_DEFAULT_BRANCH CI_COMMIT_BEFORE_SHA CI_COMMIT_BRANCH CI_COMMIT_TAG
                    CI_DEFAULT_BRANCH CI_MERGE_REQUEST_DIFF_BASE_SHA GITHUB_REF_NAME GITHUB_REF_TYPE].freeze

  def setup
    @dir = Dir.mktmpdir
    init_work
    @first = push_floor("line: 80\nbranch: 60\n")
    @second = push_floor("line: 82\nbranch: 60\n")
    @out = File.join(@dir, "base-floor.yml")
  end

  def teardown = FileUtils.rm_rf(@dir)

  # Runs the script on a branch's pipeline, with the platform's variables given.
  def run_base(env, branch: "release/3")
    full = CI_VARIABLES.to_h { |name| [name, nil] }.merge(env)
    @stdout, @stderr, status = Open3.capture3(full, SCRIPT, @out, chdir: ci_checkout(branch: branch))
    status.exitstatus
  end

  def gitlab(branch, before: ZEROS)
    { "CI_COMMIT_BRANCH" => branch, "CI_COMMIT_BEFORE_SHA" => before, "CI_DEFAULT_BRANCH" => "release/3" }
  end

  def github(branch, before: ZEROS)
    { "GITHUB_REF_TYPE" => "branch", "GITHUB_REF_NAME" => branch, "ATOM_CI_BEFORE_SHA" => before,
      "ATOM_CI_DEFAULT_BRANCH" => "release/3" }
  end

  def assert_base(floor, commit, code)
    assert_equal 0, code, @stdout + @stderr
    assert_equal floor, File.read(@out)
    assert_includes @stdout, commit
  end

  def assert_no_base(code, message = "No base commit")
    assert_equal 2, code, @stdout + @stderr
    refute_path_exists @out
    assert_includes @stderr, message
  end

  # GitLab's runner checks out as root and the job runs as another user: git refuses the checkout
  # ("dubious ownership") unless told it is safe. The variable is git's own way to simulate it; the
  # base is the checked out commit, because a fetch would find the local "origin" owned by another too.
  def test_a_checkout_owned_by_another_user_is_read
    code = run_base(github("12/merge").merge("ATOM_CI_FLOOR_BASE" => @second, "GIT_TEST_ASSUME_DIFFERENT_OWNER" => "1"))

    assert_base "line: 82\nbranch: 60\n", @second, code
  end

  # --- a pull request (GitHub) ---

  def test_an_explicit_base_wins_over_the_branch
    code = run_base(github("12/merge", before: @second).merge("ATOM_CI_FLOOR_BASE" => @first))

    assert_base "line: 80\nbranch: 60\n", @first, code
  end

  def test_an_explicit_base_that_cannot_be_fetched_fails
    code = run_base(github("12/merge").merge("ATOM_CI_FLOOR_BASE" => "1" * 40))

    assert_no_base code
  end

  # --- the default branch ---

  def test_a_push_to_the_default_branch_compares_with_the_commit_before_it
    push_floor("line: 70\nbranch: 60\n")

    [gitlab("release/3", before: @first), github("release/3", before: @first)].each do |env|
      assert_base "line: 80\nbranch: 60\n", @first, run_base(env)
    end
  end

  # A schedule or a pipeline started by hand: no push, so HEAD against its first parent.
  def test_the_default_branch_without_a_push_compares_with_the_parent
    [ZEROS, "", nil].each do |before|
      assert_base "line: 80\nbranch: 60\n", @first, run_base(gitlab("release/3", before: before))
    end
  end

  # Not a silent comparison of the tip with itself.
  def test_an_unreachable_commit_before_the_push_fails
    assert_no_base run_base(gitlab("release/3", before: "1" * 40))
  end

  def test_the_first_commit_of_a_repo_is_the_adoption
    git(work, "checkout", "--quiet", "--orphan", "fresh")
    push_floor("line: 70\nbranch: 80\n")
    env = gitlab("fresh").merge("CI_DEFAULT_BRANCH" => "fresh")

    assert_equal 0, run_base(env, branch: "fresh"), @stdout + @stderr
    refute_path_exists @out
    assert_includes @stdout, "adoption"
  end

  def test_a_base_without_a_floor_writes_nothing_and_passes
    third = push_floor(nil)
    push_floor("line: 70\nbranch: 50\n")

    code = run_base(gitlab("release/3", before: third))

    assert_equal 0, code, @stdout + @stderr
    refute_path_exists @out
    assert_includes @stdout, "no .coverage-floor.yml"
  end

  # --- a release candidate's tag (GitLab) ---

  # Its commit is on the default branch, so the merge base would be the commit itself and no lowered
  # floor would ever be red.
  def candidate = gitlab(nil).merge("CI_COMMIT_TAG" => "3.4.0-rc.1")

  def stable(name, commit)
    git(work, "tag", "-a", name, "-m", name, commit)
    git(work, "push", "--quiet", origin, "refs/tags/#{name}")
  end

  def test_a_candidate_of_a_repo_without_a_stable_version_compares_with_the_parent
    stable("3.4.0-rc.1", @second)

    assert_base "line: 80\nbranch: 60\n", @first, run_base(candidate)
  end

  # One push can bring many commits: the parent may already have the lowered floor.
  def test_a_candidate_compares_with_the_last_stable_version
    stable("3.9.0", @first)
    stable("3.10.0", @second)
    push_floor("line: 50\nbranch: 60\n")
    push_floor("line: 50\nbranch: 60\n")

    assert_base "line: 82\nbranch: 60\n", @second, run_base(candidate)
    assert_includes @stdout, "3.10.0"
  end

  # The floor was adopted after that release.
  def test_a_stable_version_without_a_floor_leaves_the_parent
    without = push_floor(nil)
    stable("3.3.0", without)
    parent = push_floor("line: 70\nbranch: 60\n")
    push_floor("line: 60\nbranch: 60\n")

    assert_base "line: 70\nbranch: 60\n", parent, run_base(candidate)
  end

  # --- any other branch ---

  # The commit before the push is the branch's own, with the floor already lowered there.
  def test_a_second_push_of_a_branch_still_compares_with_where_it_left_the_default_branch
    git(work, "checkout", "--quiet", "-b", "feature/x")
    lowered = push_floor("line: 50\nbranch: 60\n")
    push_floor("line: 50\nbranch: 60\n")

    [gitlab("feature/x", before: lowered), github("feature/x", before: lowered)].each do |env|
      assert_base "line: 82\nbranch: 60\n", @second, run_base(env, branch: "feature/x")
    end
  end

  # The default branch raised its floor after the branch left it: the branch lowered nothing.
  def test_a_floor_raised_on_the_default_branch_meanwhile_is_not_the_base
    git(work, "checkout", "--quiet", "-b", "feature/x")
    push_floor("line: 82\nbranch: 60\n")
    git(work, "checkout", "--quiet", "release/3")
    push_floor("line: 95\nbranch: 90\n")

    assert_base "line: 82\nbranch: 60\n", @second, run_base(gitlab("feature/x"), branch: "feature/x")
  end

  # The branch merged the default branch since: the base is the merged commit, though an older
  # common ancestor is fewer commits away from HEAD.
  def test_the_base_is_the_latest_common_commit
    git(work, "checkout", "--quiet", "-b", "feature/x")
    push_floor("line: 82\nbranch: 60\n")
    git(work, "checkout", "--quiet", "release/3")
    3.times { push_floor("line: 82\nbranch: 60\n") }
    raised = push_floor("line: 95\nbranch: 90\n")
    git(work, "checkout", "--quiet", "feature/x")
    git(work, "merge", "--quiet", "--no-ff", "-m", "merge", "release/3")
    push_floor("line: 82\nbranch: 60\n")

    assert_base "line: 95\nbranch: 90\n", raised, run_base(gitlab("feature/x"), branch: "feature/x")
  end

  def test_a_branch_without_common_history_fails
    git(work, "checkout", "--quiet", "--orphan", "other")
    push_floor("line: 50\nbranch: 60\n")

    assert_no_base run_base(gitlab("other"), branch: "other")
  end

  # Incomplete history could name an older base, with a lower floor.
  def test_a_history_that_cannot_be_completed_fails
    git(work, "checkout", "--quiet", "-b", "feature/x")
    push_floor("line: 50\nbranch: 60\n")
    git(origin, "fetch", "--quiet", "--depth", "1", "file://#{work}", "+feature/x:feature/x", "+release/3:release/3", "--update-head-ok")

    assert_no_base run_base(gitlab("feature/x"), branch: "feature/x")
  end

  def test_an_unknown_default_branch_fails
    assert_no_base run_base({ "CI_COMMIT_BRANCH" => "release/3", "CI_COMMIT_BEFORE_SHA" => @first })
    assert_no_base run_base(gitlab("release/3").merge("CI_COMMIT_BRANCH" => "feature/x", "CI_DEFAULT_BRANCH" => "gone"))
  end
end
