# CLAUDE.md — <!-- TODO: ATOM name -->

<!--
  TODO: One or two sentences describing what this ATOM (Rails engine) does and
  what domain it owns. See docs/GUIDE.md §1 ("Philosophy")/§4 ("ATOMs") in the
  thecore repo for the conventions this file assumes — don't restate them
  here, link to them.
-->

## Gem overview

<!-- TODO: what this ATOM is for, who consumes it, and any gems it depends on
     beyond the Thecore ecosystem base (model_driven_api, thecore_ui_rails_admin,
     etc. — see this gem's own gemspec for the authoritative dependency list). -->

## Public API / concerns provided

<!-- TODO: the models, Api::/RailsAdmin:: concerns, custom REST endpoints, and
     any other public surface this ATOM exposes to a consuming host app. See
     docs/GUIDE.md §5 in the thecore repo for the concern-naming conventions
     this file assumes — don't restate them here, link to them. -->

## Models

<!-- TODO: this ATOM's own domain models and how they relate to each other,
     and to any models it expects the host app or other ATOMs to provide.
     Nothing universal to say here — every ATOM's domain is different. -->

## Claude Code skills

Matt Pocock's skill set is installed as the `mattpocock-skills` Claude Code plugin, on each
developer's own **host** machine (outside the devcontainer):

```bash
claude plugins install mattpocock-skills
```

(official Claude Code marketplace — nothing to add first; updates arrive automatically. See
https://github.com/mattpocock/skills.) This applies whether you're working on this ATOM inside a
host app's `vendor/submodules/` (the devcontainer there bind-mounts the host's `~/.claude`
directory wholesale) or checked out on its own as a standalone repository with its own
devcontainer — the plugin mechanism is host-machine-level, not tied to any one working directory.

`ask-matt`'s own SKILL.md (inside the plugin) is the authoritative map of how the skills connect
(main flow, on-ramps, standalone).

**User-invoked only** (`disable-model-invocation: true`: Claude's Skill tool can't trigger them, so
ask the developer to type the `/skill-name` command): `ask-matt`, `grill-with-docs`, `grill-me`,
`to-spec`, `to-tickets`, `triage`, `handoff`, `improve-codebase-architecture`, `teach`,
`to-questionnaire`, `wait-what`, `implement`, `wayfinder`, `setup-matt-pocock-skills`.

**Model-invocable** (Claude invokes them directly when they fit the task): `grilling`,
`domain-modeling`, `codebase-design`, `tdd`, `prototype`, `diagnosing-bugs`, `research`,
`code-review`, `resolving-merge-conflicts`, `wizard`, `writing-for-agents`.

Thecore's own skills come from the `thecore-skills` plugin, installed on the host the same way
(`claude plugin marketplace add gabrieletassoni/thecore`, then
`claude plugin install thecore-skills@thecore`). Its `behaviour-inventory` skill drafts and confirms
this ATOM's `docs/BEHAVIOUR_INVENTORY.md` (thecore ADR 0013).

<!-- TODO: the skills that publish tickets need this ATOM's issue tracker: run
     /setup-matt-pocock-skills once to configure it (docs/agents/). -->

## Development workflow

### Required skill sequence for new features and codebase changes

**Before any new implementation request or brainstorming session**, `/ask-matt` should run first
with the request verbatim. Because `ask-matt` has `disable-model-invocation: true`, Claude cannot
invoke it automatically — it must instead prompt the developer to run `/ask-matt` themselves
before proceeding, rather than skip straight to implementation or brainstorming.

**Before writing any code**, follow the flow `/ask-matt` returns — it routes to the correct skill
sequence based on the situation.

- **Update this file** whenever you add or modify a model, concern, endpoint, or other public
  surface this ATOM exposes. Keep descriptions accurate — stale docs cause incorrect future edits.
- **Update README.md** whenever this gem's dependencies, setup steps, or consumption instructions
  change.
- **Add or update tests** for every change. New functionality must have test coverage; modified
  behaviour must have its existing tests updated to match.

## Code conventions

- Follow RuboCop. `.rubocop.yml` inherits the ATOM CI line's base
  (`https://raw.githubusercontent.com/gabrieletassoni/thecore/atom-ci/v3/ci/rubocop.yml`), then
  `.rubocop_todo.yml`, the offences frozen when the ATOM joined the line. Fix offences in the code
  you touch; the todo only ever shrinks. Run `bundle exec rubocop` before committing.
- Model concerns follow the naming pattern `Api::ModelName` and `RailsAdmin::ModelName` — see
  `docs/GUIDE.md` §1/§5 in the thecore repo for when a concern is needed at all (the default,
  concern-less case is correct for most models).
- To add a custom, non-CRUD REST action to one of this ATOM's own `Endpoints::` classes, use
  `class_eval` inside a `Rails.application.config.to_prepare` block in a dedicated
  initializer under `config/initializers/`. Do **not** use `include` with a concern module —
  `model_driven_api`'s Swagger discovery uses `instance_methods(false)`, which excludes methods
  from included modules.
- Never extend a reloadable class (`include`, `prepend`, `class_eval`) in `after_initialize`, which
  runs once: a development code reload loses the change. A concern on a model goes in the engine's
  last initializer, `initializer "<atom>.model_concerns", after:
  "thecore_backend_commons.default_modules"`, inside `app.config.to_prepare`, with a reload test
  (thecore ADR 0020; `rails thecore:check_practices` and the CI check it).
- RailsAdmin action files (`lib/root_actions`, `lib/member_actions`, `lib/collection_actions`) are
  loaded again after a development reload (thecore_ui_rails_admin UIRA-063): only `add_action`, any
  constant guarded with `unless defined?`. Other RailsAdmin configuration goes through
  `ThecoreUiRailsAdmin.configure_rails_admin { |config| ... }` in `after_initialize` (UIRA-064);
  see `docs/GUIDE.md` §4.9 in the thecore repo.

<!-- TODO: any ATOM-specific conventions. -->

## Common commands

Run from this ATOM's own gem root (its tests live at the top level, not inside `test/dummy/` —
`test/dummy/` is only the runtime fixture app the tests boot against):

