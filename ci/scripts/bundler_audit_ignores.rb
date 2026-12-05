# frozen_string_literal: true

# Checks the accepted findings of an ATOM's .bundler-audit.yml (security job of the ATOM CI line).
#
#   ruby bundler_audit_ignores.rb <.bundler-audit.yml> <YYYY-MM-DD today>
#
# Every `ignore:` entry carries, in a comment on its own line, an expiry date and a note:
#
#   ignore:
#     - CVE-2026-1234 # expires 2027-03-31: fixed only in rack 4, our floor is rack 3
#
# Exits 0 when every entry is valid and unexpired (or there is no file), 1 when an entry has
# expired (it comes back for review: the nightly fails), 2 when an entry has no expiry or no note,
# or the file is malformed (never a pass).
require "date"
require "yaml"

# `- <id> # expires YYYY-MM-DD: <note>`, the id optionally quoted, the colon after the date optional.
ENTRY_LINE = /\A\s*-\s*["']?(?<id>[^\s"'#]+)["']?\s*(?:#(?<comment>.*))?\z/
EXPIRY = /\A\s*expires:?\s+(?<date>\S+?)(?:[:;,]|\s|\z)\s*(?<note>.*)\z/

def invalid(message)
  puts "Invalid #{ARGV[0]}: #{message}"
  exit 2
end

path, today_text = ARGV
unless path && today_text
  puts "usage: bundler_audit_ignores.rb <.bundler-audit.yml> <YYYY-MM-DD>"
  exit 2
end
exit 0 unless File.exist?(path)

today = Date.iso8601(today_text)
begin
  config = YAML.safe_load_file(path) || {}
rescue Psych::Exception => e
  invalid(e.message)
end
invalid("expected a mapping") unless config.is_a?(Hash)
ids = config.fetch("ignore", nil) || []
invalid("`ignore:` must be a list of advisory ids") unless ids.is_a?(Array) && ids.all?(String)

# The comment of each id's own list line (flow-style lists have none).
comments = File.readlines(path, chomp: true).filter_map do |line|
  match = ENTRY_LINE.match(line)
  [match[:id], match[:comment].to_s] if match
end.to_h

malformed = false
expired = false
ids.each do |id|
  expiry = EXPIRY.match(comments.fetch(id, ""))
  unless expiry
    puts "#{id} has no expiry: write `- #{id} # expires YYYY-MM-DD: <why it is accepted>`"
    malformed = true
    next
  end
  date = begin
    Date.iso8601(expiry[:date])
  rescue Date::Error
    nil
  end
  if date.nil?
    puts "#{id} has an invalid expiry #{expiry[:date]}: use YYYY-MM-DD"
    malformed = true
  elsif expiry[:note].strip.empty?
    puts "#{id} has no note: say why it is accepted after the date"
    malformed = true
  elsif date < today
    puts "#{id} expired on #{date.iso8601}: review it, then fix the dependency or extend the entry with a reason"
    expired = true
  else
    puts "#{id} ignored until #{date.iso8601}: #{expiry[:note].strip}"
  end
end

exit 2 if malformed
exit(expired ? 1 : 0)
