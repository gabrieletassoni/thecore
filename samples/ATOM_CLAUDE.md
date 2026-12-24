# CLAUDE.md — <!-- TODO: ATOM name -->

<!-- TODO: one or two sentences: what this ATOM (a Rails engine, a gem) does and what domain it owns. -->

A Thecore ATOM on the release line `release/3`. The working rules (branching, releases, security, CI,
commits) are the Workspace's: its `CLAUDE.md` and the
[rule pages](https://github.com/gabrieletassoni/thecore_devcontainer/tree/release/3/workspace-guide/rules)
it imports. This file says only what this repo is, its commands and its peculiarities.

## Commands

Run from this folder, `atoms/<this-atom-name>` in the Workspace:

```bash
bundle install
(cd test/dummy && bin/rails db:prepare)     # once: <this-atom-name>_dev and _test, on the PG* server
bundle exec rake test
rubocop                                     # the line's cops (.rubocop.yml): the installed gem, not in this bundle
```

Every runtime dependency, Rails included, is in the gemspec, an ATOM dependency as `"~> X.Y"`; the
Gemfile holds only `gemspec` and dev/test gems. Never set `DATABASE_URL`: it would win over the
database names above.

Models, migrations and RailsAdmin actions are generated from a host app of the Workspace:
`bin/rails generate model NAME --atom=<this-atom-name>` in `apps/<app>`
([GUIDE.md §4](https://github.com/gabrieletassoni/thecore/blob/master/docs/GUIDE.md)).

## Conventions

- A model works in the API and in the admin UI without concerns. `Api::<Model>` and
  `RailsAdmin::<Model>` are only for what differs from the defaults (GUIDE.md §5).
- A custom REST action is added to the `Endpoints::<Model>` class with `class_eval` inside
  `to_prepare`, never with `include`. Never extend a reloadable class in `after_initialize`
  (thecore ADR 0020; the practices job checks it).
- `docs/BEHAVIOUR_INVENTORY.md` is this ATOM's confirmed functional description (thecore ADR 0013):
  behaviour, its entry and its tests change in the same commit. The `/behaviour-inventory` skill of
  the `thecore-skills` plugin drafts and confirms the entries.
- No code for a gem outside the gemspec's dependencies (thecore ADR 0014).

## CI and publishing

The CI file is a thin caller of the ATOM CI line `atom-ci/v3`: lint, tests with the coverage floor in
`.coverage-floor.yml` (raised by hand, never lowered), SBOM, security, practices, pins and the licence
gate. The line's [README](https://github.com/gabrieletassoni/thecore/blob/atom-ci/v3/README.md) says
what each job checks and which file accepts an exception. Accept one only with its reason, and fix the
code or the dependency instead whenever you can.

To release, merge the version bump of `lib/<this-atom-name>/version.rb` into `release/3`: the gem is
published to the gemspec's `allowed_push_host` only when every job is green.

## Peculiarities

<!-- TODO: what an agent can't guess from the code. -->
