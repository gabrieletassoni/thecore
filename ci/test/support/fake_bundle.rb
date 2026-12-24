# frozen_string_literal: true

require "json"

# A fake `bundle` standing in for Bundler and the Rails suite in the tests of the test jobs
# (ci/bin/test, ci/bin/host-test): the suite's run writes FAKE_COVERAGE as SimpleCov's
# .last_run.json and exits FAKE_TEST_STATUS; every call is logged with the Gemfile and RUBYOPT it saw.
module FakeBundle
  SCRIPT = <<~'SH'
    #!/usr/bin/env bash
    echo "$* | BUNDLE_GEMFILE=$BUNDLE_GEMFILE DATABASE_URL=${DATABASE_URL:-} PWD=$PWD" >> "$BUNDLE_LOG"
    if [[ " $* " == *" bin/rails test "* || " $* " == *" rake test "* ]]; then
      mkdir -p coverage
      printf '{"result":%s}' "$FAKE_COVERAGE" > coverage/.last_run.json
      exit "${FAKE_TEST_STATUS:-0}"
    fi
  SH

  def bundle_log = File.join(@dir, "bundle.log")

  # The job's environment with the fake first in PATH.
  def fake_bundle_env(coverage:, test_status: 0)
    bin = File.join(@dir, "bin")
    FileUtils.mkdir_p(bin)
    File.write(File.join(bin, "bundle"), SCRIPT)
    File.chmod(0o755, File.join(bin, "bundle"))
    { "PATH" => "#{bin}:#{ENV.fetch('PATH')}", "BUNDLE_LOG" => bundle_log, "FAKE_COVERAGE" => JSON.generate(coverage),
      "FAKE_TEST_STATUS" => test_status.to_s, "GITHUB_STEP_SUMMARY" => nil, "ATOM_CI_RUBY_VERSION" => nil,
      "DATABASE_URL" => "postgres://job-image", "BUNDLE_GEMFILE" => nil, "RUBYOPT" => nil }
  end
end
