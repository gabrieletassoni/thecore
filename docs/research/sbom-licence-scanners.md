# SBOM and licence scanners for ATOMs, host apps and images in CI

Research for [#37](https://github.com/gabrieletassoni/thecore/issues/37) (map [#23](https://github.com/gabrieletassoni/thecore/issues/23)), 2026-12-04. Facts only. The licence policy is [#38](https://github.com/gabrieletassoni/thecore/issues/38)'s to decide, the SBOM shape is [#39](https://github.com/gabrieletassoni/thecore/issues/39)'s.

**Question.** Which tools can produce a CycloneDX SBOM and check dependency **licences** the same way on GitHub Actions and on GitLab CE (Free)? The check has to cover the three kinds of artefact we ship:

- an **ATOM**: a Rails engine gem. Its dependencies are in the gemspec, and `Gemfile.lock` is not committed, so CI resolves it.
- a **host app**: a Rails app with a committed `Gemfile.lock`. Its image is built by `thecore_devcontainer`'s `scripts/docker-build.sh` on `gabrieletassoni/thecore:3`.
- an **installation**: a docker compose stack of first-party and third-party images (postgres, redis, nginx-proxy…).

**Prior research this builds on.** `docs/research/sbom.md` in Bancolini GitLab `dev/example/backend/ui/mystore/mystore-initech` (release/3, commit 1d2fa06, private ticket 6463/6464, 2026-12-03), cited below as **[sbom.md]**. It covered:

- what an SBOM is, NTIA 2021 and CISA 2026 minimum elements, CRA Annex I;
- the GitLab Free/Ultimate split;
- Trivy and Syft as generators;
- where to store SBOMs (Generic package registry);
- a proposed Trivy job.

That run had no Trivy, no Syft and no Docker. This one has all three, so it checks sbom.md's claims and adds the licence side. Where a finding confirms, extends or contradicts it, the text says so.

**Method.**

- **Primary sources.** Tool docs, source at the released tag, and the RubyGems and CycloneDX specs, linked inline.
- **Local runs** on 2026-12-04 with Trivy 0.77.0, Syft 1.57.2, Grant 0.8.0 (release binaries), license_finder 7.2.1 and cyclonedx-ruby 1.1.0 (gems, Ruby 3.3.14). The run targets:
  - **Host app:** a `git archive HEAD` copy of the MyApp ACME backend, with the working `Gemfile.lock` (212 gems, 16 from the private server `gems.bancolini.com`).
  - **Installed gems:** the devcontainer's installed bundle (`/usr/local/bundle` plus Ruby's default gems).
  - **ATOMs:** `git archive` copies of the ATOMs `thecore_auth_commons` and `myapp`.
  - **Images, as `docker save` tarballs:** a local build of the MyApp backend image (`myapp-local/backend:rails81`, Debian 12.15, Ruby 3.3.13, built on `thecore:3`), `postgres:15-bookworm`, `redis:7.4-bookworm` and `nginxproxy/nginx-proxy:1.11.6`. These are the Initech stack's own image tags ([sbom.md] §2.2).
  - **Synthetic gems:** seven gemspecs written for edge cases: no licence, `MIT`, `["MIT","GPL-3.0"]`, `["Ruby","BSD-2-Clause"]`, `"MIT OR GPL-3.0"`, `SSPL-1.0` and `Nonstandard`.
- No repo was modified and no secret was printed.

Marks: **[run]** means observed locally, **[src]** means read in the tool's source at the tag used, **[docs]** means read in official docs, **[inference]** is my reasoning.

## Comparison

