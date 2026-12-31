# Thecore framework (what the docs describe)

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (framework architecture, gem stack, model anatomy, Docker services and images, authentication, REST API, ActionCable, CI/CD, external resources). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

## Framework Architecture (What Thecore Apps Look Like)

Understanding what this documentation describes is essential for working on it accurately.

### ATOMS — The Core Concept

An ATOM (Atomic Task-Oriented Module) is a **Rails engine packaged as a gem**. An application takes it from a gem server, with a line in its Gemfile; to work on it, it is checked out in the Thecore Workspace's `atoms/`, once for every app. Each ATOM:
- Encapsulates a domain (e.g., "Vehicle Registry", "User Management")
- Contains its own migrations, models, concerns, and routes
- Is independently versioned and reusable across projects

### Standard Gem Stack

Generated Thecore applications use:
```ruby
gem 'rails_admin'       # Admin UI
gem 'devise'            # Authentication base
gem 'cancancan'         # Authorization
gem 'model_driven_api', '~> 3.14'          # Auto REST API from models
gem 'thecore_ui_rails_admin', '~> 3.9'     # Admin UI theming/enhancements
gem 'thecore_backend_commons', '~> 3.16'   # ApplicationRecord, Action Cable, mail, push
gem 'thecore_background_jobs', '~> 3.3'    # Solid Queue
gem 'thecore_auth_commons', '~> 3.7'       # Users, roles, sign-in
gem 'thecore_generators', '~> 3.24', group: :development  # Generators
```

### Model Anatomy

A model gets its default API serialization and admin navigation from `ApplicationRecord` (ADR
0001): none of these files exists until the model needs to differ.

| File | Module | Purpose |
|---|---|---|
| `concerns/api/model_name.rb` | `Api::ModelName` | JSON serialization overrides for the REST API |
| `concerns/rails_admin/model_name.rb` | `RailsAdmin::ModelName` | Admin UI configuration overrides |
| `app/models/endpoints/model_name.rb` + an initializer | `Endpoints::ModelName` (`< NonCrudEndpoints`) | Custom non-CRUD actions + OpenAPI docs, added with `class_eval` inside `to_prepare` (never `include`; ADR 0020) |

### Docker Services

