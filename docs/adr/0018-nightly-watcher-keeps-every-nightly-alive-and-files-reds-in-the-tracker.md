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

## Amendment 2026-12-19: the CRA team, not one person, receives the watcher's signals

The decision tied every signal to one maintainer: the watcher's own schedule was owned by their account so that GitLab's failure mail reached them, and every "Nightly red" item was assigned to them. If that person leaves, their account is blocked, GitLab deactivates the schedules they own without telling anyone, and the watcher stops without a single mail. The owner of each signal is now the **CRA team**: the ordered group of people accountable for CRA compliance, reached at one mailing list that its administrator keeps current. Joining or leaving the team is joining or leaving the list; nothing in the watcher changes.

- **One address.** Every signal the watcher sends goes to the CRA team's mailing list. The list accepts mail from outside its domain, because GitLab and private tracker send it.
- **GitLab mail.** The watcher's project sends its failed pipelines to the list through GitLab's pipeline status emails, for broken pipelines only. The watched repos' nightlies send no mail: their signal stays the "Nightly red" item.
- **The watcher depends on no person.** Its schedule is owned by the bot of a project access token of the watcher's project, created only for that. The token's value is stored nowhere; its expiry date is, so the watcher checks it like its other credentials. It is renewed by rotating it, which keeps the same bot and so the schedule.
- **What fails the watcher.** Besides a repo it can't check, the watcher fails its pipeline, and so mails the list, when a credential (the schedule bot's included) expires within 30 days, when the configured maintainer is no longer an active user, and when something can't be repaired. A schedule at another time stays a warning.
- **"Nightly red" items.** Each is still assigned to one person, the maintainer on duty, always a member of the CRA team, so the item has an owner. The list follows every private tracker item, so each opening, comment and closing reaches the whole team. Who is on duty, the order of succession, and the steps when a member leaves live in the watcher's private README, with the list's address.
- **Watching the watcher.** The original section said the watcher's schedule is the maintainer's, so that their mail is the signal. That is replaced by the points above: the bot owns the schedule and the list gets the mail. A dead schedule is still caught only through its owner; with a bot as owner, that means through the bot's expiry, which fails the watcher for 30 days before.
- **Out of scope.** The base ATOMs and the watcher's GitHub token belong to the maintainer's personal GitHub account; where they move is a governance decision taken separately. The Google Chat space that already receives the watcher's pipelines through an inherited integration remains a side signal, like platform mail before it.

## Amendment 2026-12-23: a repo can have its own assignee

A "Nightly red" item goes to the person who can fix it. An inventory entry can name its own private tracker assignee, and the watcher gives the repo's new items to them instead of the maintainer on duty. The frontends use it, with the main developer of each. The maintainer stays the owner of every other repo's reds, and the CRA team's list follows every private tracker item as before. A reopened item keeps whoever has it, since it may have been handed over by hand.

An assignee who is no longer an active user fails the watcher, like the maintainer, so the reds of a repo never go to someone who left. Who the assignees are is in the watcher's private inventory.
