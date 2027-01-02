# Authentication

How a **Thecore** application signs people in, and how to turn on each way of doing it. Everything here comes from the `thecore_auth_commons` ATOM (release line 3, version 3.17.0, with thecore_ui_rails_admin 3.13.0: update them together), with the sign-in pages from `thecore_ui_commons` and the API login from `model_driven_api`. The behaviour described is the one confirmed in `thecore_auth_commons`' [Behaviour inventory](https://github.com/gabrieletassoni/thecore_auth_commons/blob/release/3/docs/BEHAVIOUR_INVENTORY.md) (ids `AUTH-…`).

| Method | Always on? | How to turn it on |
|---|---|---|
| [Local password](#1-local-password) | yes | nothing to do: the first admin is seeded |
| [LDAP / Active Directory](#2-ldap--active-directory) | no | add a row to **LDAP Servers** in RailsAdmin (no env var) |
| [Google](#3-google) | no | `GOOGLE_CLIENT_ID` + `GOOGLE_CLIENT_SECRET` |
| [Microsoft Entra ID](#4-microsoft-entra-id) | no | `ENTRA_CLIENT_ID` + `ENTRA_CLIENT_SECRET` + `ENTRA_TENANT_ID` |
| [Email one-time code](#6-email-one-time-code-otp) | no | code in the host app (an eligibility rule) |
| [Company account of people who are not Users](#company-account-of-people-who-are-not-users) | no | `SUBJECT_OAUTH_RETURN_URL`, Google or Entra ID, and code in the host app |

All but the last two share the `users` table, the [locked flag](#locked-users) and the [failed-login limit](#7-failed-login-limit). What a signed-in user may do comes from roles and permissions, not from how they signed in (see [Roles and permissions](#roles-and-permissions)).

Related: [REST_API.md](REST_API.md) (JWT login and tokens), [GUIDE.md](GUIDE.md).

---

## 1. Local password

Devise `database_authenticatable` on the `users` table, always active.

### Sign-in form

The sign-in page is `/` and `/users/sign_in` (both `Users::SessionsController#new`, from
`thecore_ui_commons` ≥ 3.7.0). Its title is the `main.app_name` setting, else the `APP_NAME` variable,
else `Thecore` (the same name RailsAdmin shows). A user already signed in who opens it is sent to their
landing page with "You are already signed in.".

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

Set **Locked** on a user in RailsAdmin. A locked user is refused everywhere, with the same words as a wrong password: the sign-in form, LDAP, Google, Entra ID, the API login, every API request with a JWT or a machine token, ActionCable, and an already open session (signed out at its next request). Their open WebSockets are closed at once (thecore_backend_commons 3.19.0).

There must always be one usable admin: removing the admin flag from the only admin, locking the last unlocked admin and destroying the last admin are all refused.

---

## 2. LDAP / Active Directory

### How it works

When the local password is refused and the password is not blank, every LDAP server is tried in ascending **Priority**:

1. bind as the server's admin user, over the server's [transport](#transport-security) (a server that can't be reached is skipped with a warning, and the next one tried);
2. search **Base DN** for an entry whose **Auth field** equals the typed email;
3. bind as that entry with the typed password;
4. the first server where this works signs the user in.

The user row is then found by email (in any letter case) or created (random local password, no admin), its **auth source** becomes `ldap <server id>`, the name fields are copied (see the table) and the LDAP groups become roles (see [Groups and roles](#groups-and-roles)). A local user whose email is also in LDAP can sign in with either password.

### Turning it on

No environment variable. In RailsAdmin open **Settings → LDAP Servers** and add a server; use **Test connection** on it to check the admin bind, and optionally a user's credentials (it shows the attributes LDAP returns: useful to choose the field names below).

| Field | Default | Meaning |
|---|---|---|
| Host | required | hostname or IP |
| Port | `389` | 1 to 65535; `636` for LDAPS. Host and Base DN together are unique |
| Base DN | required | where users are searched, e.g. `DC=company,DC=com` |
| Admin user | | DN or UPN of the service account used to search |
| Admin password | | its password: **write-only** (never shown, never in API answers; leave it blank in the form to keep the stored one) |
| Transport | `plain` | how to reach the server: see [Transport security](#transport-security) |
| CA certificate | | the customer's CA (PEM), for the "LDAPS verified with the customer's CA" transport |
| Auth field | `userPrincipalName` | required: the LDAP attribute compared with the typed email (`mail` is common too) |
| Priority | `1` | an integer, lower is tried first (same priority: the older server first) |
| Name, Surname, Phone, Code | | names of the **LDAP attributes** copied into the user's `name`, `surname`, `phone`, `code`, when the host's `users` table has those columns (e.g. `givenName`, `sn`, `telephoneNumber`, `employeeID`); a blank field leaves the column alone |

Typical Active Directory server:

| Field | Value |
|---|---|
| Host | `dc1.company.local` |
| Port / Transport | `389` and `LDAP in clear`, or `636` and one of the LDAPS transports |
| Base DN | `DC=company,DC=local` |
| Admin user | `svc-thecore@company.local` |
| Auth field | `userPrincipalName` |
| Name / Surname | `givenName` / `sn` |

Several servers (a primary and a replica, or two domains) are tried in Priority order. The LDAP log names a server only by id, host and port, never with its password or the user's email.

### Transport security

Each server chooses its **Transport**:

| Transport | Use it when |
|---|---|
| LDAP in clear (e.g. 389) | only on a network you fully trust: admin and user passwords travel in clear |
| LDAPS, certificate not verified | the server has a self-signed certificate you can't get the CA of (encrypted, but open to a man in the middle) |
| LDAPS, verified with the customer's CA | the customer's own CA signed the server certificate: paste its PEM in **CA certificate**; the chain and the host name are checked |
| LDAPS, verified with the system CAs | a public CA signed the certificate; the chain and the host name are checked |

A refused certificate makes that server fail (the next one is tried) and **Test connection** says why (`certificate verify failed`). Servers created before 3.16.0 keep their behaviour: *Use SSL* on became "LDAPS, certificate not verified", off became "LDAP in clear". API clients that still send only `use_ssl` get that same meaning.

The admin password is **encrypted in the database** with a key derived from `SECRET_KEY_BASE` (or the host's Active Record encryption keys, if it has them). If `SECRET_KEY_BASE` changes, the stored password can't be read: **Test connection** says to type it again, and sign-in and import skip that server until you do.

### Groups and roles

At every LDAP sign-in and import, each group in the entry's `memberOf` is a role named after the group's CN (`CN=Supervisors,OU=Groups,DC=company,DC=local` → `Supervisors`): an existing role with that name in any letter case, else a new one. Membership of `Administrators`, `Domain Admins`, `Schema Admins`, `Enterprise Admins`, `admins` or `administrators` makes the user admin.

Roles and admin follow the groups, but only what LDAP gave:

- a role LDAP linked is removed when the user leaves the group; a role you assigned by hand, or one the user already had before LDAP saw the group, is never removed;
- admin given by an admin group is taken back when the user is in none; an admin you made by hand is never taken back, and the last admin never is.

### Importing users in bulk

```bash
bundle exec rails ldap:sync_users
```

or, in RailsAdmin, **LDAP Servers → Import LDAP users → Import now**; both run `BackgroundLdapImportJob` on the installation's `_default` queue (watch it in Mission Control at `/jobs`). To run it on a schedule, set the setting **schedules → cron_for_background_ldap_import_job** to a cron expression (e.g. `30 2 * * *`); it is created blank, which means off (unticking its **Enabled** also switches it off, thecore_background_jobs 3.5.0).

Every entry of every server that has the Auth field is created or updated as at sign-in (groups included). The output gives counts per server, never an email. A server that fails is skipped and reported; the job fails only when every server failed. A search that comes back incomplete (e.g. over the server's size limit) counts as a failure for that server.

After a complete search, the server's users it no longer returns, and users whose Active Directory account is disabled, are **locked** (never the last unlocked admin); a disabled account that was never imported is not created. A user the import locked is unlocked when it comes back enabled; a lock you set by hand stays.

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
- no user with that email: for an allowed domain (below) one is created (random password, auth source `google`, no admin, **no role**: it can sign in but do nothing until an admin gives it a role) and signed in;
- a locked user is refused.

A new user is created only when the email's domain is in `OAUTH_ALLOWED_DOMAINS` (comma-separated, any letter case, e.g. `company.com,partner.it`); with it unset, nobody is created and only existing users can sign in with Google. A refusal shows "Your Google account can't sign in here." (translated), never the email.

At the first sign-in the user's Google id is stored on the user; later sign-ins find the user by it, even if the email changed; another Google account with the same email is refused.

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

With any of them missing, Entra ID is off. It is off too when `ENTRA_TENANT_ID` is a shared tenant (`common`, `organizations`, `consumers` or the id of `consumers`): there is no "Sign in with Microsoft" button and no API sign-in, and a warning in the log at boot says why (thecore_auth_commons 3.22.0). **Before updating to 3.22.0, check that `ENTRA_TENANT_ID` is your own directory's id.**

In the [Azure portal](https://portal.azure.com) → **Microsoft Entra ID** → **App registrations** → **New registration**:

1. **Supported account types**: this organizational directory only (single tenant), and put that **Directory (tenant) ID** in `ENTRA_TENANT_ID`. A shared tenant turns Entra ID off.
2. **Redirect URI** (Web):
   ```
   https://yourapp.example.com/users/auth/microsoft/callback
   ```
3. **Certificates & secrets** → new client secret → `ENTRA_CLIENT_SECRET` (copy the value at once).
4. **Overview** → Application (client) ID → `ENTRA_CLIENT_ID`.
5. **API permissions**: Microsoft Graph, delegated `openid`, `profile`, `email`, `User.Read`.

### What happens

As for [Google](#what-happens): "Sign in with Microsoft", existing users sign in, unknown emails get a new user with auth source `entra_id` and no role, locked users are refused. The strategy is `omniauth-entra-id` (scope `openid profile email User.Read`, response type `code`, prompt `select_account` since thecore_auth_commons 3.21.0: Microsoft always asks which account to use, so on a shared PC nobody enters with a colleague's).

At the first sign-in a user is found by the token's `email` claim, which Microsoft advises against relying on ([why](https://learn.microsoft.com/en-us/entra/identity-platform/migrate-off-email-claim-authorization)): hence single tenant only. From then on the stored Entra id is what counts.
Since 3.16.0 the Entra user id (tenant + object id) is stored at the first sign-in and used afterwards, and `OAUTH_ALLOWED_DOMAINS` applies to Entra ID too.

---

## 5. API login

`POST /api/v2/authenticate` (model_driven_api) checks the local password, then LDAP, exactly as the form, refuses a locked user, and returns a JWT: see [REST_API.md](REST_API.md). Its failures count toward the [failed-login limit](#7-failed-login-limit).

The body is `{"auth": {"email": ..., "password": ...}}` (without `auth`: 400). Every later request
sends the token as `Authorization: Bearer <token>` and **only** that way (model_driven_api 3.25.0:
a bare token or another scheme is 401); every answer carries a renewed token in the `Token` header.
The token of a deleted or locked user answers 401. The API OAuth callback
(`/auth/:provider/callback` with an OmniAuth identity) finds the user by provider and Google/Entra
id like the web sign-in, and answers the same body as the login.

### Company account of people who are not Users

An app on another origin can let people who have no `users` row (e.g. employees) sign in with their Google or Entra ID account and get a subject session of model_driven_api (≥ 3.29.0, its [ADR 0008](https://github.com/gabrieletassoni/model_driven_api/blob/release/3/docs/adr/0008-oauth-sign-in-for-non-user-subjects.md)). To turn it on:

1. set the variables of [Google](#3-google) or [Entra ID](#4-microsoft-entra-id) (they turn on the Users' sign-in too). Entra ID needs a single tenant: with a shared one (`common`, `organizations`, `consumers`) this sign-in stays off;
2. set `SUBJECT_OAUTH_RETURN_URL`, the one address of the app the browser goes back to (`https://app.example.com/#/` for an app with hash routing);
3. register one more **Redirect URI** (Web) at the provider: `https://yourapp.example.com/auth/subject/microsoft/callback` (or `google`);
4. in the host app, say who may enter and exchange the login code in a subject login action:

```ruby
# config/initializers, in to_prepare: [:ok, subject], or [reason], the code the app reads in ?error=
Api::SubjectSession.oauth_resolver = lambda do |email:|
  contact = Contact.find_by(email: email.downcase)
  contact ? [:ok, contact] : [:account_not_enabled]
end

# in the subject login action
contact = Api::SubjectLoginCode.redeem(code: params[:code], verifier: params[:verifier])
return [{ error: "login_code_invalid" }, 422] unless contact
```

What the app does:

1. makes a random verifier (32 bytes, URL-safe Base64), keeps it in `sessionStorage`, and navigates (never a `fetch`) to `GET /api/v2/auth/subject/<microsoft|google>?challenge=<URL-safe Base64, no padding, of the verifier's SHA-256>`;
2. reads the end of the URL it is opened on again: `?code=`, valid 60 seconds and once, or `?error=`: the host's reason, `account_not_enabled` (also when the provider gives no email), `cancelled` or `provider_error` (anything else, a wrong start included; the reason is in the backend's log);
3. sends code and verifier to the host's login action, which answers the session token in the `Token` header.

The person is found by the provider's verified email at every sign-in; no token ever travels in a URL.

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

Behind a reverse proxy the client's address is read from `X-Forwarded-For` only when the proxy is trusted: Rails' private ranges by default, otherwise set `config.action_dispatch.trusted_proxies`. The count is one per installation, in the app's own PostgreSQL, whatever the number of Puma workers (`WEB_CONCURRENCY`), and a restart keeps it; while the database table can't be used each process counts in its own memory (thecore_auth_commons 3.19.0; before it, always in memory, so each worker allowed the full limit).
model_driven_api's OAuth callbacks are watched too, and all paths are matched after the `RAILS_RELATIVE_URL_ROOT` prefix. The `429` message follows the browser's language (English, Italian). With device login on (`THECORE_DEVICE_LOGIN=enabled`), the `401` answers of `POST /api/v<N>/auth/device/registration`, `challenge` and `session` count under the same limit (thecore_auth_commons 3.23.0). 3.23.0 also hardens the limit: **update to it**.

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

A new LDAP, Google or Entra ID user has no permission until it has a role. An admin gives roles in RailsAdmin (**Users** or **Roles**); each role carries permissions (`can`/`cannot` + action + model). Admins can do everything except what the installed ATOMs forbid. **Log tables** (every model whose name ends in `Log`: import, integration, export, system logs…) are for admins only, in RailsAdmin and through the API, whatever a role grants (thecore_auth_commons 3.17.0). Details: `thecore_auth_commons`' `docs/agents/authorization.md`.

When a controller of the application (not RailsAdmin, which has its own handling, nor the REST API)
refuses an action (`CanCan::AccessDenied`), `thecore_ui_commons` ≥ 3.7.0 answers: a page request is
redirected with the refusal as an alert, to the sign-in page for an anonymous user, back to the
previous page of the application (or the landing page) for a signed-in one; an XHR or JSON request
gets `403` with `{"error": "<message>"}`.

---

## 9. Environment variables

Set them in the installation's environment (the app container's env file), then restart the app: every one of them is read when the app boots, unless the table says otherwise. Secrets (`*_SECRET`, `ADMIN_PASSWORD`, `SECRET_KEY_BASE*`) never go in a committed file. LDAP has no variable: its servers live in the `ldap_servers` table ([section 2](#2-ldap--active-directory)).

### Local password and sessions

| Variable | Default | Effect | From |
|---|---|---|---|
| `MIN_PASSWORD_LENGTH` | `8` | minimum password length (maximum is always 128) | thecore_auth_commons |
| `SESSION_TIMEOUT_IN_MINUTES` | `31` | an idle web session ends after this; it is also the lifetime of an API token (JWT) and of an OTP subject session (a non-integer or < 1 value: 31, model_driven_api 3.25.0) | thecore_auth_commons, model_driven_api |
| `BASE_DOMAIN` | `example.com` | the first admin is `admin@<BASE_DOMAIN>` (read by the seed) | thecore_auth_commons |
| `ADMIN_PASSWORD` | unset | the first admin's password, read by the seed only when no admin exists; unset → a random one in `storage/admin_initial_password` | thecore_auth_commons |
| `RAILS_RELATIVE_URL_ROOT` | `/` | prefix of every sign-in route (`/<prefix>/users/sign_in`, OAuth callbacks): put it in the redirect URIs too | thecore_ui_commons, model_driven_api |

### API tokens (JWT)

| Variable | Default | Effect | From |
|---|---|---|---|
| `SECRET_KEY_BASE` | required | signs the API tokens (and Rails' cookies) | Rails, model_driven_api |
| `SECRET_KEY_BASE_PREVIOUS` + `SECRET_KEY_BASE_PREVIOUS_EXPIRES_AT` | unset | after rotating `SECRET_KEY_BASE`, tokens signed with the previous key stay valid until that ISO 8601 time, so app users don't have to log in again; ignored without the expiry | model_driven_api |
| `ALLOW_MULTISESSIONS` | unset (several sessions allowed) | `false`: a new login invalidates the user's older API tokens (one session per user) and each renewal invalidates the token just used (one live token per session, model_driven_api 3.25.0) | model_driven_api |
| `CORS_ORIGINS` | unset (any origin) | comma-separated origins (`https://fe.example.com,http://localhost:5173`) allowed cross-origin on `/api/*`, `/cable`, `/rails/active_storage/*` (model_driven_api 3.25.0) | model_driven_api |
| `RAW_SQL_ALLOW_REDUCED` | unset | `true`: `raw/sql` runs even when the `thecore_raw` role protection is reduced; unset, it refuses every query (`protection_reduced`, model_driven_api 3.25.0) | model_driven_api |
| `MODEL_DRIVEN_API_MAX_PAGE_SIZE` | `1000` | largest `page[size]` of the v3 API | model_driven_api |

### WebSocket (Action Cable)

| Variable | Default | Effect | From |
|---|---|---|---|
| `ACTION_CABLE_ALLOWED_ORIGINS` | unset (nothing extra) | comma-separated exact origins (`scheme://host[:port]`, no path, no wildcard) of frontends **on another domain** whose pages may open the WebSocket at `/cable`. Never required: the backend's own origin, its sibling subdomains on the same scheme (thecore_backend_commons 3.21.0), the origins in `FRONTEND_URL`, the local dev servers (`localhost`/`127.0.0.1` on 5173, 3000, 8080), pages without an `Origin` and `file://` are accepted by default (thecore_backend_commons 3.20.0; in 3.19.0 every other frontend had to be listed). See [DEPLOYMENT.md](DEPLOYMENT.md#frontend-origins-cors-and-websockets) | thecore_backend_commons |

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
| `ENTRA_TENANT_ID` | unset | your directory (tenant) id, a single tenant: a shared one (`common`, `organizations`, `consumers`) turns Entra ID off, with a warning at boot (3.22.0) | thecore_auth_commons |

### Who OAuth creates

| Variable | Default | Effect | From |
|---|---|---|---|
| `OAUTH_ALLOWED_DOMAINS` | unset (nobody) | comma-separated email domains, any letter case, for which Google and Entra ID may create a user; unset → only existing users sign in through OAuth. Read at each sign-in | thecore_auth_commons |
| `SUBJECT_OAUTH_RETURN_URL` | unset (off) | the app's address the browser goes back to after the sign-in of [people who are not Users](#company-account-of-people-who-are-not-users) | model_driven_api |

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

# The frontend; frontends on sibling subdomains of the backend need nothing,
# one on another domain goes in FRONTEND_URL (comma list) or ACTION_CABLE_ALLOWED_ORIGINS
FRONTEND_URL=https://app.company.com
# ACTION_CABLE_ALLOWED_ORIGINS=https://app.partner.com

# Failed-login limit
THECORE_LOGIN_FAILURES_PER_MINUTE=20

# Who Google / Entra ID may create (unset = nobody)
OAUTH_ALLOWED_DOMAINS=company.com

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
