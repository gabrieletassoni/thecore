# Per-ATOM gap inventory against the ATOM test standard

Research for [#34](https://github.com/gabrieletassoni/thecore/issues/34) (map [#23](https://github.com/gabrieletassoni/thecore/issues/23)). Facts only, no decisions. State as of 2026-11-30.

The target is the **ATOM test standard** (`GLOSSARY.md`), ADR 0011 (ATOM CI line, thin callers), ADR 0012 (minimal ATOM: gemspec `rails >= 8.1, < 8.2`, Gemfile = `gemspec` + `pg`, `minitest`, `minitest-reporters`; Redis always in central jobs; brakeman only with `app/`), ADR 0013 (`docs/BEHAVIOUR_INVENTORY.md`), and the map's "Settled while charting" and "Decisions so far" (minitest only, rubocop with the host's cops, SimpleCov line+branch with a floor, bundler-audit + brakeman blocking, push/PR + release + nightly moments, Rails 8.1 only in CI).

## How this was gathered

- The 14 local checkouts under `vendor/submodules/` of the MyApp ACME backend were all on `release/3` and level with `origin/release/3` after `git fetch` (`thecore_ui_commons` had one local commit, `d462a58`, that reached `origin` during the research; the row reflects it). Nothing was changed in them.
- ATOMs without a local checkout were read through the GitHub API (`gh api repos/.../git/trees`, `contents`) and the Bancolini GitLab API (`glab api --hostname devops.bancolini.com`, read only) at `release/3`.
- Test counts are rough: files matching `*_test.rb` / `*_spec.rb` outside `test/dummy`, and lines starting with `test `, `def test_`, `it ` (Minitest/RSpec cases).
- brakeman 8.1.1 was run locally (`brakeman -q --force --no-exit-on-warn [-i config/brakeman.ignore] <atom>`, JSON to a scratch dir). bundler-audit was run on each checkout's **untracked local** `Gemfile.lock` (no ATOM commits one), so its result reflects that local resolution, not what CI would resolve.
- No VPN interference: `devops.bancolini.com` and its API answered throughout.

## Inventory: the 14 ATOMs in the ticket

Legend for **CI generation**:
- **GH-old-24**: 24-line `gempush.yml`, publish only, on push to `release/3`.
- **GH-old-56**: 56-line `gempush.yml`, version-tag check + tag + publish, no tests.
- **GH-test**: 143–154-line "Test and publish" `gempush.yml` (private ticket 6088): `test` job on PostgreSQL 15 on push/PR **to `release/3` only**, `publish` `needs: test`, JUnit attached to the GitHub release. No `schedule:`.
- **GL-build**: 21-line `.gitlab-ci.yml`, `build_gem` only when `lib/*/version.rb` changes, no tests. **GL-build+SAST**: same plus report-only SAST/Secret Detection and `security-summary` (allow_failure).
- **GL-test**: `test_gem` (PostgreSQL 15, every branch push) gating `build_gem`, plus the report-only SAST/Secret Detection block.

None of the 14 has an ADR 0011 thin caller, a nightly (no `schedule:` in any workflow; 0 pipeline schedules on the four GitLab projects), bundler-audit or brakeman in CI, SimpleCov collection in CI, or a committed `docs/BEHAVIOUR_INVENTORY.md`. Every ATOM leaves `Gemfile.lock` untracked (matches the standard).

