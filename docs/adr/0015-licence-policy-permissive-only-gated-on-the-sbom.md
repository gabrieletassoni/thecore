# Licence policy: permissive licences only, gated on the SBOM

Every dependency we ship must carry a permissive licence. The driver is the EU Cyber Resilience Act (Reg. 2024/2847), which requires an SBOM from 2027-12-11. The research ticket [SBOM and licence scanners that work on ATOMs, host apps and images in CI](https://github.com/gabrieletassoni/thecore/issues/37) found that no available tool implements this rule as written. Trivy and Grant read a gem's licence array as AND, so they fail Ruby's own default gems. Trivy also passes gems with no licence silently. license_finder has the right semantics, but its last release was in May 2024. The host bundle contains real non-permissive runtime gems: sidekiq (LGPL-3.0), spreadsheet (GPL-3.0, via roo-xls) and net-ping (Artistic-2.0). Several gems also use non-SPDX licence names: prawn and pdf-core declare `PRAWN`, ttfunk declares `Nonstandard`. Decided in the wayfinder ticket [Licence policy: permissive licences only across all dependencies](https://github.com/gabrieletassoni/thecore/issues/38) (map #23).

**Decision**:

- **Scope.** The gate covers runtime dependencies. For an ATOM, that is its gemspec runtime dependencies. For a host app, it is the default and production groups. A frontend's gated set is its `dependencies`. Development and test dependencies are report-only. Packages from OS and service images (Debian, postgres, redis, nginx) appear in the SBOM only and are never gated.
- **Allowlist (SPDX), deny by default:** `MIT`, `MIT-0`, `BSD-2-Clause`, `BSD-3-Clause`, `Apache-2.0`, `ISC`, `0BSD`, `Zlib`, `Unlicense`, `CC0-1.0`, `PostgreSQL`, `Ruby`, `BlueOak-1.0.0`, `Python-2.0`. `LicenseRef-Bancolini-Proprietary` is allowed **for first-party packages only**. Weak copyleft, strong copyleft and source-available licences are not on the list.
- **Dual licences are a choice (OR).** A package passes when any entry in its licence array is allowed. SPDX expressions are evaluated as written.
- **An undeclared or unmappable licence fails** and is never skipped. Every ATOM and host app declares its licence and ships a `LICENSE` file. thecore_* ATOMs declare `MIT`. SPOT ATOMs and Bancolini host apps declare `LicenseRef-Bancolini-Proprietary`, the Bancolini copyright and commercial licence.
- **Licence clarification**: a central entry that maps a package and version range to the SPDX id its upstream licence text grants, with a link to that text. It is used when the declared licence is non-SPDX or missing. It corrects a fact and waives nothing. Clarifications are re-checked whenever the version range moves. First-party packages never get one. The initial set: prawn and pdf-core (`PRAWN`) → `Ruby`, ttfunk (`Nonstandard`) → `Ruby`, nested_form → `MIT`, russian_phone → `MIT`, cap2 → `MIT`.
- **Licence exception**: a per-repo entry that admits one non-allowed package. Each entry carries a mandatory note stating why it is admitted and the remediation plan. Exceptions have no expiry date. They are re-reviewed at the adoption audit and at each major or release-line audit. Strong copyleft and source-available licences are never excepted. **The only exception on release/3 is sidekiq** (LGPL-3.0). Its note: it will be replaced by Solid Queue in release/4 (private ticket 5861). Every other offending gem gets an investigation ticket: replace, remove or re-implement.
- **Where it lives.** The allowlist and the clarifications are in `ci/licences.yml` on the ATOM CI line (`atom-ci/v<major>`, ADR 0011). Every ATOM and host app inherits it unchanged. Only the exceptions file is per repo, kept next to the bundler-audit and brakeman ignore files.
- **The gate is a small checker on the ATOM CI line.** It is a Ruby script with its own tests. It reads the CycloneDX SBOM produced by the SBOM job, applies `ci/licences.yml` and the repo's exceptions, and exits non-zero on any violation. Whatever the SBOM inventories is exactly what gets gated.
- **CI moments**, consistent with ADR 0011 and the scanners decision (#26): the check blocks on push/PR, so a new dependency fails in the commit that adds it. It blocks publishing at release. It runs nightly with freshly resolved dependencies, to catch a licence that changes in a new version. It behaves identically on GitHub and GitLab. An ATOM gates only once it is green.

## Considered options

- **Trivy as the gate**: reads licence arrays as AND, so it fails Ruby's default gems. It passes undeclared licences silently, and it classifies `Ruby` as reciprocal unless `trivy.yaml` redefines that category.
- **Grant**: fail-closed, but reads licence arrays as AND (0.8.0). It would need a pre-step that rewrites every array into an `OR` expression.
- **license_finder**: exactly the right semantics, with shared `inherited_decisions`. But it has had no release since May 2024 and was tested against Bundler 2.3, so it is a maintenance risk at the centre of a blocking gate.
- **Gating image OS packages**: Debian always fails a permissive-only rule (glibc, bash, coreutils). It would need a large, permanent exception list that hides real problems.
- **Exceptions with an expiry date**, like bundler-audit's: a licence does not change over time the way an advisory does. A re-review at each audit point is the meaningful check.
- **Excepting every current offender**: rejected. Only sidekiq has a dated remediation path (release/4). The others get investigation tickets.

## Consequences

- A gem can't be added without passing the gate. A new non-permissive dependency needs an exception and its note, reviewed at code review.
- Investigation tickets filed at resolution (replace, remove or re-implement):
  - spreadsheet via roo-xls in thecore_backend_commons, and the `.xls` input of thecore-example-items-importer;
  - net-ping and cap2 in thecore_tcp_debug;
  - net-ping (unused) and prawn-table in thecore_example_overrides;
  - prawn, pdf-core and ttfunk in thecore_download_documents;
  - nested_form via rails_admin in thecore_ui_rails_admin;
  - russian_phone in thecore_settings.
- Licence declaration tickets: an MIT `LICENSE` and `spec.license` in each thecore_* ATOM that lacks them, the Bancolini licence text (approved by Bancolini), then that licence in every SPOT ATOM and host app.
- An ATOM whose closure still has an unresolved offender can't gate until it is resolved.
- The redis image (RSALv2/SSPL from 7.4) is inventoried but not gated. Moving off it belongs to release/4. (Superseded: ADR 0017 stage 2 removes the `cache` service from release/3 too.)
- New terms in `GLOSSARY.md`: **Licence policy**, **Licence clarification**, **Licence exception**.

## Amendment (2026-12-04): Sidekiq leaves release/3

ADR 0017 moves release/3 to Solid Queue in one step. The Sidekiq exception's remediation is now the 3.x release of `thecore_background_jobs` that drops Sidekiq ([thecore_background_jobs#5](https://github.com/gabrieletassoni/thecore_background_jobs/issues/5)), not release/4, and the exception is removed from each repo with it. The redis image leaves the SBOM when Redis leaves, the second stage of ADR 0017, also on release/3.
