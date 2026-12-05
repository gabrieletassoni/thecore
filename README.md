# ATOM CI line `atom-ci/v3`

The shared CI of every Thecore ATOM on `release/3` (ADR 0011 on `master`). This branch carries only
the line's files; documentation, ADRs and samples live on `master`.

| File | What it is |
| --- | --- |
| `.github/workflows/atom-ci.yml` | Reusable GitHub workflow: `versions` → `lint` + `test` + `security` → `publish` |
| `ci/gitlab/atom-ci.yml` | The equivalent GitLab jobs: `atom-ci-lint`, `atom-ci-test`, `atom-ci-security`, `atom-ci-publish`, plus report-only SAST / Secret Detection and `atom-ci-security-summary` |
| `ci/versions.yml` | Postgres image, Ruby, GitLab job image, rubocop / rubocop-rails, brakeman / bundler-audit, in GitLab `variables:` syntax |
| `ci/rubocop.yml` | Shared rubocop base (host cops), inherited by raw URL |
| `ci/bin/lint`, `ci/bin/test` | The job logic, run as is on both platforms |
| `ci/coverage/start.rb`, `ci/scripts/coverage_floor.rb` | SimpleCov line + branch, per-ATOM floor in `.coverage-floor.yml` |
| `ci/bin/security`, `ci/scripts/{moment,security_verdict,bundler_audit_ignores,security_summary}.rb` | Security job: CI moment, brakeman / bundler-audit policy, ignore-entry expiry, GitLab report summary |
| `.github/workflows/line-ci.yml` | This line's own CI: actionlint + tests of the scripts (`ci/test/`) |

No Redis on this line: PostgreSQL is the only service (ADR 0011 amendment, ADR 0017).

## Thin callers

GitHub, `.github/workflows/gempush.yml`:

```yaml
name: ATOM CI
on:
  push:
  pull_request:
    branches: [release/3]
  schedule:
    - cron: "0 4 * * *" # Nightly, 05:00 Europe/Rome in winter (GitHub cron is UTC)
  workflow_dispatch:
permissions:
  contents: write # the release moment tags and creates the GitHub release
jobs:
  atom-ci:
    uses: gabrieletassoni/thecore/.github/workflows/atom-ci.yml@atom-ci/v3
    with:
      publish-target: rubygems
    secrets:
      RUBYGEMS_AUTH_TOKEN: ${{ secrets.RUBYGEMS_AUTH_TOKEN }}
```

GitLab, `.gitlab-ci.yml` (the nightly is a pipeline schedule created outside the file):

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/atom-ci.yml
variables:
  ATOM_CI_PUBLISH_TARGET: https://gems.bancolini.com/
```

Lint files in the ATOM: `.rubocop.yml` inheriting
`https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/rubocop.yml` (then a dated
`.rubocop_todo.yml`), `.rubocop` with `--ignore-parent-exclusion`, and `.rubocop-https*` in `.gitignore`.

## Moments and blocking rules (both platforms)

| Moment | GitHub | GitLab | Jobs |
| --- | --- | --- | --- |
| Push / PR | `push`, `pull_request` | branch pipeline | lint, test, security |
| Release | push to `release/3`, version tag missing | push to `release/3` changing `lib/*/version.rb` | lint, test, security, then publish only if all are green |
| Nightly | `schedule:` in the caller | pipeline schedule | lint, test, security, dependencies resolved fresh |

The test job runs the ATOM's minitest suite in `test/dummy` on PostgreSQL (`PG*` variables), adds
SimpleCov on top of the ATOM's Gemfile and fails below the floor in `.coverage-floor.yml`
(`line:` / `branch:` percentages) when the ATOM commits one.

## Security (thecore#26)

The security job resolves a fresh `Gemfile.lock` (`bundle lock`, nothing installed) and runs the
versions pinned in `ci/versions.yml`:

| Check | Push / PR | Release | Nightly |
| --- | --- | --- | --- |
| brakeman, only where `app/` exists | blocks (`--except EOLRails,EOLRuby`) | blocks (same) | blocks, EOL checks and obsolete ignore entries included |
| bundler-audit (`check --update`) | reports | blocks | blocks |
| `.bundler-audit.yml` entry without expiry or note | reports | blocks | blocks |
| `.bundler-audit.yml` entry past its expiry | reports | reports | blocks |

Accepted findings: `config/brakeman.ignore`, every entry with a `note` (`--ensure-ignore-notes`);
`.bundler-audit.yml`, every entry on its own line with expiry and note:

```yaml
ignore:
  - CVE-2026-1234 # expires 2027-03-31: fixed only in rack 4, our floor is rack 3
```

Report-only, never in publish's `needs`: CodeQL on GitHub (the repository's code scanning default
setup, a repo setting, not a job of this line) and, on GitLab, the SAST + Secret Detection
templates (included by `ci/gitlab/atom-ci.yml`, push pipelines only) with
`atom-ci-security-summary` turning orange on findings. An ATOM turns the line on only once green.

## Changing the line

On a work branch `atom-ci/v3-wip-<topic>`: point a canary's caller (thecore_settings on GitHub,
thecore-example-overrides on GitLab) at it, get both green, then merge. The caller's ref is followed by
every job: scripts and versions are fetched at the same ref as the jobs.
