# frozen_string_literal: true

# Started by the ATOM CI line's test job through RUBYOPT, in every Ruby process of the suite
# (rake, its test runner, forked workers), before the ATOM's code loads. Each process stores its
# result and the last one writes the merged line + branch coverage to coverage/.last_run.json,
# which ci/scripts/coverage_floor.rb checks against the ATOM's committed .coverage-floor.yml.
require "simplecov"

SimpleCov.root(ENV.fetch("ATOM_CI_ROOT", Dir.pwd))
SimpleCov.command_name("atom-ci-#{Process.pid}")
SimpleCov.enable_for_subprocesses(true)
SimpleCov.start do
  enable_coverage :branch
  use_merging true
  track_files "{app,lib}/**/*.rb"
  add_filter %r{\A/(test|spec|vendor|db|tmp|bin|coverage|\.atom-ci)/}
end
