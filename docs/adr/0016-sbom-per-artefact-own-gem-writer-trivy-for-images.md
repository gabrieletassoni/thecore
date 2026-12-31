# SBOM per artefact: our own writer for gems, Trivy for images, an installation SBOM that links them

The EU Cyber Resilience Act (Reg. 2024/2847) requires a machine-readable SBOM from 2027-12-11. The licence gate of ADR 0015 is a checker that reads a CycloneDX SBOM, so that SBOM must exist at every CI moment where the gate runs. It must carry licences, keep a licence array as separate entries, and tell runtime gems from development/test gems and OS packages. The research ticket [SBOM and licence scanners that work on ATOMs, host apps and images in CI](https://github.com/gabrieletassoni/thecore/issues/37) found that no off-the-shelf tool does all of this for a gem bundle:

- Trivy and Syft give the dependency graph from `Gemfile.lock` with no licences, or the licences from the installed gemspecs with no graph;
- neither one marks a gem as development or test only;
- cyclonedx-ruby writes CycloneDX 1.1 XML, keeps only the first licence, and drops gems it can't find on rubygems.org.

Decided in the wayfinder ticket [SBOM generation and maintenance for ATOMs, host apps and installations](https://github.com/gabrieletassoni/thecore/issues/39) (map #23).

**Decision**:

- **Which artefact gets which SBOM.**

  | Artefact | Generated | Published |
  |---|---|---|
  | ATOM | gem SBOM at every CI moment (push/PR, release, nightly) | at release |
  | Host app | gem SBOM at every CI moment | at image release, with the image SBOM |
  | Frontend | npm SBOM at every CI moment | at image release, with the image SBOM |
  | Installation | Installation SBOM | at every installer release |

- **Gem SBOM: our own writer.** A small Ruby script with its own tests lives on the ATOM CI line (`atom-ci/v<major>`, ADR 0011), next to the licence checker. It runs after `bundle install` and reads Bundler directly. From there it takes the dependency graph, the groups, the licence arrays of the installed gemspecs and the sha256 of each gem from the lock's `CHECKSUMS`. For an ATOM, whose lock CI resolves, CI turns lockfile checksums on. It needs no network.
- **Image SBOMs and the frontend npm SBOM: Trivy**, pinned by digest in `ci/versions.yml`. This covers host, frontend and third-party images. Trivy misses software built outside the package manager (`redis-server` in `redis:7.4`, Go binaries in `nginx-proxy`). That gap is accepted, because image packages are never gated (ADR 0015). Syft would find them, but it would bring a second tool and a third-party SBOM into Trivy's vulnerability re-scan.
- **Format**: CycloneDX **JSON 1.7**, the version the pinned Trivy writes; our writer matches it.
  - Each entry of a licence array is a separate `licenses[]` item, and an SPDX expression stays an `expression`.
  - Scope: runtime dependencies are `required`, development and test ones are `excluded`.
  - The package type in the purl tells gems and npm packages (`pkg:gem`, `pkg:npm`) from OS packages (`pkg:deb`).

  The licence checker reads exactly these fields.
- **Minimum elements** (NTIA 2021, CISA 2026). Every SBOM has:
  - `metadata.timestamp`;
  - `metadata.tools` (name and version);
  - `metadata.lifecycles` = `build`;
  - `metadata.component`: the artefact itself, with its version and licence;
  - the supplier: Gabriele Tassoni for thecore_*, Bancolini for SPOT ATOMs, host apps and frontends;
  - a sha256 per gem, the digest of each image, and the dependency graph.

  Private gems are not a special case: they declare their licence (ADR 0015) and their supplier. A field that is really unknown is left out, never filled with a guess.
- **Installation SBOM.** Each installer release produces one CycloneDX file. Every image, first-party or third-party, is a `container` component with its digest and a `bom-link` to that image's own stored SBOM. The image SBOMs are linked, not merged. The installer's CI generates the SBOMs of third-party images (postgres, redis, nginx-proxy) itself.
- **Storage and retention.**
  - thecore_* ATOMs: an asset on the GitHub release that `gempush.yml` already creates.
  - SPOT ATOMs, host apps, frontends and installers: the GitLab Generic package registry, under `sbom/<version>/`, linked from the release or tag (see "Amendment 2026-12-14" below).
  - Every SBOM has a `.sha256` file next to it. SBOMs are kept forever, never expired.
  - Nothing is attached to the image as an OCI artefact.
- **No SBOM blocks publishing.** This applies to ATOMs and images alike. A missing SBOM fails the same way a failed licence gate does, because the gate can't run without it.
- **Nightly re-scan of stored SBOMs: installations only.** Each installer repo runs `trivy sbom --scanners vuln` every night on the Installation SBOM of its current released version, so a new CVE in software already shipped turns its pipeline red. ATOMs and host apps don't need it: their nightly already resolves dependencies fresh and runs bundler-audit. A red re-scan is reported like any red nightly, by the Nightly watcher (ADR 0018).
- **Signing: not on release/3.** There is no cosign and no build attestation. The `.sha256` file is the only integrity check. Signing and provenance are decided on release/4 (private ticket 5861).

## Considered options

- **Trivy for gems, run twice and merged**: `fs` for the graph and `rootfs` for the licences. The groups would have to come from a second install with `BUNDLE_WITHOUT=development:test` and a set difference. That is three tool runs and a merge script to get what Bundler already knows.
- **Syft for gems**: the same graph-or-licences split, with no groups either.
- **cyclonedx-ruby**: an old XML format, first licence only, and private gems are dropped.
- **Syft for images**: a more complete inventory, but a second pinned tool, and Trivy warns that its vulnerability matching is less accurate on SBOMs from another tool.
- **Merging the image SBOMs into one installation file**: the components of several images get duplicated and their provenance blurs. The image SBOMs exist anyway, so a link is enough.
- **SBOM failure doesn't block the image push** (the original proposal in thecore_devcontainer#26): the licence gate then has no input, so a release could ship ungated.
- **24-month retention** (ADR 0043 in the MyApp host repo): too short for the CRA's documentation period, and an SBOM file costs almost nothing to keep.

## Consequences

- The ATOM CI line grows two Ruby scripts with tests: the SBOM writer and the licence checker. Both run in the same job after `bundle install`.
- thecore_devcontainer#26 changes: the gem SBOM comes from our writer, Trivy covers only the image, and a failed SBOM blocks the push.
- Point 7 of ADR 0043 in the MyApp host repo (a syft SBOM kept for 24 months) is superseded by this ADR.
- New term in `GLOSSARY.md`: **Installation SBOM**.

## Amendment 2026-12-14: a GitLab Release per version, as on GitHub

On GitLab the SBOM was stored in the Generic package registry, but nothing linked it from a release, and the job artifacts that showed it next to the pipeline expire after 30 days. Now each GitLab release is equivalent to a GitHub release (ADR 0006 dual CI):

- the line's `ci/bin/gitlab-release store` uploads the SBOM and its `.sha256` (package `sbom`) and the JUnit report of the test job (package `test-reports`, `<name>-<version>-<report>.xml`), version `<version>`, before the gem or image is published;
- `ci/bin/gitlab-release release`, after publishing, creates the GitLab Release `<version>` (its tag on the published commit when missing) with one asset link per stored file, so `<project>/-/releases/<version>` lists the same files as a GitHub release.

SPOT ATOMs get it from the line's `atom-ci-publish` and `atom-ci-release` jobs at their next release; a host app with an SBOM job calls the same script from its `build` job and a `release` job after it (the MyApp ACME host first). Both steps are re-runnable: a file already stored with the same sha256 is not uploaded again, an existing Release only gets the links it lacks. The job artifacts keep expiring after 30 days: the package registry is the permanent copy, so no `expire_in: never` on the SBOM job, which runs at every moment and would keep every branch's SBOM forever.

## Amendment 2026-12-19: a Security report per check, kept with the SBOM

The SBOM and the JUnit report were the only files kept per version. bundler-audit and Brakeman wrote only to the job log, and the SAST, secret detection and licence results lasted 30 days at most, so nobody could show which known vulnerabilities a released version contained. Decided in the spec [Missing CRA indicators](https://github.com/gabrieletassoni/thecore/issues/50) (stories 14-22).

- **What.** Each security check of a released version leaves one **Security report**: bundler-audit, Brakeman, SAST, secret detection, the licence gate and, for images, the Trivy vulnerability scan. It stays in the tool's own format (native JSON where the tool has one), never converted, so it reads with that tool's documentation and nothing is lost.
- **When.** The line's security command writes the files at the release and nightly moments, besides its log. Its blocking rules don't change. At push/PR it still only logs.
- **Where.**
  - On GitLab, the publish step uploads them to a Generic package `security-reports`, with the same version as `sbom` and `test-reports`, and `gitlab-release` links them from the GitLab Release.
  - On GitHub, the same files are release assets (ADR 0006). The release is created as a draft with every asset before the gem is pushed and published after it, so a failed upload stops the gem as it does on GitLab.
  - GitHub ATOMs have no SAST or secret detection files: CodeQL is a repository setting, not a job of the line, and the Nightly watcher reads the repository's code scanning and secret scanning alerts instead.
  - A nightly keeps its Security reports as job artifacts, so the Nightly watcher can read each day's findings (ADR 0019). Only released versions keep them forever.
- **Forever.** Like the SBOM, a released version's Security reports never expire.
- **A failed upload blocks the release**, like a missing SBOM: a release never lacks its record.
- **The image scan is kept, never blocking.** The Trivy scan of each published image is a Security report of that version, but its findings never stop a release: OS packages are never gated (ADR 0015). A missing image SBOM still blocks.
- **One source per host.** Host apps run only the line's security job; their own unpinned brakeman and bundler-audit jobs go, after a check that no local check disappears with them.

The findings in these reports, together with platform alerts and image and installation scans, feed the finding register and the **Patch time** of ADR 0019. New term in `GLOSSARY.md`: **Security report**.

Trivy is pinned in the line's `ci/versions.yml`, by version and by image digest (thecore#52, following thecore#37 after GHSA-69fq-xp46-6x23), as the only Trivy for the line and the image build.

## Amendment 2026-12-21: one release and one nightly per Installation of an Installer

Decided with the one Installer for every on-premise customer (the Installer's ADR 0002, private tracker spec 7564, ticket 7571): one repository holds several **Installations**, one per customer. The unit of release is the Installation, not the repository.

- A tag `<installation>-v<X.Y.Z>` releases one Installation: its Installation SBOM `<project>-<installation>-<X.Y.Z>.cdx.json` (component `<project>-<installation>`, version `X.Y.Z`) and the SBOMs of its images go to the Generic package `sbom` `<tag>`, linked from the GitLab Release `<tag>`. Other Installations are untouched by the tag.
- Branch pipelines check every Installation (the Installer's own check, the plan and a dry-run Installation SBOM), one job chain each, so one Installation's failure does not hide another's.
- The nightly re-scans the latest release of each Installation (`<installation>-v*`) with that Installation's own `.trivyignore.yaml`.
- The line ships this as `ci/gitlab/installations-ci.yml`, next to `installer-ci.yml` for the one-customer installers that have not moved yet. `latest` next to a digest counts as exact, for third-party images published only as `latest`.

## Amendment 2026-12-21 (later): an Installation's Release carries its reports

Decided by the user for private ticket 7589 (spec 7564): the Release of an Installation carried only SBOMs, while an ATOM's or host's carries its JUnit and Security reports too.

- Every Installation Release (`<installation>-v<X.Y.Z>`) carries three reports, each with its own `.sha256` naming the report as stored, kept forever like the SBOMs: the **Trivy JSON scan** of every image of the release (from its image SBOM, with the Installation's `.trivyignore.yaml`, as the nightly does) and the **output of the Installer's check** (`bin/check-config <installation>`) in the package `security-reports` `<tag>`, the **Installer's tests as JUnit** in `test-reports` `<tag>`.
- The release fails when any of the three is missing; a finding in the scan never blocks it (as for every image scan above).
- Releases published before stay as they are (`initech-v2.0.0-rc.1`, `stark-v2.0.0-rc.1`): no backfill.
- The finding register does not read these Trivy reports: an Installation's rows start and close only by its nightly re-scan (ADR 0019, amendment of the same day), so its Patch time is the same with or without them.

## Amendment 2026-12-31: a host app's evidence follows its candidate (ADR 0021)

A host app that releases through the line's `ci/gitlab/host-release.yml` stores its evidence under `X.Y.Z-rc.N`, after the image is pushed and before the test deploy. The promotion copies it under `X.Y.Z`, with the image SBOM renamed to the stable version, before the stable tag and the GitLab Release. Nothing changes for whoever reads a stable version's SBOM.
