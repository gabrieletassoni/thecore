# shellcheck shell=bash
# What the two test jobs of the line share, sourced by ci/bin/test (an ATOM) and ci/bin/host-test (a
# host app) from the repo's root, with line_dir set to the line's checkout and `set -e` on.

# The bundle and environment of the suite: PostgreSQL from the PG* variables, SimpleCov on top of the
# repo's Gemfile.
prepare_suite() {
  export ATOM_CI_ROOT="$PWD"

  local ruby_version
  ruby_version="$(ruby -e 'print RUBY_VERSION')"
  if [ -n "${ATOM_CI_RUBY_VERSION:-}" ] && [ "$ruby_version" != "$ATOM_CI_RUBY_VERSION" ]; then
    echo "WARNING: Ruby $ruby_version, but ci/versions.yml pins $ATOM_CI_RUBY_VERSION." >&2
  fi

  # The database is the PG* service: a DATABASE_URL from the job image must not win over it.
  unset DATABASE_URL

  # SimpleCov is added on top of the repo's Gemfile, never written into it.
  cat > Gemfile.atom-ci <<'RUBY'
eval_gemfile File.expand_path("Gemfile", __dir__)
gem "simplecov", require: false unless dependencies.any? { |d| d.name == "simplecov" }
RUBY
  export BUNDLE_GEMFILE="$PWD/Gemfile.atom-ci"
}

# run_suite <command...>: the suite, measured from scratch.
run_suite() {
  rm -rf coverage
  # RUBYOPT reaches every Ruby process of the suite, but only after bundler/setup (not in `bundle`
  # itself), so the Gemfile's SimpleCov is the one started.
  bundle exec env RUBYOPT="-rbundler/setup -r$line_dir/ci/coverage/start.rb ${RUBYOPT:-}" "$@"
}

# report_coverage [<coverage_floor.rb options>]: prints the coverage and the floor's verdict (also in
# GitHub's step summary) and ends the job with it.
report_coverage() {
  local report status=0
  report="$(ruby "$line_dir/ci/scripts/coverage_floor.rb" "$@" coverage/.last_run.json .coverage-floor.yml)" || status=$?
  echo "$report"
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
    { echo '### Coverage'; echo; echo "$report" | sed 's/^/- /'; } >> "$GITHUB_STEP_SUMMARY"
  fi
  exit "$status"
}
