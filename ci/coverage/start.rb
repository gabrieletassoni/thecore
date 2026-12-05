# frozen_string_literal: true

# Started by the ATOM CI line's test job through RUBYOPT, in every Ruby process of the suite
# (rake, its test runner, forked workers), before the ATOM's code loads. Each process stores its
# result and the last one writes the merged line + branch coverage to coverage/.last_run.json,
# which ci/scripts/coverage_floor.rb checks against the ATOM's committed .coverage-floor.yml.
# SimpleCov 1.x names first; the 0.22 names when an ATOM pins the older SimpleCov.
require "simplecov"

COVERED = "{app,lib}/**/*.rb"
SKIPPED = %r{\A/(test|spec|vendor|db|tmp|bin|coverage|\.atom-ci)/}

SimpleCov.root(ENV.fetch("ATOM_CI_ROOT", Dir.pwd))
SimpleCov.command_name("atom-ci-#{Process.pid}")
SimpleCov.respond_to?(:merge_subprocesses) ? SimpleCov.merge_subprocesses(true) : SimpleCov.enable_for_subprocesses(true)
SimpleCov.start do
  enable_coverage :branch
  respond_to?(:merging) ? merging(true) : use_merging(true)
  respond_to?(:cover) ? cover(COVERED) : track_files(COVERED)
  respond_to?(:skip) ? skip(SKIPPED) : add_filter(SKIPPED)
end