```bash
bundle install

# Create this ATOM's own test database (once, or after the db volume is recreated)
bin/rails db:create

# Run this ATOM's own test suite
bin/rails test

# RuboCop
bundle exec rubocop
```

The dummy app runs on PostgreSQL. Its `config/boot.rb` keeps only the server and credentials of a
`DATABASE_URL` (the devcontainer sets one, pointing at the host app's development database) and
always uses `<this-atom-name>_<RAILS_ENV>`, so running these tests never touches development data.

If you're working on this ATOM from inside a host app (i.e. this file lives under that app's
`vendor/submodules/<this-atom-name>/`), the host app's own Thecore-aware generators can target
this ATOM directly — see that app's `CLAUDE.md` and `docs/GUIDE.md` §7 ("Command reference") in
the thecore repo, for example `rails generate model NAME --atom=<this-atom-name>` run from the
host app's root, or the same command run from inside this ATOM's own directory with no `--atom`
flag needed. These aren't available when this ATOM is checked out standalone, outside any host
app — there's no Rails process to run them against in that case.

<!-- TODO: any ATOM-specific commands (a rake task this ATOM adds, a seed
     script, etc). -->

## ATOM test standard

This ATOM follows thecore's **ATOM test standard** (thecore `GLOSSARY.md`, ADRs 0011–0020; the
adoption path is thecore `docs/GUIDE.md` §4.2.3). Its CI is the shared **ATOM CI line**
`atom-ci/v3`: the thin callers here (`.github/workflows/gempush.yml` or `.gitlab-ci.yml`) only
reference it, so CI changes are made on the line, never in this repository. The line's
[README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md) is the reference
for its jobs and file formats.

- **Jobs**: lint, test (this suite in the **Dummy app** `test/dummy` on PostgreSQL, SimpleCov line
  + branch coverage), sbom (gem SBOM, CycloneDX 1.7), security (brakeman where `app/` exists,
  bundler-audit), licences (the Licence policy on the SBOM), and publish at release.
- **Moments**: push/PR; release (a push to `release/3` with a new version), which publishes only
  when every job is green; nightly at 05:00 Europe/Rome, with dependencies resolved fresh
  (`Gemfile.lock` stays untracked) and every security check blocking. The **Nightly watcher**
  files a red nightly as a "Nightly red" item in this repository's tracker.
- **Dummy app**: declares only this ATOM, so every gem the shipped code uses belongs in the
  gemspec; the `Gemfile` holds `gemspec` plus development and test gems only. Minitest only, no
  Redis, no skipped tests.
- **Files this repository owns** (each read by a line job):
  - `.coverage-floor.yml`: `line:` / `branch:` percentages; the test job fails below them. Raise
    it by hand after new tests land; it never goes down.
  - `config/brakeman.ignore`: every entry with a `note`.
  - `.bundler-audit.yml`: one entry per line,
    `- <advisory id> # expires YYYY-MM-DD: <why it is accepted>`; an expired entry fails the
    nightly.
  - `.licence-exceptions.yml`: `exceptions:` of `gem:` + `note:` (why, and how it goes away).
  - The licence gate is report-only until the caller sets `licence-gate: blocking` (GitHub) or
    `ATOM_CI_LICENCE_GATE: blocking` (GitLab), once this ATOM's licence issues are closed.

A finding is fixed in the code or the dependency; an ignore or exception entry is the accepted
exception, with its note.

## Behaviour inventory

`docs/BEHAVIOUR_INVENTORY.md` is this ATOM's confirmed functional description: tests come from it,
never from reading the code (thecore ADR 0013). Draft and confirm it with the `/behaviour-inventory`
skill (see "Claude Code skills").

