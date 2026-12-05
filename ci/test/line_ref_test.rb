# frozen_string_literal: true

# Tests ci/bin/line-ref as a command line: a caller file in, the atom-ci ref out.
require "minitest/autorun"
require "open3"
require "tmpdir"

class LineRefTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/line-ref", __dir__)

  def ref_of(content)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "caller.yml")
      File.write(path, content)
      out, err, status = Open3.capture3(SCRIPT, path)
      [out.strip, err, status.exitstatus]
    end
  end

  def test_github_caller_on_the_line_branch
    out, _, code = ref_of(<<~YAML)
      jobs:
        atom-ci:
          uses: gabrieletassoni/thecore/.github/workflows/atom-ci.yml@atom-ci/v3
    YAML

    assert_equal [0, "atom-ci/v3"], [code, out]
  end

  def test_github_caller_on_a_work_branch_with_a_trailing_comment
    out, _, code = ref_of("    uses: gabrieletassoni/thecore/.github/workflows/atom-ci.yml@atom-ci/v3-wip-sbom # trial\n")

    assert_equal [0, "atom-ci/v3-wip-sbom"], [code, out]
  end

  def test_gitlab_caller_takes_the_ref_of_the_template_include
    out, _, code = ref_of(<<~YAML)
      include:
        - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
        - remote: "https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3-wip-x/ci/gitlab/atom-ci.yml"
    YAML

    assert_equal [0, "atom-ci/v3-wip-x"], [code, out]
  end

  def test_a_file_without_an_atom_ci_reference_fails
    _, err, code = ref_of("jobs: {}\n")

    assert_equal 1, code
    assert_includes err, "No atom-ci reference"
  end
end
