# frozen_string_literal: true

# Tests ci/bin/npm-scope, the job that keeps the internal npm packages on our registry (private ticket 7904),
# as a command line on a git repo: what is committed is what is checked. The lockfile
# entries have the shape npm writes for a package of a GitLab registry.
require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "tmpdir"

class NpmScopeTest < Minitest::Test
  JOB = File.expand_path("../bin/npm-scope", __dir__)
  NPMRC = "@dev:registry=https://devops.bancolini.com/api/v4/packages/npm/\n"
  AUTH_URL = "https://devops.bancolini.com/api/v4/projects/1/packages/npm/@dev/alpha/-/@dev/alpha-3.0.93.tgz"
  AUTH = { "version" => "3.0.93", "resolved" => AUTH_URL, "integrity" => "sha512-abc==" }.freeze
  REACT = { "version" => "19.0.0", "resolved" => "https://registry.npmjs.org/react/-/react-19.0.0.tgz", "integrity" => "sha512-def==" }.freeze

  def setup = setup_repo

  def setup_repo
    @dir = Dir.mktmpdir
    git "init", "--quiet"
  end

  def teardown = FileUtils.rm_rf(@dir)

  def git(*args)
    out, status = Open3.capture2e("git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args, chdir: @dir)
    assert status.success?, out
  end

  def write(file, content) = File.write(File.join(@dir, file), content.is_a?(String) ? content : JSON.generate(content))

  # Commits a frontend; a nil file is left out.
  def commit(manifest: { "dependencies" => { "@dev/alpha" => "^3.0.93" } },
             packages: { "node_modules/@dev/alpha" => AUTH, "node_modules/react" => REACT },
             lock: { "lockfileVersion" => 3, "packages" => { "" => { "name" => "frontend" } }.merge(packages) },
             npmrc: NPMRC)
    { "package.json" => manifest, "package-lock.json" => lock, ".npmrc" => npmrc }.each { |f, c| write(f, c) if c }
    git "add", "--all"
    git "commit", "--quiet", "--message", "frontend"
  end

  def run_job(env = {})
    clean = { "ATOM_CI_NPM_SCOPE" => nil, "ATOM_CI_NPM_HOST" => nil }
    out, status = Open3.capture2e(clean.merge(env), JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def assert_refused(*messages)
    out, status = run_job
    assert_equal 1, status, out
    messages.each { |m| assert_includes out, m }
    out
  end

  def test_a_lockfile_with_every_scoped_package_from_our_registry_is_green
    commit
    out, status = run_job

    assert_equal 0, status, out
  end

  def test_a_package_from_another_host_is_refused_saying_which_where_from_and_how_to_fix_it
    commit packages: { "node_modules/@dev/alpha" => AUTH.merge("resolved" => "https://registry.npmjs.org/@dev/alpha/-/alpha-3.0.93.tgz") }

    assert_refused "@dev/alpha", "registry.npmjs.org", "npm install"
  end

  def test_a_transitive_package_is_checked_too
    nested = "node_modules/@dev/beta/node_modules/@dev/alpha"
    commit packages: { "node_modules/@dev/beta" => AUTH, nested => AUTH.merge("resolved" => "https://registry.npmjs.org/x.tgz") }

    assert_refused nested, "registry.npmjs.org"
  end

  def test_a_package_without_resolved_is_refused
    commit packages: { "node_modules/@dev/alpha" => AUTH.except("resolved") }

    assert_refused "@dev/alpha", "resolved"
  end

  def test_a_package_without_integrity_is_refused
    commit packages: { "node_modules/@dev/alpha" => AUTH.except("integrity") }

    assert_refused "@dev/alpha", "integrity"
  end

  # npm aliases: the entry's `name` is the package, its path the name it is installed under.
  def test_a_scoped_package_behind_an_alias_is_checked
    commit packages: { "node_modules/auth" => AUTH.merge("name" => "@dev/alpha", "resolved" => "https://registry.npmjs.org/x.tgz") }

    assert_refused "node_modules/auth", "registry.npmjs.org"
  end

  def test_a_host_that_only_looks_like_ours_is_refused
    ["https://devops.bancolini.com.example.net/x.tgz", "https://devops.bancolini.com@example.net/x.tgz",
     "http://devops.bancolini.com/x.tgz", "git+ssh://git@devops.bancolini.com/dev/x.git#abc", "file:alpha.tgz", "not a url"].each do |url|
      commit packages: { "node_modules/@dev/alpha" => AUTH.merge("resolved" => url) }

      assert_refused url
    end
  end

  # The repo's own package ("") and a local folder: npm fetches neither.
  def test_the_repo_itself_and_local_links_are_not_checked
    commit manifest: { "name" => "@dev/beta" }, npmrc: nil,
           packages: { "" => { "name" => "@dev/beta" }, "node_modules/@dev/local" => { "resolved" => "packages/local", "link" => true },
                       "packages/local" => { "name" => "@dev/local", "version" => "1.0.0" } }
    out, status = run_job

    assert_equal 0, status, out
  end

  def test_a_repo_without_packages_of_the_scope_is_green_without_lockfile_or_npmrc
    commit manifest: { "dependencies" => { "react" => "^19.0.0" } }, lock: nil, npmrc: nil
    out, status = run_job

    assert_equal 0, status, out
    assert_includes out, "@dev"
  end

  def test_a_scoped_dependency_without_a_lockfile_is_refused
    [{ "dependencies" => { "@dev/alpha" => "^3.0.93" } }, { "devDependencies" => { "@dev/alpha" => "*" } },
     { "dependencies" => { "auth" => "npm:@dev/alpha@^3" } }, { "overrides" => { "x" => { "@dev/alpha" => "3.0.93" } } }].each do |manifest|
      FileUtils.rm_rf(@dir)
      setup_repo
      commit manifest: manifest, lock: nil

      assert_refused "package-lock.json"
    end
  end

  def test_an_npm_shrinkwrap_is_the_lockfile_npm_reads
    write "npm-shrinkwrap.json", { "lockfileVersion" => 3, "packages" => { "node_modules/@dev/alpha" => AUTH.merge("resolved" => "https://registry.npmjs.org/x.tgz") } }
    commit

    assert_refused "registry.npmjs.org"
  end

  # lockfileVersion 1 (npm 6) has no `packages`: it is not read, so it is not green either.
  def test_an_old_lockfile_with_scoped_packages_is_refused
    commit lock: { "lockfileVersion" => 1, "dependencies" => { "@dev/alpha" => AUTH } }

    assert_refused "lockfileVersion"
  end

  def test_a_committed_npmrc_that_does_not_bind_the_scope_to_our_registry_is_refused
    [nil, "", "registry=https://devops.bancolini.com/\n", "#{NPMRC}@dev:registry=https://registry.npmjs.org/\n", "# #{NPMRC}",
     "@dev:registry=http://devops.bancolini.com/\n", "@other:registry=https://devops.bancolini.com/\n"].each do |npmrc|
      FileUtils.rm_rf(@dir)
      setup_repo
      commit(npmrc: npmrc)

      assert_refused ".npmrc", "@dev:registry=https://devops.bancolini.com/api/v4/packages/npm/"
    end
  end

  def test_npmrc_spaces_quotes_and_other_lines_are_read_as_npm_does
    commit npmrc: "; ours\r\n@dhx:registry=https://npm.dhtmlx.com/\r\n @dev:registry = \"https://devops.bancolini.com/api/v4/packages/npm/\"\r\n"
    out, status = run_job

    assert_equal 0, status, out
  end

  # A job may have rewritten the files before this one, on a runner that reuses the folder.
  def test_the_commit_is_read_not_the_working_tree
    commit npmrc: nil
    write ".npmrc", NPMRC

    assert_refused ".npmrc"
  end

  def test_an_npmrc_token_is_never_printed
    commit npmrc: "//devops.bancolini.com/api/v4/packages/npm/:_authToken=SECRETVALUE\n@dev:registry=https://user:SECRETVALUE@example.net/\n"

    refute_includes assert_refused("example.net"), "SECRETVALUE"
  end

  def test_scope_and_host_are_parameters
    other = { "version" => "1.0.0", "resolved" => "https://npm.example.com/a.tgz", "integrity" => "sha512-abc==" }
    commit manifest: { "dependencies" => { "@acme/a" => "*" } }, packages: { "node_modules/@acme/a" => other }, npmrc: "@acme:registry=https://npm.example.com/\n"

    assert_equal 0, run_job("ATOM_CI_NPM_SCOPE" => "@acme", "ATOM_CI_NPM_HOST" => "npm.example.com").last
    assert_equal 1, run_job("ATOM_CI_NPM_SCOPE" => "@acme").last
  end

  # Not a violation, but never green: nothing was checked.
  def test_files_that_cannot_be_read_are_told_apart
    commit manifest: nil
    out, status = run_job
    assert_equal 2, status, out
    assert_includes out, "package.json"

    commit lock: "<<<<<<< HEAD"
    out, status = run_job
    assert_equal 2, status, out
    assert_includes out, "package-lock.json"
  end
end
