# frozen_string_literal: true

# CycloneDX JSON 1.7 schema validation of SBOM files (ADR 0016): the Installation SBOM and the image
# SBOMs it links. The schemas are vendored in ci/schemas/cyclonedx-1.7 (no network); the validator
# is the json_schemer gem at ATOM_CI_JSON_SCHEMER_VERSION (ci/versions.yml).
#
#   ruby sbom_validate.rb FILE...
#
# Prints "<file>: valid CycloneDX 1.7", or one "<file>: <JSON pointer> <error>" line per error (at
# most 20 per file). Exit 0 all valid, 1 any invalid or unreadable, 2 usage error or no json_schemer.
require "json"
require "pathname"

begin
  require "json_schemer"
rescue LoadError
  warn "json_schemer is not installed: gem install json_schemer -v \"$ATOM_CI_JSON_SCHEMER_VERSION\""
  exit 2
end

SCHEMAS = File.expand_path("../schemas/cyclonedx-1.7", __dir__)
MAX_ERRORS = 20

if ARGV.empty?
  warn "Usage: ruby #{File.basename(__FILE__)} FILE..."
  exit 2
end

schema = JSONSchemer.schema(
  Pathname.new(File.join(SCHEMAS, "bom-1.7.schema.json")),
  ref_resolver: ->(uri) { JSON.parse(File.read(File.join(SCHEMAS, File.basename(uri.path)))) }
)

invalid = ARGV.count do |file|
  bom = JSON.parse(File.read(file))
  errors = schema.validate(bom).first(MAX_ERRORS)
  errors << { "data_pointer" => "/specVersion", "error" => "is not 1.7" } if errors.empty? && bom["specVersion"] != "1.7"
  if errors.empty?
    puts "#{file}: valid CycloneDX 1.7"
    false
  else
    errors.each { |e| puts "#{file}: #{e['data_pointer'].empty? ? '/' : e['data_pointer']} #{e['error']}" }
    true
  end
rescue JSON::ParserError, SystemCallError => e
  puts "#{file}: not JSON or unreadable (#{e.class})"
  true
end
exit(invalid.zero? ? 0 : 1)
