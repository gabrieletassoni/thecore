# frozen_string_literal: true

# Tests ci/bin/pins, the Gemfile pin check of host apps and ATOMs (thecore_devcontainer#67 point 7,
# thecore#54), as a command line on a repo: one way to pin an ATOM, `~> MAJOR.MINOR`, from the
# rubygems.org default source or inside the private server's `source … do` block.
require "minitest/autorun"
require "fileutils"
require "open3"
require "tmpdir"
require "yaml"

class PinsTest < Minitest::Test
  JOB = File.expand_path("../bin/pins", __dir__)
  PRIVATE = "https://gems.example.invalid/"
  # No CI branch unless a test sets one, and no git repo: the branch is unknown.
  CLEAN = { "CI_COMMIT_BRANCH" => nil, "CI_COMMIT_TAG" => nil, "GITHUB_BASE_REF" => nil, "GITHUB_REF_NAME" => nil, "GITHUB_REF_TYPE" => nil }.freeze

  def setup = @dir = Dir.mktmpdir
  def teardown = FileUtils.rm_rf(@dir)

  def write(file, content) = File.write(File.join(@dir, file), content)

  def host(gems, private_gems = "")
    write "Gemfile", <<~RUBY
      source "https://rubygems.org"
      gem "rails", "~> 8.1.0"
      #{gems}
      source "#{PRIVATE}" do
        #{private_gems}
      end
    RUBY
  end

  # An ATOM: its Gemfile and gemspec, the ATOM dependencies written as given.
  def atom(dependencies, gemfile_extra = "")
    write "Gemfile", <<~RUBY
      source "https://rubygems.org"
      gemspec
      gem "pg", "~> 1.1"
      #{gemfile_extra}
    RUBY
    write "demo_atom.gemspec", <<~RUBY
      Gem::Specification.new do |spec|
        spec.name = "demo_atom"
        spec.version = "3.4.0"
        spec.summary = "Demo"
        spec.authors = ["Demo"]
        spec.files = []
        spec.add_dependency "rails", ">= 8.1", "< 8.2"
        #{dependencies}
      end
    RUBY
  end

  def run_job(env = {})
    out, status = Open3.capture2e(CLEAN.merge(env), JOB, chdir: @dir)
    [out, status.exitstatus]
  end

  def assert_green(env = {})
    out, status = run_job(env)
    assert_equal 0, status, out
    out
  end

  def assert_refused(*messages, env: {})
    out, status = run_job(env)
    assert_equal 1, status, out
    messages.each { |m| assert_includes out, m }
    out
  end

  # --- allowed forms ---

  def test_a_host_pinning_its_atoms_to_a_minor_is_green
    host %(gem "model_driven_api", "~> 3.13"), %(gem "private_domain_atom", "~> 3.2")

    assert_green
  end

  # --- rejected: sources ---

  def test_an_atom_from_a_local_path_is_refused
    host %(gem "thecore_settings", "~> 3.7", path: "../thecore_settings")

    assert_refused %(Gemfile:3: gem "thecore_settings": `path:`)
  end

  def test_an_atom_from_git_is_refused_in_every_spelling
    host <<~RUBY, %(gem "private_domain_atom", git: "https://forge.example.invalid/atom.git")
      gem "thecore_settings", "~> 3.7", git: "https://github.com/gabrieletassoni/thecore_settings.git"
      gem "thecore_ui_commons", "~> 3.8", github: "gabrieletassoni/thecore_ui_commons"
      git "https://github.com/gabrieletassoni/thecore_auth_commons.git" do
        gem "thecore_auth_commons", "~> 3.19"
      end
      path "vendor" do
        gem "thecore_background_jobs", "~> 3.5"
      end
    RUBY

    assert_refused %(gem "thecore_settings": `git:`), %(gem "thecore_ui_commons": `github:`),
                   %(gem "thecore_auth_commons": `git` block), %(gem "thecore_background_jobs": `path` block),
                   %(gem "private_domain_atom": `git:`)
  end

  def test_an_atom_from_any_other_git_shorthand_or_block_is_refused
    host <<~RUBY
      git_source(:forge) { |repo| "https://forge.example.invalid/\#{repo}.git" }
      gem "thecore_settings", "~> 3.7", gitlab: "group/thecore_settings"
      gem "thecore_ui_commons", "~> 3.8", bitbucket: "team/thecore_ui_commons"
      gem "thecore_download_documents", "~> 3.0", gist: "4815162342"
      gem "thecore_print_commons", "~> 3.0", forge: "group/thecore_print_commons"
      github "gabrieletassoni/thecore_auth_commons" do
        gem "thecore_auth_commons", "~> 3.19"
      end
      gem "some_fork", forge: "someone/some_fork"
    RUBY

    out = assert_refused %(gem "thecore_settings": `gitlab:`), %(gem "thecore_ui_commons": `bitbucket:`),
                         %(gem "thecore_download_documents": `gist:`), %(gem "thecore_print_commons": `forge:`),
                         %(gem "thecore_auth_commons": `github` block)
    refute_includes out, "some_fork", "a third-party gem keeps its own origin"
  end

  # Its gems can't be told from the public ones, and Bundler looks every name up on both servers.
  # The URL may hold credentials: it is never printed.
  def test_a_private_source_without_a_block_is_refused
    write "Gemfile", <<~RUBY
      source "https://rubygems.org"
      source "https://user:s3cret@gems.example.invalid/"
      gem "private_domain_atom", "~> 3.2"
    RUBY

    out = assert_refused %(Gemfile:2: private `source` without a block; put its gems inside `source "…" do … end`)
    refute_includes out, "s3cret"
  end

  def test_a_gems_rb_is_read_as_the_gemfile
    write "gems.rb", %(source "https://rubygems.org"\ngem "thecore_settings", "3.7.3"\n)

    assert_refused %(gems.rb:2: gem "thecore_settings": exact pin "3.7.3")
  end

  def test_a_per_gem_source_is_refused_for_any_gem
    host <<~RUBY
      gem "some_tool", "~> 1.0", source: "https://rubygems.org"
      gem "private_domain_atom", "~> 3.2", source: "#{PRIVATE}"
      gem "other_tool", "~> 2.0", { source: "https://rubygems.org" }
    RUBY

    assert_refused %(gem "some_tool": per-gem `source:`), %(gem "private_domain_atom": per-gem `source:`),
                   %(gem "other_tool": per-gem `source:`)
  end

  # --- rejected: pins ---

  # An ATOM's Gemfile may name a private gem bare, only to say where it comes from (its version is
  # in the gemspec); a host's Gemfile pins every ATOM it lists.
  def test_a_bare_private_gem_is_refused_in_a_host
    host "", %(gem "private_domain_atom")

    assert_refused %(gem "private_domain_atom": unpinned; write "~> MAJOR.MINOR")
  end

  def test_exact_patch_level_unpinned_and_open_ended_atom_pins_are_refused_in_a_host
    host <<~RUBY, %(gem "private_domain_atom", ">= 3.0")
      gem "model_driven_api", "3.26.2"
      gem "thecore_settings", "= 3.7.3"
      gem "thecore_ui_rails_admin", "~> 3.15.1"
      gem "thecore_auth_commons", "~> 3.19", ">= 3.19.1"
      gem "thecore_backend_commons"
      gem "thecore_background_jobs", ">= 3.5", "< 4"
      gem "thecore_ui_commons", "~> 3"
    RUBY

    assert_refused %(gem "model_driven_api": exact pin "3.26.2"),
                   %(gem "thecore_settings": exact pin "= 3.7.3"),
                   %(gem "thecore_ui_rails_admin": patch-level pin "~> 3.15.1"),
                   %(gem "thecore_auth_commons": patch-level pin "~> 3.19", ">= 3.19.1"),
                   %(gem "thecore_backend_commons": unpinned),
                   %(gem "thecore_background_jobs": not the one form ">= 3.5", "< 4"),
                   %(gem "thecore_ui_commons": not the one form "~> 3"),
                   %(gem "private_domain_atom": open-ended ">= 3.0"),
                   %(write "~> MAJOR.MINOR")
  end

  # --- ATOM gemspecs ---

  def test_an_atom_depending_on_atoms_by_minor_is_green
    atom %(spec.add_dependency "thecore_settings", "~> 3.7"\n  spec.add_development_dependency "private_domain_atom", "~> 3.0"),
         %(source "#{PRIVATE}" do\n  gem "private_domain_atom"\nend)

    assert_green
  end

  def test_open_ended_and_other_atom_dependencies_in_a_gemspec_are_refused
    atom <<~RUBY, %(source "#{PRIVATE}" do\n  gem "private_domain_atom"\nend)
      spec.add_dependency "thecore_backend_commons", ">= 3.17"
      spec.add_runtime_dependency "thecore_auth_commons"
      spec.add_dependency "thecore_settings", ">= 3.1", "< 4"
      spec.add_dependency "private_domain_atom", "~> 3.0", ">= 3.0.7"
      spec.add_dependency "jwt", ">= 2.5"
    RUBY

    out = assert_refused %(demo_atom.gemspec:8: dependency "thecore_backend_commons": open-ended ">= 3.17"),
                         %(dependency "thecore_auth_commons": open-ended (no version)),
                         %(dependency "thecore_settings": not the one form),
                         %(dependency "private_domain_atom": patch-level pin)
    refute_includes out, "jwt", "a third-party gem keeps its own pin"
  end

  # Whatever way the gemspec writes it, the violation names file, line and gem.
  def test_a_gemspec_dependency_is_located_in_any_spelling
    atom <<~RUBY
      %w[thecore_settings].each { |name| spec.add_dependency name, ">= 3.7" }
      spec.add_development_dependency(
        %q(thecore_ui_commons), "3.8.1")
      spec.dependencies << Gem::Dependency.new("thecore_auth_commons", ">= 3.1")
    RUBY

    assert_refused %(demo_atom.gemspec:8: dependency "thecore_settings": open-ended ">= 3.7"),
                   %(demo_atom.gemspec:9: dependency "thecore_ui_commons": exact pin),
                   %(demo_atom.gemspec: dependency "thecore_auth_commons": open-ended ">= 3.1")
  end

  # Bare is only for a dependency the gemspec pins: any other gem would be pinned nowhere.
  def test_a_bare_private_gem_the_gemspec_does_not_depend_on_is_refused_in_an_atom
    atom %(spec.add_dependency "private_domain_atom", "~> 3.0"),
         %(source "#{PRIVATE}" do\n  gem "private_domain_atom"\n  gem "private_dev_atom"\nend)

    out = assert_refused %(gem "private_dev_atom": unpinned; write "~> MAJOR.MINOR")
    refute_includes out, %("private_domain_atom")
  end

  # --- the pre-release form of a new major ---

  PRE = %(gem "thecore_backend_commons", ">= 4.0.0.pre.1", "< 5")

  def test_the_pre_release_form_is_green_on_the_release_branch_of_its_major
    host PRE
    assert_green("CI_COMMIT_BRANCH" => "release/4")
    assert_green("GITHUB_BASE_REF" => "release/4", "GITHUB_REF_NAME" => "12/merge")
    assert_green("GITHUB_REF_TYPE" => "branch", "GITHUB_REF_NAME" => "release/4")

    atom %(spec.add_dependency "thecore_settings", ">= 4.0.0.pre.1", "< 5")
    assert_green("CI_COMMIT_BRANCH" => "release/4")
  end

  # A release candidate's commit is on release/3, and what is green there is green on its tag.
  def test_the_pre_release_form_is_green_on_a_release_candidate
    host(%(gem "model_driven_api", ">= 3.0.0.pre.1", "< 4"))

    assert_green("CI_COMMIT_TAG" => "3.4.0-rc.1")
    assert_refused "this is no branch", env: { "CI_COMMIT_TAG" => "3.4.0" }
  end

  def test_the_pre_release_form_is_refused_on_any_other_branch_or_a_tag
    host PRE
    assert_refused %(allowed only on the branch release/4 (this is `release/3`)), env: { "CI_COMMIT_BRANCH" => "release/3" }
    assert_refused %(allowed only on the branch release/4 (this is `feature/x`)), env: { "CI_COMMIT_BRANCH" => "feature/x" }
    assert_refused %(this is no branch), env: { "GITHUB_REF_TYPE" => "tag", "GITHUB_REF_NAME" => "release/4" }

    host %(gem "thecore_backend_commons", ">= 4.0.0.pre.2", "< 5")
    assert_refused %(not the one form), env: { "CI_COMMIT_BRANCH" => "release/4" }
  end

  # --- nothing to check ---

  def test_an_argument_is_refused_not_ignored
    host %(gem "model_driven_api", "~> 3.13")
    out, status = Open3.capture2e(CLEAN, JOB, "../another_app", chdir: @dir)

    assert_equal 2, status.exitstatus, out
    assert_includes out, "usage: pins"
  end

  def test_a_folder_without_gemfile_or_gemspec_is_told_apart_from_a_clean_one
    out, status = run_job
    assert_equal 2, status
    assert_includes out, "nothing was checked"

    write "Gemfile", "gem 'thecore_settings', '~> 3.7'\nraise 'boom'\n"
    out, status = run_job
    assert_equal 2, status
    assert_includes out, "Gemfile can't be read: boom"
  end

  def test_a_third_party_gem_from_git_or_a_path_is_not_the_checks_business
    host %(gem "some_fork", git: "https://github.com/someone/some_fork.git"\ngem "local_tool", path: "tools/local_tool")

    assert_green
  end
