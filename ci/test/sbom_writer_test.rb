# frozen_string_literal: true

# Tests ci/scripts/sbom_writer.rb as a command line (spec thecore#43, seam 1): a fixture bundle
# (Gemfile, Gemfile.lock, installed gemspecs) goes in, a CycloneDX JSON 1.7 SBOM comes out.
# Expected values come from the fixture and ADR 0016, never from the writer's code. No network.
require "minitest/autorun"
require "json"
require "open3"
require "time"
require "tmpdir"

class SbomWriterTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/sbom_writer.rb", __dir__)
  ATOM = File.expand_path("fixtures/sbom/atom", __dir__)

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def output
    File.join(@dir, "sbom.cdx.json")
  end

  def run_writer(*args)
    out, status = Open3.capture2e({ "BUNDLE_GEMFILE" => nil }, RbConfig.ruby, SCRIPT, *args)
    [out, status.exitstatus]
  end

  def write_sbom(*extra, fixture: ATOM, supplier: "Gabriele Tassoni")
    @log, code = run_writer("--gemfile", File.join(fixture, "Gemfile"), "--gem-path", File.join(fixture, "gems"),
                            "--supplier", supplier, "--output", output, *extra)
    assert_equal 0, code, @log
    JSON.parse(File.read(output))
  end

  # The fixture ATOM copied to a scratch dir, to break one of its files.
  def broken_atom
    copy = File.join(@dir, "atom")
    FileUtils.cp_r(ATOM, copy)
    yield copy
    copy
  end

  def test_without_a_lock_it_fails_and_writes_nothing
    atom = broken_atom { |dir| File.delete(File.join(dir, "Gemfile.lock")) }
    out, code = run_writer("--gemfile", File.join(atom, "Gemfile"), "--supplier", "Bancolini", "--output", output)

    assert_equal 2, code, out
    assert_includes out, "No Gemfile.lock"
    refute File.exist?(output)
  end

  def test_without_a_gemspec_it_fails_and_writes_nothing
    atom = broken_atom { |dir| File.delete(File.join(dir, "demo_atom.gemspec")) }
    out, code = run_writer("--gemfile", File.join(atom, "Gemfile"), "--supplier", "Bancolini", "--output", output)

    assert_equal 2, code, out
    assert_includes out, "No gemspec"
    refute File.exist?(output)
  end

  def test_without_a_supplier_it_fails
    out, code = run_writer("--gemfile", File.join(ATOM, "Gemfile"), "--output", output)

    assert_equal 2, code, out
    assert_includes out, "usage"
    refute File.exist?(output)
  end

  def test_a_spot_atom_names_bancolini_as_supplier
    bom = write_sbom(supplier: "Bancolini")

    assert_equal({ "name" => "Bancolini" }, bom.dig("metadata", "supplier"))
    assert_equal({ "name" => "Bancolini" }, bom.dig("metadata", "component", "supplier"))
  end

  def test_a_gem_from_another_gem_server_names_it_in_the_purl
    bom = write_sbom

    assert_equal "pkg:gem/proprietary@4.0.0?repository_url=https://gems.bancolini.com/",
                 component(bom, "proprietary")["purl"]
    assert_equal "pkg:gem/beta@1.4.0", component(bom, "beta")["purl"], "rubygems.org is the purl default"
  end

  def component(bom, name)
    bom.fetch("components").find { |c| c["name"] == name } || flunk("no component #{name}")
  end

  def test_the_atom_is_the_metadata_component_with_its_version_licence_and_supplier
    bom = write_sbom

    assert_equal "CycloneDX", bom["bomFormat"]
    assert_equal "1.7", bom["specVersion"]
    assert_equal 1, bom["version"]
    atom = bom.dig("metadata", "component")
    assert_equal "library", atom["type"]
    assert_equal "demo_atom", atom["name"]
    assert_equal "1.2.3", atom["version"]
    assert_equal "pkg:gem/demo_atom@1.2.3", atom["purl"]
    assert_equal [{ "license" => { "id" => "MIT" } }], atom["licenses"]
    assert_equal({ "name" => "Gabriele Tassoni" }, atom["supplier"])
    assert_equal({ "name" => "Gabriele Tassoni" }, bom.dig("metadata", "supplier"))
  end

  def test_the_minimum_metadata_says_when_by_which_tool_and_at_which_lifecycle
    before = Time.now.utc
    bom = write_sbom("--tool-version", "3.0.0+abc1234")

    metadata = bom["metadata"]
    timestamp = Time.iso8601(metadata["timestamp"])
    assert_match(/Z\z/, metadata["timestamp"])
    assert_operator timestamp, :>=, before - 1
    assert_operator timestamp, :<=, Time.now.utc + 1
    assert_equal [{ "type" => "application", "name" => "atom-ci-sbom-writer", "version" => "3.0.0+abc1234" }],
                 metadata.dig("tools", "components")
    assert_equal [{ "phase" => "build" }], metadata["lifecycles"]
    assert_match(/\Aurn:uuid:\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/, bom["serialNumber"])
  end

  def test_every_gem_of_the_installed_bundle_but_the_atom_is_a_gem_component_with_a_purl
    bom = write_sbom

    names = bom["components"].map { |c| c["name"] }.sort
    assert_equal %w[alpha beta devdep devonly dual exprgem ghost gitgem localgem nativegem nolic oddlic pg proprietary],
                 names
    beta = component(bom, "beta")
    assert_equal "library", beta["type"]
    assert_equal "1.4.0", beta["version"]
    assert_equal "pkg:gem/beta@1.4.0", beta["purl"]
    assert_equal "pkg:gem/beta@1.4.0", beta["bom-ref"]
  end

  # Runtime: reachable from a dependency outside the development and test groups (the gemspec's
  # runtime dependencies). beta is also needed by the development-only devonly: still required.
  def test_runtime_gems_are_required_and_development_or_test_only_gems_are_excluded
    bom = write_sbom

    scopes = bom["components"].to_h { |c| [c["name"], c["scope"]] }
    assert_equal(
      { "alpha" => "required", "beta" => "required", "devdep" => "excluded", "devonly" => "excluded",
        "dual" => "required", "exprgem" => "required", "ghost" => "required", "gitgem" => "excluded",
        "localgem" => "excluded", "nativegem" => "required",
        "nolic" => "required", "oddlic" => "required", "pg" => "excluded", "proprietary" => "required" },
      scopes
    )
  end

  def test_each_entry_of_a_licence_array_is_a_separate_licence
    bom = write_sbom

    assert_equal [{ "license" => { "id" => "MIT" } }], component(bom, "alpha")["licenses"]
    assert_equal [{ "license" => { "id" => "Ruby" } }, { "license" => { "id" => "BSD-2-Clause" } }],
                 component(bom, "dual")["licenses"]
  end

  def test_an_spdx_expression_or_licence_ref_stays_an_expression
    bom = write_sbom

    assert_equal [{ "expression" => "MIT OR GPL-3.0" }], component(bom, "exprgem")["licenses"]
    assert_equal [{ "expression" => "LicenseRef-Bancolini-Proprietary" }], component(bom, "proprietary")["licenses"]
  end

  def test_a_licence_that_is_not_an_spdx_id_is_kept_verbatim_as_a_name
    assert_equal [{ "license" => { "name" => "Apache 2.0" } }], component(write_sbom, "oddlic")["licenses"]
  end

  def test_licences_of_git_and_path_gems_come_from_their_checked_out_gemspecs
    bom = write_sbom

    assert_equal [{ "license" => { "id" => "MIT" } }], component(bom, "gitgem")["licenses"]
    assert_equal [{ "license" => { "id" => "ISC" } }], component(bom, "localgem")["licenses"]
    refute component(bom, "gitgem").key?("hashes"), "the lock has no checksum for a git gem"
  end

  def test_an_undeclared_licence_is_omitted_not_guessed
    refute component(write_sbom, "nolic").key?("licenses")
  end

  def test_a_gem_not_installed_has_no_licences_and_is_reported
    ghost = component(write_sbom, "ghost")

    refute ghost.key?("licenses")
    assert_equal "0.0.1", ghost["version"]
    assert_includes @log, "ghost 0.0.1: no installed gemspec"
  end

  def test_the_sha256_of_each_gem_comes_from_the_lock_checksums
    bom = write_sbom

    assert_equal [{ "alg" => "SHA-256", "content" => "b2" * 32 }], component(bom, "beta")["hashes"]
    assert_equal [{ "alg" => "SHA-256", "content" => "29" * 32 }], component(bom, "nativegem")["hashes"]
    refute component(bom, "nolic").key?("hashes"), "no checksum in the lock: no hash"
  end

  def test_the_dependency_graph_follows_the_lock_from_the_atom_down
    bom = write_sbom

    graph = bom["dependencies"].to_h { |d| [d["ref"], d["dependsOn"]] }
    atom_ref = bom.dig("metadata", "component", "bom-ref")
    assert_equal "pkg:gem/demo_atom@1.2.3", atom_ref
    assert_equal %w[alpha@2.0.0 devonly@0.9.0 dual@3.0.0 exprgem@1.1.0 ghost@0.0.1 gitgem@0.2.0 localgem@0.1.0
                    nolic@0.5.0 oddlic@2.2.0
                    pg@1.6.2 proprietary@4.0.0?repository_url=https://gems.bancolini.com/].map { |g| "pkg:gem/#{g}" },
                 graph.fetch(atom_ref)
    assert_equal ["pkg:gem/beta@1.4.0", "pkg:gem/nativegem@1.0.0?platform=x86_64-linux"],
                 graph.fetch("pkg:gem/alpha@2.0.0")
    assert_equal ["pkg:gem/beta@1.4.0", "pkg:gem/devdep@0.3.0"], graph.fetch("pkg:gem/devonly@0.9.0")
    assert_equal [], graph.fetch("pkg:gem/beta@1.4.0"), "a leaf is listed with no dependencies"
    assert_equal 15, graph.size, "the ATOM and every component"
  end

  def test_a_gem_locked_for_several_platforms_is_the_installed_variant
    native = component(write_sbom, "nativegem")

    assert_equal "1.0.0", native["version"]
    assert_equal "pkg:gem/nativegem@1.0.0?platform=x86_64-linux", native["purl"]
  end

  # buildtool is locked only as a dependency of nativegem's ruby variant, which isn't installed.
  def test_a_gem_needed_only_by_a_platform_variant_not_installed_is_left_out
    bom = write_sbom

    refute_includes bom["components"].map { |c| c["name"] }, "buildtool"
    refute_includes @log, "buildtool"
  end

  HOST = File.expand_path("fixtures/sbom/host", __dir__)

  # A host app (no gemspec) names itself with --component-*; its gems are the ATOM fixture's.
  def write_host_sbom(*extra)
    @log, code = run_writer("--gemfile", File.join(HOST, "Gemfile"), "--gem-path", File.join(ATOM, "gems"),
                            "--supplier", "Bancolini", "--output", output, *extra)
    assert_equal 0, code, @log
    JSON.parse(File.read(output))
  end

  def test_a_host_app_without_a_gemspec_is_the_metadata_component_named_on_the_command_line
    bom = write_host_sbom("--component-name", "mytask-imas", "--component-version", "3.23.85",
                          "--component-licence", "LicenseRef-Bancolini-Proprietary")

    app = bom.dig("metadata", "component")
    assert_equal "application", app["type"]
    assert_equal "mytask-imas", app["name"]
    assert_equal "3.23.85", app["version"]
    assert_equal({ "name" => "Bancolini" }, app["supplier"])
    assert_equal [{ "expression" => "LicenseRef-Bancolini-Proprietary" }], app["licenses"]
    refute app.key?("purl"), "an application is not a gem: no pkg:gem purl"
    assert_equal "mytask-imas@3.23.85", app["bom-ref"]
  end

  def test_a_host_app_lists_its_gems_and_only_development_and_test_gems_are_excluded
    bom = write_host_sbom("--component-name", "mytask-imas", "--component-version", "3.23.85")

    scopes = bom["components"].to_h { |c| [c["name"], c["scope"]] }
    assert_equal({ "alpha" => "required", "beta" => "required", "nativegem" => "required",
                   "proprietary" => "required", "pg" => "required",
                   "devonly" => "excluded", "devdep" => "excluded" }, scopes)
    refute bom.dig("metadata", "component").key?("licenses"), "no --component-licence: licence unknown"
    root = bom["dependencies"].find { |d| d["ref"] == "mytask-imas@3.23.85" }
    assert_equal ["pkg:gem/alpha@2.0.0", "pkg:gem/devonly@0.9.0", "pkg:gem/pg@1.6.2",
                  "pkg:gem/proprietary@4.0.0?repository_url=https://gems.bancolini.com/"], root["dependsOn"]
  end

  def test_a_component_name_without_its_version_is_a_usage_error
    out, code = run_writer("--gemfile", File.join(HOST, "Gemfile"), "--supplier", "Bancolini", "--output", output,
                           "--component-name", "mytask-imas")

    assert_equal 2, code, out
    assert_includes out, "usage"
    refute File.exist?(output)
  end
end