| | **Trivy** 0.77.0 | **Syft** 1.57.2 (SBOM only) | **Grant** 0.8.0 (licence gate, uses Syft) | **Grype** | **license_finder** 7.2.1 | **cyclonedx-ruby** 1.1.0 |
|---|---|---|---|---|---|---|
| CycloneDX output | 1.7 JSON (`--format cyclonedx`); XML not supported [run, sbom.md] | 1.7 JSON/XML (`cyclonedx-json`, `cyclonedx-xml`), also SPDX and Syft JSON [run, docs] | none (reads SBOMs) | vuln report only | **none**: text, html, markdown, csv, xml, json, junit [run] | **CycloneDX 1.1 XML only** in the published gem [run]. Unreleased master: JSON, 1.1–1.7 [docs] |
| Licence check with an exit code | Yes: `--scanners license --exit-code N --severity …` [run: exit 3 on HIGH and on UNKNOWN] | No | Yes: exit 1 on any denied package, 0 if compliant; `--dry-run` never fails [run, docs] | No (vulnerabilities only) [docs] | Yes: `action_items` exits 1 on unapproved deps [run, docs] | No |
| How the policy is written | Six categories (forbidden → CRITICAL, restricted → HIGH, reciprocal → MEDIUM, notice/permissive/unencumbered → LOW, unrecognised → UNKNOWN) from Google's licenseclassifier, editable only in `trivy.yaml`. `--ignored-licenses` drops IDs. Gating is by severity, so "permissive only" = fail on CRITICAL,HIGH,MEDIUM,UNKNOWN | — | **Allow list, default deny** (`allow:` globs). `require-license: true` (default) denies packages with no licence. `require-known-license` denies non-SPDX strings. `ignore-packages:` globs | — | `permitted_licenses` / `restricted_licenses` / `approvals` / `licenses add` in `doc/dependency_decisions.yml`, with `inherited_decisions` for a shared file | — |
| Gem with no `licenses` in the gemspec (e.g. private gems) | **No finding at all, so it passes silently.** The package has no licence and produces no row, so neither `--severity UNKNOWN` nor anything else catches it [run: 10 such gems in the host image, incl. `myapp` and 6 `thecore_*`] | Component with no `licenses` [run] | **Denied** ("no licenses found") with the default `require-license: true` [run] | — | Reported as `unknown`, so **not approved, exit 1**. Before that it falls back to licence files in the gem dir (found `cap2`'s MIT `LICENSE`) [run] | Licence omitted. A gem not on rubygems.org is **dropped from the BOM** [run: `myapp`, 3 `thecore_example_*` missing] |
| Where Ruby licences come from | Installed `specifications/*.gemspec` (path regex `.*/specifications/.+\.gemspec`), **only in `image`/`rootfs` mode** [src, run]. `fs`/`repo` read `Gemfile.lock` only, which carries no licence [run: 212 gems, 0 licences] | Installed gemspecs (`ruby-installed-gemspec-cataloger`, image). In directory mode, the source `*.gemspec` (`ruby-gemspec-cataloger`) and `Gemfile.lock` (no licences) [run] | via Syft | — | Bundler's loaded specs, so the gems must be installed [run, docs] | **rubygems.org API, one HTTP call per gem** [src, run] |
| Needs `bundle install` first? | For licences, yes: scan the installed bundle (`rootfs`) or the image. For the lock-only SBOM, no | Same as Trivy | Same as Syft | — | Yes (`--prepare` runs it) [docs]. Fails with `Bundler::GemNotFound` otherwise [run] | No, but needs network to rubygems.org |
| Debian package licences in an image | From `/usr/share/doc/*/copyright` [docs]. Every licence in the file is listed separately, with no AND/OR [run: `bash` has 11 IDs] | Same source [run] | via Syft | — | n/a | n/a |
| Licence data in its CycloneDX, and SBOM-as-input | Per-component `licenses` (SPDX `id`, or `name`, or `expression`) [run]. `trivy sbom --scanners license` re-checks a CycloneDX SBOM, its own or Syft's [run, docs]. `--license-full` does not work on SBOM input [docs] | Same shape [run] | Reads CycloneDX/SPDX/Syft JSON from Trivy and Syft alike [run] | `grype sbom:./sbom.json` for vulnerabilities [docs] | — | Licence `id`/`name` of the **first** licence only [src] |
| Dual-licensed gem as an **array** (`["MIT","GPL-3.0"]`) | Each entry classified separately, so the GPL entry is a HIGH finding: **AND semantics in effect** [run] | Two `license` entries [run] | Every entry must pass: **denied** [run, src]. Its doc still says "passes if any of its licenses matches" [docs]; the 0.8.0 code and behaviour say otherwise | — | **Any permitted licence approves** (`rdoc` "GPLv2, ruby" approved once `ruby` was permitted): **OR semantics** [run, docs] | First entry only |
| SPDX expression (`"MIT OR GPL-3.0"`) | AND → max severity, OR → min severity [src]. `MIT OR GPL-3.0` = LOW [run] | Kept as `expression` [run] | OR honoured: allowed [run, src] | — | not tested | — |
| `Ruby` licence | Category **reciprocal (MEDIUM)** by default [src]. It hits 105 entries in the host image, mostly Ruby's default gems [run] | — | risk "Permissive (Low Risk)" [run]. Allowed only if you list `Ruby` | — | `ruby` (lowercase name) [run] | — |
| Offline / air-gapped | Licence scan and SBOM generation download **no DB**: only the 6 MB analysis cache was written [run]. Default `image`/`fs` scanners are `vuln,secret`, which do download the DB, so pass `--scanners license` or `--format cyclonedx` | Offline by default. `--enrich` (golang, java, javascript, python) fetches data online [docs] | Offline (Syft inside) [run] | DB download needed | Offline [run] | **Online only** (rubygems.org). Took 2 min 11 s for 240 gems [run] |
| Image scan without Docker | Yes: `--input image.tar`, or the remote registry [run, sbom.md] | Yes: `docker-archive:`, `registry:` [run] | Yes | Yes | — | — |
| Same on GitHub Actions and GitLab CE | Yes: one binary or the `aquasec/trivy` image. GitLab's Container Scanning template also runs Trivy, but on Free that job only produces reports | Yes: one binary or image | Yes: one binary | Yes | Yes (gem or `licensefinder/license_finder` image) | Yes (gem) |
| Tool licence and maintenance | Apache-2.0. Very active (push 2026-12-03). **March 2026 supply-chain compromise**: malicious v0.69.4 binary and retagged `trivy-action`/`setup-trivy` (GHSA-69fq-xp46-6x23 / CVE-2026-33634) | Apache-2.0, active (2026-12-03) | Apache-2.0, active (2026-12-02), 0.x, small (199 stars) | Apache-2.0, active | MIT. **Last release 7.2.1 on 2024-05-09**, last push 2024-07-22; README lists bundler 2.3.7 as tested | Apache-2.0. Gem last released **2019-07-13** (1.1.0). The repo was revived in 2026 (GitHub releases 1.1.0 and 1.2.0 pre-release on 2026-06-01, master unreleased) |

## Findings

### Licences live only in installed gemspecs, so every licence check needs the bundle installed or the image

- `Gemfile.lock` carries names, versions and the graph, not licences. Trivy `fs` on the host app gave 212 gems with **0 licences**, and its CycloneDX had 213 components with no `licenses` [run]. Trivy's Ruby page marks licence as supported for RubyGems (`.gemspec`) but not for Bundler ([Trivy Ruby](https://trivy.dev/latest/docs/coverage/language/ruby/)). This **confirms** [sbom.md] §1.2/§4.
- Trivy reads installed gemspecs only where the path matches `.*/specifications/.+\.gemspec` ([`gemspec.go` at v0.77.0](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/fanal/analyzer/language/ruby/gemspec/gemspec.go)). That analyzer is in `TypeIndividualPkgs`, which `fs`/`repo` disable ([`const.go`](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/fanal/analyzer/const.go)). Observed [run]:
  - `trivy fs` on a dir with `vendor/bundle/ruby/3.3.0/specifications/*.gemspec` and a `Gemfile.lock` returns only the lock (212 gems, no licences).
  - `trivy rootfs` on the same dir returns only the gemspecs (with licences) and ignores the lock.

  So a CI job that wants both the dependency graph and licences runs Trivy twice: `fs` for the graph SBOM, `rootfs` on the bundle path (or `image`) for licences [inference from the run].
- **ATOM consequence.** An ATOM has no lock, so `trivy fs` on its checkout returns nothing [run: `thecore_auth_commons`, 0 results]. Before any SBOM or licence data exists, the job has to run `bundle install`, the same step bundler-audit already needs (see `atom-security-scanners.md`). The resolved set is the ATOM's dev resolution, not a host's [inference, same caveat as bundler-audit there].
- Syft in directory mode reads the ATOM's own source `*.gemspec`. It gives one component with version `UNKNOWN`, no licence and no dependencies, because the gemspec computes its version from a constant [run]. That is not usable as the ATOM's SBOM. The installed bundle or the lock is.
- license_finder loads Bundler's specs and fails with `Bundler::GemNotFound` when a gem is not installed [run]. Its README says to install dependencies first, or use `--prepare` ([README](https://github.com/pivotal/LicenseFinder#usage)).

### Gems with no `licenses`: silent pass, deny, or "unknown" depending on the tool

- **In the host image, 10 of 274 gems declare no licence** [run]. Seven are first-party: `myapp`, `thecore_auth_commons`, `thecore_backend_commons`, `thecore_background_jobs`, `thecore_settings`, `thecore_ui_commons` and `thecore_ui_rails_admin`. Three are public gems with no gemspec licence: `cap2`, `nested_form` and `russian_phone`. [sbom.md] §7.4 said the licence for private gems "va messa nei gemspec, perché Trivy le legge da lì". This **confirms** that and adds three points:
  - **Trivy reports nothing for them.** A package with no licence produces no licence row, so `--exit-code` with any severity list lets it through. On the synthetic `nolic` gem, `--severity UNKNOWN --exit-code 3` gave exit 0 once the two genuinely unknown IDs were ignored [run]. A Trivy-only gate therefore needs a separate "every package has a licence" check, e.g. on the CycloneDX (`components[].licenses` empty) [inference].
  - **Grant denies them by default** (`require-license: true`) [run, [docs](https://oss.anchore.com/docs/guides/license/)]. Because it is fail-closed, the Trivy lock-only SBOM gives "214 denied, 214 unlicensed" [run].
  - **license_finder reports `unknown` and fails**, after looking for licence files in the gem dir (it found `cap2`'s MIT `LICENSE`) [run]. Trivy finds such files only with `--license-full`, and then as separate "license-file" results not tied to the package [run: `bundle/gems/cap2-0.2.2/LICENSE` MIT, 2.5 min on `/usr/local`].
- **State of the ATOM gemspecs** (checkouts under the MyApp host's `vendor/submodules/`) [run]:

  | ATOMs | Gemspec licence | Licence file |
  |---|---|---|
  | `myapp`, `thecore_auth_commons`, `thecore_backend_commons`, `thecore_background_jobs`, `thecore_ui_commons`, `thecore_ui_rails_admin` | none | none tracked. Their gemspec `files` lists `MIT-LICENSE` anyway |
  | `thecore_settings` | none | `MIT-LICENSE` |
  | `model_driven_api`, `thecore_download_documents`, `thecore_generators`, `thecore_tcp_debug`, the three `thecore-example-*` | `MIT` | `MIT-LICENSE` |

  The three `thecore-example-*` gems are served from the private gem server, so they are first-party gems that declare `MIT`. Whether that is intended is for #38.
- RubyGems' own rule for proprietary code: "For a license that has no SPDX identifier, use `Nonstandard`, or `LicenseRef-<idstring>`" ([specification reference](https://guides.rubygems.org/specification-reference/#license=)). Trivy classifies `Nonstandard` as UNKNOWN [run]. Grant denies it unless it is allow-listed or the package is in `ignore-packages` [inference from config semantics].

### Dual licences: the gemspec array has no AND/OR, and the tools disagree

- RubyGems: "Compound SPDX license expressions such as `MIT OR Apache-2.0` are not currently supported". Multiple licences go as separate `licenses=` entries, and "the array itself does not state how the licenses combine" ([specification reference](https://guides.rubygems.org/specification-reference/#licenses=)). CycloneDX's `licenseChoice` is likewise either a plain list of licences or one SPDX expression ([bom-1.6 schema](https://github.com/CycloneDX/specification/blob/master/schema/bom-1.6.schema.json)). A list carries no AND/OR either.
- Each tool reads the array differently [run]:
  - **Trivy** classifies each entry on its own, so the worst entry decides. That is AND in effect.
  - **Grant 0.8.0** requires every declaration to pass ([`evaluation.go`](https://github.com/anchore/grant/blob/v0.8.0/grant/evaluation.go)), also AND in effect.
  - **license_finder** approves when any licence is permitted: OR. Its `restricted_licenses` acts only when a dependency "has exclusively restricted licenses" ([README](https://github.com/pivotal/LicenseFinder#restricting-licenses)).
- Real cases in the host bundle, where the array really means a choice (OR) [run]. Trivy and Grant flag them as GPL:

  | Gem | Licences declared |
  |---|---|
  | `prawn` 2.4.0, `pdf-core` 0.9.0 | `PRAWN`, `GPL-2.0`, `GPL-3.0` |
  | `ttfunk` 1.7.0 | `Nonstandard`, `GPL-2.0`, `GPL-3.0` |
  | `rdoc` 8.1.0 | `Ruby`, `GPL-2.0` |
  | `prawn-table` | `Ruby`, `GPL-2.0`, `GPL-3.0` |
  | Ruby's default gems, e.g. `power_assert`, `rbs` | `Ruby`, `BSD-2-Clause` |
  | `test-unit` | `Ruby`, `BSDL`, `PSFL` |

  For the `Ruby`, `BSD-2-Clause` pair, Trivy reports Ruby=MEDIUM, BSD=LOW.
- Real single-licence non-permissive gems in the host bundle [run]:
  - `sidekiq` 7.3.10: `LGPL-3.0-only`. It runs in production.
  - `spreadsheet` 1.3.5: `GPL-3.0-only`.
  - `net-ping`: `Artistic-2.0`. Trivy classifies it "notice".

  What to do about these is #38's call.
- Trivy honours real SPDX expressions: `AND` takes the maximum severity, `OR` the minimum, and any unknown operand makes the whole expression unknown ([`scanner.go`](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/licensing/scanner.go)). `MIT OR GPL-3.0` came out LOW [run]. Grant also allowed it [run].

### Trivy's categories and how to change them

- The defaults come from Google's licenseclassifier ([`expression/category.go`](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/licensing/expression/category.go)):
  - forbidden: AGPL, CC-BY-NC*, Commons Clause, WTFPL and others;
  - restricted: GPL/LGPL, OSL, Sleepycat, CC-BY-SA/ND and others;
  - reciprocal: MPL, EPL, CDDL, APSL and **Ruby**;
  - notice: MIT, BSD-*, Apache, ISC, PostgreSQL, Python-2.0, Artistic, Zlib, BSL-1.0 and others;
  - unencumbered: CC0, Unlicense, 0BSD, MIT-0;
  - permissive: **empty**.

  Licences outside every list, e.g. `SSPL-1.0`, `BUSL-1.1`, `BlueOak-1.0.0`, `PSF-2.0` and Debian's free-text names, are **UNKNOWN** [run].
- Categories can only be set in `trivy.yaml` (`license.forbidden`, `.restricted`, … are config-only flags, [`license_flags.go`](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/flag/license_flags.go); [docs](https://trivy.dev/latest/docs/scanner/license/)). A category list set there **replaces** its default. Adding `Ruby` to `permissive` without removing it from `reciprocal` left `Ruby` reported as reciprocal. Redefining `reciprocal` without `Ruby` made it permissive/LOW [run]. Lookup iterates a Go map over the categories ([`scanner.go`](https://github.com/aquasecurity/trivy/blob/v0.77.0/pkg/licensing/scanner.go)), so a licence listed in two categories has no defined winner [src, inference].
- `--ignored-licenses` removes IDs from results entirely [run, docs].
- `--license-confidence-level` (default 0.9) applies only to the text classifier: `--license-full` licence files, source headers and Debian copyright texts ([docs](https://trivy.dev/latest/docs/scanner/license/)). Declared gemspec licences are always confidence 1 [run]. File matches ranged 0.91–1.0 [run].
- Exit code: `--exit-code 3 --severity CRITICAL,HIGH` gave exit 3 on the synthetic set (the GPL entry), and exit 0 when nothing at those severities matched [run]. It is the same switch as for vulnerabilities, and the default is 0 even with findings ([Others](https://trivy.dev/latest/docs/configuration/others/)).

### Debian packages inside images

- Trivy reads `/usr/share/doc/*/copyright` ([Trivy Debian](https://trivy.dev/latest/docs/coverage/os/debian/)). It lists **every** licence named in that file as a separate entry, with no AND/OR. `bash` alone has GPL-2/3, GFDL, Latex2e, BSD-4-Clause-UC, MIT and "permissive" [run].
- On `redis:7.4-bookworm` (89 deb packages):
  - **Trivy:** 316 restricted/HIGH entries (GPL/LGPL/Sleepycat) plus dozens of UNKNOWN free-text names (`public-domain`, `GPL-3+ with Bison exception`, `BSLA`, …).
  - **Grant** with a permissive allow list: 87 denied, 2 allowed, 3 unlicensed.

  `postgres:15-bookworm` is similar [run]. Any base Debian image fails a "permissive only" gate, because glibc, bash and coreutils are (L)GPL [run].
- **Software built outside dpkg is invisible to both tools' licence data.** `redis-server` 7.4.12 in `redis:7.4-bookworm` is built from source, and Redis ≥ 7.4 is no longer BSD. Syft finds the binary (binary cataloger) but with no licence. Trivy does not list it at all [run]. The `nginx` and `nginx-module-njs` packages in `nginxproxy/nginx-proxy:1.11.6` (Debian 13.6, nginx.org repo) have no licence in Trivy [run]. Its Go binaries (`docker-gen`, `forego`) have none in Trivy, and 2 of 36 Go modules got one in Syft [run].
- **The host app image has no Debian licence data at all.** In `myapp-local/backend:rails81`, Trivy and Syft both report licences for **0 of 614** deb packages, because `/usr/share/doc` does not exist [run]. The cause is in `thecore_devcontainer`:
  - `os/01_nodoc` excludes `/usr/share/doc/*` but re-includes `/usr/share/doc/*/copyright`;
  - `Dockerfile.common` line 70 then runs `rm -rf /usr/share/doc/`, which deletes the copyright files too.

  This **extends** [sbom.md] §7.2 (base image unverified): the OS layer of every host image built on `thecore:3` has no licence data. Restoring it is a `thecore_devcontainer` change, outside this ticket.

### SBOM as input for a later licence check

- **Trivy CycloneDX** carries per-component `licenses` as SPDX `id`, a `name` for non-SPDX strings, or an `expression` [run]. `trivy sbom --scanners license` re-checks it with the same categories and exit code [run]. The licence page lists SBOM as a supported target for standard scanning but not for `--license-full` ([docs](https://trivy.dev/latest/docs/scanner/license/)). Results on the host image:
  - Trivy's own SBOM: 11 HIGH, 105 MEDIUM, 5 UNKNOWN, the same as scanning the image directly.
  - Syft's SBOM: 16 HIGH, 105 MEDIUM, 7 UNKNOWN. Syft catalogs more (Python packages).

  Trivy logs "Third-party SBOM may lead to inaccurate vulnerability detection" on non-Trivy input [run].
- **Grant** checks a CycloneDX SBOM from either tool [run]. The image need not be pulled again: the stored SBOM is the input. This matches [sbom.md] §5.4's nightly `trivy sbom` idea, now for licences too [inference].
- **Grype** reads `sbom:` input for vulnerabilities only. It has no licence check ([README](https://github.com/anchore/grype#readme)).
- **cyclonedx-ruby 1.1.0** writes CycloneDX 1.1 XML with only the first licence per gem, and skips gems it cannot fetch from rubygems.org [src: `bom_builder.rb`, `bom_helpers.rb` `get_gem`; run: 240 of 244 lock entries]. It is not usable as licence input for private gems. Master still fetches from rubygems.org ([`bom_helpers.rb`](https://github.com/CycloneDX/cyclonedx-ruby-gem/blob/master/lib/cyclonedx/bom_helpers.rb)).
- **license_finder** produces no SBOM. Its decisions file is its own YAML format [run, docs].

### Same behaviour on GitHub Actions and GitLab CE

- Trivy, Syft, Grant and license_finder are a single binary or gem with a documented exit code. Run as a plain job, each behaves the same on both CIs. That is the property bundler-audit and brakeman had in `atom-security-scanners.md` [inference].
- **GitLab CE facts** (confirmed, not re-researched), all from [sbom.md] §5.1:
  - `artifacts:reports:cyclonedx`, Dependency Scanning and License Scanning are Ultimate ([artifacts reports](https://docs.gitlab.com/ci/yaml/artifacts_reports/), [dependency scanning](https://docs.gitlab.com/user/application_security/dependency_scanning/)).
  - Container Scanning (Trivy), pipeline schedules and the Generic package registry are Free.
  - The gate therefore has to be a job that exits non-zero by itself, with the SBOM in `artifacts:paths` or the Generic package registry.
- **Pinning.**
  - Trivy's March 2026 compromise pushed malicious commits onto `trivy-action`/`setup-trivy` version tags and published a malicious v0.69.4 binary ([GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23), [Aqua](https://www.aquasec.com/blog/trivy-supply-chain-attack/)). Aqua's advice includes pinning actions to full commit SHAs. The same reasoning applies to `aquasec/trivy:<tag>` images, which can be pinned by digest [inference].
  - [sbom.md] §5.2 already asked for a pinned Trivy version. This adds why.

## Per artefact (what each tool can see) [run + inference]

| Artefact | Dependency-graph SBOM | Licence data source | Gaps seen |
|---|---|---|---|
| ATOM | after `bundle install` in CI: `trivy fs` / `syft dir:` on the lock (graph, no licences) | `trivy rootfs <bundle path>` or `syft dir:<bundle path>` (installed gemspecs), or license_finder in the same job | ATOM's own gemspec has no licence in 7 of 14 ATOMs. First-party deps from the private server mostly lack licences |
| Host app | `trivy fs` on the committed lock (works without install; [sbom.md] proposal) | the built image (`trivy image`, `syft`), or `rootfs` on the bundle path in a test job | 10 gems without licence; host image OS layer has 0 licences (`rm -rf /usr/share/doc/`); `Ruby` reciprocal by default in Trivy |
| Installation | one `trivy image` / `syft` SBOM per image, aggregation as in [sbom.md] §5.4 (aggregation tooling still unverified) | same SBOMs (`trivy sbom`, `grant check <sbom>`) | Debian bases are (L)GPL; source-built servers (redis) and Go binaries have no licence data; licence strings in copyright files are often non-SPDX → UNKNOWN |

## Open points for #38 / #39

1. Which semantics for multi-licence gems (array = OR or AND)? Trivy and Grant act as AND, license_finder as OR. Real cases: prawn, pdf-core, ttfunk, rdoc, Ruby's default gems.
2. Whether `Ruby` counts as permissive. Trivy calls it reciprocal and needs `reciprocal` redefined, Grant needs it allow-listed.
3. Scope of "permissive only": the Ruby bundle only, or also OS packages and third-party images? Every Debian image fails a strict OS-level check.
4. Licence for first-party gems: `LicenseRef-…`/`Nonstandard` in each gemspec, plus an ignore rule for first-party packages. Several ATOM gemspecs ship without a licence and point at a `MIT-LICENSE` file that does not exist.
5. Known non-permissive runtime gems found: `sidekiq` (LGPL-3.0), `spreadsheet` (GPL-3.0), `net-ping` (Artistic-2.0).
6. Whether Trivy alone suffices. It needs an extra "no licence = fail" check, which Grant gives by default.
