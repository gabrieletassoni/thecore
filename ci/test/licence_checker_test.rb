# frozen_string_literal: true

# Tests ci/scripts/licence_checker.rb as a command line (spec thecore#43, thecore#47): a CycloneDX
# SBOM (shaped as ci/scripts/sbom_writer.rb writes it), the line's ci/licences.yml and a repo's
# Licence exceptions go in; a report and an exit code come out. Expected verdicts come from
# ADR 0015, never from the checker's code. No network.
require "minitest/autorun"
require "json"
require "open3"
require "tmpdir"
require "fileutils"

class LicenceCheckerTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/licence_checker.rb", __dir__)
  POLICY = File.expand_path("../licences.yml", __dir__)

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # A gem component as the SBOM writer emits it. `licences` is the gemspec's licence array:
  # SPDX ids become license.id, anything else license.name, expressions `expression`; nil = absent.
  def gem(name, *licences, version: "1.0.0", scope: "required", repository: nil, ids: nil)
    purl = "pkg:gem/#{name}@#{version}"
    purl += "?repository_url=#{repository}" if repository
    component = { "type" => "library", "bom-ref" => purl, "name" => name, "version" => version,
                  "scope" => scope, "purl" => purl }
    unless licences.empty?
      component["licenses"] = licences.map do |l|
        if l.include?(" OR ") || l.include?(" AND ") || l.include?(" WITH ") || l.start_with?("LicenseRef-")
          { "expression" => l }
        elsif (ids || SPDX_LIKE).include?(l)
          { "license" => { "id" => l } }
        else
          { "license" => { "name" => l } }
        end
      end
    end
    component
  end
  SPDX_LIKE = %w[MIT Apache-2.0 BSD-3-Clause Ruby GPL-2.0 GPL-3.0 GPL-2.0-only GPL-3.0-only LGPL-3.0
                 Artistic-2.0 ISC].freeze

  def sbom(*components, atom: gem("demo_atom", "MIT", version: "0.1.0"))
    atom = atom.except("scope")
    path = File.join(@dir, "demo_atom-0.1.0.cdx.json")
    File.write(path, JSON.generate({ "bomFormat" => "CycloneDX", "specVersion" => "1.7",
                                     "metadata" => { "component" => atom.merge("type" => "library") },
                                     "components" => components }))
    path
  end

  def exceptions(yaml)
    path = File.join(@dir, ".licence-exceptions.yml")
    File.write(path, yaml)
    path
  end

  def check(sbom_path, *extra, policy: POLICY)
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, "--sbom", sbom_path, "--policy", policy, *extra)
    [out, status.exitstatus]
  end

  def assert_passes(sbom_path, *extra)
    out, code = check(sbom_path, *extra)
    assert_equal 0, code, out
    out
  end

  def assert_violation(sbom_path, gem_name, *extra)
    out, code = check(sbom_path, *extra)
    assert_equal 1, code, out
    assert_match(/^VIOLATION .*\b#{Regexp.escape(gem_name)}\b/, out)
    out
  end

  def test_runtime_gems_with_allowed_licences_pass
    out = assert_passes(sbom(gem("rack", "MIT"), gem("concurrent-ruby", "MIT"), gem("i18n", "MIT")))

    assert_includes out, "0 violations"
  end

  ADR_0015_ALLOWLIST = %w[MIT MIT-0 BSD-2-Clause BSD-3-Clause Apache-2.0 ISC 0BSD Zlib Unlicense CC0-1.0
                          PostgreSQL Ruby BlueOak-1.0.0 Python-2.0].freeze

  def test_every_licence_of_the_adr_0015_allowlist_passes
    gems = ADR_0015_ALLOWLIST.map { |id| gem("g-#{id}", id, ids: ADR_0015_ALLOWLIST) }

    assert_passes(sbom(*gems))
  end

  def test_weak_copyleft_and_source_available_licences_fail
    %w[LGPL-3.0 MPL-2.0 EPL-2.0 SSPL-1.0 BUSL-1.1].each do |id|
      assert_violation(sbom(gem("g", id, ids: [id])), "g")
    end
  end

  def test_a_runtime_gem_with_a_licence_off_the_allowlist_fails
    out = assert_violation(sbom(gem("rack", "MIT"), gem("net-ping", "Artistic-2.0")), "net-ping")

    assert_includes out, "1 violations"
    refute_match(/^VIOLATION .*rack/, out)
  end

  def test_a_licence_array_is_a_choice_so_one_allowed_entry_is_enough
    assert_passes(sbom(gem("dual", "GPL-3.0", "MIT")))
  end

  def test_an_array_of_only_disallowed_entries_fails
    assert_violation(sbom(gem("copyleft", "GPL-2.0", "GPL-3.0")), "copyleft")
  end

  def test_an_or_expression_passes_when_one_side_is_allowed
    assert_passes(sbom(gem("either", "GPL-3.0 OR MIT")))
  end

  def test_an_and_expression_needs_both_sides_allowed
    assert_violation(sbom(gem("both", "MIT AND GPL-3.0")), "both")
    assert_passes(sbom(gem("both", "MIT AND (BSD-3-Clause OR GPL-3.0)")))
  end

  def test_a_with_exception_is_judged_on_its_licence
    assert_violation(sbom(gem("classpath", "GPL-2.0-only WITH Classpath-exception-2.0")), "classpath")
    assert_passes(sbom(gem("llvm", "Apache-2.0 WITH LLVM-exception")))
  end

  def test_spdx_ids_match_case_insensitively
    assert_passes(sbom(gem("lower", "mit")))
  end

  def test_a_malformed_expression_is_an_input_error
    _out, code = check(sbom(gem("broken", "MIT OR (GPL-3.0")))

    assert_equal 2, code
  end

  def test_an_undeclared_licence_fails_never_skips
    out = assert_violation(sbom(gem("nameless")), "nameless")

    assert_includes out, "undeclared"
  end

  def test_a_non_spdx_name_without_clarification_fails
    out = assert_violation(sbom(gem("odd", "Apache 2.0")), "odd")

    assert_includes out, "Licence clarification"
  end

  def test_the_atom_itself_is_gated_too
    assert_violation(sbom(gem("rack", "MIT"), atom: gem("demo_atom", version: "0.1.0")), "demo_atom")
  end

  def test_clarified_gems_pass_within_their_version_range
    out = assert_passes(sbom(gem("prawn", "PRAWN", "GPL-2.0", "GPL-3.0", version: "2.4.0"),
                             gem("pdf-core", "Nonstandard", "GPL-2.0-only", "GPL-3.0-only", version: "0.10.0"),
                             gem("ttfunk", "Nonstandard", "GPL-2.0-only", "GPL-3.0-only", version: "1.8.0"),
                             gem("nested_form", version: "0.3.2"),
                             gem("russian_phone", version: "0.8.0"),
                             gem("cap2", version: "0.2.2")))

    assert_includes out, "https://github.com/prawnpdf/prawn/blob/2.5.0/LICENSE"
  end

  def test_a_clarification_does_not_cover_versions_outside_its_range
    assert_violation(sbom(gem("prawn", "Nonstandard", "GPL-2.0-only", "GPL-3.0-only", version: "3.0.0")), "prawn")
    assert_violation(sbom(gem("cap2", version: "0.3.0")), "cap2")
  end

  def test_an_excepted_gem_passes_with_its_note
    file = exceptions(<<~YAML)
      exceptions:
        - gem: net-ping
          note: Unused, removal tracked in thecore_example_overrides#12.
    YAML
    out = assert_passes(sbom(gem("net-ping", "Artistic-2.0")), "--exceptions", file)

    assert_includes out, "Unused, removal tracked in thecore_example_overrides#12."
  end

  def test_an_exception_without_a_note_is_an_input_error
    file = exceptions(<<~YAML)
      exceptions:
        - gem: net-ping
    YAML
    out, code = check(sbom(gem("net-ping", "Artistic-2.0")), "--exceptions", file)

    assert_equal 2, code
    assert_includes out, "note"
  end

  def test_strong_copyleft_is_never_excepted
    file = exceptions(<<~YAML)
      exceptions:
        - gem: spreadsheet
          note: Needed for .xls input.
    YAML
    out = assert_violation(sbom(gem("spreadsheet", "GPL-3.0")), "spreadsheet", "--exceptions", file)

    assert_includes out, "never excepted"
  end

  def test_development_and_test_gems_are_listed_but_never_fail
    out = assert_passes(sbom(gem("rack", "MIT"), gem("devtool", "GPL-3.0", scope: "excluded"),
                             gem("undeclared_test_helper", scope: "excluded")))

    assert_match(/report-only devtool 1.0.0 \(excluded\)/, out)
    assert_match(/report-only undeclared_test_helper 1.0.0 \(excluded\)/, out)
  end

  def test_proprietary_passes_for_first_party_gems_only
    bancolini = "https://gems.bancolini.com/"
    proprietary = "LicenseRef-Bancolini-Proprietary"
    spot_atom = gem("thecore_example_overrides", proprietary, version: "0.1.0")

    assert_passes(sbom(gem("thecore_example_items", proprietary, repository: bancolini), atom: spot_atom))
    assert_violation(sbom(gem("vendor_gem", proprietary)), "vendor_gem")
    assert_violation(sbom(gem("mirror", proprietary, repository: "https://gems.example.com/")), "mirror")
  end

  def test_report_only_lists_violations_and_exits_zero
    out = assert_passes(sbom(gem("net-ping", "Artistic-2.0")), "--report-only")

    assert_match(/^VIOLATION .*net-ping/, out)
    assert_includes out, "report-only"
  end

  def test_a_missing_sbom_is_an_input_error
    _out, code = check(File.join(@dir, "missing.cdx.json"))

    assert_equal 2, code
  end
end
