# ATOM CI line `atom-ci/v3`

The shared CI of every Thecore ATOM on `release/3` (ADR 0011 on `master`). This branch carries only
the line's files; documentation, ADRs and samples live on `master`.

| File | What it is |
| --- | --- |
| `.github/workflows/atom-ci.yml` | Reusable GitHub workflow: `versions` → `lint` + `test` → `publish` |
| `ci/gitlab/atom-ci.yml` | The equivalent GitLab jobs: `atom-ci-lint`, `atom-ci-test`, `atom-ci-publish` |
| `ci/versions.yml` | Postgres image, Ruby, GitLab job image, rubocop / rubocop-rails, in GitLab `variables:` syntax |
| `ci/rubocop.yml` | Shared rubocop base (host cops), inherited by raw URL |
| `ci/bin/lint`, `ci/bin/test` | The job logic, run as is on both platforms |
| `ci/coverage/start.rb`, `ci/scripts/coverage_floor.rb` | SimpleCov line + branch, per-ATOM floor in `.coverage-floor.yml` |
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
| Push / PR | `push`, `pull_request` | branch pipeline | lint, test |
| Release | push to `release/3`, version tag missing | push to `release/3` changing `lib/*/version.rb` | lint, test, then publish only if all are green |
| Nightly | `schedule:` in the caller | pipeline schedule | lint, test, dependencies resolved fresh |

The test job runs the ATOM's minitest suite in `test/dummy` on PostgreSQL (`PG*` variables), adds
SimpleCov on top of the ATOM's Gemfile and fails below the floor in `.coverage-floor.yml`
(`line:` / `branch:` percentages) when the ATOM commits one.

## Changing the line

On a work branch `atom-ci/v3-wip-<topic>`: point a canary's caller (thecore_settings on GitHub,
thecore-example-overrides on GitLab) at it, get both green, then merge. The caller's ref is followed by
every job: scripts and versions are fetched at the same ref as the jobs.