| ATOM (version) | Dummy app | DB | Gemfile beyond `gemspec` + `pg`/`minitest`/`minitest-reporters` | Tests: framework, ~count, CI runs them? seams | Rails: gemspec / test Gemfile pin | CI generation, what it runs, last run on `release/3` | Sidekiq in closure ⇒ Redis | Linter | `app/` | brakeman / bundler-audit (local) | SimpleCov |
|---|---|---|---|---|---|---|---|---|---|---|---|
| **model_driven_api** (3.20.0, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `railties` line pin; duplicates of gemspec deps (`thecore_settings`, `thecore_auth_commons`, `simple_command`, `ransack`, `rack-cors`, `deep_merge`, `jsonapi-serializer`, `pagy`); `standard`; test: `rspec-rails`, `factory_bot_rails`, `rspec_junit_formatter`, `actionmailer`. gemspec also has dev deps `rspec-rails`, `factory_bot_rails` | **RSpec** in `spec/` (29 files, ~258 examples); `test/` has only the dummy app. CI runs `bundle exec rspec`. Seams: request specs `/api/v2`, `/api/v3`, initializers, lib (`Api::*`, concerns) | none / `RAILS_LINE` (8.1 default, 7.2 via `RAILS_VERSION=7.2`); CI sets nothing ⇒ 8.1 | GH-test + `standardrb` lint step; 2026-11-26 success | yes (`thecore_backend_commons` → `thecore_background_jobs` → `sidekiq`); CI has **no** Redis | **standardrb** (`.standard.yml`, `.standard_todo.yml`), runs in CI | yes (commands, controllers, models) | brakeman 0 (1 ignored, `config/brakeman.ignore`); audit clean (Rails 8.1.4.1). CodeQL open: 4 `rb/csrf-protection-not-enabled`, 1 `actions/missing-workflow-permissions` | no |
| **myapp** (3.30.0, GitLab) | `test/dummy`, usable (CI green) | PostgreSQL | `railties` line pin; `source gems.bancolini.com` block (`thecore_example_items_importer`, dup of gemspec); `puma`, `sprockets-rails`; `model_driven_api ~> 3.13 >= 3.13.2`, `thecore_ui_rails_admin ~> 3.2` (reach it transitively, pinned here for floors); `rubocop`, `rubocop-rails` | Minitest (47 files, ~480 cases), CI runs `rake test`. Seams: 33 model files, endpoint concerns (custom actions), lib, jobs, migrations, 1 integration | none / `RAILS_LINE` ⇒ 8.1 in CI | GL-test + `bundle exec rubocop` in `test_gem`; 2026-11-26 success | yes; CI has **no** Redis | **rubocop** + rubocop-rails, own `.rubocop.yml` (host cops copied, not inherited by URL), `.rubocop` with `--ignore-parent-exclusion`, dated `.rubocop_todo.yml`; runs in CI | yes (assets, controllers, helpers, jobs, lib, mailers, models, views) | brakeman **7 SQL Injection** (no ignore file); audit clean (8.1.4.1). GitLab SAST report-only | no |
| **thecore_auth_commons** (3.8.2, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `railties ~> 7.2.4`; dups `devise`, `cancancan`, `kaminari`, `activerecord-nulldb-adapter`. gemspec dev deps: `simplecov`, `database_cleaner`, `factory_bot`, `rubocop`, `rubocop-rspec`, `actionmailer`, `activestorage` | Minitest (12 files, ~48), CI runs `bin/test`. Seams: LDAP server model + test connection, login-failure throttle, locked user web login, seeds, route/warden load order, eager load | none / **7.2.4 fixed** | GH-test; 2026-11-26 success | **no** (deps: devise, omniauth, cancancan, `thecore_settings`) | none configured (rubocop only as unused dev dep) | yes (controllers, jobs, models, services) | brakeman 1: Rails 7.2.4 EOL (`Gemfile`); audit: actionpack, actionview, activestorage, activesupport advisories (7.2.4). CodeQL: 2 `rb/clear-text-storage-sensitive-data`, 2 csrf, 1 workflow-permissions | `simplecov` declared in gemspec, never started |
| **thecore_backend_commons** (3.14.0, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `rails` line pin; dup `web-push` | Minitest (15 files, ~98), CI runs `bin/test`. Seams: ApplicationCable channels, Sidekiq server boot initializer, jobs, models, services, lib | none / `RAILS_LINE` ⇒ 8.1 | GH-test + **`redis:7-bookworm` service**, `REDIS_URL` db 15; 2026-11-30 success | yes (direct: `thecore_background_jobs`) | none | yes (channels, jobs, mailers, models) | brakeman 0; audit clean (8.1.4.1). CodeQL: 1 csrf, 1 workflow-permissions | no |
| **thecore_background_jobs** (3.0.12, GitHub) | `test/dummy` present (config only, no `db/`); **not run in CI** | **SQLite** (`sqlite3` adapter) | `sqlite3` | Minitest (2 files, 5 cases: version + settings concern callback), **CI does not run them** | none / none (resolver picks) | **GH-old-56**; 2026-11-26 success (publish only) | yes (direct: `sidekiq ~> 7.0`, `sidekiq-scheduler`, `sidekiq-failures`, `redis-namespace`) | none | yes (workers) | brakeman 0; no local lock (audit not run). CodeQL: 1 csrf, 1 workflow-permissions | no |
| **thecore_download_documents** (3.0.5, GitHub) | `test/dummy` present (no `db/`, no `storage/`); **not run in CI** | PostgreSQL | `json < 3.0`, `pg`, `minitest < 6` | Minitest (2 files, 2 cases: dummy boot smoke, module truth), **CI does not run them** | none / none (local lock resolved 7.2.3) | **GH-old-56**; last push run 2026-10-28 success | yes (via `thecore_ui_commons`/`thecore_ui_rails_admin`) | none | **no** (`lib/` only) | brakeman 1: Rails 7.2.3 EOL (stale local lock, 2026-09-24); audit on that lock: 17 gems incl. devise, nokogiri, rack. CodeQL: 1 workflow-permissions | no |
| **thecore_generators** (3.17.1, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `rails` line pin; `model_driven_api ~> 3.13 >= 3.13.2`, `thecore_ui_rails_admin ~> 3.8` (not in gemspec: needed by the generator tests) | Minitest (16 files, ~103), CI runs `rake test`. Seams: `thecore:*` generators, app template, rake tasks | **`railties >= 7.2, < 8.2`** (the only gemspec declaring Rails); `RAILS_LINE` ⇒ 8.1 | GH-test (`rake test`); 2026-11-25 success | runtime no (railties only); test bundle yes via the Gemfile's `model_driven_api`/`thecore_ui_rails_admin` | none | **no** | brakeman 0 (no `app/`); audit clean. CodeQL: 1 csrf, 1 workflow-permissions | no |
| **thecore_settings** (3.1.0, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `rails ~> 7.2` | Minitest in `test/` (2 files, ~16: settings, Secret settings), CI runs `rake test`; **legacy RSpec `spec/`** (13 files, ~67: carrierwave, paperclip, shrine, types…) **not run** | none / **`~> 7.2` fixed** (local lock 7.2.4) | GH-test (`rake test`); 2026-11-25 success | **no** | none | yes (models, views) | brakeman 1: Rails 7.2.4 EOL; audit: actionmailbox, actionpack, actionview, activestorage, activesupport. CodeQL: 1 workflow-permissions | only in legacy `spec/spec_helper.rb` (`SimpleCov.start`), never run |
| **thecore-example-items-common** (3.1.4, GitLab) | `test/dummy` is an **empty directory**: not usable | **SQLite** (`sqlite3` in Gemfile) | `sqlite3` | Minitest (2 files, 1 case: module truth + navigation stub), **CI does not run them** (and could not boot) | none / none | **GL-build+SAST** (56 lines); 2026-10-28 success | yes (via `thecore_example_overrides`) | none | yes (models) | brakeman 0; no local lock | no |
| **thecore-example-items-importer** (3.1.7, GitLab) | `test/dummy` **empty directory**: not usable | **SQLite** | `sqlite3`; **`thecore_example_items_common, path: "../thecore_example_items_common"`** (wrong: the checkout is `thecore-example-items-common`, and the dep belongs only in the gemspec) | Minitest (2 files, 1 case: test named `thecore_labs_items_importer_xls_test.rb`, truth stub), **CI does not run them** | none / none | **GL-build+SAST** (56 lines); 2026-10-28 success | yes | none | yes (assets, models, views, workers) | brakeman 0; no local lock | no |
| **thecore-example-overrides** (3.7.1, GitLab) | `test/dummy`, usable (CI green) | PostgreSQL | `railties ~> 7.2.4` | Minitest (4 files, ~18: machine-to-machine token auth, token log filter, truth), CI runs `rake test` | none / **7.2.4 fixed** | **GL-test** (97 lines); 2026-11-26 success | yes (`thecore_ui_rails_admin`, `model_driven_api`) ; CI has **no** Redis | none | yes (assets, commands, views) | brakeman 1: Rails 7.2.4 EOL; audit: actionmailbox, actionpack, actionview, activestorage, activesupport. GitLab SAST report-only | no |
| **thecore_tcp_debug** (3.0.10, GitHub) | **none** (no `test/`) | n/a | nothing beyond `gemspec` | **no tests** | none / none | **GH-old-24**; last push run 2026-10-28 **failure** (`gem push`: "Access Denied", RubyGems token); 3.0.10 is nevertheless the latest on RubyGems | yes (`thecore_ui_rails_admin`) | none | yes (assets, views) | brakeman 0; no local lock. CodeQL: 1 workflow-permissions | no |
| **thecore_ui_commons** (3.5.1, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `rails` line pin; `sprockets-rails`, `sassc-rails` | Minitest (5 files, ~18: CSRF null session, OmniAuth CSRF, locked user sign-in, Swagger), CI runs `bin/test` | none / `RAILS_LINE` ⇒ 8.1 | GH-test; run for `d462a58` in progress at writing, previous 2026-11-26 success | yes (`thecore_backend_commons`); CI has **no** Redis | none | yes (assets, controllers, helpers, views) | brakeman 0 (1 ignored); audit clean (8.1.4.1). CodeQL: 2 `js/functionality-from-untrusted-source`, 1 csrf, 1 workflow-permissions | no |
| **thecore_ui_rails_admin** (3.8.11, GitHub) | `test/dummy`, usable (CI green) | PostgreSQL | `railties ~> 7.2.4` | Minitest (7 files, ~28: access denied, CSRF, save filters, change password, test LDAP server, user preference JSON) , CI runs `bin/test` | none / **7.2.4 fixed** | GH-test; 2026-11-25 success | yes; CI has **no** Redis | none | yes (assets, models, views) | brakeman 1: Rails 7.2.4 EOL (1 ignored); audit: actionmailbox, actionpack, actionview, activestorage, activesupport. CodeQL: 2 csrf, 1 workflow-permissions | no |

Cross-cutting facts from the table:

- **Gemspec Rails requirement**: only `thecore_generators` declares one (`railties >= 7.2, < 8.2`). The other 13 declare **no** `rails`/`railties` dependency at all; Rails reaches them through devise, rails_admin, etc. There is no `>= 7.2` floor to "move off" in them: the ADR 0012 `>= 8.1, < 8.2` line would be a new dependency.
- **Rails in the test bundle**: 5 ATOMs default to 8.1 via the `RAILS_LINE` switch (model_driven_api, myapp, backend_commons, generators, ui_commons); 4 are fixed on 7.2 (auth_commons, settings, spot-overrides, ui_rails_admin); 5 have no pin (background_jobs, download_documents, items-common, items-importer, tcp_debug).
- **Redis**: 13 of 14 have Sidekiq in their runtime closure (all but `thecore_auth_commons` and `thecore_settings`; `thecore_generators` only in its test bundle). Only `thecore_backend_commons` CI starts Redis, and its Redis-backed tests **skip** when Redis is unreachable (`test/initializers/sidekiq_server_boot_test.rb:71`, `skip "no Redis at ..."`), the opposite of the "fail, never skip" rule.
- **CI moments**: GitHub GH-test runs on push/PR **to `release/3` only**, not on any branch; GitLab GL-test runs on every branch push. No ATOM has a nightly. No ATOM CI runs bundler-audit or brakeman; GitHub repos have CodeQL default setup (findings never block), GitLab SPOT repos have report-only SAST/Secret Detection.
- **Publishing without tests**: background_jobs, download_documents, tcp_debug (GitHub) and items-common, items-importer (GitLab) publish with no test job.
- **brakeman EOL**: every ATOM whose bundle resolves Rails 7.2 gets brakeman's "Support for Rails 7.2.x ended on 2026-08-09" warning, and bundler-audit flags Rails 7.2.4 framework gems. Under the decided gates (brakeman blocking from push/PR with EOL checks nightly; bundler-audit at release + nightly) those 7.2-pinned ATOMs would be red as they are.
- **Behaviour inventory**: none committed anywhere. (An untracked `docs/BEHAVIOUR_INVENTORY.md` draft appeared in the local `thecore_settings` checkout during this research; it is not on the remote.)

## Other ATOMs found without a local checkout

### Base ATOMs on GitHub (`gabrieletassoni/*`, branch `release/3`)

| ATOM | Dummy app / DB | Gemfile extras | Tests | CI | Sidekiq | `app/` | Notes |
|---|---|---|---|---|---|---|---|
| thecore_print_commons | none | `sqlite3`, `thecore_background_jobs` | none | 52-line publish-only (GH-old), last 2026-03-24 success | yes (`thecore_backend_commons ~> 3.2`) | yes | depended on by corporate-printers, myshop_models, thecore-tracker-models, zpl_management |
| thecore_dataentry_commons | none, no Gemfile | n/a | none | 53-line publish-only, last 2026-03-24 success | yes (`thecore_ui_rails_admin`) | yes (views) | depended on by thecore-example-check-items |
| thecore_ftp_helpers | `test/dummy`, SQLite | `sqlite3`, `thecore ~> 1.1` / `thecore_servers` from `www.taris.it` | 2 stub files | 33-line publish-only, no runs listed | yes | yes | gemspec still `thecore_backend_commons ~> 2.4`: a `release/3` branch exists but the gem is not on the 3.x line; last push 2023-06-13 |

### SPOT ATOMs on Bancolini GitLab (`dev/example/backend/**`, non-archived, branch `release/3`)

All of these share the **GL-build** 21-line (18 for mystore and connector-example-erp) `.gitlab-ci.yml`: `build_gem` only, **no test job**, no lint, no security, no Redis/PostgreSQL service, no SimpleCov, no `.rubocop*`/brakeman/bundler-audit files. All have Sidekiq in their closure (each reaches `thecore_example_overrides`, `thecore_ui_rails_admin` or `thecore_print_commons`). Last pipelines are mostly `failed` on 2026-10-20: the `build_gem` job re-pushed an existing version ("Updating an existing gem is not permitted", e.g. project 17 job trace), not a test failure.

| Project (version) | Dummy app / DB | Gemfile beyond `gemspec` | Tests (files) | `app/` | Last `release/3` pipeline |
|---|---|---|---|---|---|
| models/thecore-example-locations-common (3.1.3) | **none** | `sqlite3`, `thecore_example_items_common path: '../thecore_example_items_common'` | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-measure-units-common (3.0.12) | yes, SQLite | `sqlite3` | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-picking-common (3.0.13) | **none** | `sqlite3`, three `path:` gems (`~> 0.1`) | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-projects-common (3.1.5) | **none** | `sqlite3`, `path:` items_common | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-project-typologies-common (3.0.6) | yes, SQLite | `sqlite3`, `thecore_example_projects_common` | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-serials-common (3.0.6) | **none** | `sqlite3` | 2 (stubs) | models | 2026-10-20 failed |
| models/thecore-example-suppliers (3.0.7) | **none** (no `test/`) | none | 0 | assets, controllers, helpers, mailers, models, views | 2026-10-20 failed |
| models/thecore-tracker-interfaces (3.2.4) | yes, SQLite | none | 2 (stubs) | assets, controllers, helpers, mailers, models, views | 2026-10-20 failed |
| models/thecore-tracker-tracks (3.4.12) | yes, SQLite | `sqlite3` | 2 (stubs) | assets, channels, controllers, helpers, jobs, mailers, models, views | 2026-10-20 failed |
| models/zpl_management (3.2.6) | yes, SQLite | `sqlite3` + 9 `path:` gems (base ATOMs, items_common) | 6 (models, job) | jobs, models | 2026-10-20 failed |
| models/corporate-printers (3.1.6) | yes, SQLite | `sqlite3`, `thecore_print_commons` | 4 (one named `myshop_models_test.rb`) | models | 2026-10-20 failed |
| models/spot_delivery_commons (3.0.3) | yes, SQLite | `sqlite3` | 6 (models) | assets, controllers, helpers, mailers, models, views | 2026-10-20 failed |
| models/spot_delivery_receipts (3.0.6) | yes, SQLite | `sqlite3`, two `path:` gems | 6 (models) | same | 2026-10-20 failed |
| models/spot_delivery_shipments (3.0.3) | yes, SQLite | `sqlite3`, two `path:` gems | 3 | same | 2026-10-20 failed |
| models/spot_employee_commons (3.0.5) | yes, SQLite | `sqlite3`, `thecore_example_projects_common` | 7 (models, job, mailer) | same | 2026-10-20 failed |
| root-actions/thecore-example-check-items (3.1.10) | **none** | `sqlite3`, `thecore_dataentry_commons` | 2 (stubs) | assets, models, views | 2026-10-20 failed |
| root-actions/myshop-charts (3.0.4) | yes, SQLite | `sqlite3` (dev), `anycable-rails`, `thecore_background_jobs` | 2 (stubs) | assets, views | 2026-10-20 failed |
| customer-libraries/odoo_connector (3.0.9) | yes, SQLite | `sqlite3` (dev), `rest-client` | 3 | assets, controllers, helpers, jobs, mailers, models, views | 2026-10-20 failed |
| customer-libraries/connector-example-erp (3.0.0) | **none** (no `test/`) | `sqlite3` | 0 | assets, jobs, models, services, views | 2026-10-20 failed (×2) |
| wrappers/thecore-example-models-common (3.0.7) | **none** | `sqlite3`, three `path:` gems | 7 (models) | **none** | 2026-10-20 failed |
| wrappers/thecore-tracker-models (3.1.5) | yes, SQLite | `sqlite3` | 2 (stubs) | assets, models, views | 2026-11-23 success |
| wrappers/myshop_models (3.4.1) | yes, SQLite | `sqlite3`, `liquid`, `thecore_print_commons`, 8 SPOT gems from `gems.bancolini.com` | 4 | assets, jobs, mailers, models | 2026-10-20 failed |
| wrappers/mysensor (3.2.43) | yes, SQLite | `puma`, `sqlite3`, `sprockets-rails`, `pg`, `thecore_example_overrides` | 2 (stubs) | assets, controllers, helpers, jobs, mailers, models, views | 2026-10-20 failed |
| wrappers/mylabel-models (no `lib/*/version.rb` match) | **none** (no `test/`) | none | 0 | assets, controllers, helpers, jobs, mailers, models, views | 2026-10-20 failed |
| wrappers/mystore (3.6.22) | yes, SQLite | `puma`, `sqlite3`, `sprockets-rails`, `pg`, `thecore_tracker_models` | 2 (stubs) | assets, controllers, helpers, jobs, mailers, models, views | 2026-11-23 success |

None of these declares Rails in its gemspec. The five `spot_delivery_*`/`spot_employee_commons`/`myshop-charts` projects default to `release/2` but have a `release/3` branch (read above). 23 other `dev/example/backend` projects are archived and were not inventoried.

## Host apps: Rails version and who a `>= 8.1` floor would cut off

Host app backends under `dev/example/backend/ui/**` (non-archived), `release/3`, from `Gemfile.lock` and `Gemfile`:

| Host app | `rails` in Gemfile.lock | Gemfile constraint | Gemfile.lock last changed | Notable resolved ATOMs |
|---|---|---|---|---|
| myapp/myapp-acme (pilot) | **8.1.4.1** | `~> 8.1, >= 8.1.4.1` | 2026-11-30 | myapp 3.30.0, model_driven_api 3.20.0, backend_commons 3.14.0 |
| mystore/mystore-initech | 7.2.4 | `~> 7.2.4` | 2026-11-30 | mystore 3.6.22, model_driven_api 3.20.0, backend_commons 3.8.0 |
| mystore/mystore-bancolini | 7.2.3 | `~> 7.2` | 2026-10-14 | mystore 3.6.19, backend_commons 3.8.0 |
| mystore/mystore-acme | 7.2.3 | `~> 7.2` | 2026-04-14 | mystore 3.6.19, backend_commons 3.2.9 |
| mystore/mystore-default | 7.2.3 | `~> 7.2` | 2026-03-25 | mystore 3.6.18, backend_commons 3.2.9 |
| myshop3/myshop-globex | 7.2.3 | `~> 7.2` | 2026-07-08 | myshop_models 3.4.1, backend_commons 3.4.1 |
| myshop3/myshop-default | 7.2.3 | `~> 7.2` | 2026-07-08 | myshop_models 3.4.1, backend_commons 3.4.1 |
| myapp/myapp-default | 7.2.3.2 | `~> 7.2` | 2026-10-01 | myapp 3.24.0, backend_commons 3.8.0 |
| myfleet/myfleet-default | 7.2.3 | `~> 7.2` | 2026-01-22 | tracker_models 3.1.3, backend_commons 3.2.8 |
| mysensor/mysensor-default | 7.2.3 | `~> 7.2` | 2026-01-22 | mysensor 3.2.43, backend_commons 3.2.8 |
| mylabel/mylabel-default | 7.2.3 | `~> 7.2` | 2026-01-22 | mylabel-models 3.1.8, backend_commons 3.2.8 |

**Only MyApp ACME runs Rails 8.1.** The other 10 host apps resolve Rails 7.2 and constrain it to `~> 7.2` (`~> 7.2.4` for Initech), so they could not resolve any ATOM version that requires `rails >= 8.1` without first moving to Rails 8.1. Every one of them bundles Sidekiq 7.3.x. Initech is the only 7.2 host whose lock was updated in the last month and which already resolves current base ATOM versions (model_driven_api 3.20.0, ui_rails_admin 3.8.11).

## Notable per-ATOM gaps

- **model_driven_api**: whole suite is RSpec (~258 examples) plus FactoryBot; the standard is minitest only, so the suite is rewritten or ported, not adapted. Linter is standardrb (decision: rubocop). Its root Gemfile carries ~15 entries beyond the standard. No Redis in CI despite Sidekiq in the closure.
- **myapp**: closest to the standard on GitLab (PostgreSQL Dummy app, rubocop in CI with dated todo, largest suite). Gaps: 7 open brakeman SQL Injection warnings with no ignore file (brakeman would block from push/PR), Gemfile extras and the `gems.bancolini.com` source block, no Redis, no nightly, rubocop base copied rather than inherited.
- **thecore_auth_commons**: tests fixed on Rails 7.2.4 (brakeman EOL + bundler-audit Rails advisories on the local resolution); gemspec carries unused dev deps (simplecov, rubocop, rubocop-rspec, factory_bot, database_cleaner). 2 open CodeQL clear-text-storage alerts. No Sidekiq: no Redis need.
- **thecore_backend_commons**: only ATOM with Redis in CI, but its Redis tests skip instead of failing when Redis is missing. Otherwise near the standard (8.1, PostgreSQL, minimal Gemfile plus a `web-push` dup).
- **thecore_background_jobs**: SQLite Dummy app without `db/`; 5 cases never run in CI; publishes without tests (GH-old-56). Direct Sidekiq dependency, so Redis is required.
- **thecore_download_documents**: no `app/` (brakeman would be skipped under ADR 0011/0012); Dummy app on PostgreSQL but tests (2) never run in CI; no Rails pin; Gemfile pins `json < 3.0`.
- **thecore_generators**: gemspec still `railties >= 7.2`; its Gemfile adds `model_driven_api` + `thecore_ui_rails_admin` that the gemspec doesn't declare (needed only by its tests), which the Dummy app definition forbids; no `app/`.
- **thecore_settings**: Rails `~> 7.2` fixed; legacy RSpec `spec/` (13 files, references carrierwave/paperclip) not run and holds the only `SimpleCov.start` in the fleet; 16 minitest cases run.
- **thecore-example-items-common / -importer**: empty `test/dummy` directories, SQLite in Gemfile, one truth-stub test each, no test job. Importer's Gemfile has the wrong `path: "../thecore_example_items_common"`.
- **thecore-example-overrides**: PostgreSQL Dummy app with CI tests (named canary for GitLab in ADR 0011), but fixed on Rails 7.2.4 and no Redis though Sidekiq is in its closure.
- **thecore_tcp_debug**: no tests, no Dummy app, oldest CI (24 lines, publish only, `actions/checkout@v3`), last run failed on RubyGems auth.
- **thecore_ui_commons**: on 8.1 with PostgreSQL; Gemfile extras `sprockets-rails`, `sassc-rails`; no Redis; 2 open CodeQL `js/functionality-from-untrusted-source`.
- **thecore_ui_rails_admin**: fixed on Rails 7.2.4; no Redis.
- **Fleet**: 25 further release/3 SPOT ATOMs on GitLab and 2–3 base ATOMs on GitHub (print_commons, dataentry_commons; ftp_helpers is still on the 2.x dependency line) are all at "publish-only, no tests, SQLite or no Dummy app". Every GitHub ATOM has the CodeQL alert `actions/missing-workflow-permissions` on its `gempush.yml`.

## Sources

- Standard: `thecore` master `GLOSSARY.md`, `docs/adr/0011-atom-ci-line-shared-ci-from-a-thecore-branch-per-major.md`, `docs/adr/0012-thecore-atom-generates-a-minimal-atom-following-the-atom-test-standard.md`, `docs/adr/0013-behaviour-inventory-confirmed-description-drives-atom-tests.md`; map `gh issue view 23 --repo gabrieletassoni/thecore`.
- Local ATOMs (MyApp ACME backend checkout, `vendor/submodules/<atom>`, `release/3` = `origin/release/3`): `*.gemspec`, `Gemfile`, `test/dummy/config/database.yml`, `test/**`, `spec/**`, `.github/workflows/gempush.yml`, `.gitlab-ci.yml`, `.rubocop.yml`, `.standard.yml`, `config/brakeman.ignore`, `lib/*/version.rb`; `git ls-files Gemfile.lock` (untracked everywhere); `thecore_backend_commons/test/initializers/sidekiq_server_boot_test.rb` (Redis skip).
- CI state: `gh run list --repo gabrieletassoni/<atom> --branch release/3`; `gh run view <id> --log-failed` (tcp_debug); `gh api repos/gabrieletassoni/<atom>/code-scanning/default-setup` and `.../code-scanning/alerts?state=open`; `glab api projects/<id>/pipelines?ref=release/3`, `.../pipeline_schedules`, `.../jobs/<id>/trace` (project 17).
- Other ATOMs: `gh repo list gabrieletassoni`; `gh api repos/gabrieletassoni/<repo>/git/trees/release/3?recursive=1` and `contents/<path>?ref=release/3`; `glab api groups/dev%2Fspot%2Fbackend/projects?include_subgroups=true`, `projects/<id>/repository/tree?recursive=true&ref=release/3`, `repository/files/<path>/raw?ref=release/3`, `repository/branches`.
- Host apps: `glab api projects/<id>/repository/files/Gemfile.lock/raw?ref=release/3` and `Gemfile` for project ids 239, 240, 216, 184, 223, 248, 145, 242, 209, 213, 210; `repository/commits?path=Gemfile.lock`.
- Security runs (local, read-only): `brakeman -q --force --no-exit-on-warn [-i config/brakeman.ignore] -f json <atom>` (brakeman 8.1.1); `bundle-audit check --no-update` in each checkout with a local `Gemfile.lock`.
- RubyGems: `https://rubygems.org/api/v1/versions/thecore_tcp_debug/latest.json`.
