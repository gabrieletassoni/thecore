# Nightly watcher: one private job keeps every nightly alive and files each red nightly in the repo's tracker

The nightly moment blocks: it runs brakeman with its EOL checks, fails on expired ignore entries, picks up new bundler-audit advisories, and runs the licence gate (ADR 0015) and the installers' re-scan of the Installation SBOM (ADR 0016). That is only useful if every nightly really runs and someone sees a red one. Today there is one nightly in the fleet (MyApp ACME). It is owned by one person, and its only signal is GitLab's failure mail. GitLab schedules are created by hand per project. On public repos, GitHub disables `schedule:` after 60 days with no commits, which most base ATOMs reach. Decided in the wayfinder ticket [Nightly pipelines: setup on every ATOM and who notices a red nightly](https://github.com/gabrieletassoni/thecore/issues/42) (map #23).

**Decision**: one **Nightly watcher** covers every nightly: ATOMs (GitHub and GitLab), host apps and installers.

- **Where it runs.** A scheduled pipeline in a private Bancolini GitLab project runs it once a day. It holds these credentials as masked variables:
  - a fine-grained GitHub PAT owned by `gabrieletassoni`, limited to the thecore_* ATOM repos, with Actions and Issues read/write only. It expires after 1 year, and the watcher warns 30 days before;
  - a GitLab group access token whose bot user is Maintainer on the SPOT, host-app and installer groups;
  - a dedicated private tracker API user.
- **Inventory.** The list of watched repos is explicit and private. It lives in the watcher's project, never on the public ATOM CI line, because it names private projects and their private tracker projects. Each entry gives the repo, its platform, the branches that have a nightly (`release/3` today, `release/4` added when it is cut) and its tracker or private tracker project. As a safety net, the watcher scans the Bancolini groups and the `gabrieletassoni` repos for callers of `atom-ci/*` and reports any that are missing from the list.
- **Keeping nightlies alive.** For each repo and branch, the watcher checks that an active schedule exists and that a nightly ran in the last 24 hours. It creates missing GitLab schedules, owned by the group-token bot so they don't depend on one person's account. It re-enables GitHub workflows that GitHub disabled for inactivity. It reports anything it can't repair.
- **Timing.** Nightlies run at 05:00 Europe/Rome, after the nightly backup window that causes registry timeouts. Each job gets one automatic retry, on infrastructure failures only (runner or system failure, registry or network timeout), never on a failing check.
- **A red nightly becomes one tracker item per repo and branch**, in that repo's tracker: a GitHub issue for thecore_* ATOMs, an private tracker task in the repo's project for SPOT ATOMs, host apps and installers.
  - The item is titled "Nightly red: `<repo>` `<branch>`", tagged `needs-triage`, assigned to the maintainer, and opened in the project's first stage.
  - Its body lists the failing jobs, each with its check and a link to the pipeline.
  - The watcher comments only when the set of failing jobs changes.
  - It closes the item with a link to the green run when the nightly passes, and reopens an item closed by hand if the nightly is still red.
- **Triage.** The maintainer (Gabriele Tassoni) owns every red nightly and can hand one item to the owner of the code that needs fixing. Targets: in the current sprint within 1 working day, then fixed or accepted with an annotated, expiring ignore entry within 5 working days. Past that, the item goes to Impediments with the reason. The release gate, which runs the same checks, is the only hard stop. No repo is frozen.
- **Watching the watcher.** The watcher's own schedule is the one owned by the maintainer's account, so GitLab's failure mail reaches him. The watcher fails its own pipeline whenever it can't check a repo.

## Considered options

- **Schedules by hand, from an adoption checklist**: nothing would notice a missing GitLab schedule or a GitHub schedule disabled after 60 days, and a dead nightly is worse than a red one because nobody sees it.
- **An idempotent setup script run once at adoption**: it creates the schedules but never repairs them.
- **The watcher as a GitHub workflow on `thecore`**: it would need Bancolini GitLab and private tracker write credentials on GitHub, which ADR 0011 already ruled out, and its own `schedule:` is subject to the 60-day rule.
- **A Claude cloud scheduled agent**: not deterministic enough for something every gate relies on.
- **Platform failure mail only**: easy to miss, no history, and no way to tell how long a repo has been red. It remains a side signal.
- **A daily digest or a chat message**: no owner per item and no record of when a red started.
- **A GitHub App instead of a PAT**: a separate identity, but more setup than one maintainer needs.
- **Freezing a repo that stays red**: it would block the hotfix that turns it green, and the release gate already stops a red ATOM from shipping.

## Consequences

- The watcher's project concentrates write access to GitHub issues and actions, GitLab schedules and private tracker. Its masked variables and the GitHub PAT's scope are the boundary.
- When the inventory's safety net reports a gap, registering the new ATOM, host app or installer is part of its adoption.
- To check during implementation, not decisions: whether a group-token bot can own pipeline schedules on GitLab CE 19.5; how to hold 05:00 Europe/Rome given that GitHub `schedule:` cron runs in UTC (use a time-zone option if GitHub offers one, otherwise accept the one-hour shift with daylight saving); and how each platform implements the single infrastructure retry.

## Amendment 2026-12-19: the watcher also builds the finding register

A nightly's outcome is no longer only red or green. Each nightly keeps its Security reports as job artifacts (ADR 0016 amendment 2026-12-19), and the installers' re-scan of the Installation SBOM produces one too. After its schedule and tracker steps, the watcher reads them, with the release Security reports and the GitHub Dependabot and code scanning alerts, and publishes the **finding register** that gives the **Patch time** (ADR 0019). The "Nightly red" item stays the signal to act; the register is the record of how long each finding stayed open. Its GitHub PAT gains read access to Dependabot and code scanning alerts for this.
