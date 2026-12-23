# frozen_string_literal: true

# Tests the "Check if version already exists" step of .github/workflows/atom-ci.yml's publish job:
# its script, taken from the workflow and run as GitHub runs it (bash -eo pipefail) in an ATOM's git
# checkout. Out: the `version` and `version_exists` the later steps read from GITHUB_ENV.
require "minitest/autorun"
require "open3"
require "tmpdir"
require "fileutils"
require "yaml"

class PublishVersionTest < Minitest::Test
  WORKFLOW = File.expand_path("../../.github/workflows/atom-ci.yml", __dir__)
  STEP = "Check if version already exists"

  def setup
    @dir = Dir.mktmpdir
    @env = File.join(@dir, "github.env")
    @atom = File.join(@dir, "atom")
    FileUtils.mkdir_p(File.join(@atom, "lib/demo_atom"))
    git("init", "--quiet")
  end

  def teardown = FileUtils.rm_rf(@dir)

  def git(*args)
    out, status = Open3.capture2e("git", "-c", "user.email=ci@example.com", "-c", "user.name=CI", *args, chdir: @atom)
    raise "git #{args.join(' ')}: #{out}" unless status.success?
  end

  # Runs the step on an ATOM whose version.rb has this VERSION line.
  def check(version_line)
    File.write(File.join(@atom, "lib/demo_atom/version.rb"), "module DemoAtom\n  #{version_line}\nend\n")
    script = YAML.load_file(WORKFLOW).dig("jobs", "publish", "steps").find { |s| s["name"] == STEP }.fetch("run")
    File.write(@env, "")
    out, status = Open3.capture2e({ "GITHUB_ENV" => @env }, "bash", "-eo", "pipefail", "-c", script, chdir: @atom)
    [File.readlines(@env, chomp: true).to_h { |line| line.split("=", 2) }, out, status]
  end

  def test_reads_a_double_quoted_version
    env, out, status = check('VERSION = "3.1.0"')
    assert status.success?, out
    assert_equal({ "version" => "3.1.0", "version_exists" => "false" }, env)
  end

  # What rubocop's Style/StringLiterals leaves in a generated ATOM.
  def test_reads_a_single_quoted_version
    env, out, status = check("VERSION = '3.1.0'.freeze")
    assert status.success?, out
    assert_equal({ "version" => "3.1.0", "version_exists" => "false" }, env)
  end

  def test_a_tagged_version_exists_in_either_quote_style
    git("commit", "--quiet", "--allow-empty", "-m", "release")
    git("tag", "3.1.0")
    ['VERSION = "3.1.0"', "VERSION = '3.1.0'"].each do |line|
      env, out, status = check(line)
      assert status.success?, out
      assert_equal({ "version" => "3.1.0", "version_exists" => "true" }, env)
    end
  end

  def test_no_readable_version_fails_the_step
    env, _out, status = check("VERSION = compute")
    refute status.success?
    assert_empty env
  end
end
