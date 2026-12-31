# thecore framework

The scaffolding/convention framework for Rails apps built on thecore: a host app plus modular Rails engines (**ATOMs**, see `docs/GUIDE.md §4.1`) tied together by shared conventions, generators, and gem-level defaults.

## Language

**ATOM CI line**:
The single source, per Thecore major (`atom-ci/v3` for release/3), of everything ATOMs share in CI: the job definitions for each platform, the service and tool versions, and the lint base. ATOMs and host apps consume it by reference and never copy it. See ADR 0011.
_Avoid_: CI template, shared pipeline, CI repo

**ATOM test standard**:
The single set of rules every ATOM's test suite and CI follow: tests run against its Dummy app on the same database and service versions as the host apps, and CI runs functional, lint, security and licence checks at the agreed moments. Applies both to existing ATOMs and to every ATOM the generators scaffold.
_Avoid_: testing guidelines, test policy, CI template

**Behaviour inventory**:
The single per-ATOM list of its observable behaviours at its public seams, each with its risk class and whether a test in the Dummy app covers it; it is both the confirmed functional description tests are derived from and the backlog of missing tests.
_Avoid_: risk audit, test plan, functional spec

**Cold-start update**:
The only way a customer installation is updated: every service is stopped, the new version is deployed and everything starts again, so nothing of the old version runs alongside the new one. Whatever was pending or scheduled before the stop must still be there, and behave the same, after the start. See ADR 0017.
_Avoid_: hot update, rolling update, live migration

**CRA team**:
The ordered group of people accountable for Cyber Resilience Act compliance, a head followed by deputies, reachable at one mailing list that its administrator keeps current; the maintainer who owns red nightlies is always one of its members. See ADR 0018.
_Avoid_: owners, watchers, maintainers, security team

**Default module**:
A gem-owned module carrying an `ApplicationRecord.subclass`'s default behavior (e.g. default `Api::` serialization shape, default `RailsAdmin::` navigation config), generically `include`d into every subclass at boot rather than requiring a per-model generated concern file. Only models needing genuine customization get a hand-maintained concern on top. See ADR 0001.
_Avoid_: base concern, shared concern, ApplicationRecord mixin

**Dummy app**:
The minimal host app inside an ATOM's repository (`test/dummy`) against which that ATOM's test suite runs; it declares only that ATOM as an explicit dependency, so every other gem reaches it through the ATOM's own gemspec.
_Avoid_: test app, test host, sandbox app

**Finding register**:
The record of every vulnerability our checks have found, one entry per product, advisory and package: when it was first detected, how severe it is, whether it is open, accepted until a date, or fixed, and in which release it was fixed. It is built from the Security reports and the platform alerts, and it is where the Patch time is read.
_Avoid_: vulnerability list, CVE tracker, findings spreadsheet

