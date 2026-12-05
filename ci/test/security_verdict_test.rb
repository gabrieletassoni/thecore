# frozen_string_literal: true

# Tests ci/scripts/security_verdict.rb as a command line: the CI moment and each scanner's exit
# status in, which failures block (exit 1) and which only report (exit 0) out. Policy (thecore#26):
#
#   | check                         | push/PR | release | nightly |
#   | brakeman                      | blocks  | blocks  | blocks  |
#   | bundler-audit findings        | report  | blocks  | blocks  |
#   | bundler-audit malformed entry | report  | blocks  | blocks  |
#   | bundler-audit expired entry   | report  | report  | blocks  |
require "minitest/autorun"
require "open3"

class SecurityVerdictTest < Minitest::Test
  SCRIPT = File.expand_path("../scripts/security_verdict.rb", __dir__)

  def verdict(moment, brakeman: "0", ignores: "0", audit: "0")
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, moment,
                                  "brakeman=#{brakeman}", "ignores=#{ignores}", "audit=#{audit}")
    [out, status.exitstatus]
  end

  def test_everything_clean_passes_at_every_moment
    %w[push release nightly].each do |moment|
      out, code = verdict(moment)

      assert_equal 0, code, "#{moment}: #{out}"
    end
  end

  def test_brakeman_warnings_block_at_every_moment
    %w[push release nightly].each do |moment|
      out, code = verdict(moment, brakeman: "3")

      assert_equal 1, code, "#{moment}: #{out}"
      assert_match(/brakeman: failed \(exit 3\), blocking/, out)
    end
  end

  def test_brakeman_skipped_without_app_passes
    out, code = verdict("nightly", brakeman: "skipped")

    assert_equal 0, code, out
    assert_match(/brakeman: skipped/, out)
  end

  def test_bundler_audit_findings_only_report_at_push
    out, code = verdict("push", audit: "1")

    assert_equal 0, code, out
    assert_match(/bundler-audit: failed \(exit 1\), report only at push/, out)
  end

  def test_bundler_audit_findings_block_at_release_and_nightly
    %w[release nightly].each do |moment|
      out, code = verdict(moment, audit: "1")

      assert_equal 1, code, "#{moment}: #{out}"
    end
  end

  def test_a_malformed_ignore_entry_blocks_at_release_and_nightly_only
    assert_equal 0, verdict("push", ignores: "2").last
    assert_equal 1, verdict("release", ignores: "2").last
    assert_equal 1, verdict("nightly", ignores: "2").last
  end

  def test_an_expired_ignore_entry_blocks_at_nightly_only
    out, code = verdict("release", ignores: "1")

    assert_equal 0, code, out
    assert_match(/expired, report only at release/, out)
    assert_equal 0, verdict("push", ignores: "1").last
    assert_equal 1, verdict("nightly", ignores: "1").last
  end

  def test_an_unknown_moment_fails_with_2
    _out, code = verdict("weekly")

    assert_equal 2, code
  end

  def test_a_missing_status_fails_with_2
    out, status = Open3.capture2e(RbConfig.ruby, SCRIPT, "push", "brakeman=0")

    assert_equal 2, status.exitstatus, out
  end
end
