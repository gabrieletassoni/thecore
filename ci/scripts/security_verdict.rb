# frozen_string_literal: true

# Verdict of the security job of the ATOM CI line: which scanner failures block at this moment
# (thecore#26, ADR 0011), the same on GitHub and GitLab.
#
#   ruby security_verdict.rb <push|release|nightly> brakeman=<status|skipped> ignores=<0|1|2> audit=<status>
#
#   brakeman  exit status of brakeman (`skipped` where the ATOM has no app/): blocks at every moment.
#   ignores   ci/scripts/bundler_audit_ignores.rb: 2 malformed entry blocks at release and nightly,
#             1 expired entry blocks at nightly only (a calendar date never blocks a hotfix).
#   audit     exit status of `bundle-audit check --update`: blocks at release and nightly.
#
# Prints one line per check; exits 1 when a blocking check failed, 2 on bad arguments.
MOMENTS = %w[push release nightly].freeze

moment, *pairs = ARGV
statuses = pairs.to_h { |pair| pair.split("=", 2) }
unless MOMENTS.include?(moment) && %w[brakeman ignores audit].all? { |k| statuses[k] }
  puts "usage: security_verdict.rb <#{MOMENTS.join('|')}> brakeman=<status|skipped> ignores=<0|1|2> audit=<status>"
  exit 2
end

checks = []
if statuses["brakeman"] == "skipped"
  puts "brakeman: skipped, no app/ directory"
else
  checks << ["brakeman", statuses["brakeman"], "failed (exit #{statuses['brakeman']})", MOMENTS]
end
checks << ["bundler-audit ignores", statuses["ignores"], "entry without expiry or note", %w[release nightly]] if statuses["ignores"] == "2"
checks << ["bundler-audit ignores", statuses["ignores"], "entry expired", %w[nightly]] if statuses["ignores"] == "1"
checks << ["bundler-audit", statuses["audit"], "failed (exit #{statuses['audit']})", %w[release nightly]]

blocked = false
checks.each do |name, status, failure, blocking_at|
  if status == "0"
    puts "#{name}: passed"
  elsif blocking_at.include?(moment)
    puts "#{name}: #{failure}, blocking at #{moment}"
    blocked = true
  else
    puts "#{name}: #{failure}, report only at #{moment}"
  end
end

puts(blocked ? "Security gate: red" : "Security gate: green")
exit(blocked ? 1 : 0)