**Generator hook**:
The `config.app_generators.orm :thecore` mechanism a gem's Railtie registers so that Rails' own `rails generate model`/`rails generate migration` commands transparently run thecore's scaffolding — no new command name for developers to learn. Distinct from a *new* `thecore:*`-namespaced generator (used only where Rails has no native command to override, e.g. ATOM or Action scaffolding). See ADR 0002.
_Avoid_: generator override, ORM hook (ambiguous with Rails' own `--orm` flag)

**Generator context**:
Whether a generator invocation is scoped to the host app or to a specific ATOM, given by `--atom=NAME` (an ATOM of the Thecore Workspace's `atoms/`, or its worktree in `worktrees/`), otherwise detected from the invoking terminal's working directory. Determines where generated files (models, migrations, concerns) land.
_Avoid_: workspace context (that's the extension's own internal term), invocation mode

**Installation SBOM**:
The inventory of one release of an installation: every image it runs, first-party or third-party, identified by digest and pointing at that image's own inventory. It is the record checked night after night for new vulnerabilities in software already shipped. See ADR 0016.
_Avoid_: aggregated SBOM, deployment SBOM, merged SBOM

**Inverse-association wiring**:
The migration generator's detection of a `references` column and automatic authoring of the inverse `has_many`/`has_one` on the target model, written into that model's per-target-model concern rather than editing the target model file directly. Rails' own migration generator only ever wires the owning (`belongs_to`) side; this fills the other half. See ADR 0003.
_Avoid_: reverse association, back-reference, auto-association

**Licence clarification**:
A recorded correction stating which recognised licence a dependency actually grants when its own declaration is missing or uses a non-standard name, backed by a link to the upstream licence text. It corrects a fact and waives nothing. See ADR 0015.
_Avoid_: licence override, licence mapping, whitelist entry

**Licence exception**:
A repository's explicit admission of one dependency whose licence the Licence policy does not allow, always with a note saying why and how it will be removed. Strong copyleft is never excepted. See ADR 0015.
_Avoid_: licence waiver, ignore entry, approval

**Licence policy**:
The rule that every runtime dependency of an ATOM, host app or frontend carries a permissive licence, including first-party code under its own declared licence, so an undeclared licence fails. Dependencies used only in development or tests and OS packages in images are inventoried but not held to it. See ADR 0015.
_Avoid_: licence compliance, licence scan, OSS policy

**Nightly watcher**:
The single daily check that makes sure every ATOM, host app and installer actually runs its nightly, revives any nightly that has stopped, and turns each red nightly into one tracked item for its maintainer, followed by the **CRA team**, open until the nightly is green again. See ADR 0018.
_Avoid_: nightly monitor, CI bot, schedule checker

**Optional integration**:
Behaviour of an ATOM that runs only when a gem, ATOM or host class outside its dependency closure is loaded. The ATOM test standard admits it only as an extension point the other side fills, or as a host contract. See ADR 0014.
_Avoid_: soft dependency, plugin hook, conditional feature

**Patch time**:
For one vulnerability in one product, the time from the day our own checks first detect it (nightly, platform alert, image scan) to the publication of the first release of that product whose Security report no longer contains it. Measured per product and per severity; an expiring ignore does not end it, only a release does.
_Avoid_: fix time, MTTR, time to remediate

**Promotion**:
The act of a Maintainer that turns the release candidate the testers accepted into the stable version, with the very image they tried and its Release evidence. See ADR 0021.
_Avoid_: publishing, releasing by tag, rebuild

**Release candidate** (rc):
A version of a host app offered to the testers, named by its tag `X.Y.Z-rc.N`. It reaches the test server only, never a customer. See ADR 0021.
_Avoid_: beta, pre-release, test version

**Release evidence**:
The SBOMs, test reports and Security reports produced with a release candidate and kept forever with the stable version it becomes. See ADR 0021.
_Avoid_: release artifacts, CI reports

**Security report**:
The result of one security check (dependency audit, static analysis, secret detection, licence check, image scan), in the tool's own format. A released version's Security reports are kept forever with its SBOM and linked from its release; a nightly's are kept as job artifacts, the day's findings that feed the Finding register.
_Avoid_: scan log, audit output, scan artifact

**Testers' OK**:
The testers' written acceptance, on the release's ticket, of one exact release candidate. An OK for `rc.1` says nothing about `rc.2`. See ADR 0021.
_Avoid_: approval, sign-off, green light

**thecore_generators**:
The dedicated gem hosting all of thecore's Rails-native scaffolding: the generator hook for Model/Migration, the inverse-association wiring, the `thecore:check_practices` rake task (JSON output, `--fix` flag — see ADR 0004), the Root/Member/Collection Action generators, the ATOM generator (`thecore:atom`, also the `thecore-atom` executable) and the App template (invoked via `rails new -m`, not a generator). The Workspace's `add-app --new` and `add-atom --new` run the last two. See ADR 0002, 0005 and 0006.
_Avoid_: thecore generator, scaffolding gem

**Violation** (as checked by `thecore:check_practices`):
A single non-conformance the rake task detects and reports as one structured entry (`file`, `line`, `message`, `severity`, `fixable`) — the Ruby-side counterpart to `thecore_code_extension`'s own `Violation` (its own GLOSSARY.md), which now renders these as VS Code diagnostics instead of detecting them itself. A model with no `Api::`/`RailsAdmin::` concern file is never a Violation on its own (see ADR 0001's default module) — only an `include` pointing at a missing concern, or a concern file missing its required marker, is. See ADR 0004.
_Avoid_: audit finding, practices error, lint issue
