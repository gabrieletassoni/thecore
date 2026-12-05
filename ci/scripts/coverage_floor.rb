# frozen_string_literal: true

# Coverage floor check of the ATOM CI line (test job, after the suite).
#
#   ruby coverage_floor.rb <coverage/.last_run.json> <.coverage-floor.yml>
#
# Prints the line and branch coverage SimpleCov wrote in .last_run.json (the merged result of
# every process of the run). When the ATOM commits a floor file (`line:` and/or `branch:`,
# percentages, raised by hand only), exits 1 if either coverage is below its floor.
# Exits 2 when the coverage data is missing or the floor file is malformed: never a pass.
require "json"
require "yaml"

METRICS = { "line" => "Line", "branch" => "Branch" }.freeze

def abort_with(message)
  puts message
  exit 2
end

last_run_path, floor_path = ARGV
abort_with("usage: coverage_floor.rb <.last_run.json> <floor file>") unless last_run_path && floor_path

begin
  result = JSON.parse(File.read(last_run_path)).fetch("result")
  coverage = METRICS.keys.to_h { |key| [key, Float(result.fetch(key))] }
rescue Errno::ENOENT, JSON::ParserError, KeyError, TypeError, ArgumentError => e
  abort_with("No coverage data in #{last_run_path} (#{e.class}): did SimpleCov run with branch coverage?")
end

floors = {}
if File.exist?(floor_path)
  begin
    loaded = YAML.safe_load_file(floor_path) || {}
    raise ArgumentError, "expected a mapping" unless loaded.is_a?(Hash)

    unknown = loaded.keys - METRICS.keys
    raise ArgumentError, "unknown keys #{unknown.join(', ')}" if unknown.any?

    floors = loaded.transform_values { |v| Float(v) }
  rescue Psych::Exception, ArgumentError, TypeError => e
    abort_with("Invalid floor file #{floor_path}: #{e.message} (expected `line:` and/or `branch:` percentages)")
  end
end

below = false
METRICS.each do |key, label|
  value = coverage[key]
  floor = floors[key]
  if floor.nil?
    puts format("%<label>s coverage: %<value>.2f%%", label: label, value: value)
  elsif value < floor
    puts format("%<label>s coverage: %<value>.2f%% is below the floor of %<floor>.2f%%", label: label, value: value, floor: floor)
    below = true
  else
    puts format("%<label>s coverage: %<value>.2f%% (floor %<floor>.2f%%)", label: label, value: value, floor: floor)
  end
end

exit(below ? 1 : 0)
