# frozen_string_literal: true

# Coverage floor check of the ATOM CI line (test job, after the suite).
#
#   ruby coverage_floor.rb [--required] [--base <base floor file>] <coverage/.last_run.json> <.coverage-floor.yml>
#
# Prints the line and branch coverage SimpleCov wrote in .last_run.json (the merged result of
# every process of the run). When the repo commits a floor file (`line:` and/or `branch:`,
# percentages, raised by hand only), exits 1 if either coverage is below its floor.
#
# Host apps (ci/bin/host-test, thecore#55) also pass:
#   --required  the floor file must exist and name both metrics; when it doesn't, exits 1 and prints
#               the measured values to commit (the adoption).
#   --base F    the floor file as it is on the base commit (absent: nothing to compare, the
#               adoption). Exits 1 when a floor is lower than there, or gone: a floor is only raised.
#
# Exits 2 when the coverage data is missing, a floor file is malformed or the arguments are wrong:
# never a pass.
require "json"
require "yaml"

METRICS = { "line" => "Line", "branch" => "Branch" }.freeze
USAGE = "usage: coverage_floor.rb [--required] [--base <base floor file>] <.last_run.json> <floor file>"

def abort_with(message)
  puts message
  exit 2
end

def read_floor(path)
  return {} unless File.exist?(path)

  loaded = YAML.safe_load_file(path) || {}
  raise ArgumentError, "expected a mapping" unless loaded.is_a?(Hash)

  unknown = loaded.keys - METRICS.keys
  raise ArgumentError, "unknown keys #{unknown.join(', ')}" if unknown.any?

  loaded.transform_values { |v| Float(v) }
rescue Psych::Exception, ArgumentError, TypeError => e
  abort_with("Invalid floor file #{path}: #{e.message} (expected `line:` and/or `branch:` percentages)")
end

def percent(value) = format("%.2f%%", value)

required = false
base_path = nil
args = ARGV.dup
while args.first&.start_with?("--")
  case args.shift
  when "--required" then required = true
  when "--base" then base_path = args.shift || abort_with(USAGE)
  else abort_with(USAGE)
  end
end
last_run_path, floor_path = args
abort_with(USAGE) unless last_run_path && floor_path && args.size == 2

begin
  result = JSON.parse(File.read(last_run_path)).fetch("result")
  coverage = METRICS.keys.to_h { |key| [key, Float(result.fetch(key))] }
rescue Errno::ENOENT, JSON::ParserError, KeyError, TypeError, ArgumentError => e
  abort_with("No coverage data in #{last_run_path} (#{e.class}): did SimpleCov run with branch coverage?")
end

floors = read_floor(floor_path)
base_floors = base_path ? read_floor(base_path) : {}

failed = false
METRICS.each do |key, label|
  value = coverage[key]
  floor = floors[key]
  if floor.nil?
    puts format("%<label>s coverage: %<value>s", label: label, value: percent(value))
  elsif value < floor
    puts format("%<label>s coverage: %<value>s is below the floor of %<floor>s", label: label, value: percent(value), floor: percent(floor))
    failed = true
  else
    puts format("%<label>s coverage: %<value>s (floor %<floor>s)", label: label, value: percent(value), floor: percent(floor))
  end
end

METRICS.each do |key, label|
  was = base_floors[key]
  now = floors[key]
  next if was.nil? || (now && now >= was)

  puts "#{label} floor lowered from #{percent(was)} to #{now ? percent(now) : 'none'}: a floor is only raised, " \
       "restore #{key}: #{was} in #{File.basename(floor_path)}"
  failed = true
end

if required
  missing = METRICS.keys.reject { |key| floors.key?(key) }
  if missing.size == METRICS.size
    measured = METRICS.keys.map { |key| "#{key}: #{(coverage[key] * 100).floor / 100.0}\n" }.join
    puts "No coverage floor in #{File.basename(floor_path)}: commit the measured values as the floor (raise them by hand later):"
    puts measured
    failed = true
  else
    missing.each do |key|
      puts "No #{key} floor in #{File.basename(floor_path)}: commit `#{key}: #{(coverage[key] * 100).floor / 100.0}`"
      failed = true
    end
  end
end

exit(failed ? 1 : 0)
