# Authentication

How a **Thecore** application signs people in, and how to turn on each way of doing it. Everything here comes from the `thecore_auth_commons` ATOM (release line 3, version 3.15.0), with the sign-in pages from `thecore_ui_commons` and the API login from `model_driven_api`. The behaviour described is the one confirmed in `thecore_auth_commons`' [Behaviour inventory](https://github.com/gabrieletassoni/thecore_auth_commons/blob/release/3/docs/BEHAVIOUR_INVENTORY.md) (ids `AUTH-…`); where a confirmed change is still open, a **Changing** note links its ticket.

| Method | Always on? | How to turn it on |
|---|---|---|
| [Local password](#1-local-password) | yes | nothing to do: the first admin is seeded |
| [LDAP / Active Directory](#2-ldap--active-directory) | no | add a row to **LDAP Servers** in RailsAdmin (no env var) |
| [Google](#3-google) | no | `GOOGLE_CLIENT_ID` + `GOOGLE_CLIENT_SECRET` |
| [Microsoft Entra ID](#4-microsoft-entra-id) | no | `ENTRA_CLIENT_ID` + `ENTRA_CLIENT_SECRET` + `ENTRA_TENANT_ID` |
| [Email one-time code](#6-email-one-time-code-otp) | no | code in the host app (an eligibility rule) |

All of them share the `users` table, the [locked flag](#locked-users) and the [failed-login limit](#7-failed-login-limit). What a signed-in user may do comes from roles and permissions, not from how they signed in (see [Roles and permissions](#roles-and-permissions)).

Related: [REST_API.md](REST_API.md) (JWT login and tokens), [GUIDE.md](GUIDE.md).

---

## 1. Local password

Devise `database_authenticatable` on the `users` table, always active.

### Sign-in form

`POST /users/sign_in` (the form of `thecore_ui_commons`):

- right email and password → redirect to the app, "Signed in successfully.";
- wrong password, blank password, unknown email, or a [locked user](#locked-users) → `401`, the form again, "Invalid credentials or password." (the same answer in every case, so it never tells whether an account exists);
- when the local password is refused, [LDAP](#2-ldap--active-directory) is tried, if any server is configured.

The email is matched in any letter case and with surrounding spaces ignored: the host's `config/initializers/devise.rb` must keep `case_insensitive_keys = [:email]` and `strip_whitespace_keys = [:email]` (every Thecore host does). "Remember me" sets a remember cookie.

### Password and email rules

| Rule | Value |
|---|---|
| Length | `MIN_PASSWORD_LENGTH` (default 8) to 128 characters |
| Content | at least one uppercase letter, one lowercase letter, one digit and one other character (`Abcdef1!` passes) |
| Confirmation | required when a user is created |
| Email | required, unique in any letter case, `name@domain.tld` with a letters-only TLD of 2+ (`a@b.co` yes, `a@localhost` no) |

### Session timeout

An idle web session ends after `SESSION_TIMEOUT_IN_MINUTES` (default **31**).

### First admin

`bundle exec rails thecore:db:seed` creates `admin@<BASE_DOMAIN>` (`BASE_DOMAIN` default `example.com`) **only when no admin exists**:

- password = `ADMIN_PASSWORD` when set;
- otherwise a random password written to `storage/admin_initial_password` (mode `0600`), never to the log. Read it once, sign in, change it, delete the file. An existing file is never overwritten: while it is there the admin is not created again;
- a non-admin user already holding that email is left alone (the log says why).

Never put `ADMIN_PASSWORD` in a committed env file.

### Locked users

Set **Locked** on a user in RailsAdmin. A locked user is refused everywhere, with the same words as a wrong password: the sign-in form, LDAP, Google, Entra ID, the API login, every API request with a JWT, ActionCable, and an already open session (signed out at its next request).

There must always be one admin: removing the admin flag from the only admin is refused.
**Changing**: locking or destroying the last admin will be refused too ([#28](https://github.com/gabrieletassoni/thecore_auth_commons/issues/28), [#29](https://github.com/gabrieletassoni/thecore_auth_commons/issues/29)).

---

## 2. LDAP / Active Directory

### How it works

When the local password is refused and the password is not blank, every LDAP server is tried in ascending **Priority**:

1. bind as the server's admin user;
2. search **Base DN** for an entry whose **Auth field** equals the typed email;
3. bind as that entry with the typed password;
4. the first server where this works signs the user in.

The user row is then found by email or created (random local password, no admin), its **auth source** becomes `ldap <server id>`, the name fields are copied (see the table) and the LDAP groups become roles (see [Groups and roles](#groups-and-roles)). A local user whose email is also in LDAP can sign in with either password.

### Turning it on

No environment variable. In RailsAdmin open **Settings → LDAP Servers** and add a server; use **Test connection** on it to check the admin bind, and optionally a user's credentials (it shows the attributes LDAP returns: useful to choose the field names below).

| Field | Default | Meaning |
|---|---|---|
| Host | required | hostname or IP |
| Port | `389` | `636` for LDAPS |
| Base DN | required | where users are searched, e.g. `DC=company,DC=com` |
| Admin user | | DN or UPN of the service account used to search |
| Admin password | | its password: **write-only** (never shown, never in API answers; leave it blank in the form to keep the stored one) |
| Use SSL | `false` | LDAPS: see [Transport security](#transport-security) |
| Auth field | `userPrincipalName` | the LDAP attribute compared with the typed email (`mail` is common too) |
| Priority | `1` | lower is tried first |
| Name, Surname, Phone, Code | | names of the **LDAP attributes** copied into the user's `name`, `surname`, `phone`, `code`, when the host's `users` table has those columns (e.g. `givenName`, `sn`, `telephoneNumber`, `employeeID`); a blank field leaves the column alone |

Typical Active Directory server:

| Field | Value |
|---|---|
| Host | `dc1.company.local` |
| Port | `389` (or `636` with Use SSL) |
| Base DN | `DC=company,DC=local` |
| Admin user | `svc-thecore@company.local` |
| Auth field | `userPrincipalName` |
| Name / Surname | `givenName` / `sn` |

Several servers (a primary and a replica, or two domains) are tried in Priority order.
**Changing**: servers with the same priority will be tried in id order, and port, priority and auth field will be validated ([#44](https://github.com/gabrieletassoni/thecore_auth_commons/issues/44)); an unreachable server will be skipped instead of making the sign-in fail with an error ([#32](https://github.com/gabrieletassoni/thecore_auth_commons/issues/32)).

### Transport security

Today **Use SSL** means LDAPS **without checking the server certificate**, and without it the admin and user passwords travel in clear: use LDAPS on any network you don't fully trust.
**Changing** ([#43](https://github.com/gabrieletassoni/thecore_auth_commons/issues/43)): each server will choose one of plain LDAP, LDAPS without verification, LDAPS verified against the customer's own CA (its PEM stored on the server), LDAPS verified against the system CAs. Existing servers keep today's behaviour until changed. The admin password will be encrypted in the database ([#46](https://github.com/gabrieletassoni/thecore_auth_commons/issues/46)).

### Groups and roles

At every LDAP sign-in and import, each group in the entry's `memberOf` becomes a role named after the group's CN (`CN=Supervisors,OU=Groups,DC=company,DC=local` → `Supervisors`), created if missing, and is linked to the user. Membership of `Administrators`, `Domain Admins`, `Schema Admins`, `Enterprise Admins`, `admins` or `administrators` makes the user admin.

Today nothing is ever taken away: a user who leaves a group keeps the role and the admin flag; remove them by hand.
**Changing** ([#34](https://github.com/gabrieletassoni/thecore_auth_commons/issues/34)): roles and admin given by LDAP will follow the groups; roles assigned by hand will stay. A group whose name differs from an existing role only in letter case will reuse that role ([#35](https://github.com/gabrieletassoni/thecore_auth_commons/issues/35)).

### Importing users in bulk

```bash
bundle exec rails ldap:sync_users
```

or enqueue `BackgroundLdapImportJob.perform_later` (it runs on the installation's `_default` queue: watch it in Mission Control at `/jobs`). Every entry of every server that has the Auth field is created or updated as at sign-in (groups included). Nothing schedules it today.
**Changing**: a `cron_for_background_ldap_import_job` setting (off by default) and a RailsAdmin action to run it now ([#48](https://github.com/gabrieletassoni/thecore_auth_commons/issues/48)); users gone from LDAP or disabled in AD will be locked ([#50](https://github.com/gabrieletassoni/thecore_auth_commons/issues/50)); paged searches for directories over 1000 entries ([#51](https://github.com/gabrieletassoni/thecore_auth_commons/issues/51)).

### Removing a server

Its users stay, with their roles, and become local users (`auth source` `local`): to sign in again they need a local password set by an admin.

---

## 3. Google

### Turning it on

Set both, then restart the app (they are read at boot):

```bash
GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com
GOOGLE_CLIENT_SECRET=your-client-secret
```

With either missing, Google is off: no button, no route.

In [Google Cloud Console](https://console.cloud.google.com) → **APIs & Services** → **Credentials**, create an **OAuth client ID** of type **Web application** and add this **Authorized redirect URI**:

```
https://yourapp.example.com/users/auth/google/callback
```

(`/users/auth/google/callback`, not `google_oauth2`: the provider is registered under the name `google`.) Under a `RAILS_RELATIVE_URL_ROOT`, put the prefix in front.

### What happens

The sign-in page shows "Sign in with Google" (a button: the flow starts only with a POST carrying the CSRF token). Google returns the account's **verified** email:

- a user with that email (any letter case) signs in; only their name and surname are updated, password, admin flag and auth source stay;
- no user with that email: one is created (random password, auth source `google`, no admin, **no role**: it can sign in but do nothing until an admin gives it a role) and signed in;
- a locked user is refused.

**Changing** ([#39](https://github.com/gabrieletassoni/thecore_auth_commons/issues/39)): today any Google account creates a user. After the fix a user is created only for the domains in `OAUTH_ALLOWED_DOMAINS` (comma-separated); with it unset, only existing users can sign in with Google. Refusals will show a translated generic message ([#41](https://github.com/gabrieletassoni/thecore_auth_commons/issues/41)).

Settings applied by the gem: scope `email,profile`, prompt `select_account`, access type `online`.

---

## 4. Microsoft Entra ID

### Turning it on

Set all three, then restart:

```bash
ENTRA_CLIENT_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
ENTRA_CLIENT_SECRET=your-client-secret
ENTRA_TENANT_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

With any of them missing, Entra ID is off.

In the [Azure portal](https://portal.azure.com) → **Microsoft Entra ID** → **App registrations** → **New registration**:

1. **Supported account types**: this organizational directory only (single tenant), and put that **Directory (tenant) ID** in `ENTRA_TENANT_ID`. Don't use `common` or `organizations`: users are matched by email (see below).
2. **Redirect URI** (Web):
   ```
   https://yourapp.example.com/users/auth/microsoft/callback
   ```
3. **Certificates & secrets** → new client secret → `ENTRA_CLIENT_SECRET` (copy the value at once).
4. **Overview** → Application (client) ID → `ENTRA_CLIENT_ID`.
5. **API permissions**: Microsoft Graph, delegated `openid`, `profile`, `email`, `User.Read`.

### What happens

As for [Google](#what-happens): "Sign in with Microsoft", existing users sign in, unknown emails get a new user with auth source `entra_id` and no role, locked users are refused. The strategy is `omniauth-entra-id` (scope `openid profile email User.Read`, response type `code`).

The user is matched by the token's `email` claim, which Microsoft advises against ([why](https://learn.microsoft.com/en-us/entra/identity-platform/migrate-off-email-claim-authorization)): hence single tenant only.
**Changing** ([#40](https://github.com/gabrieletassoni/thecore_auth_commons/issues/40)): the Entra user id will be stored at the first sign-in and used afterwards; [#39](https://github.com/gabrieletassoni/thecore_auth_commons/issues/39) (allowed domains) applies to Entra ID too.

---

## 5. API login

`POST /api/v2/authenticate` (model_driven_api) checks the local password, then LDAP, exactly as the form, refuses a locked user, and returns a JWT: see [REST_API.md](REST_API.md). Its failures count toward the [failed-login limit](#7-failed-login-limit).

---

## 6. Email one-time code (OTP)

For people who have no password (e.g. a customer's contact): a 6-digit code emailed to them. The gem provides `OtpChallenge`; the host app decides who may get a code, sends the email and opens the session.

```ruby
# config/initializers/otp.rb (host app): who may receive a code. Return the record the code is
# for, or nil (nobody gets a code: the default).
ThecoreAuthCommons.otp_eligibility = ->(email:, **context) { Contact.find_by(email: email) }
```

- `OtpChallenge.issue(email:, **context)` → a challenge whose `otp` the host emails at once (only its digest is stored), or `nil` (answer a generic refusal);
- valid 5 minutes, single use, 3 wrong codes block it, a new code replaces the older ones;
- at most `ThecoreAuthCommons.otp_request_limit` codes (default 3) per email per `otp_request_window` (default 30 minutes): beyond it `OtpChallenge::RequestsExceeded` with `retry_after`;
- an email that could not be sent: `challenge.discard`;
- `OtpChallenge.verify(email:, otp:)` → `[:ok, subject]`, `[:otp_invalid, nil]`, `[:otp_expired, nil]` or `[:otp_attempts_exceeded, nil]`; on `:ok` open the session (e.g. model_driven_api's subject sessions).

---

## 7. Failed-login limit

After `THECORE_LOGIN_FAILURES_PER_MINUTE` (default **20**; `0` turns it off) failed logins from one IP address within the current minute, every login attempt from that IP answers `429` with `Retry-After` until the minute ends, even with the right password. Watched: `POST /users/sign_in`, `POST /api/v<N>/authenticate`, the `/users/auth/<provider>/callback` routes. Successful logins never count, so offices behind one NAT are not affected.

Behind a reverse proxy the client's address is read from `X-Forwarded-For` only when the proxy is trusted: Rails' private ranges by default, otherwise set `config.action_dispatch.trusted_proxies`. Counters live in memory (one app process per installation) and reset on restart.
**Changing** ([#53](https://github.com/gabrieletassoni/thecore_auth_commons/issues/53)): the API OAuth callbacks and paths under a `RAILS_RELATIVE_URL_ROOT` will be watched too; the message will be translated.

---

## 8. How the methods fit together

The `auth_source` column says where a user came from:

| Value | Set when |
|---|---|
| `local` | created in RailsAdmin or by the seed; also users of a removed LDAP server |
| `ldap <id>` | created, or signed in, through the LDAP server with that id |
| `google` | created by a Google sign-in |
| `entra_id` | created by an Entra ID sign-in |

An OAuth sign-in never changes an existing user's auth source; an LDAP sign-in does. There is one user per email: the same person may use several methods.

Order on the sign-in form: local password, then LDAP servers by priority. Google and Entra ID are separate buttons and never fall back to the password.

### Roles and permissions

A new LDAP, Google or Entra ID user has no permission until it has a role. An admin gives roles in RailsAdmin (**Users** or **Roles**); each role carries permissions (`can`/`cannot` + action + model). Admins can do everything except what the installed ATOMs forbid. Details: `thecore_auth_commons`' `docs/agents/authorization.md`.

---

## 9. Environment variables

Set them in the installation's environment (the app container's env file), then restart the app: every one of them is read when the app boots, unless the table says otherwise. Secrets (`*_SECRET`, `ADMIN_PASSWORD`, `SECRET_KEY_BASE*`) never go in a committed file. LDAP has no variable: its servers live in the `ldap_servers` table ([section 2](#2-ldap--active-directory)).

### Local password and sessions

| Variable | Default | Effect | From |
|---|---|---|---|
| `MIN_PASSWORD_LENGTH` | `8` | minimum password length (maximum is always 128) | thecore_auth_commons |
| `SESSION_TIMEOUT_IN_MINUTES` | `31` | an idle web session ends after this; it is also the lifetime of an API token (JWT) and of an OTP subject session | thecore_auth_commons, model_driven_api |
| `BASE_DOMAIN` | `example.com` | the first admin is `admin@<BASE_DOMAIN>` (read by the seed) | thecore_auth_commons |
| `ADMIN_PASSWORD` | unset | the first admin's password, read by the seed only when no admin exists; unset → a random one in `storage/admin_initial_password` | thecore_auth_commons |
| `RAILS_RELATIVE_URL_ROOT` | `/` | prefix of every sign-in route (`/<prefix>/users/sign_in`, OAuth callbacks): put it in the redirect URIs too | thecore_ui_commons, model_driven_api |

### API tokens (JWT)

| Variable | Default | Effect | From |
|---|---|---|---|
| `SECRET_KEY_BASE` | required | signs the API tokens (and Rails' cookies) | Rails, model_driven_api |
| `SECRET_KEY_BASE_PREVIOUS` + `SECRET_KEY_BASE_PREVIOUS_EXPIRES_AT` | unset | after rotating `SECRET_KEY_BASE`, tokens signed with the previous key stay valid until that ISO 8601 time, so app users don't have to log in again; ignored without the expiry | model_driven_api |
| `ALLOW_MULTISESSIONS` | unset (several sessions allowed) | `false`: a new login invalidates the user's older API tokens (one session per user) | model_driven_api |

### Failed-login limit

| Variable | Default | Effect | From |
|---|---|---|---|
| `THECORE_LOGIN_FAILURES_PER_MINUTE` | `20` | failed logins per IP per minute before `429`; `0` turns the limit off; a negative or non-numeric value means `20`. Read at every login attempt | thecore_auth_commons |

### Google

| Variable | Default | Effect | From |
|---|---|---|---|
| `GOOGLE_CLIENT_ID` | unset | with the secret: turns Google on | thecore_auth_commons |
| `GOOGLE_CLIENT_SECRET` | unset | with the id: turns Google on | thecore_auth_commons |

### Microsoft Entra ID

| Variable | Default | Effect | From |
|---|---|---|---|
| `ENTRA_CLIENT_ID` | unset | all three: turn Entra ID on | thecore_auth_commons |
| `ENTRA_CLIENT_SECRET` | unset | | thecore_auth_commons |
| `ENTRA_TENANT_ID` | unset | your directory (tenant) id: single tenant, never `common` or `organizations` | thecore_auth_commons |

### Coming

| Variable | Effect | Ticket |
|---|---|---|
| `OAUTH_ALLOWED_DOMAINS` | comma-separated email domains for which Google and Entra ID may create a user; unset → only existing users sign in through OAuth | [thecore_auth_commons#39](https://github.com/gabrieletassoni/thecore_auth_commons/issues/39) |

### Example

```bash
# Local password and sessions
MIN_PASSWORD_LENGTH=10
SESSION_TIMEOUT_IN_MINUTES=60
BASE_DOMAIN=company.com
# ADMIN_PASSWORD=...                  # only for the first seed; prefer the generated file

# API tokens
# SECRET_KEY_BASE=...                 # set by the installer, never in a committed file
ALLOW_MULTISESSIONS=false

# Failed-login limit
THECORE_LOGIN_FAILURES_PER_MINUTE=20

# Google (both)
GOOGLE_CLIENT_ID=1234-abc.apps.googleusercontent.com
GOOGLE_CLIENT_SECRET=...

# Microsoft Entra ID (all three)
ENTRA_CLIENT_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
ENTRA_CLIENT_SECRET=...
ENTRA_TENANT_ID=xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx
```

---

## 10. Gems

`thecore_auth_commons` brings them all:

| Gem | Purpose |
|---|---|
| `devise` (>= 5.0.4) | sessions, local passwords, timeout, remember me |
| `omniauth`, `omniauth-google-oauth2`, `omniauth-entra-id` | Google and Entra ID |
| `net-ldap` | LDAP |
| `bcrypt` | password and OTP digests |
| `cancancan` | roles and permissions |
