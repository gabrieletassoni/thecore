# frozen_string_literal: true

# Tests ci/bin/line-callers, the census of the repositories that call this line on GitHub
# (thecore_devcontainer#105): every caller is found by searching for the line's workflow and by
# reading the workflows of every repository of the owner, and `--require` lists the callers that
# break a rule. `gh` is a fake GitHub kept in a directory: <owner>/<repo>/branches/<branch>/<files>,
# <owner>/<repo>/default_branch, an `archived` marker, and `unindexed` for a repository that code
# search does not return yet (its index lags, as it did for thecore_generators).
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"

class LineCallersTest < Minitest::Test
  SCRIPT = File.expand_path("../bin/line-callers", __dir__)
  LINE = "gabrieletassoni/thecore/.github/workflows/atom-ci.yml@atom-ci/v3"

  FAKE_GH = <<~'RUBY'
    #!/usr/bin/env ruby
    require "base64"
    require "uri"
    root = ENV.fetch("FAKE_GH_ROOT")
    File.open(File.join(root, "calls.log"), "a") { |f| f.puts ARGV.join("\t") }
    exit Integer(ENV["FAKE_GH_FAIL"]) if ENV["FAKE_GH_FAIL"]
    args = ARGV.reject { |a| a == "--paginate" }
    not_found = -> { warn "gh: Not Found (HTTP 404)"; exit 1 }
    repos = Dir.glob(File.join(root, "*", "*")).select { |d| File.directory?(d) }.map { |d| d.delete_prefix("#{root}/") }
    branch_dir = ->(repo, branch) { File.join(root, repo, "branches", branch) }
    if args[0..1] == %w[repo list]
      owner = args[2]
      repos.select { |r| r.start_with?("#{owner}/") && !File.exist?(File.join(root, r, "archived")) }.sort.each { |r| puts r }
    elsif args[0] == "api" && args[1].start_with?("search/code?")
      query = URI.decode_www_form_component(args[1].split("q=", 2).last)
      needle = query[/"([^"]+)"/, 1]
      repos.sort.each do |r|
        next if File.exist?(File.join(root, r, "unindexed"))
        default = File.read(File.join(root, r, "default_branch")).strip
        hit = Dir.glob(File.join(branch_dir.(r, default), ".github", "workflows", "*")).any? { |f| File.read(f).include?(needle) }
        puts r if hit
      end
    elsif args[0] == "api" && (m = args[1].match(%r{\Arepos/([^/]+/[^/?]+)\z}))
      not_found.() unless repos.include?(m[1])
      puts "#{File.read(File.join(root, m[1], "default_branch")).strip} #{File.exist?(File.join(root, m[1], "archived"))}"
    elsif args[0] == "api" && (m = args[1].match(%r{\Arepos/([^/]+/[^/]+)/branches\?}))
      Dir.glob("**/", base: File.join(root, m[1], "branches")).map { |d| d.chomp("/") }
         .select { |d| File.directory?(File.join(branch_dir.(m[1], d), ".git-branch")) }.sort.each { |b| puts b }
    elsif args[0] == "api" && (m = args[1].match(%r{\Arepos/([^/]+/[^/]+)/contents/(.+)\?ref=(.+)\z}))
      path = File.join(branch_dir.(m[1], URI.decode_www_form_component(m[3])), URI.decode_www_form_component(m[2]))
      if File.directory?(path)
        Dir.children(path).sort.each { |f| puts "#{m[2]}/#{f}" if File.file?(File.join(path, f)) }
      elsif File.file?(path)
        puts Base64.encode64(File.read(path))
      else
        not_found.()
      end
    else
      warn "fake gh: unexpected #{ARGV.inspect}"
      exit 3
    end
  RUBY

  def setup
    @root = Dir.mktmpdir
    @bin = Dir.mktmpdir
    File.write(File.join(@bin, "gh"), FAKE_GH)
    File.chmod(0o755, File.join(@bin, "gh"))
  end

  def teardown
    FileUtils.rm_rf(@root)
    FileUtils.rm_rf(@bin)
  end

  def repo(name, default: "release/3", archived: false, unindexed: false)
    dir = File.join(@root, name)
    FileUtils.mkdir_p(dir)
    File.write(File.join(dir, "default_branch"), "#{default}\n")
    FileUtils.touch(File.join(dir, "archived")) if archived
    FileUtils.touch(File.join(dir, "unindexed")) if unindexed
    branch(name, default)
  end

  def branch(name, branch, files = {})
    dir = File.join(@root, name, "branches", branch)
    FileUtils.mkdir_p(File.join(dir, ".git-branch"))
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(File.join(dir, path)))
      File.write(File.join(dir, path), content)
    end
  end

  def caller_yml(permissions: "permissions:\n  contents: write\n", job_permissions: "", target: "rubygems", key: true)
    <<~YAML
      name: ATOM CI
      on:
        push:
      #{permissions}
      jobs:
        atom-ci:
      #{job_permissions.gsub(/^/, '    ')}
          uses: #{LINE}
          with:
            publish-target: #{target}
      #{key ? "    secrets:\n      RUBYGEMS_AUTH_TOKEN: ${{ secrets.RUBYGEMS_AUTH_TOKEN }}\n" : ''}
    YAML
  end

  def with_id_token = caller_yml(permissions: "permissions:\n  contents: write\n  id-token: write\n")

  def run_check(*args, env: {})
    Open3.capture3({ "PATH" => "#{@bin}:#{ENV.fetch('PATH')}", "FAKE_GH_ROOT" => @root }.merge(env),
                   SCRIPT, "--owner", "acme", *args)
  end

  def test_lists_every_caller_with_its_target_identity_permission_and_key
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => caller_yml)
    repo("acme/gem_b")
    branch("acme/gem_b", "release/3", ".github/workflows/ci.yml" => caller_yml(target: "https://gems.example.invalid/", key: false))
    repo("acme/unrelated")
    branch("acme/unrelated", "release/3", ".github/workflows/ci.yml" => "on: push\njobs:\n  x:\n    runs-on: ubuntu-latest\n")

    out, err, status = run_check

    assert status.success?, err
    assert_equal <<~OUT, out
      acme/gem_a\trelease/3\t.github/workflows/gempush.yml\tpublish-target=rubygems\tid-token=no\tkey=yes
      acme/gem_b\trelease/3\t.github/workflows/ci.yml\tpublish-target=https://gems.example.invalid/\tid-token=no\tkey=no
    OUT
  end

  def test_require_id_token_fails_listing_the_callers_without_it
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => caller_yml)
    repo("acme/gem_b")
    branch("acme/gem_b", "release/3", ".github/workflows/gempush.yml" => with_id_token)

    _out, err, status = run_check("--require", "id-token")

    assert_equal 1, status.exitstatus
    assert_includes err, "acme/gem_a\trelease/3\t.github/workflows/gempush.yml: no id-token: write"
    refute_includes err, "acme/gem_b"
  end

  def test_require_id_token_passes_when_every_caller_grants_it
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => with_id_token)

    _out, err, status = run_check("--require", "id-token")

    assert status.success?, err
    assert_includes err, "1 caller"
  end

  # The calling job's own permissions replace the workflow's: a job-level block without id-token
  # hides a workflow-level grant, and a job-level grant is enough.
  def test_job_level_permissions_replace_the_workflow_ones
    repo("acme/job_grants")
    branch("acme/job_grants", "release/3", ".github/workflows/ci.yml" =>
      caller_yml(permissions: "permissions:\n  contents: read\n", job_permissions: "permissions:\n  contents: write\n  id-token: write\n"))
    repo("acme/job_hides")
    branch("acme/job_hides", "release/3", ".github/workflows/ci.yml" =>
      caller_yml(permissions: "permissions:\n  id-token: write\n", job_permissions: "permissions:\n  contents: write\n"))
    repo("acme/write_all")
    branch("acme/write_all", "release/3", ".github/workflows/ci.yml" => caller_yml(permissions: "permissions: write-all\n"))

    out, = run_check

    assert_match(%r{^acme/job_grants\t.*\tid-token=yes\t}, out)
    assert_match(%r{^acme/job_hides\t.*\tid-token=no\t}, out)
    assert_match(%r{^acme/write_all\t.*\tid-token=yes\t}, out)
  end

  def test_require_no_key_fails_listing_the_callers_that_pass_one
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => caller_yml)
    repo("acme/gem_b")
    branch("acme/gem_b", "release/3", ".github/workflows/gempush.yml" => caller_yml(key: false))
    repo("acme/gem_c")
    branch("acme/gem_c", "release/3", ".github/workflows/gempush.yml" =>
      caller_yml(key: false).sub("    with:", "    secrets: inherit\n    with:"))

    _out, err, status = run_check("--require", "no-key")

    assert_equal 1, status.exitstatus
    assert_includes err, "acme/gem_a\trelease/3\t.github/workflows/gempush.yml: passes a key"
    assert_includes err, "acme/gem_c\trelease/3\t.github/workflows/gempush.yml: passes a key"
    refute_includes err, "acme/gem_b"
  end

  # Code search reads only default branches and lags; the owner's repositories are read too, and
  # their release branches as well as the default one. Other branches only with --all-branches.
  def test_finds_callers_code_search_misses_and_release_branches
    repo("acme/lagging", unindexed: true)
    branch("acme/lagging", "release/3", ".github/workflows/gempush.yml" => caller_yml)
    repo("acme/old_default", default: "master")
    branch("acme/old_default", "release/4", ".github/workflows/gempush.yml" => caller_yml)
    branch("acme/old_default", "feature/x", ".github/workflows/gempush.yml" => caller_yml)
    repo("acme/gone", archived: true)
    branch("acme/gone", "release/3", ".github/workflows/gempush.yml" => caller_yml)

    out, = run_check
    all, = run_check("--all-branches")

    assert_match(%r{^acme/lagging\trelease/3\t}, out)
    assert_match(%r{^acme/old_default\trelease/4\t}, out)
    refute_match(/feature/, out)
    refute_match(/gone/, out)
    assert_match(%r{^acme/old_default\tfeature/x\t}, all)
  end

  # A repository of another owner that code search finds is read too.
  def test_reads_callers_of_other_owners_found_by_code_search
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => with_id_token)
    repo("acme-acceptance/throwaway", default: "main")
    branch("acme-acceptance/throwaway", "main", ".github/workflows/gempush.yml" => caller_yml)

    out, = run_check

    assert_match(%r{^acme-acceptance/throwaway\tmain\t.*id-token=no}, out)
  end

  def test_a_github_failure_is_an_error_not_a_clean_result
    repo("acme/gem_a")
    branch("acme/gem_a", "release/3", ".github/workflows/gempush.yml" => with_id_token)

    _out, err, status = run_check("--require", "id-token", env: { "FAKE_GH_FAIL" => "4" })

    assert_equal 2, status.exitstatus
    refute_empty err
  end

  def test_an_unknown_requirement_is_refused
    _out, err, status = run_check("--require", "nonsense")

    assert_equal 2, status.exitstatus
    assert_includes err, "nonsense"
  end
end
