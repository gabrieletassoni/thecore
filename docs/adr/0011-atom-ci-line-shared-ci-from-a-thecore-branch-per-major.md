# ATOM CI line: shared CI jobs, service versions and lint base from one `thecore` branch per major

About 14 ATOMs, split between public GitHub (GitHub Actions) and private Bancolini GitLab CE (GitLab CI), each carried literal copies of the CI jobs, the service images (`postgres:15-bookworm`, `redis:7-bookworm`) and, soon, the lint config. A bump meant editing every repo, the generator and the host app by hand, and "dual CI must be equivalent" (ADR 0006) was only as good as everyone remembering. Decided in the wayfinder ticket [Single source of truth for ATOM CI definitions and service versions](https://github.com/gabrieletassoni/thecore/issues/27) (map #23).

**Decision**: each thecore major has one **ATOM CI line**, the branch `atom-ci/v<major>` of `gabrieletassoni/thecore` (`atom-ci/v3` serves the ATOMs on `release/3`, `atom-ci/v4` those on `release/4`). It is the only home, for that line, of:

- `.github/workflows/atom-*.yml` and, for host apps, `.github/workflows/host-*.yml`: reusable workflows (GitHub requires them in `.github/workflows/`);
- `ci/gitlab/*.yml`: the equivalent GitLab job templates;
- `ci/versions.yml`: postgres and redis images, the Ruby version, the GitLab job image (`vscode-devcontainers-thecore:<major>`), exact `rubocop` / `rubocop-rails` versions, written in GitLab `variables:` syntax;
- `ci/rubocop.yml`: the shared rubocop base (host app cops, see #30).

Job definitions can't be shared across the two platforms, so they are centralised **once per platform**; only the versions file serves both. `master` doesn't carry these files.

Consumers:

- **ATOMs** keep only thin callers: `gempush.yml` with `jobs.<x>.uses: gabrieletassoni/thecore/.github/workflows/atom-*.yml@atom-ci/v<major>`, `.gitlab-ci.yml` with `include: remote:` of `raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v<major>/ci/gitlab/...`, each passing only what can't be derived (the publish target). The central jobs decide the rest at run time: Redis always runs as a service, brakeman runs only where `app/` exists (ADR 0012). The GitHub workflow checks out `thecore` at the same ref and turns `versions.yml` into job outputs feeding `services:`.
- **`thecore:atom`** renders only those thin callers, at the line matching its own major; never a full copy of the jobs.
- **Lint**: every ATOM **and** every host app inherits `ci/rubocop.yml` by `inherit_from:` its raw URL (rubocop's downloaded `.rubocop-https---*.yml` cache is gitignored). CI lint installs the rubocop versions pinned in `versions.yml`, so a rubocop release can't turn the fleet red with no code change; a developer's local rubocop may differ, CI is the reference.
- **Host apps** (`.gitlab-ci.yml`) `include: remote:` `ci/versions.yml` instead of writing the images.
- **`thecore_devcontainer/docker/docker-compose.yml`** keeps literal images (local `docker compose` needs them); a job in the devcontainer's CI fails when they drift from `versions.yml`.

Rules:

- **References are by branch**, so a change reaches every ATOM on its next run. A GitHub ruleset forbids force-push and deletion on `atom-ci/*`.
- **Within a line the caller interface only grows**: new inputs always have a default that keeps the old behaviour; inputs are never removed or renamed. Version bumps in `versions.yml` are not interface changes. Anything breaking waits for the next major's line.
- **Changing a line**: on a work branch (`atom-ci/v3-wip-<topic>`); one canary ATOM per platform points its caller there and goes green (e.g. `thecore_settings` on GitHub, `thecore-example-overrides` on GitLab); then merge. `thecore`'s own CI runs `actionlint` on the workflows; the GitLab canary is the GitLab check (the Bancolini lint API isn't reachable from GitHub without a token).

## Considered options

- **Versions only, jobs copied per ATOM**: removes the image literals but leaves dual-CI equivalence and the scanner rules (#26) in ~14 repos.
- **Copies plus a drift check**: drift is detected, not prevented, and each bump is ~15 commits.
- **Tag/SHA refs (+ `include:integrity`)**: each change becomes a reviewed bump in every ATOM, which defeats "change it once"; automating it needs a self-hosted Renovate on Bancolini. Canary ATOMs plus push/PR CI and the nightly catch a bad change within a day instead.
- **One line for every major (`atom-ci/v1`)**: the lines really differ (release/4 may drop Redis for Solid, the job image is tagged per major, Rails/Ruby targets move), and a breaking change would have no clean place to go.
- **Mirror `ci/` into a Bancolini project and `include:project` it**: removes GitLab's run-time dependency on GitHub, but needs a Bancolini write token stored on GitHub and a sync job, and trusts the same branch anyway.
- **`inherit_gem:` for the rubocop base**: needs a gem (new, or a dev dependency on `thecore_generators`) and a release for every cop change.

## Consequences

- **Trust**: whoever can push `atom-ci/v<major>` changes jobs that run on Bancolini GitLab with its gem-server credentials in scope. The ruleset and the owner's GitHub account are the boundary.
- **Availability**: GitLab resolves `include: remote:` when creating the pipeline; if GitHub is unreachable, no SPOT (or host) pipeline is created, nightlies included. Verified on CE 19.5.6 in [Check whether Bancolini GitLab can include CI files from GitHub](https://github.com/gabrieletassoni/thecore/issues/31): no outbound allowlist is enforced; if "deny all requests except allowed" is ever turned on, `raw.githubusercontent.com` must be allowlisted.
- Only public files can be included (no credentials are sent), which holds because `thecore` is public.
- An image or rubocop bump is one edit to `versions.yml`; no Renovate is needed for it.

## Amendment (2026-12-05): no Redis on `atom-ci/v3`, and how the line was built (thecore#43, #44)

**No Redis on `atom-ci/v3`.** Decided while writing spec thecore#43, after ADR 0017 took Sidekiq and then Redis out of release/3: the central jobs start PostgreSQL only, and `ci/versions.yml` carries no redis image. "Redis always runs as a service" above no longer holds for v3, and the map's "Redis rule" (an ATOM depending on Sidekiq gets a Redis CI service) is retired with ADR 0017. `thecore_background_jobs`' first-boot Redis import is tested with a fake `redis-client` and is deleted once every installation has run it.

Settled while building the line (#44):

- `atom-ci/v3` is an orphan branch: it carries only the line's files and shares no history with `master`.
- One reusable workflow, `.github/workflows/atom-ci.yml` (jobs `versions`, `lint`, `test`, `publish`), and one GitLab template, `ci/gitlab/atom-ci.yml` (`atom-ci-lint`, `atom-ci-test`, `atom-ci-publish`). The job logic is the same scripts on both platforms (`ci/bin/lint`, `ci/bin/test`), so equivalence holds by construction; only services and publishing are written per platform. Later jobs (security, SBOM, licences) join the same files and the publish job's `needs`, so callers don't change.
- The jobs follow the caller's ref: they read it from the caller's `uses: …/atom-ci.yml@<ref>` or include URL and fetch the scripts and versions at that ref, so a canary pointing at `atom-ci/v3-wip-<topic>` tries the whole work branch. A GitLab caller therefore includes two files from the same ref, `ci/versions.yml` and `ci/gitlab/atom-ci.yml`, and sets `ATOM_CI_PUBLISH_TARGET`.
- Coverage: the test job adds SimpleCov on top of the ATOM's Gemfile (never written into it), collects line + branch coverage in every process of the suite, and fails below the ATOM's committed `.coverage-floor.yml` (`line:` / `branch:` percentages) when present.
- The ruleset "ATOM CI lines" covers `atom-ci/*` but excludes `atom-ci/*-wip-*`, so a work branch can be deleted after its merge.
- Publishing: GitHub publishes on a push to `release/3` whose version tag is missing (then tags and creates the release); GitLab on a push to `release/3` changing `lib/*/version.rb` (`gem-compile.sh` of the job image). Both run only after every job is green.

## Amendment 2026-12-23: host apps have a required coverage floor too (thecore#55)

The coverage floor above was the ATOMs' alone, and optional. Host apps now get the same measurement and gate from the line: their test job runs `ci/bin/host-test` (GitLab `ci/gitlab/host-test.yml`, job `atom-ci-host-test`; GitHub `.github/workflows/host-test.yml`), which adds the ATOMs' SimpleCov setup on top of the app's Gemfile (never written into it), runs the app's suite on the PostgreSQL service, and fails when:

- coverage is below the app's committed `.coverage-floor.yml`;
- the app has no `.coverage-floor.yml`: the floor is required, and the failing job prints the measured values to commit;
- the floor is lower than on the base commit: a GitHub pull request's base; on the default branch the commit before the push (without a push, the parent commit); on any other branch the merge base with the default branch, so a floor lowered on a branch is red at every push. A base that can't be found fails the job.

The floor is set at adoption to the measured value and only ever raised, by hand. It is never lowered: a drop in coverage is fixed with tests, not with a lower floor.

`host-test.yml` is the line's second reusable workflow. It is separate from `atom-ci.yml` because a host app isn't a gem: it has its own suite, a committed lock, a required floor and no publish job. Its name starts with `host-`, like the GitLab templates for host apps (`ci/gitlab/host-*.yml`), and it follows the same rules: called at `@atom-ci/v<major>`, scripts and versions fetched at the caller's ref, an interface that only grows within the line.