- Entries are grouped by seam (endpoint, public method or module, job, rake task, initializer or
  hook). Each is one observable behaviour as given / when / then with literal values, and has an
  id (ATOM prefix plus a number, never reused), a risk class (`security`, `data integrity`,
  `host contract`, `external integrations` are critical; `other`), a status and, once covered, the
  test file.
- Status `proposed` is the agent's draft; only the maintainer, in a live session and one seam at a
  time, turns it `confirmed`. `disputed` means the code differs from the intent: the entry states
  both and links a bug ticket in this repository's tracker, with no skipped or red test; the fix
  starts with `/tdd` from the entry.
- Only `confirmed` entries drive `/tdd`. Each seam with uncovered critical `confirmed` entries is
  one ticket; uncovered non-critical entries stay in the inventory as backlog.
- New behaviour: write its entries first, `confirmed` from the ticket's acceptance criteria with
  the ticket linked, then the tests and the code, all in one commit.

## Coding standards (checked at `/code-review`)

Judgement rules the reviewer applies to every diff, on top of RuboCop and the CI jobs:

- **Inventory, tests and code move together.** A diff that changes observable behaviour at a seam
  changes its Behaviour inventory entry, the tests named after that entry and the code in the
  same commit. A deleted behaviour deletes its entry in that commit; a new one adds a `confirmed`
  entry linking its ticket.
- **Test names start with the entry id.** A test covering an inventory entry is named
  `test "<ID> <what it checks>"` (`test "SET-012 unassigned Manutentore gets 403"`), and its
  expected values are the literals in the entry, never recomputed by calling the code under test.
  Tests covering no entry are allowed.
- **Code only for gems in the dependency closure.** The ATOM contains no code for a gem, ATOM or
  host class outside its gemspec's dependency closure. Every guard on such a constant (an
  **Optional integration**: `defined?(X)`, `const_defined?`, `safe_constantize`, `rescue NameError`) is one of thecore
  ADR 0014's kinds: **A** downstream gem, so the code moves to the ATOM that depends on both
  sides; **B** downstream ATOM, so this ATOM exposes an extension point with a default and the
  other side fills it; **C** host constant, a host contract stubbed in `test/dummy/app/models`,
  with both the present and absent cases as entries; **D** dead branch, deleted. Rails framework
  probes (`defined?(Rails::Server)`) are not integrations.

## Publishing

This ATOM is a gem. A host app consumes it from a gem server, with this repository cloned in the
host's `vendor/submodules/<name>` only to edit it. The repository's branch is `release/3`: it is
the only branch that publishes, so work on another branch and merge into `release/3` to release.

1. Edit and test here.
2. Bump `lib/<name>/version.rb` and push to `release/3`. The ATOM CI line publishes the new
   version once every job is green, then tags it and creates its release (GitHub or GitLab) with
   the SBOM and the JUnit report; a push that doesn't change the version publishes nothing. The gem SBOM goes with it: a missing or mismatched SBOM blocks the
   release.
3. Wait until the new version is on the gem server.
4. In the host app: `bundle update <name> --conservative`, then commit the new `Gemfile.lock`
   together with the moved submodule pointer.

Where it publishes depends on where the repository lives, and the gemspec's `allowed_push_host`
must name that same server (`gem push` refuses any other):

- **RubyGems.org** (the Thecore base gems, hosted on GitHub): `.github/workflows/gempush.yml`
  passes `publish-target: rubygems` and the `RUBYGEMS_AUTH_TOKEN` repository secret to the line;
  the SBOM is attached to the GitHub release. `allowed_push_host` is `https://rubygems.org`.
- **A private gem server** (gems hosted on a GitLab instance): `.gitlab-ci.yml` sets
  `ATOM_CI_PUBLISH_TARGET` to the server's URL; the line's `atom-ci-publish` runs when
  `lib/*/version.rb` changes on `release/3`, with the credentials in the
  `BANCOLINI_WRITABLE_GEMS_CREDENTIALS` CI/CD variable, and stores the SBOM, its `.sha256` and the
  JUnit report in the project's Generic package registry; `atom-ci-release` then creates the GitLab
  Release `<version>` (and its tag) linking them, like the GitHub release. `allowed_push_host` is that server's URL, and the host app declares the
  gem inside its `source "https://<server>/" do ... end` block.

To move an ATOM to another gem server, change `allowed_push_host` and the caller's publish target
together.

## Security scanning

The line's security job runs brakeman at every moment and bundler-audit (blocking at release and
nightly) on a freshly resolved `Gemfile.lock`; accepted findings go in the ignore files listed under
"ATOM test standard". Report-only, never blocking: CodeQL default setup on GitHub (a repository
setting, with Dependabot alerts and secret scanning with push protection), GitLab SAST and Secret
Detection with `atom-ci-security-summary` on GitLab, all provided by the line.

When a finding needs work, open an issue in this repository's tracker.

## External integration

<!-- TODO: describe any external integration this ATOM owns (a third-party
     API, an external data source). Nothing universal to say here — most
     ATOMs have none at all. -->