end

# The job in the two GitLab templates and the GitHub workflow: same script, blocking at every
# moment, and nothing is published while it is red.
class PinsTemplatesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)

  def test_both_gitlab_templates_run_it_blocking_at_every_branch_pipeline
    validation = [{ "job" => "atom-ci-release-tag", "optional" => true }] # A host's release candidate only.
    { "atom-ci.yml" => [".atom-ci", []], "host-security.yml" => [".atom-ci-host", validation] }.each do |file, (base, needs)|
      job = YAML.safe_load_file(File.join(ROOT, "ci/gitlab", file)).fetch("atom-ci-pins")
      assert_equal [base, "test", needs, [".atom-ci/ci/bin/pins"]], job.values_at("extends", "stage", "needs", "script"), file
      refute job.key?("allow_failure"), file
      refute job.key?("rules"), "#{file}: the base's rules, every branch pipeline"
    end
  end

  def test_the_github_workflow_runs_it_blocking
    job = github_jobs.fetch("pins")
    step = job.fetch("steps").find { |s| s["run"] == ".atom-ci/ci/bin/pins" }
    refute_nil step
    refute step.key?("continue-on-error")
    refute job.key?("continue-on-error")
    refute job.key?("if")
  end

  def test_a_gem_is_published_only_when_it_is_green
    gitlab = YAML.safe_load_file(File.join(ROOT, "ci/gitlab/atom-ci.yml"))
    assert_includes gitlab.fetch("atom-ci-publish").fetch("needs"), "atom-ci-pins"
    assert_includes github_jobs.fetch("publish").fetch("needs"), "pins"
  end

  private

  def github_jobs
    YAML.safe_load_file(File.join(ROOT, ".github/workflows/atom-ci.yml"), aliases: true).fetch("jobs")
  end
end
