# `thecore:atom` generates a minimal ATOM that follows the ATOM test standard

ADR 0006 ported `createATOM.js` faithfully. As a result, every new ATOM defaulted to the full stack: `model_driven_api` and `thecore_ui_rails_admin`, which bring Sidekiq through `thecore_backend_commons`. The VS Code extension never passed `--skip-api-admin-deps`. Those dependencies were written into both the gemspec and the `Gemfile`, and the ATOM got full CI copies with Postgres but no Redis, lint or security jobs. Decided in the wayfinder ticket [Minimal Dummy app by default in thecore:atom and the VS Code extension](https://github.com/gabrieletassoni/thecore/issues/29) (map #23). This partially supersedes ADR 0006.

**Decision**:

- **Dependencies are opt-in.** The generated gemspec depends only on `rails ">= <major>.<minor>", "< <major>.<next minor>"`, the Rails line of the ATOM CI line (`>= 8.1, < 8.2` on release/3). The upper bound stays because ATOMs commit no lockfile.
  - Thecore dependencies come only from `--with=<atom,…>`. Each one is written as `~> X.Y` of the version the host app currently resolves, and the generator rejects a name the host's bundle doesn't resolve.
  - `--skip-api-admin-deps` and the generator's hard-coded version constants (`MODEL_DRIVEN_API_REQUIREMENTS`, `THECORE_UI_RAILS_ADMIN_VERSION`) are removed.
  - Interactively, the yes/no prompt becomes "Thecore ATOMs this ATOM depends on (comma separated, empty for none)".
- **Dependencies live in the gemspec only.** The `Gemfile` holds `gemspec` plus the dev/test gems (`pg`, `minitest`, `minitest-reporters`), as the **Dummy app** definition requires.
- **Dummy app host pieces** (`Ability`, Devise's ORM hook, ApplicationCable base classes) are written only when the chosen dependencies bring Devise or CanCanCan.
- **CI comes from the ATOM CI line (ADR 0011).** The generator renders only the thin callers (`gempush.yml`, `.gitlab-ci.yml`), wired for push/PR, release and the nightly. The nightly is a `schedule:` trigger on GitHub; on GitLab it is a pipeline schedule created outside the file, by the Nightly watcher (ADR 0018). The only caller input is the publish target (`--gem-host`). **Nothing is derived into the caller**: the central jobs always start a Redis service, so the "Redis-backed tests fail, never skip" rule holds even if an ATOM later adds `thecore_backend_commons`, and they run brakeman only where `app/` exists.
- **Lint files** are written too: `.rubocop.yml` inheriting the ATOM CI line's base URL, `.rubocop` with `--ignore-parent-exclusion`, and the `.gitignore` entry for rubocop's downloaded cache. `brakeman.ignore` and `.bundler-audit.yml` are not written until a finding needs one.
- **The VS Code extension's Create ATOM command** offers a multi-select of the Thecore ATOMs the host app bundles (the base `thecore_*` / `model_driven_api` gems and the gems under `vendor/submodules/`), with nothing preselected, and passes the selection as `--with`.
- **Behaviour inventory**: the generator writes an empty `docs/BEHAVIOUR_INVENTORY.md` with its header (ADR 0013).

## Considered options

- **Keep the full stack by default with an easier opt-out**: most ATOMs would still carry Sidekiq, Devise and RailsAdmin they don't use, and every Dummy app would need Redis.
- **A fixed minimal floor** (for example `thecore_backend_commons` always): it guesses what an ATOM needs. `--with` makes that choice explicit at no extra cost.
- **Deriving `redis:` / `brakeman:` inputs at generation time**: the caller would drift silently when an ATOM's dependencies or layout change later. Deciding at run time costs a few seconds of Redis start-up per run.
- **Version constants per gem in the generator**: they go stale and only cover base gems. The host's resolved version is a floor that is known to work.

## Consequences

- ATOMs generated before this keep their full CI copies and API/Admin dependencies until they adopt the standard (the per-ATOM retrofit).
- A `--with` dependency must already be in the host app's bundle, so the dependency is added to the host first.

## Amendment (2026-12-05): no Redis on `atom-ci/v3` (thecore#43)

The central jobs of `atom-ci/v3` start **PostgreSQL only** (ADR 0011 amendment, ADR 0017): they no longer "always start a Redis service", and the "Redis-backed tests fail, never skip" reason for it is gone with Sidekiq and Redis on release/3. The map's "Redis rule" is retired. Everything else above holds: nothing is derived into the caller, brakeman runs only where `app/` exists, and the only caller input is the publish target.

## Amendment (2026-12-19): Security reports at release and nightly

At the release and nightly moments the line's security job also writes each check's result as a Security report (ADR 0016 amendment 2026-12-19); the release keeps them forever and the nightly as job artifacts for the Nightly watcher's finding register (ADR 0019). This comes from the line, so the generated callers don't change.