A deployed installation runs three services (thecore_devcontainer's `docker/docker-compose.yml`):
- `db` — PostgreSQL 15-bookworm: the data, the queue (Solid Queue) and Action Cable's messages (Solid Cable); no Redis
- `backend` — Rails application
- `worker` — background jobs, `bin/jobs` (Solid Queue)

### Version Scheme

`<major>.<year>.<month>.<day>` (e.g., `3.2026.03.21`)

### Docker Images

Built by thecore_devcontainer at every release and every night, tagged `:3`:

| Image | Purpose |
|---|---|
| `gabrieletassoni/thecore-common` | Base image, with the build tools |
| `gabrieletassoni/thecore-runtime` | Slim base of a deployed app, without build tools |
| `gabrieletassoni/thecore` | On `thecore-runtime`: the base of every app's production image |
| `gabrieletassoni/vscode-devcontainers-thecore` | The Workspace's devcontainer |

## Authentication System

The authentication stack is layered (all except Local are optional):

1. **Local** (always active) — Devise `database_authenticatable`
   - Password: 8-128 chars, requires uppercase, lowercase, digit, special char
   - Session timeout: 31 minutes (env: `SESSION_TIMEOUT_IN_MINUTES`)

2. **LDAP/Active Directory** — configured via `ldap_servers` DB table (RailsAdmin), tried after a refused local password; per-server transport (plain / LDAPS unverified / LDAPS with the customer's CA / LDAPS with the system CAs), admin password encrypted at rest (auth_commons 3.16.0)

3. **Google OAuth2** — activated by setting `GOOGLE_CLIENT_ID` + `GOOGLE_CLIENT_SECRET`; redirect URI `/users/auth/google/callback`; new users only for `OAUTH_ALLOWED_DOMAINS`, matched by the provider id after the first sign-in

4. **Microsoft Entra ID** — activated by setting `ENTRA_CLIENT_ID` + `ENTRA_CLIENT_SECRET` + `ENTRA_TENANT_ID` (omniauth-entra-id, single tenant); redirect URI `/users/auth/microsoft/callback`

Plus locked users, the first admin seed, email OTP (host eligibility rule) and the per-IP failed-login limit (`THECORE_LOGIN_FAILURES_PER_MINUTE`). `docs/AUTHENTICATION.md` is the how-to for all of them and follows thecore_auth_commons' Behaviour inventory: update it whenever an `AUTH-` entry that it describes changes.

## REST API Summary

The REST API is provided by the `model_driven_api` gem and is schema-driven (automatic CRUD from models):

- **Authentication:** JWT via `POST /api/v2/authenticate`; token refreshed (sliding expiration) on every successful request
- **Authorization:** CanCanCan-based
- **Filtering:** Ransack predicates; supports pagination and count params
- **HTTP Status Codes:** 200, 401, 403, 404, 422, 500
- **Custom Actions:** Non-CRUD endpoints documented with OpenAPI on the `Endpoints::ModelName` class (`class_eval` in `to_prepare`, GUIDE §5)
- **File Uploads:** ActiveStorage via FormData; deletion via `remove_<attribute>` param
- **Raw SQL:** Simple queries and CTEs supported

See `docs/REST_API.md` for full examples.

## WebSocket / ActionCable

Channels (every message carries a `topic`):
- `ActivityLogChannel`: the generated actions' messages and `record` (which record was created, updated or destroyed, never its data). It is refused until the installation's Setting `action_cable.broadcast_record_changes` is on
- `PushNotificationChannel`: a copy of each Web Push message for its user
- an ATOM's own, such as `TcpDebugChannel` (thecore_tcp_debug, admins only)

See `docs/ACTIONCABLE.md` for Ruby and JavaScript client examples.

## CI/CD

### This Repository

`.github/workflows/pages.yml` deploys `docs/` to GitHub Pages on:
- Push to `main` or `master`, after the link check of `docs/`
- Manual dispatch

The orphan branch `atom-ci/v3` holds the **ATOM CI line** (ADR 0011 and its amendment): the reusable workflow `.github/workflows/atom-ci.yml`, the GitLab template `ci/gitlab/atom-ci.yml`, `ci/versions.yml`, the rubocop base `ci/rubocop.yml` and the shared scripts under `ci/`. Its own CI (`line-ci.yml`, on that branch) runs actionlint and the scripts' tests. `master` carries none of these files; the ruleset "ATOM CI lines" forbids deleting or force-pushing `atom-ci/*` (work branches `atom-ci/*-wip-*` excluded). The line's `README.md` shows the thin callers.

### Thecore Applications (described in docs)

- **App CI**, written by the App template for the app's forge (GitHub or GitLab): test, lint, security, practices, pins, SBOM and the blocking licence gate, from the ATOM CI line's scripts. It builds and deploys nothing: the build (`app-compile.sh`) and deploy (`docker-deploy.sh`, reading the committed `vendor/deploytargets/`) jobs are added when the app's deployment is set up. On GitLab an app can instead include the line's `ci/gitlab/host-release.yml`, which brings the release candidate, its test deploy and the promotion to stable (ADR 0021). `docs/GUIDE.md` §6
- **ATOM CI**: a thin caller of `atom-ci/v3`, written by `thecore:atom` for the ATOM's forge: lint, Dummy app tests on PostgreSQL, SBOM, security, practices, pins and licence gate at push/PR, release and nightly; publish only when every job is green. Adoption steps for an existing ATOM in `docs/GUIDE.md` §4.2.3

## External Resources

- Framework GitHub account: `https://github.com/gabrieletassoni` (the base ATOMs live here)
- DevContainer image: `gabrieletassoni/vscode-devcontainers-thecore:3` (Docker Hub)
- VS Code extension: Thecore extension (on `apps/` and `atoms/` of a Workspace: "Create an App"/"Create an ATOM" run `thecore-workspace add-app --new`/`add-atom --new`; "Add a Model", etc. run the `thecore_generators` generators)
