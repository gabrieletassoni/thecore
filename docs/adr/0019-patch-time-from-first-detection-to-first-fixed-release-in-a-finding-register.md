# Patch time: from our first detection to the first release without the finding, kept in a finding register

The EU Cyber Resilience Act (Reg. 2024/2847) expects a manufacturer to handle vulnerabilities without delay and to show it. Nothing measured how long we take. GitLab CE Free has no vulnerability report, the GitHub alert timestamps were not collected, and until the Security report of ADR 0016 no released version recorded its findings. Decided in the spec [Missing CRA indicators](https://github.com/gabrieletassoni/thecore/issues/50) (stories 31-40), from the inventory of existing CRA indicators (private ticket 7288).

**Decision**:

- **Patch time.** For one vulnerability in one product, the calendar days from its first detection to the publication of the first release of that product whose Security report no longer contains it. It is measured per product and per severity.
- **First detection** is the first day the finding appears in any of our own checks, whichever comes first:
  - a nightly Security report;
  - a GitHub Dependabot or code scanning alert;
  - an image scan or an Installation SBOM re-scan.

  The advisory's publication date is not the start: the clock starts when our checks could see it.
- **The finding register.** One row per finding, identified by product + advisory id + package. Each row carries product, repo, advisory id, package, severity, source, first-detected date, fixed version and date, state, and ignore expiry.
- **States.**
  - **open**: detected, not fixed by a release. An open row shows its current age.
  - **accepted**: hidden by an ignore entry with an expiry (bundler-audit, brakeman, Trivy). It stays open for the Patch time and carries the expiry date. An ignore never ends the Patch time; only a release does.
  - **fixed**: a release of that product was published whose Security report no longer contains it. The Patch time is the fix date minus the first-detected date.
  - **withdrawn**: gone without a release, for example a withdrawn advisory. It is kept but left out of the Patch time.
- **Built by the Nightly watcher** (ADR 0018), in a register step after its schedule and tracker steps. It reads nightly and release Security reports, GitHub alerts and installation scans through its existing clients.
- **Published daily** as one machine-readable file in the watcher's private project, so the CRA status report (Phase C) reads it with no new access rights. Rows are appended and updated, never deleted, closed ones included.
- **A missing source is reported, not guessed.** When a source is unreachable on a day, the register says which one, and that day neither closes nor creates findings from it.
- **No target times yet.** This ADR only measures. Bancolini and its CRA consultant set targets per severity once the first numbers appear in the CRA status report.

## Considered options

- **Start the clock at the advisory's publication**: it measures the time the world needed to notice too, which we can't act on, and old advisories found by a new check would look like years of delay.
- **End the clock at the fixing commit or merge**: a customer can't install a commit. Only a published release removes the exposure.
- **Count an ignore entry as a fix**: an expiring ignore is an accepted risk, not a remedy, and it would make the numbers look better than what we ship.
- **GitLab's vulnerability report or a commercial platform**: not available on GitLab CE Free, and it would leave GitHub ATOMs outside or need a second system.
- **Targets now**: without a first measurement any target is a guess.

## Consequences

- The Nightly watcher gets one more output, the register file. Its GitHub PAT also needs read access to Dependabot and code scanning alerts, beyond the Actions and Issues scope of ADR 0018.
- Every release must carry its Security reports (ADR 0016 amendment 2026-12-19), or the register can't tell a fixed finding from a missing report.
- Phase C (private tracker map 7284) reads the register for the CRA status report.
- New term in `GLOSSARY.md`: **Patch time**.

## Amendment 2026-12-20: what the register counts and where it is published

Decided while building the register (private ticket 7556), after its first run on real data.

- **Image scans count only HIGH and CRITICAL.** For Trivy findings (host image scans in releases, installer re-scans of their Installation SBOM) a row exists only at HIGH or CRITICAL severity, whether or not upstream has a fix (`fix_available` says which). With every severity the first register had 170,000 rows (183 MB a day), almost all LOW or MEDIUM OS packages; with this threshold about 30,000. It is the threshold of the installer nightly's verdict. Every other tool (bundler-audit, Brakeman, SAST, Secret Detection, Dependabot, code scanning) counts every severity.
- **Published** as the Nightly watcher project's Generic package `finding-register`, one version per day (`YYYY-MM-DD`), file `finding-register.json.gz`, written with the job's own token. The JSON carries `format` and `format_version`; a change of meaning bumps the version. Its fields and rules are in the watcher's README ("Finding register").
- **Product = repository** until the inventory names products.
- **Withdrawn** also covers an installer finding that disappears from a re-scan of the same release: the image did not change, the advisory did.
- **Known limit**: an inline suppression (`nosemgrep`, a Brakeman ignore in code) removes the finding from the report, so the next release counts as its fix rather than as an accepted risk.

## Amendment 2026-12-20 (later): retired products

Decided when the first two installers were archived (private ticket 7566, spec 7564: Umbrella lost, Hooli never live; Umbrella was a mistake, see the amendment of 2026-12-21 (later)).

- **retired**: a row of a product that left the watcher's inventory (an archived repository, a customer that is no longer served). Its live rows become retired on the first run without the product, with the date; the product records when it left. Like withdrawn it is kept but left out of the Patch time; it goes live again only if the product comes back (amendment 2026-12-21, later).
- It is an added state, not a change of meaning of the existing ones, so `format_version` stays 1.

## Amendment 2026-12-21: the inventory names products per Installation

Decided with the per-Installation releases of ADR 0016 (amendment 2026-12-21, private ticket 7571).

- **Product = Installation** in an Installer with several Installations: `<repo>:<installation>`, read from that Installation's nightly job and its own releases (`<installation>-v*`). Every other repository is still one product.
- **A product that moves keeps its history.** When a customer's installer repository becomes an Installation, its rows and release history move to the new product (`previous_products` in the inventory): first detection, Patch time and occurrence are unchanged, nothing is retired. Its old releases stay in the product's history; the first release of the Installation that no longer contains a finding fixes it, as for any installer.
- The Installer's CI and the inventory must list the same Installations; the watcher reports any difference, so no Installation is re-scanned without reaching the register.

## Amendment 2026-12-21 (later): a product that comes back

Decided when the Umbrella installer turned out to be archived by mistake (private ticket 7593): the customer still runs it on premise.

- **A product listed again gets its retired rows back.** The rows retired on the day it left go live again with their first detection, so the time away counts in the Patch time: the findings were on site all along. Each row records the `absence` (from, to) and the product its `absences`. The same applies to a customer who comes back.
- Restoring happens before the day's sources are read, so a returning finding continues its row instead of starting a second occurrence. Rows retired on another day are not touched.
- An added rule on an added state: `format_version` stays 1.

## Amendment 2026-12-21 (latest): an Installation's Release reports do not count

Decided by the user for private ticket 7589: an Installation's Release now carries the Trivy scan of its images (ADR 0016, amendment of the same day). Its rows keep the installer rule: they start from the nightly re-scan and are fixed by the first newer release the nightly re-scans without them, withdrawn when gone from a re-scan of the same release. The register ignores the Trivy reports of an Installation's Release, so they neither start nor fix a row and the Patch time does not depend on them (watcher test with and without the reports). Other products' release reports keep fixing rows as before.
