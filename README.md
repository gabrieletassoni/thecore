# ATOM CI line `atom-ci/v3`

The shared CI of every Thecore ATOM on `release/3` (ADR 0011 on `master`). This branch carries only
the line's files; documentation, ADRs and samples live on `master`.

| File | What it is |
| --- | --- |
| `.github/workflows/atom-ci.yml` | Reusable GitHub workflow: `versions` → `lint` + `test` + `sbom` + `security` + `practices` + `pins`, `sbom` → `licences` → `publish`; nightly `nightly-security-reports` |
| `ci/gitlab/atom-ci.yml` | The equivalent GitLab jobs: `atom-ci-lint`, `atom-ci-test`, `atom-ci-sbom`, `atom-ci-security`, `atom-ci-practices`, `atom-ci-pins`, `atom-ci-licences`, `atom-ci-publish`, `atom-ci-release`, nightly `atom-ci-nightly-security-reports`, plus Secret Detection (blocking), report-only SAST and `atom-ci-security-summary` |
| `ci/gitlab/host-security.yml` | The security jobs sized for a host app (private ticket 7553): `atom-ci-security`, `atom-ci-practices`, `atom-ci-pins`, `atom-ci-conformance`, Secret Detection (blocking), report-only SAST, `atom-ci-security-summary`, nightly `atom-ci-nightly-security-reports` (see Security, "Host apps: security jobs") |
| `ci/gitlab/host-release.yml`, `ci/bin/release-tag`, `ci/scripts/{release_tag,rc_tag}.rb` | Release candidates of a host app (GitLab only, thecore#69): `atom-ci-release-tag` validates the tag `X.Y.Z-rc.N`, then the host's checks run, see "Host apps: release candidates" |
| `ci/bin/rc-image`, `ci/scripts/{rc_image,registry_api}.rb`, `ci/bin/rc-deploy` | The release jobs of a candidate (thecore#70): the image, built once, and the deploy to the test targets |
| `ci/bin/promote`, `ci/scripts/promote.rb` | The promotion of a tested candidate to stable (thecore#71, ADR 0021), started by hand: the same image as `X.Y.Z`, its evidence, then the stable tag and its GitLab Release |
| `ci/bin/production-deploy`, `ci/scripts/{promoted_check,promotion}.rb`, `ci/lib/deploy-targets.sh` | The production deploy of a promoted stable tag (thecore#72), started by hand: checks the tag's creator and the image's digest, then installs the image already published |
| `ci/bin/conformance`, `ci/scripts/{conformance,pipeline_config,release_commands,shell_script}.rb`, `ci/conformance.yml` | Conformance check of host apps (thecore#73): they release only through `ci/gitlab/host-release.yml`; the file holds the line's setting |
| `ci/bin/protection-audit`, `ci/scripts/protection_audit.rb` | Nightly audit of host apps (GitLab only, thecore#74): the protections of their tags and of `release/3`, and stable tags that no promotion made, see "Protection audit" |
| `ci/versions.yml` | Postgres image, Ruby, Bundler of the SBOM job, GitLab job image, rubocop / rubocop-rails, brakeman / bundler-audit, Trivy (version + image by digest, for the image build and the installer CI; thecore#37), json_schemer (installer CI schema validation), in GitLab `variables:` syntax |
| `ci/rubocop.yml` | Shared rubocop base (host cops), inherited by raw URL |
| `ci/bin/lint`, `ci/bin/test` | The job logic, run as is on both platforms |
| `ci/lib/suite.sh` | What the two test jobs (`ci/bin/test`, `ci/bin/host-test`) share: the environment, SimpleCov on top of the Gemfile, the coverage report |
| `ci/bin/sbom`, `ci/scripts/sbom_writer.rb`, `ci/bin/sbom-verify`, `ci/bin/sbom-subject` | Gem SBOM (CycloneDX JSON 1.7, ADR 0016) of an ATOM or a host app, and the publish gate on it |
| `ci/bin/github-release` | GitHub release evidence (ADR 0016): `draft` before the gem push (SBOM, `.sha256`, JUnit report, Security reports), `publish` after it, `finish` for a draft left behind a pushed tag |
| `ci/bin/gitlab-release`, `ci/scripts/gitlab_release.rb` | GitLab release evidence (ADR 0016): SBOM, `.sha256`, JUnit report and Security reports into the Generic package registry, and the GitLab Release linking them |
| `ci/scripts/gitlab_api.rb` | GitLab's REST API for the release commands: token, retries, lists, package files |
| `ci/bin/licences`, `ci/scripts/licence_checker.rb`, `ci/licences.yml` | Licence gate on the SBOM (ADR 0015): the job, the checker, the shared allowlist and Licence clarifications |
| `ci/coverage/start.rb`, `ci/scripts/coverage_floor.rb` | SimpleCov line + branch, per-ATOM floor in `.coverage-floor.yml` |
| `ci/bin/host-test`, `ci/bin/coverage-floor-base`, `ci/gitlab/host-test.yml`, `.github/workflows/host-test.yml` | Test job of a host app (thecore#55): the same SimpleCov setup, a required floor in `.coverage-floor.yml` that is never lowered, see "Host apps: test job and coverage floor" |
| `ci/bin/security`, `ci/scripts/{moment,security_verdict,bundler_audit_ignores,security_summary}.rb` | Security job: CI moment, brakeman / bundler-audit policy, ignore-entry expiry, GitLab report summary |
| `ci/bin/practices` | Practices job (ADR 0020), ATOMs and host apps: the reloadable classes check of the pinned thecore_generators |
| `ci/bin/pins`, `ci/scripts/pin_check.rb`, `ci/atom-gems.txt` | Pin check (thecore#54), ATOMs and host apps: one way to pin an ATOM in the Gemfile and gemspecs, see "Pins" |
| `ci/gitlab/npm-scope.yml`, `ci/bin/npm-scope`, `ci/scripts/npm_scope_check.rb` | npm scope job of a frontend (GitLab only, private ticket 7904): every `@dev/*` package comes from `devops.bancolini.com`, see "npm scope" |
| `ci/bin/security-reports` | Publish step and nightly: completes `security-reports/` with the licence report and GitLab's SAST / Secret Detection reports (Security reports, thecore#53) |
| `ci/gitlab/installer-ci.yml`, `ci/bin/installation-sbom`, `ci/scripts/installation_sbom.rb`, `ci/bin/sbom-validate`, `ci/scripts/sbom_validate.rb`, `ci/schemas/cyclonedx-1.7/` | Installer CI (GitLab only): the Installation SBOM of an installer release (ADR 0016), see "Installer CI" |
| `ci/bin/installation-rescan`, `ci/scripts/installation_rescan.rb` | Installer nightly: re-scan of the latest release's Installation SBOM and its verdict (ADR 0016, private ticket 7554), see "Installer CI" |
| `ci/gitlab/installations-ci.yml` | Installations CI (GitLab only): the CI of an Installer with several Installations, one chain of jobs, one release and one nightly per Installation (private ticket 7571), see "Installations CI" |
| `ci/bin/line-callers`, `ci/scripts/line_callers.rb` | Census of the GitHub callers of this line and check of their permissions, see "Callers check" |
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
  id-token: write # the release moment proves its identity to the gem server (trusted publishing)
jobs:
  atom-ci:
    uses: gabrieletassoni/thecore/.github/workflows/atom-ci.yml@atom-ci/v3
    with:
      publish-target: rubygems
```

A caller publishing to RubyGems passes no secret (trusted publishing, below). One publishing to
another gem server passes that server's key, `secrets: RUBYGEMS_AUTH_TOKEN: ${{ secrets.<its key> }}`.

A caller grants `id-token: write` (to the workflow, or to the `atom-ci` job if it sets the job's own
`permissions:`): GitHub refuses the whole run of a caller that grants a reusable workflow less than
one of its jobs asks for. Only the `publish` job asks for it.

### The publishing credential (GitHub)

- `publish-target: rubygems`: **trusted publishing**. The step
  `Get a RubyGems credential` (RubyGems' official `rubygems/configure-rubygems-credentials`,
  pinned by commit) proves the workflow's identity to RubyGems and gets a key that lasts minutes.
  The gem needs a GitHub Actions trusted publisher on rubygems.org (for a gem never published, a
  pending one under the same name):

  | Field | Value |
  | --- | --- |
  | Repository | the ATOM's own repository, e.g. `gabrieletassoni/thecore_settings` |
  | Workflow repository | `gabrieletassoni/thecore` |
  | Workflow file | `atom-ci.yml` |
  | Environment | none |

  The first release of a gem never published, through a pending trusted publisher, also needs the
  caller to name the RubyGems.org account that will own the gem: `with: rubygems-owner: "<ID>"`,
  the account ID shown on its Pending Trusted Publishers page (RubyGems refuses the push without
  it). Afterwards the input changes nothing and may stay.

  An unregistered gem stops at that step, and the next one, `Say what to register on RubyGems`,
  writes these values for that gem as an error annotation. A new gem whose caller names no owner
  gets the credential and stops at `Publish the gem`; `Say how a new gem names its owner` then says
  what to add. Either way nothing is pushed and no tag is made. After a registration alone, re-run
  the workflow. After a change to the caller (`rubygems-owner`), push it to `release/3`: that push
  starts the release, while a re-run would use the caller as it was.
- Any other gem server: `gem push --host <publish-target>` with `RUBYGEMS_AUTH_TOKEN` as that
  server's key. RubyGems never uses this secret.

On RubyGems a version it already has is not pushed again (no credential is asked for); the tag and
the release follow as for a fresh push.

### Callers check

`ci/bin/line-callers` lists every GitHub caller of this line, one per line: repository, branch,
workflow file, `publish-target`, whether the calling job is granted `id-token: write`, whether it
passes a key. It finds them by code search for the line's workflow (any owner, default branches) and
by reading every workflow of the owner's non-archived repositories, on the default branch and the
`release/*` branches (`--all-branches` reads every branch). It needs `gh` signed in to an account that
reads the owner's repositories.

```bash
ci/bin/line-callers                      # the census
ci/bin/line-callers --require id-token   # exit 1 listing the callers without id-token: write
ci/bin/line-callers --require no-key     # exit 1 listing the callers that still pass a key
```

Exit 0 clean, 1 callers breaking a rule (on stderr), 2 a GitHub or argument error. Run it before a
change to the line that needs something new from its callers.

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
| Push / PR | `push`, `pull_request` | branch pipeline | lint, test, sbom, security, practices, pins, licences |
| Release | push to `release/3`, version tag missing | push to `release/3` changing `lib/**/version.rb` | lint, test, sbom, security, practices, pins, licences, then publish only if all are green |
| Release candidate, host app | none | tag `X.Y.Z-rc.N`, with `ci/gitlab/host-release.yml` | `atom-ci-release-tag`, then the host's checks: what blocks a push to `release/3` blocks the candidate; then image, evidence and test deploy; `atom-ci-promote` waits for a Maintainer |
| Stable tag, host app | none | tag `X.Y.Z`, with `ci/gitlab/host-release.yml` and an active production target | `atom-ci-production-deploy`, the line's only job there, waiting for a Maintainer |
| Nightly | `schedule:` in the caller | pipeline schedule | lint, test, sbom, security, practices, pins, licences, dependencies resolved fresh; then the Security reports are collected (see Security) |

The test job runs the ATOM's minitest suite in `test/dummy` on PostgreSQL (`PG*` variables), adds
SimpleCov on top of the ATOM's Gemfile and fails below the floor in `.coverage-floor.yml`
(`line:` / `branch:` percentages) when the ATOM commits one.

## Host apps: test job and coverage floor (thecore#55)

A host app runs its suite with the ATOMs' coverage setup and a blocking floor, from the line's own
test job instead of one of its own:

```yaml
# GitLab, .gitlab-ci.yml (next to ci/gitlab/host-security.yml)
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-test.yml
```

```yaml
# GitHub, a job of the host's workflow
jobs:
  test:
    uses: gabrieletassoni/thecore/.github/workflows/host-test.yml@atom-ci/v3
```

`ci/bin/host-test` (`atom-ci-host-test` on GitLab, stage `test`, every branch pipeline and a release candidate's; job `test`
of the GitHub workflow) runs `bin/rails db:prepare` and `bin/rails test` on the line's Postgres
(`PG*` variables, so the host's `config/database.yml` test entry reads them, and no
`DATABASE_URL`), with SimpleCov added on top of the host's Gemfile (`Gemfile.atom-ci`, its lock
seeded from the committed `Gemfile.lock`; the host's own files are never written) and started by
`ci/coverage/start.rb` in every process, `{app,lib}/**/*.rb`, line + branch. It is red when:

- the suite fails;
- line or branch coverage is below the floor in `.coverage-floor.yml`;
- `.coverage-floor.yml` is missing or lacks `line:` or `branch:`: the job prints the measured values
  to commit;
- a floor is lower than on the base commit, or gone (the file deleted, a key dropped). A base
  without the file is the adoption. No base found is red too (exit 2): the check never passes unrun.

The base commit (`ci/bin/coverage-floor-base`, fetched when the shallow checkout lacks it) is:

| Run | Base |
| --- | --- |
| GitHub pull request | the pull request's base |
| Push to the default branch | the commit before the push |
| Default branch without a push (schedule, started by hand) | the parent commit |
| Release candidate's tag (GitLab) | the last stable version (the highest tag `X.Y.Z`); the parent commit when there is none or it has no floor |
| Any other branch, both platforms (GitLab has no merge request pipeline here) | the merge base with the default branch |

On a branch the base is where it left the default branch, or last merged it, so a lowered floor is red
at every push until it is restored, and a floor raised meanwhile on the default branch is not taken for
one the branch lowered. Finding it completes a shallow checkout's history, once per run.

A floor is raised by hand, in its own commit or with the change that earns it, never lowered. A
suite that needs more than Postgres (another service, a Node build) extends `atom-ci-host-test` in
the host's file; on GitHub such a host runs `ci/bin/host-test` from a job of its own with the
workflow's environment (`PG*`, `ATOM_CI_FLOOR_BASE`, `ATOM_CI_BEFORE_SHA`, `ATOM_CI_DEFAULT_BRANCH`;
copy the values from `.github/workflows/host-test.yml`).

Adoption is one change to the line (this job), then one sweep across host apps: each host includes
the file (or calls the workflow), drops its own test job (a GitLab `build` with its own `needs` lists
`atom-ci-host-test` instead), runs the job once and commits `.coverage-floor.yml` with the values it
printed. New host apps get it from the generators from their first commit.

## Host apps: release candidates (GitLab, thecore#69, thecore#70, thecore#71, thecore#72)

A Maintainer starts a release candidate (rc) of a host app by creating the tag `X.Y.Z-rc.N` on
`release/3`. With the line's release file its pipeline validates the tag first, then runs every check
again, builds the image, stores the release evidence and updates the test server. When the testers have
accepted it, a Maintainer promotes that same image to the stable `X.Y.Z` from the same pipeline. Merging a
new version into `release/3` runs the checks and publishes nothing. The steps for a person are in the
Workspace guide, "Releasing a host app"; why it works this way is in ADR 0021.

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-security.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-test.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-release.yml

variables:
  ATOM_CI_SBOM_APP_NAME: demo-app
  ATOM_CI_SBOM_APP_LICENCE: LicenseRef-Demo-Proprietary # SPDX id or expression
  ATOM_CI_SBOM_SUPPLIER: Demo                           # default Bancolini
```

| Tag | Pipeline |
| --- | --- |
| `X.Y.Z-rc.N`, N from 1 | `atom-ci-release-tag`, then the checks, then the release jobs; `atom-ci-promote` is there to be started by hand |
| meant as a candidate but malformed (`3.4.0-rc1`, `v3.4.0-rc.1`: a number, then "rc" as a word of its own) | `atom-ci-release-tag` is red, the checks are skipped |
| `X.Y.Z`, when the app has an active production target | `atom-ci-production-deploy`, the line's only job there, to be started by hand |
| `X.Y.Z` without one, and any other | none |

`atom-ci-release-tag` (`ci/bin/release-tag`, stage `.pre`) refuses the tag, with the remedy and the
guide's page, when it is not exactly `X.Y.Z-rc.N`, its commit is not on `release/3`, the version file
says another version, or the tag `X.Y.Z` already exists. A tag in the right form gets every other reason at once. When GitLab
does not answer it is red too, and says that the tag was not checked. It reads GitLab with the job's
own token, which can list a commit's branches from GitLab 19.4 on.

The file adds two checks, `atom-ci-sbom` and `atom-ci-licences` (blocking), to every branch pipeline and
candidate, and three release jobs to a candidate only:

| Job | Does | Red when |
| --- | --- | --- |
| `atom-ci-rc-build` (`ci/bin/rc-image`) | builds and pushes `backend:X.Y.Z-rc.N` with the Thecore images' `app-compile.sh`; the app inside says `X.Y.Z` | the build fails, the gem SBOM is missing, or the tag was already built from another commit |
| `atom-ci-rc-evidence` (`ci/bin/gitlab-release store --once`) | stores the SBOMs, the test and Security reports in the packages `sbom`, `test-reports` and `security-reports`, version `X.Y.Z-rc.N`; no GitLab Release | a file is already stored with other content: nothing is stored |
| `atom-ci-rc-deploy` (`ci/bin/rc-deploy`) | installs the candidate on every test target, `vendor/deploytargets/<provider>/` with a `docker_dev_host` and one `.env`; without a target it says that no deploy was made and is green | a deploy fails, a target does not have exactly one `.env`, or a higher candidate of `X.Y.Z` exists |

The build is in stage `build` without `needs`: it starts when every job of the stages before is green, the
host's own included. Each job can be retried alone, without a new tag. A build run again finds its image
in the registry and keeps it, since it may be the one under test: it only writes the image SBOM and scan
again, or takes them from the evidence already stored. The evidence never changes: a check run again after
it was stored writes other files (times, timestamps), and storing those needs the next candidate. The commit of a candidate is kept in the package
`release-candidate`, so a tag deleted and made again on another commit is refused.

### Promotion

`atom-ci-promote` (`ci/bin/promote`) is a manual job of the candidate's pipeline, which never waits for it.
Whoever starts it opens the job's page (its name, not the play button) and gives the variable `TICKET`,
the reference of the ticket that holds the testers' OK. It is recorded, never looked up: each Workspace has
its own tracker. The job can be started once the test deploy is green, and does, in this order:

1. **image**: `backend:X.Y.Z` gets the candidate's manifest through the registry API: same digest, no
   rebuild;
2. **evidence**: the files of the packages `sbom`, `test-reports` and `security-reports` are copied from
   version `X.Y.Z-rc.N` to `X.Y.Z`. The image SBOM, whose name has the candidate's tag, becomes
   `image-backend-X.Y.Z.cdx.json` with its own `.sha256`, where the Installation SBOM looks for it;
3. **tag and Release** `X.Y.Z`, in one call. The Release links the evidence and records the candidate, the
   digest, the ticket and who started the job. It comes last, so a Release means that the rest is in place.

It checks everything first, and changes nothing when it refuses:

| Refused when | What to do |
| --- | --- |
| no ticket is given | start it again with "Retry job with modified values" and `TICKET` |
| a job that may not fail is not green, the test deploy and the host's own jobs included | retry that job, then this one |
| a higher candidate of `X.Y.Z` exists, or this one's tag was deleted or made again on another commit | promote the highest one, once accepted |
| the image under the candidate's tag is not the one whose digest the image SBOM recorded at the build | find out who pushed it, then create the next candidate |
| `X.Y.Z` is not higher than the last stable tag | release a new version |
| the image or a file of `X.Y.Z` exists with other content, or `X.Y.Z` was released from another candidate | release a new version: nothing is overwritten |
| the tag `X.Y.Z` was made by hand on another commit | delete that tag, then start it again |
| the token is missing or GitLab refuses it | set or renew it, below, then start it again |

Interrupted, it is started again and does what is missing. After a finished promotion a new start changes
nothing and is green. A tag `X.Y.Z` already on the candidate's own commit is taken for an interrupted
promotion's, and gets its Release. A promotion interrupted after the image and then superseded by a new candidate leaves
`X.Y.Z` taken: that release needs a new version. Promotions of one project run one at a time.

It needs one thing of the group: `ATOM_CI_PROMOTION_TOKEN`, a **group access token** with the role
Maintainer and the scope `api`, in a masked and protected CI/CD variable of the group. It is never a
person's token. A protected variable reaches the job only when the tags `*-rc.*` are protected, and only
who may create those tags may start the job. The image is pushed with the job's own registry credentials.

### Production deploy

For a cloud installation. A production target is a directory `vendor/deploytargets/<provider>/` with a
`docker_host` file and one `<installation>.env`; adding it is all it takes, from the next version on, because
the job reads the target in the tag's commit. Renaming the file to `docker_host.disabled` turns it off.

With an active target the line gives the pipeline of the stable tag `X.Y.Z` one job, `atom-ci-production-deploy`
(`ci/bin/production-deploy`), and stays blocked until a Maintainer starts it. Without one the tag has no
pipeline. The job installs `backend:X.Y.Z`, the image already published, on every production target, with no
rebuild. A failed deploy is red and can be retried. It does not compare `X.Y.Z` with what is installed:
whoever starts it chooses the version. It checks first, and deploys nothing when it refuses:

| Refused when | What to do |
| --- | --- |
| a person made the tag or its Release, or made the tag again on another commit | delete the tag (GitLab deletes its Release too) and start `atom-ci-promote` again in the accepted candidate's pipeline |
| another group token made them: the promotion token was replaced since | leave them, and release a new version |
| the tag has no Release: the promotion stopped before it | start `atom-ci-promote` again, then this job |
| the tag was deleted | start `atom-ci-promote` again, then deploy from the new tag's pipeline |
| the Release does not record the image's digest any more | release a new version |
| the pipeline is not the one the tag started | start the job in the tag's own pipeline (source `push`) |
| `ATOM_CI_PROMOTION_TOKEN` is not a group access token's, for example given by hand when starting the job | start it without that variable |
| `backend:X.Y.Z` has another digest than the Release records | find out who changed it, then release a new version |
| a target does not have exactly one `.env`, or has an `image` file: only `backend` is promoted | correct it in a new version |
| the token is missing or GitLab refuses it | set or renew it, then start it again |

GitLab's tags do not say who made them, so the job reads the user of the pipeline that the tag started, and
the author of the Release.
Renew the token by **rotating** it, which keeps its user: with a new token instead, the versions
released before it no longer count as promoted. The job needs the tags `X.Y.Z` protected, to receive
`ATOM_CI_PROMOTION_TOKEN` and any protected variable of the deploy.

### What the host app provides

- its name, licence and supplier, as the global variables above. A build that needs more than the
  checkout redefines `.atom-ci-rc-build-prepare` with its own `script:`; a bundle that needs a client
  library extends `atom-ci-sbom`, as it does `atom-ci-host-test`;
- **no `sbom`, `licences`, build, release or deploy job of its own**: they would publish next to the
  line's. `atom-ci-conformance` is red on a build, release or deploy job (see "Conformance");
- if it has its own `stages:`, `test`, `build` and `deploy` in this order. Whatever must be green before
  the image goes in a stage before `build`;
- the CI variables of the build and the deploy (`BUNDLE_*`, `SSH_PRIVATE_KEY`, `LABS_CREDENTIALS_TOKEN`)
  available to its tags: a protected variable needs the tags `*-rc.*` and, for a production deploy, `X.Y.Z` protected;
- the four includes above, from the same ref. The checks a candidate runs come from the other files:
  with the release file alone GitLab makes no pipeline;
- **no `workflow:` of its own.** The file brings the one that gives a pipeline to candidates, to stable tags
  of an app with a production target, and to no other tag. A host's `workflow: rules:` replaces it, and the usual "never on tags" there means that a
  candidate runs nothing;
- the version `X.Y.Z` in the file `version`, or in the one the global variable
  `ATOM_CI_SBOM_APP_VERSION_FILE` names (the build and the deploy read only `version`);
- in each check of its own that a candidate must run too (rubocop), the shared rule
  before the others. A job with its own `needs` also lists the validation as optional, or it starts
  without waiting:

  ```yaml
  rubocop:
    needs:
      - job: atom-ci-release-tag
        optional: true
    rules:
      - !reference [.atom-ci-release-candidate, rules]
      - if: $CI_COMMIT_BRANCH
  ```

- a rule or an `only:` on each of its other jobs: a job without either runs on a candidate's tag too,
  and on a stable tag's.

On a candidate a red `secret_detection` skips `atom-ci-security-summary`: file and line are in that
job's artifact. A host app that does not include the file runs nothing on tags, as before.

### Conformance

`atom-ci-conformance` (`ci/bin/conformance`, thecore#73) checks in every host app's pipeline that the app
releases only through the line. It comes with `ci/gitlab/host-security.yml`, which every host app includes,
so an app gets it with no change. It needs no bundle, network or token.

| The app | Result |
| --- | --- |
| includes `ci/gitlab/host-release.yml`, and no job of its own releases | green |
| includes it, and a job of its own still releases | **red**: the log names each job, what gave it away and the remedy |
| does not include it yet | a report in the log, green |
| does not include it, with the line's setting on | **red** |

**The setting** is `block_every_app` in `ci/conformance.yml`, `false` for now. It is switched on when the last
host app has moved (thecore#75). It is a file of the line and not a CI variable, so no app can change it.

A job of the app's own is reported when it

- builds or pushes an image: `app-compile.sh`, `docker build`, `docker push` and the like. The check cannot
  tell the app's image from another, so any image counts;
- stores release evidence, creates a Release or makes a version tag: `gitlab-release`, `release-cli`,
  `glab release`, `git tag`, `git push` of a tag, a write to those pages of GitLab's API, the keyword `release:`;
- deploys: `docker-deploy.sh`, `kubectl`, `helm`, a command or files sent to a server (`ssh`, `rsync`, `scp`), a
  remote Docker, the keyword `environment:`;
- runs one of the line's release commands.

So is a job of the line that releases, or the check itself, when the app gives it its own script, `rules`,
`when` or `allow_failure`. `tags`, `variables` and an `after_script` are fine.

It follows `extends`, `!reference`, anchors, the repo's own included files and child pipelines, and the
shell scripts that a job runs. What a build needs first is not reported: put it in
`.atom-ci-rc-build-prepare`. A hidden job that no job uses is not checked. The log names the command, never
its options or addresses.

It reads text and runs nothing, so it keeps the mechanisms from drifting apart, but does not stop someone who
hides a release, or who replaces the check's own script. An include from another project or server is named
in the log as not checked. Exit status: 0 conforms or report only, 1 it does not, 2 the configuration can't be read.

### Protection audit

`ci/bin/protection-audit PROJECT...` (thecore#74) reports the host apps whose GitLab settings no longer protect
their releases. No host app runs it: it is for one nightly scheduled job, in a project that holds the list of the
apps that have moved to the line's releases, and the token. Adding an app is adding its path to the list.

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml

protection-audit:
  image: $ATOM_CI_JOB_IMAGE
  rules:
    - if: $CI_PIPELINE_SOURCE == "schedule"
  variables:
    AUDITED_PROJECTS: group/first-app group/second-app
  script:
    - git clone --quiet --depth 1 --branch atom-ci/v3 https://github.com/gabrieletassoni/thecore.git .atom-ci
    - .atom-ci/ci/bin/protection-audit $AUDITED_PROJECTS
```

| Reported | Remedy |
| --- | --- |
| the tags `*` or `*-rc.*` are not protected | protect them, "Allowed to create": Maintainers only |
| one of these two is not for Maintainers only, or a rule for other tags lets others create them (a deploy key included) | set it to Maintainers only: of the rules that fit a tag, GitLab applies the most permissive |
| `release/3` is not protected, or a rule that fits it, a wildcard included, lets someone push | "Allowed to push and merge": No one |
| a stable tag has no Release | start `atom-ci-promote` again if it was interrupted; delete a tag made by hand |
| a person made the Release of a stable tag | delete the tag (its Release goes with it), then promote its accepted candidate again or release a new version |
| the Release of a stable tag does not record its promotion any more | keep the tag, and put the two lines back from the log of `atom-ci-promote` |

Stable versions lower than that of the project's first candidate are ignored: they were released before the app
moved. A project without any candidate has its settings checked and its stable tags not, and the log says so.

`ATOM_CI_AUDIT_TOKEN` is an access token of its own, best a group's and never a person's, with the role
Maintainer in every project of the list and the scope `read_api`, in a masked and protected CI/CD variable of the
project that runs the job, whose schedule is then on a protected branch. A job's own token cannot read these settings. The command only reads.

Any finding makes the job red, and so does a missing or refused token or a project that cannot be read; the
other projects are still audited. Exit status: 0 nothing to report, 1 something to report or not audited,
2 no project given.

## Gem SBOM

The `sbom` job (`atom-ci-sbom` on GitLab) resolves the ATOM's own Gemfile with lockfile checksums on,
installs it and writes `sbom/<gem>-<version>.cdx.json` plus `<…>.cdx.json.sha256` (`sha256sum`
format), kept as a job artifact at every moment. At release, publish runs `ci/bin/sbom-verify`
before pushing the gem: a missing SBOM, a wrong `.sha256` or an SBOM of another version blocks it.
Then the SBOM, its `.sha256`, the JUnit report and the Security reports (see Security) are kept
forever with the version:

- GitHub (thecore_* ATOMs): assets of the GitHub release `<version>`, the JUnit and Security reports
  as `<gem>-<version>-<report>`. `ci/bin/github-release draft` creates the release as a draft with
  every asset before the gem is pushed, so a missing SBOM or a refused upload fails publish and no
  gem goes out; after the gem and the tag, `ci/bin/github-release publish` turns the draft into the
  release. A re-run after a failure before the tag replaces the draft the failed run left. A run on a
  version already tagged only runs `ci/bin/github-release finish`: it publishes a draft of that
  version made from the tagged commit, left by a run that failed after the tag, and nothing else.
- GitLab (SPOT ATOMs): `ci/bin/gitlab-release store` in `atom-ci-publish` uploads them, before the
  gem is pushed, to the project's Generic package registry (never expires): package `sbom` (the
  SBOM and its `.sha256`), package `test-reports` (`<gem>-<version>-<report>.xml`) and package
  `security-reports` (`<gem>-<version>-<report>`, every file of `security-reports/`, option
  `--security-dir`), version `<version>`. A refused upload fails the job, so the gem is not pushed. After the push, `atom-ci-release` runs `ci/bin/gitlab-release release`: the GitLab
  Release `<version>` (tag created on the published commit when missing) with one asset link per
  stored file, so `<project>/-/releases/<version>` lists the same files as the GitHub release, each
  also at `<project>/-/releases/<version>/downloads/<file>`. A job of its own, re-runnable alone:
  an existing Release only gets the links it lacks, a file already stored with the same sha256
  counts as stored. Job token only (`CI_JOB_TOKEN`); a backfill by hand sets `ATOM_CI_GITLAB_TOKEN`
  (api scope) and `--name`, `--version`, `--ref` (`ruby ci/scripts/gitlab_release.rb`, header).

GitLab reads this line's files through raw.githubusercontent.com, which serves a copy up to
5 minutes old: a release pushed in the first minutes after a push to this branch runs the previous
jobs (check with the project's CI lint, `include_merged_yaml`, before releasing a canary).

GitLab only: `ATOM_CI_PUBLISH_DRY_RUN` set on a publish job uploads to packages `sbom-dry-run`,
`test-reports-dry-run` and `security-reports-dry-run` instead, pushes no gem and creates no Release (a canary aid; publish still
runs only where its rules allow).

Supplier: `Gabriele Tassoni` on GitHub, `Bancolini` on GitLab, or `ATOM_CI_SBOM_SUPPLIER`.

Host apps (no gemspec, committed `Gemfile.lock` with its `CHECKSUMS`) run the same `ci/bin/sbom`,
`ci/bin/sbom-verify` and `ci/bin/licences` from their own jobs, or from the line's with
`ci/gitlab/host-release.yml`, with `ATOM_CI_SBOM_APP_NAME` set
(plus optional `ATOM_CI_SBOM_APP_VERSION_FILE`, default `version`, and `ATOM_CI_SBOM_APP_LICENCE`, an
SPDX id or expression): the SBOM is `sbom/<app>-<version>.cdx.json`, its `metadata.component` an
`application` named on the writer's command line (`--component-name NAME --component-version V
[--component-licence L]...`, no purl, `bom-ref` `<app>@<version>`), and `dependencies[]` starts from
the Gemfile's gems. `ci/bin/sbom-subject` prints what the SBOM describes (`gem|app <name> <version>`).
Without that file, a host app's image release runs `ci/bin/gitlab-release store` in its build job (before the image)
and `ci/bin/gitlab-release release` in a job after it, with the JUnit report of its test job in
`tmp/junit/` (`ATOM_CI_JUNIT_DIR`), when it writes one, and the Security reports in
`security-reports/` when it has them (none: nothing is linked, as before). Its image SBOM
(thecore_devcontainer#26: `docker-build.sh` writes `sbom/image-<repo>-<version>.cdx.json` + `.sha256`,
CycloneDX 1.7 by the Trivy pinned here, and the scan `security-reports/trivy-image-<repo>.json`
after the push) goes the same way: every other `*.cdx.json` in `sbom/` is stored in package `sbom`
under its own name together with its `.sha256` (which names it), and is linked from the Release; one
without its `.sha256` fails `store`. So the host runs `store` again after the image (in its release
job, with the build job's `sbom/` and `security-reports/` as artifacts): files already stored count
as stored.

Writer (`ruby ci/scripts/sbom_writer.rb --gemfile Gemfile --supplier NAME --output FILE
[--gem-path DIR]... [--tool-version V] [--component-name NAME --component-version V
[--component-licence L]...]`, run with `bundle exec` so the gem paths are the bundle's; no network;
exit 2 and no file on a usage error, a missing lock or a missing gemspec without `--component-name`). What the SBOM
holds, for the licence checker:

- `specVersion` `1.7`; `metadata.timestamp` (UTC), `metadata.lifecycles` `[{phase: build}]`,
  `metadata.tools.components[0]` (`atom-ci-sbom-writer`, version `<writer>+<line sha>`),
  `metadata.supplier`.
- `metadata.component`: the ATOM (`type: library`, name, version, `purl`, `bom-ref` = purl,
  supplier, `licenses` from its gemspec).
- `components[]`: every gem of the installed bundle except the ATOM, one per name (the platform
  variant installed here). `bom-ref` = `purl` = `pkg:gem/<name>@<version>`, with qualifiers
  `platform=<platform>` (not `ruby`) and `repository_url=<gem server>` (not rubygems.org) in that
  order. `scope`: `required` when reachable from a Gemfile dependency outside the `development` and
  `test` groups (the gemspec's runtime dependencies), else `excluded`. `hashes`: one `SHA-256` from
  the lock's `CHECKSUMS`.
- `licenses[]`: one item per entry of the gem's licence array, in gemspec order, never merged: a
  string in CycloneDX 1.7's SPDX list → `{license: {id}}`; one with ` OR ` / ` AND ` / ` WITH ` or
  starting `LicenseRef-` / `DocumentRef-` → `{expression}` (not validated); anything else verbatim →
  `{license: {name}}`. An array of several entries carries no AND/OR (ADR 0015 reads it as OR).
- Unknown means absent: no `licenses` when the gemspec declares none or the gem isn't installed (the
  writer warns on stderr), no `hashes` without a checksum (git and path gems). Never an empty array.
- `dependencies[]`: the ATOM (its gemspec's runtime dependencies plus the Gemfile's gems) and every
  component, `dependsOn` sorted, `[]` for a leaf.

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

Secret Detection blocks (private ticket 7825): on GitLab, `secret_detection` (GitLab's template, every branch
pipeline, the nightly included) is red when it finds a secret or writes no report, so no gem is
published and no image is built. On push it scans only the pushed commits, at nightly the files as
they are: secrets already in the older history never block. `atom-ci-security-summary` lists file
and line; no log prints the value. A real secret is replaced where it is used, because it stays in
the history, then taken out of the file: the next push, which no longer scans that commit, is green
again. A false positive is accepted one by one, with `gitleaks:allow` and the reason in a comment
at the end of its line; a file that can't hold comments goes in the job's
`SECRET_DETECTION_EXCLUDED_PATHS`, with a comment there.

Report-only, never blocking: GitLab's SAST template, at the same moments, allows failure, with
`atom-ci-security-summary` turning orange on findings; `atom-ci-publish` and the nightly collector
list it in `needs` only as an optional job, to get its report.
GitHub ATOMs have no SAST or Secret Detection job and no such files: CodeQL is the repository's
code scanning default setup (a repo setting, not a job of this line), and the Nightly watcher reads
the repository's code scanning and secret scanning alerts instead. An ATOM turns the line on only
once green.

### Security reports (thecore#53, ADR 0016)

At release and nightly, `ci/bin/security` also writes each tool's native JSON into
`security-reports/`, with the same log and the same exit status: `brakeman.json` (only where `app/`
exists; brakeman's `-o /dev/stdout -o security-reports/brakeman.json`) and `bundler-audit.json`
(`bundle-audit check --format json --output …`, a second run on the database just updated). Push
writes none. The job keeps the directory as an artifact (`security-reports` on GitHub, 30 days on
GitLab).

At nightly, after the checks (even red ones), `ci/bin/security-reports` completes it with the
licence report and, on GitLab, the SAST and Secret Detection reports of the same pipeline: the full
set is the `security-reports` artifact of `nightly-security-reports` on GitHub (it replaces the
security job's partial one) and the artifact of `atom-ci-nightly-security-reports` on GitLab (30
days), the day's findings for the finding register.

At release, publish runs `ci/bin/security-reports`, which adds the other check results of the same
pipeline in their own format: `licences.txt` (the licence job's `licences/report.txt`) and, on
GitLab, `gl-sast-report.json` and `gl-secret-detection-report.json` (`atom-ci-publish` needs
`semgrep-sast` and `secret_detection` as optional jobs, for their reports). A check that did
not run is left out. Then they are kept forever with the version, next to the SBOM and JUnit report
(see Gem SBOM): GitLab package `security-reports`, GitHub release assets, both stored before the
gem is pushed, so a failed upload stops the release.

### Host apps: security jobs (private ticket 7553)

A host app runs the ATOMs' security checks, at the same moments and with the same blocking rules
(see Security), by including `ci/gitlab/host-security.yml` from the same ref as `ci/versions.yml`
(the ref its jobs fetch the line at is read from that include line):

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/host-security.yml
```

It brings `atom-ci-security` (`ci/bin/security`), `atom-ci-practices` (see Practices), `atom-ci-pins` (see Pins), `atom-ci-conformance` (see "Conformance"), the SAST (report-only)
and Secret Detection (blocking) templates (the host drops its own includes of them and any `SAST_DISABLED` /
`SECRET_DETECTION_DISABLED` on schedules), `atom-ci-security-summary` and, at nightly,
`atom-ci-nightly-security-reports` (stage `.post`, needs the host's own `licences` or the line's `atom-ci-licences`, both optional).
Nothing else: without `ci/gitlab/host-release.yml` the host keeps its `sbom`, `licences`, build, release and
deploy jobs (with it they are the line's, see "Host apps: release candidates"), and its tests
run in `atom-ci-host-test` (see "Host apps: test job and coverage floor"). The
jobs run in stage `test`, which the host must declare before `build`, so a blocking finding stops
the image. A `build` with its own `needs` must list `atom-ci-security`, `atom-ci-practices`, `atom-ci-pins` and `secret_detection` (not `atom-ci-conformance`: it only reports for a host that still has its own `build`). Release is any push to `release/3`, or a release candidate (`ci/scripts/moment.rb`), not only a version change:
an open advisory blocks every push to `release/3` until fixed or accepted in `.bundler-audit.yml`.
`bundle lock` resolves against the host's gem servers: the `BUNDLE_*` credentials its build uses
must be visible to the job. Ignores are the host's own `config/brakeman.ignore` and
`.bundler-audit.yml`.

For the release (the version changes) of a host without `ci/gitlab/host-release.yml`, its build job runs, after `ci/bin/sbom-verify`,
`ci/bin/security-reports` (adds `licences.txt` and the two GitLab reports to the security job's
`security-reports/`) and `ci/bin/gitlab-release store`, so a refused upload stops the image; it may
then clear them from the build context, and keeps as artifacts the `sbom/` and `security-reports/`
the image build writes (image SBOM and Trivy scan). Its release job needs `build`, `sbom`,
`atom-ci-security`, `licences` and, as optional jobs, the tests and the two templates, and runs
`ci/bin/security-reports`, `ci/bin/gitlab-release store` (the image's files; the rest counts as
stored) and `ci/bin/gitlab-release release`, so the GitLab Release links every file.

## Practices

`ci/bin/practices` fails when a class is extended (`include`, `prepend`, `class_eval`) from an
`after_initialize` block: the extension is lost at the first development code reload and belongs in
`to_prepare` ([ADR 0020](https://github.com/gabrieletassoni/thecore/blob/master/docs/adr/0020-reloadable-classes-are-extended-in-to-prepare.md)).
It runs the check of `thecore_generators` at `ATOM_CI_THECORE_GENERATORS_VERSION`, alone: the repo
needs neither the gem nor a bundle. ATOMs and host apps have it at every moment
(`atom-ci-practices`, GitHub `practices`). It blocks: no gem is published and no image is
built while it is red.

## Pins

One way to pin an ATOM ([thecore_devcontainer#67](https://github.com/gabrieletassoni/thecore_devcontainer/issues/67)),
checked by `ci/bin/pins` on the repo's `Gemfile` (or `gems.rb`) and root `*.gemspec`: no bundle, no
network, no token. ATOMs and host apps have it at every moment (`atom-ci-pins`, GitHub `pins`). It
blocks: no gem is published and no image is built while it is red.

> **Merging this check into `atom-ci/v3` waits for the migration sweeps, or goes together with them.**
> Every caller runs the line at that ref, so the job blocks all of them from the merge on. A repo that
> still writes `"~> 3"`, `">= 3.2", "< 4"`, an exact or a patch-level pin, or takes an ATOM from
> `path:`/`git:`, goes red at its next pipeline (the nightly included) and can't release until its pins
> are rewritten. Run `ci/bin/pins` on every ATOM and host app first.

An ATOM is a gem named in `ci/atom-gems.txt` (the public Thecore gems of the line) or a gem of a private
`source "…" do … end` block of the Gemfile (any source but rubygems.org). The one allowed form:

```ruby
# Gemfile of a host app: only the ATOMs it uses directly; private ones inside their server's block
gem "model_driven_api", "~> 3.26"
source "https://<private gem server>/" do
  gem "domain_atom", "~> 3.2"
end

# gemspec of an ATOM depending on an ATOM
spec.add_dependency "thecore_settings", "~> 3.7"
```

It is red, naming file, line and gem, on:

- an ATOM from `path:`, `git:`, `github:`, `gitlab:`, `bitbucket:`, `gist:`, a shorthand the Gemfile
  defines with `git_source`, or inside a `path`/`git`/`github` block;
- an ATOM pinned exactly (`"3.2.1"`, `"= 3.2.1"`), at patch level (`"~> 3.2.1"`, or a `">= 3.2.1"`
  floor added to `"~> 3.2"`), only by major (`"~> 3"`), by range (`">= 3.2", "< 4"`), open-ended
  (`">= 3.2"`), or not at all. The floor is the oldest minor whose features the repo uses; `Gemfile.lock`
  holds the exact version and `bundle update <gem> --conservative` moves it;
- a per-gem `source:` on any gem, ATOM or not: private gems go inside their server's block (it keeps private
  names off the public default source);
- a source other than rubygems.org without a block: the block form is required, for the same reason.

In an ATOM's Gemfile (one that calls `gemspec`), a bare `gem "NAME"` inside the private block is allowed
when NAME is a dependency in the gemspec: the line only says where it comes from, and its version is the
gemspec's. Any other private gem is pinned there. Third-party gems keep their own pins.

What it can't see:

- the Gemfile is evaluated, so of an `if` (on an environment variable, on a file) only the branch this
  run takes is checked;
- a private ATOM is known only from the Gemfile's private block. One named only in a gemspec is not
  recognised and its pin is not checked; the bundle doesn't find it on rubygems.org either, so list it
  in the block.

**Pre-release of a new major.** On the branch `release/<N>` only, an ATOM of major N may be pinned
`">= N.0.0.pre.1", "< N+1"`; the MR that takes the stable `N.0.0` writes `"~> N.0"`. The branch is
GitLab's `CI_COMMIT_BRANCH`, GitHub's pull request target (`GITHUB_BASE_REF`) or pushed branch, or the
local checkout's: on any other branch, and on tags, the form is red.

*GitLab limit.* A GitLab branch pipeline doesn't know the merge request's target, so a work branch meant
for `release/<N>` is red with the pre-release form, where the same pull request on GitHub is green.
On GitLab the form gets in only by a push to `release/<N>` itself; a project that merges only on a green
pipeline can't take it through a merge request.

**A host app on GitHub** gets the check from a job of its own: `host-test.yml` runs only the tests. An
ATOM's `atom-ci.yml` and GitLab's `host-security.yml` have it already, and so has a new host app from
the generators. In an existing one, next to the `test` job:

```yaml
  pins:
    name: Pins
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - name: Check out the ATOM CI line
        uses: actions/checkout@v7
        with:
          repository: gabrieletassoni/thecore
          ref: atom-ci/v3
          path: .atom-ci
      - name: Read the line's ci/versions.yml
        run: .atom-ci/ci/bin/versions-to-output >> "$GITHUB_ENV"
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: ${{ env.ATOM_CI_RUBY_VERSION }}
      - name: ATOM pins
        run: .atom-ci/ci/bin/pins
```

Exit 0 clean, 1 violations (listed), 2 no Gemfile or gemspec, one that can't be evaluated, or an
argument (it takes none): nothing was checked. To run it locally, from the repo's root: `<path to the line>/ci/bin/pins`. Host apps and ATOMs
adopt it in their migration sweeps; a public ATOM that joins the line is added to `ci/atom-gems.txt`.

## npm scope (frontends, private ticket 7904)

Checks that the packages of a frontend's private npm scope come only from the scope's own registry.
A frontend gets it alone, without the line's other jobs:

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/npm-scope.yml
stages: [test, build, deploy] # `test` before the build
```

`atom-ci-npm-scope` (stage `test`, blocking in every pipeline: merge request, push, nightly, tag) runs
`ci/bin/npm-scope` on the files of the commit, not of the working tree: no `npm install`, no token.
When the repo uses the scope (in `package.json`, aliases and `overrides` included, or anywhere in the
lockfile) it is red if:

- an installed `@dev/*` package of the lockfile, transitive ones included, has a `resolved` that is
  not `https://devops.bancolini.com/...`, or has no `resolved` or no `integrity`. The repo's own
  package, its workspaces and links to local folders are not checked;
- there is no `package-lock.json` (or `npm-shrinkwrap.json`), or it is one of npm 6
  (`lockfileVersion` 1), which it doesn't read;
- the committed `.npmrc` doesn't bind the scope to the registry, or has syntax npm reads in its own way
  (sections, quoted keys). It never holds a token (each developer's goes in `~/.npmrc`; a CI job
  writes its own). The line:

      @dev:registry=https://devops.bancolini.com/api/v4/packages/npm/

`package.json` missing or a file that is not JSON is exit 2: nothing was checked. The scope and the
host are the variables `ATOM_CI_NPM_SCOPE` (`@dev`) and `ATOM_CI_NPM_HOST` (`devops.bancolini.com`).
A build or deploy job whose `needs` skip the `test` stage must list `atom-ci-npm-scope`. Before a frontend gets a
pipeline schedule, its build and deploy jobs must exclude schedules: `only: changes` is always true there.

Adoption is tracked in private ticket 7904.

## Trivy pin

`ATOM_CI_TRIVY_VERSION` and `ATOM_CI_TRIVY_IMAGE` (`aquasec/trivy:<version>@sha256:<index digest>`)
are the one Trivy for the image build of thecore_devcontainer and the installer CI (ADR 0016); only
the installer CIs (`installer-ci-image-sboms`, `installer-ci-nightly-rescan` and their `installations-ci-*` twins) run it on this line, so ATOM callers see two unused
variables. The digest is
mandatory (thecore#37, after GHSA-69fq-xp46-6x23) and `ci/test/versions_test.rb` fails without it.
A bump changes both keys: take the digest of the multi-arch index (`docker buildx imagetools
inspect aquasec/trivy:<version>`, the top `Digest:`). thecore_devcontainer's `bin/check-ci-versions`
then fails until its own Trivy follows. Where Trivy runs as an image (the image SBOM and scan of
`docker-build.sh`), it is `ATOM_CI_TRIVY_IMAGE`, digest included. The nightly Trivy gate of
thecore_devcontainer (`.github/workflows/trivy.yml`) instead installs Trivy by version through
`aquasecurity/trivy-action` (pinned by commit SHA), whose `version:` input takes a release, not a
digest: there the drift check holds `version:` to `ATOM_CI_TRIVY_VERSION`, and that is the pin.

## Installer CI

An installer (`installations/docker/<name>` on GitLab: a compose and one env file per Site) gets its
Installation SBOM (ADR 0016) from `ci/gitlab/installer-ci.yml`. Thin caller:

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/installer-ci.yml
variables:
  INSTALLER_COMPOSE_FILES: docker-compose.yml # comma-separated; default docker-compose.yml
  INSTALLER_ENV_FILES: sites/*.env            # comma-separated globs, one file per Site; default .env
  # INSTALLER_TRIVYIGNORE: .trivyignore.yaml  # default; findings the nightly accepts, each with expired_at
```

An installer made of several stacks, each compose with its own env file (spot-acme), sets
`INSTALLER_STACKS` instead of the two lists: `;`-separated `compose[,compose]=glob[,glob]`, with an
empty glob for a compose whose images are all hard-coded. Each compose is then read only with its
own stack's env files, and the Site of an image is the stack's directory:

```yaml
variables:
  INSTALLER_STACKS: "myapp/docker-compose.yml=myapp/.env;mystore/docker-compose.yml=mystore/.env;nginx/docker-compose.yml="
```

Jobs, at every branch and tag pipeline, never at the nightly schedule (never a deploy):

1. `installer-ci-plan` (`ci/bin/installation-sbom plan`): the image of every service, for every
   Site (compose variable interpolation with that Site's env file; no value is ever printed), into
   `installation/plan.json`. Fails on an image without an exact tag: `latest` without a digest, no
   tag, or an image variable left unset. A digest is exact, alone (`image@sha256:...`) or next to
   `latest` (`image:latest@sha256:...`, for an image published only as `latest`). An image of the GitLab
   registry (`CI_REGISTRY`) whose host project published its image SBOM (package `sbom`, version
   `<tag>`, `image-<repo>-<tag>.cdx.json`, written by thecore_devcontainer's `image-sbom.sh`, its
   `.sha256` checked) is linked from there; the installer's `CI_JOB_TOKEN` must be on that
   project's job token allowlist to read it. Every other image is listed in
   `installation/generate.txt`. A service under Compose `profiles` counts only for the Sites whose env
   file's `COMPOSE_PROFILES` activates it, as Compose decides (ACME `myapp`: `frontend2`); the others
   always count.
2. `installer-ci-image-sboms`: the pinned Trivy (`ATOM_CI_TRIVY_IMAGE`, job image) writes the SBOM
   of each listed image to `sbom/image-<path>-<tag>.cdx.json`, straight from the registry (no Docker
   daemon). Credentials only for `CI_REGISTRY`, in a Docker config file. An image Trivy cannot pull
   or scan fails the job: no Installation SBOM.
3. `installer-ci-installation-sbom` (`ci/bin/installation-sbom write`): `sbom/<project>-<version>.cdx.json`,
   CycloneDX 1.7, supplier Bancolini, licence `LicenseRef-Bancolini-Proprietary`, one `container`
   component per image (`bom-ref` and `name` = the image reference) with the digest Trivy recorded
   (`hashes`, property `thecore:installation:digest`), two `bom` external references (the BOM-Link
   `urn:cdx:<serial>/<version>` and the stored file's URL with its sha256) and properties
   `thecore:installation:{sbom-source,service,site}`. The image SBOMs are linked, never merged.
   Trivy 0.75.0 can list a package twice, item for item (the Rust crates of a gem): exact duplicate
   `components` and `dependencies` of a generated image SBOM are dropped first, so it stays valid.
   Writes the `.sha256` of the Installation SBOM and of every generated image SBOM, then validates
   every SBOM (installation, generated, published) against the CycloneDX 1.7 JSON schema with
   `ci/bin/sbom-validate` (schemas vendored in `ci/schemas/cyclonedx-1.7`, json_schemer at
   `ATOM_CI_JSON_SCHEMER_VERSION`); an invalid file fails the job. The gem SBOM gate
   (`ci/bin/sbom-verify`) does not run the schema validation yet. Version: the tag,
   or `dry-run-<short sha>` on a branch, where the files stay a 30-day artifact.
4. `installer-ci-release`, tag pipelines only: `ci/bin/gitlab-release store` + `release`: the
   Installation SBOM, the generated image SBOMs and their `.sha256` in the Generic package `sbom`
   `<tag>` (kept forever), and the GitLab Release `<tag>` linking them. A published host image SBOM
   is linked from the Installation SBOM at its host project, and a copy (same bytes, own `.sha256`)
   is stored and linked with the Release, so the Release page carries every image SBOM; two images
   whose published SBOMs share a file name fail the plan, a generated SBOM with a published one's
   name fails the Installation SBOM.

Tag a release on a commit whose branch pipeline is green; the tag is the installer's version.

Nightly (the pipeline schedule on the default branch, created by the Nightly watcher once the
installer is `adopted` in its inventory, ADR 0018): the installer's latest release is re-scanned
for new vulnerabilities (ADR 0016 "Nightly re-scan of stored SBOMs", private ticket 7554). A schedule runs
only these three jobs, and they run only on a schedule:

1. `installer-ci-nightly-sboms` (`ci/bin/installation-rescan fetch`): the latest GitLab Release
   (`releases?order_by=released_at`), its Installation SBOM from the package `sbom` `<tag>`
   (checked against its `.sha256`) and every image SBOM it links (checked against the SHA-256 of the
   link; the copy stored with the release first, so the schedule's owner needs no access to a private
   host project; a release older than the copies is read from the host project with the job token,
   where the allowlist of plan and the owner's own access apply), into `nightly/sbom/`, with `nightly/scan.txt` and
   `nightly/release.txt`. An installer without a release fails: tag one first.
2. `installer-ci-nightly-rescan`: the pinned Trivy runs `trivy sbom --scanners vuln` on each image
   SBOM, every severity, with `INSTALLER_TRIVYIGNORE` (default `.trivyignore.yaml`) when the file
   exists, accepted findings listed as suppressed (`--show-suppressed`). The Trivy JSON of each image
   is `security-reports/trivy-<image SBOM name>.json`, next to `scanned-release.txt` (the tag): the
   nightly's Security reports, this job's artifact (30 days, kept when the nightly is red), read
   by the Nightly watcher's finding register (ADR 0019) as
   `GET /projects/:id/jobs/artifacts/<branch>/raw/security-reports/<file>?job=installer-ci-nightly-rescan`.
   It fails only when Trivy cannot scan.
3. `installer-ci-nightly-verdict` (`ci/bin/installation-rescan verdict`): red on a HIGH or CRITICAL
   finding that has a fixed version and no unexpired ignore entry (the gate of thecore_devcontainer's
   nightly Trivy: severity HIGH,CRITICAL, unfixed ignored), on an image of `scan.txt` without its
   report, and on an ignore entry without `expired_at`. Trivy drops an expired entry, so its finding
   blocks again. The output lists each blocking finding; the Nightly watcher turns the red nightly
   into a "Nightly red" item. The way out is a new installer release with fixed images, or an
   ignore entry with a statement and an expiry:

   ```yaml
   # .trivyignore.yaml (Trivy's own format)
   vulnerabilities:
     - id: CVE-2025-61726
       statement: "gosu of postgres:15-bookworm; no fixed image yet"
       expired_at: 2027-03-31
   ```

## Installations CI

The Thecore Installer (`installations/docker/thecore-installer`) holds every on-premise customer
as an **Installation**, a folder `installations/<installation>/` with one env file per Deployment in
`deployments/` (the Installer's ADR 0002). `ci/gitlab/installations-ci.yml` gives each Installation
the Installer CI above, on its own: its checks, its releases and its nightly. One-customer installers
keep `installer-ci.yml`. The caller lists its Installations once, as the include's input:

```yaml
include:
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/versions.yml
  - remote: https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/gitlab/installations-ci.yml
    inputs:
      installations: [initech, stark]
# variables (the defaults):
#   INSTALLER_COMPOSE_FILES: docker-compose.yml   read with each Deployment's env file
#   INSTALLER_INSTALLATIONS_DIR: installations
#   INSTALLER_CHECK: bin/check-config              run as `$INSTALLER_CHECK <installation>`
#   INSTALLER_CHECK_PACKAGES: bash jq coreutils findutils grep sed git tar
#   INSTALLER_JUNIT_DIR: junit                     where the Installer's tests write their JUnit
```

**Branch pipelines**: `installations-ci-listed` fails when the input and the folders under
`INSTALLER_INSTALLATIONS_DIR` differ (a new Installation is added to both), and when a
`.trivyignore.yaml` sits at the root (the nightly reads only `installations/<i>/.trivyignore.yaml`), then one chain per
Installation (`parallel:matrix`; each job needs only its own Installation's jobs, through
`$[[ matrix.INSTALLATION ]]`, so one Installation's failure leaves the others' results intact):

- `installations-ci-check: [<i>]`: `$INSTALLER_CHECK <i>` in `ATOM_CI_DOCKER_CLI_IMAGE` (the Docker
  CLI pinned by digest in `ci/versions.yml`, no daemon), the packages above added with `apk`. Blocking.
- `installations-ci-plan: [<i>]`, `installations-ci-image-sboms: [<i>]`,
  `installations-ci-installation-sbom: [<i>]`: the three Installer CI jobs on the env files
  `installations/<i>/deployments/*.env` only (a Deployment is a "site" in the SBOM properties),
  writing the dry run `sbom/<project>-<i>-dry-run-<short sha>.cdx.json` (artifact, 30 days).

**Releasing an Installation**: tag a commit whose branch pipeline is green with
`<installation>-v<X.Y.Z>` (a pre-release suffix such as `-rc.1` is allowed; the Thecore Installer
starts at 2.0.0). The tag pipeline runs one chain without a matrix, for the tag's Installation only
(a GitLab rule cannot match a tag against a matrix variable, so the jobs read the Installation from
the tag): `installations-ci-listed`, `installations-ci-tag-check` (its output kept as
`security-reports/check-config.txt`), `-tag-plan`, `-tag-image-sboms`, `-tag-installation-sbom`,
`-tag-scan` (`trivy sbom --scanners vuln` of every image SBOM of the release, generated or
published, into `security-reports/trivy-<image SBOM>.json`, with `installations/<i>/.trivyignore.yaml`
like the nightly; findings never block, an image Trivy cannot scan does), then
`installations-ci-release` (`ci/bin/gitlab-release --tag --report-checksums`), which needs the list,
the check, the Installation SBOM and the scan green (a caller with its own tests overrides its
`needs` with these four plus its jobs). The Installation SBOM is `<project>-<i>-<X.Y.Z>.cdx.json`
(component `<project>-<i>`, version `X.Y.Z`), stored with the generated image SBOMs, a copy of every
published host image SBOM and their `.sha256` in the Generic package `sbom` `<tag>`, and the GitLab Release `<tag>` links them together
with the **three reports of the Release** (private ticket 7589), each stored as `<project>-<i>-<X.Y.Z>-<file>`
next to its own `.sha256` (which names it as stored): the Trivy scans and `check-config.txt` in the
package `security-reports` `<tag>`, the Installer's tests as JUnit (`$INSTALLER_JUNIT_DIR/*.xml`,
written by the caller's test job) in `test-reports` `<tag>`. The release fails, naming what is
missing, without any of the three. Releases published before stay as they are: `initech-v2.0.0-rc.1`
and `stark-v2.0.0-rc.1` without reports, `umbrella-v2.0.0-rc.1` with the three reports but without its
backend's SBOM (published by the host project and copied into a Release only since b04e47d). The finding register does not read an Installation
Release's Trivy reports: an Installation's rows start and close only by its nightly (ADR 0019,
`settle_installer`), so the Patch time is the same with or without them. A tag that is not `<listed installation>-v<X.Y.Z>` (an
old `1.0.0`-style tag included) fails the tag's check and plan, so nothing is scanned or released.

**Nightly** (the schedule on the default branch, ADR 0018): one chain per Installation,
`installations-ci-nightly-sboms: [<i>]` (`installation-rescan fetch --installation <i>`: the newest
Release whose tag starts with `<i>-v`; an Installation without one fails its chain only),
`installations-ci-nightly-rescan: [<i>]` (artifact `security-reports/`, kept when red, with
`installations/<i>/.trivyignore.yaml` when present) and `installations-ci-nightly-verdict: [<i>]`, as
in the Installer CI. The Nightly watcher reads each rescan job's reports into the finding register
as one product per Installation (`<repo>:<installation>`, ADR 0019).

## Licence gate

The `licences` job (`atom-ci-licences` on GitLab) runs after the SBOM job at every moment:
`ci/bin/licences` checks `sbom/*.cdx.json` with `ci/scripts/licence_checker.rb` against this line's
`ci/licences.yml` and the ATOM's own `.licence-exceptions.yml` (repo root, next to
`.bundler-audit.yml`; optional), prints one line per gem, keeps the report in `licences/report.txt`
and fails on any violation in blocking mode. Rules (ADR 0015):

- Gated: the ATOM itself (`metadata.component`) and every `required` component. `excluded`
  (development / test) gems are listed as `report-only` and never fail.
- A gem passes when one entry of its licence array is on the allowlist (the array is a choice, OR);
  SPDX expressions are evaluated as written (`OR`, `AND`, parentheses; `X WITH e` counts as `X`);
  ids match case-insensitively. Deny by default.
- No licence, or only non-SPDX names (`{license: {name}}`), fails unless a Licence clarification in
  `ci/licences.yml` covers that gem and version range; it then replaces the declared licences.
- `LicenseRef-Bancolini-Proprietary` passes only for first-party packages: the ATOM itself and gems
  whose purl `repository_url` is a `first_party.repositories` entry (`https://gems.bancolini.com/`).
- A Licence exception admits one gem and needs a `note` (why, and how it goes away); a missing note
  is an input error (exit 2). A gem whose every licence matches `never_excepted` (GPL, AGPL, SSPL,
  BUSL, …) is never admitted.

```yaml
# .licence-exceptions.yml
exceptions:
  - gem: net-ping
    note: Unused; removal tracked in <issue>.
```

Report-only or blocking is the caller's choice, default `report-only` (so untouched callers stay
green): GitHub `with: licence-gate: blocking`, GitLab `variables: ATOM_CI_LICENCE_GATE: blocking`.
An ATOM switches to blocking once its own licence declaration and investigation issues are closed;
from then on a violation fails push/PR, nightly and the release (publish needs the job).

Checker: `ruby ci/scripts/licence_checker.rb --sbom FILE --policy ci/licences.yml
[--exceptions FILE] [--report-only]`; plain Ruby, no bundle, no network. Exit 0 no violation (or
`--report-only`), 1 violations, 2 usage error or malformed input (SBOM, expression, exceptions file).

## Changing the line

Tests of the commands that call GitLab or a registry run them from the command line against the fakes in
`ci/test/support/` (`fake_gitlab.rb`, `fake_registry.rb`); `gitlab_pipeline.rb` there answers which jobs a
pipeline has, and which run, for a host that includes some of the line's GitLab files.

On a work branch `atom-ci/v3-wip-<topic>`: point a canary's caller (thecore_settings on GitHub,
thecore-example-overrides on GitLab) at it, get both green, then merge. The caller's ref is followed by
every job: scripts and versions are fetched at the same ref as the jobs.
