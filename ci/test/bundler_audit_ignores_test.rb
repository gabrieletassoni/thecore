# frozen_string_literal: true

# Tests ci/scripts/bundler_audit_ignores.rb as a command line: an ATOM's .bundler-audit.yml and a
# date in, report and exit code out (0 valid, 1 an entry expired, 2 an entry without note/expiry).
require "minitest/autorun"
require "open3"
require "tmpdir"

class BundlerAuditIgnoresTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/bundler_audit_ignores.rb", __dir__)
  TODAY = "2026-12-05"

  def setup
    @dir = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def config(text)
    path = File.join(@dir, ".bundler-audit.yml")
    File.write(path, text)
    path
  end

  def check(path, today = TODAY)
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, path, today)
    [out, status.exitstatus]
  end

  def test_without_the_file_there_is_nothing_to_check
    out, code = check(File.join(@dir, "missing.yml"))

    assert_equal 0, code, out
  end

  def test_an_entry_with_expiry_and_note_passes
    out, code = check(config(<<~YAML))
      ---
      ignore:
        - CVE-2026-1234 # expires 2027-03-31: fixed only in rack 4, our floor is rack 3
    YAML

    assert_equal 0, code, out
    assert_match(/CVE-2026-1234 ignored until 2027-03-31/, out)
  end

  def test_an_entry_past_its_expiry_fails_with_1
    out, code = check(config(<<~YAML))
      ignore:
        - GHSA-abcd-efgh-ijkl # expires 2026-12-04: waiting for the upstream fix
    YAML

    assert_equal 1, code, out
    assert_match(/GHSA-abcd-efgh-ijkl expired on 2026-12-04/, out)
  end

  def test_an_entry_expiring_today_still_passes
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-1234 # expires 2026-12-05: last day of the grace period
    YAML

    assert_equal 0, code, out
  end

  def test_an_entry_without_a_comment_fails_with_2
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-1234
    YAML

    assert_equal 2, code, out
    assert_match(/CVE-2026-1234 has no expiry/, out)
  end

  def test_an_entry_with_a_note_but_no_expiry_fails_with_2
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-1234 # false positive, we never call the parser
    YAML

    assert_equal 2, code, out
    assert_match(/CVE-2026-1234 has no expiry/, out)
  end

  def test_an_entry_with_an_expiry_but_no_note_fails_with_2
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-1234 # expires 2027-03-31
    YAML

    assert_equal 2, code, out
    assert_match(/CVE-2026-1234 has no note/, out)
  end

  def test_an_impossible_expiry_date_fails_with_2
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-1234 # expires 2027-02-30: a date that does not exist
    YAML

    assert_equal 2, code, out
    assert_match(/CVE-2026-1234 has an invalid expiry 2027-02-30/, out)
  end

  def test_a_missing_entry_beats_an_expired_one
    out, code = check(config(<<~YAML))
      ignore:
        - CVE-2026-0001 # expires 2026-01-01: old
        - CVE-2026-0002
    YAML

    assert_equal 2, code, out
    assert_match(/CVE-2026-0001 expired/, out)
    assert_match(/CVE-2026-0002 has no expiry/, out)
  end

  def test_entries_in_flow_style_cannot_carry_comments_and_fail_with_2
    out, code = check(config("ignore: [CVE-2026-1234]\n"))

    assert_equal 2, code, out
    assert_match(/CVE-2026-1234 has no expiry/, out)
  end

  def test_a_file_that_is_not_yaml_fails_with_2
    out, code = check(config("ignore:\n  - [unclosed\n"))

    assert_equal 2, code, out
    assert_match(/Invalid/, out)
  end

  def test_an_ignore_key_that_is_not_a_list_fails_with_2
    out, code = check(config("ignore: CVE-2026-1234\n"))

    assert_equal 2, code, out
    assert_match(/Invalid/, out)
  end

  def test_a_file_without_ignores_passes
    out, code = check(config("---\n"))

    assert_equal 0, code, out
  end
end
