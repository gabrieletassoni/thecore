# REST API Reference — Model Driven API

The `model_driven_api` gem provides a schema-driven REST API: every ActiveRecord model in the application gets a full set of CRUD endpoints automatically, with no per-model controller or route configuration required.

> **See also:** [GUIDE.md §5 Model anatomy](GUIDE.md#5-model-anatomy) for how to configure JSON serialisation per model using the `Api::ModelName` concern.

---

## Goals

- Comprehensive CRUD API generated automatically from ActiveRecord models and migrations.
- Client-driven JSON presentation: the client specifies which fields and associations to include in the response **without changing backend code** — overcoming a key limitation of plain REST versus GraphQL.

---

## Quick start

A new Thecore application already has the gem, and every model you add gets its endpoints. From the application's folder:

```bash
bin/rails generate model Location name:string:index description:text
bin/rails generate model Product name:string:index code:string:uniq location:references
bin/rails db:migrate
bin/rails thecore:db:seed
bin/rails server
```

The seed creates the first admin, `admin@<BASE_DOMAIN>` (`admin@example.com` by default). Its password is `ADMIN_PASSWORD` when set, otherwise a random one in `storage/admin_initial_password` ([AUTHENTICATION.md](AUTHENTICATION.md#first-admin)).

```bash
# sign in: the token is in the answer's Token header
TOKEN=$(curl -si http://localhost:3000/api/v2/authenticate -H 'Content-Type: application/json' \
  -d "{\"auth\":{\"email\":\"admin@example.com\",\"password\":\"$(cat storage/admin_initial_password)\"}}" \
  | grep -i '^token:' | cut -d' ' -f2 | tr -d '\r')

curl -s "http://localhost:3000/api/v2/products?always_ok=true" -H "Authorization: Bearer $TOKEN"
```

To explore the endpoints, open `http://localhost:3000/info/swagger` after signing in to the admin UI, or save the application's own [OpenAPI document](#swagger) and import it in Insomnia, Postman or Bruno:

```bash
curl -s http://localhost:3000/api/v2/info/swagger -H "Authorization: Bearer $TOKEN" > swagger.json
```

---

## Cross-origin (CORS)

A frontend served from another origin can call `/api/*`, `/cable` and the Active Storage file URLs
the API returns (downloads with `fetch`): `/rails/active_storage/*`, or `/blobs/*`, `/disk/*` and
`/representations/*` on installations whose Active Storage prefix is `/` (when Active Storage is under the app's routes prefix).
Both the blob redirect (302) and the file it points to carry the CORS headers (model_driven_api
3.25.2). The backend owns CORS, preflights included: an nginx in front of it must not add or answer CORS
itself (duplicated `Access-Control-*` headers break browsers). The server allows the origins in its `CORS_ORIGINS` setting (unset:
any origin); ask the backend team to add your frontend's origin (local dev servers included) on
installations that restrict it. No cookies are sent cross-origin: use the `Bearer` token.

Why this is safe, what to check behind a reverse proxy and how WebSocket origins work: [DEPLOYMENT.md, Frontend origins](DEPLOYMENT.md#frontend-origins-cors-and-websockets).

## Standards

| Concern | Library |
|---|---|
| Authentication | [JWT](https://github.com/jwt/ruby-jwt) |
| Authorisation | [CanCanCommunity/cancancan](https://github.com/CanCanCommunity/cancancan) |
| Filtering / search | [Ransack](https://github.com/activerecord-hackery/ransack) |
| Routing | Catch-all rule mapping every AR model to CRUD endpoints |

---

## HTTP status codes and error bodies

Every error answer is JSON with an `error` key (a string), unless noted. Since model_driven_api
3.25.0 the answers below are the same in production and in the test environment.

| Code | When | Body |
|---|---|---|
| 200 / 201 | Success (201 after a create) | the record(s) |
| 204 | v3 destroy | none |
| 400 | A client mistake: a body that is not valid JSON (`{"error": "The request body is not valid JSON"}`, a duplicate key included), login without `auth`, create without the model key, `ids` missing on a multi action, a non-hash `a`, v3 `filter`/`page`/`include` errors, raw/sql errors in v2 | `{"error": "<what is wrong>"}` |
| 401 | Not authenticated: no token, an invalid, expired or non-`Bearer` token, wrong credentials | `{"error": "AuthenticationError"}` (login) or `{"error": "Token Invalid or Expired token"}`; header `WWW-Authenticate: Token realm=Application`, no `Token` header |
| 403 | Authenticated, but the abilities refuse it | `{"error": "You are not authorized to access this page."}` (or a specific message, e.g. `You cannot demote yourself`) |
| 404 | No such record, model or custom action | `{"error": "Couldn't find Role with 'id'=\"9\""}` or `{"error": "Not found"}`; **a v2 index with no records answers 404 with `[]`** unless `always_ok=true` |
| 409 | Optimistic lock: someone saved the record first | `{"error": "Attempted to update a stale object: Role."}` |
| 413 | v3 raw/sql result too large | `{"error": "raw_sql_failed", "reason": "result_too_large"}` |
| 422 | Validation failed, a unique value taken, the record still referenced, raw/sql refused | `{"error": "Name can't be blank"}`, `{"error": "A record with the same unique values already exists"}`, `{"error": "The record is still referenced"}` |
| 500 | A server bug | `{"error": "Internal server error", "request_id": "<id>"}`: quote the `request_id` when you report it (the details are only in the server log) |

A client should show `error` to the user and branch on the **status**, never on the text of a
500.

---

## Authentication & Token Management

The API implements a **stateless JWT (JSON Web Token)** authentication mechanism with two distinct phases:

1. **Initial Authentication:** Exchanging credentials for the first token.
2. **Session Maintenance:** Using a **Sliding Expiration** strategy where every subsequent successful request issues a fresh token.

### 1. Initial Authentication (Login)

```
POST /api/v2/authenticate
```

Body:

```json
{
  "auth": {
    "email": "admin@example.com",
    "password": "secret"
  }
}
```

Upon successful authentication, the server returns two critical pieces of data:

1. **Response Body:** The User object.
2. **Response Header:** The initial JWT in the `token` header.

Example response body:

```json
{
  "id": 219,
  "email": "admin@example.com",
  "created_at": "2025-12-10T07:57:54.336Z",
  "admin": true,
  "locked": false,
  "locale": "en",
  "roles": []
}
```

Example response headers:

```http
HTTP/1.1 200 OK
content-type: application/json; charset=utf-8
token: eyJhbGciOiJIUzI1NiJ9.eyJ1c2VyX2lkIjoyMTksImV4cCI6MTc2NjQ3ODMwN30...
```

### 2. Using the Token

Send the token on every request **exactly** like this:

```
Authorization: Bearer <token>
```

Since model_driven_api 3.25.0 this is the only accepted form for a user's token: a bare token
(`Authorization: <token>`), another scheme (`Token <token>`, lowercase `bearer`) or the token in a
query parameter answers **401**. Machine-to-machine tokens are read by their own command and are not affected. With axios:

```js
api.interceptors.request.use((config) => {
  const token = localStorage.getItem("token");
  if (token) config.headers.Authorization = `Bearer ${token}`;
  return config;
});
```

The login body must nest the credentials under `auth`; a body without it answers
`400 {"error": "auth[email] and auth[password] are required"}`.

### 3. Sliding Expiration (Token Renewal)

Instead of a fixed expiration that forces a re-login, the API issues a **brand new token** in the response header of every successfully authenticated request.

**Renewal flow:**

1. The client sends its current token in the `Authorization` header.
2. The server verifies the token and sets `@current_user`.
3. Before responding, the server generates a new JWT and sets it in the response header:

```ruby
response.set_header("Token", JsonWebToken.encode(user_id: current_user.id))
```

**Client-side implementation guide:**

1. **Login:** Call `/api/v2/authenticate` and store the `token` from the response header.
2. **Subsequent requests:** Attach the stored token as `Authorization: Bearer <token>`.
3. **Update storage:** After every response, check for a `Token` header.
   - **If present:** Immediately replace the stored token with the new value.
   - **If absent:** Continue using the existing token (unless the response was 401/403).

**Lifetime:** a token expires `SESSION_TIMEOUT_IN_MINUTES` after it was issued (default 31; the
server's setting, not the client's). Every token carries `exp`.

**Expose the header:** the server lists `Token` in `Access-Control-Expose-Headers`, so a browser
frontend on another origin can read it (`response.headers.token` in axios).

**Single session** (only where the server sets `ALLOW_MULTISESSIONS=false`): a login invalidates the user's other tokens, and each renewal invalidates the
token just used, so always send the **latest** token and avoid two requests in flight with the same
one.

**Failure scenarios:**

If the token is expired, has an invalid signature, belongs to a deleted or locked user, or is not
sent as `Bearer`, the server returns 401 and does **not** include a new token in the header. The
client must perform the Initial Authentication (login) again.

### 4. Heartbeat / Token Refresh

```
GET /api/v2/info/heartbeat
```

Returns a new token without performing any other action. Use this to keep a session alive without making a real request.

---

## CRUD endpoints

All model endpoints require authentication. Replace `:model` with the pluralised, snake_case model name (e.g. `users`, `vehicles`).

| Action | Method | URL | Body |
|---|---|---|---|
| List | `GET` | `/api/v2/:model` | — |
| Show | `GET` | `/api/v2/:model/:id` | — |
| Search | `POST` | `/api/v2/:model/search` | Ransack `q` hash |
| Create | `POST` | `/api/v2/:model` | Model attributes |
| Update | `PUT` | `/api/v2/:model/:id` | Full model attributes |
| Patch | `PATCH` | `/api/v2/:model/:id` | Partial model attributes |
| Delete | `DELETE` | `/api/v2/:model/:id` | — |

Bodies carry the attributes under the model's key, singular (`user`) or plural (`users`): both are
accepted. A create with neither answers `400 {"error": "The body must carry the attributes under user
or users"}` (before 3.25.0 it saved an empty record). In bodies `id` and `updated_at` are ignored;
`created_at` is writable. What a user may create or change is decided by the server's abilities,
checked on the record **as it will be saved**: a user allowed to manage only their own records gets
403 when the body moves a record to someone else.

On their own `users` record a user cannot change `admin`, `locked`, `role_ids`/`roles` or a secret
column (403), nor delete themselves (403); the password changes with `password` +
`password_confirmation`.

| Action | Method | URL | Notes |
|---|---|---|---|
| Update many | `PUT`/`PATCH` | `/api/v2/:model/0/multi?ids=1,2` | body under the model key; at most 200 ids; 400 without `ids` |
| Delete many | `DELETE` | `/api/v2/:model/0/multi?ids=1,2` | all or nothing (one blocked → 422, nothing deleted); at most 200 ids |

### Create body example

```json
{
  "user": {
    "email": "new@example.com",
    "admin": false,
    "password": "secret123",
    "password_confirmation": "secret123"
  }
}
```

### Update body example (partial update supported)

```json
{
  "user": {
    "email": "updated@example.com"
  }
}
```

---

## Filtering, Searching, and Pagination

The controller unifies params via `request.parameters`, so the filtering logic is **identical** whether parameters are passed as a Query String (GET) or as a JSON Body (POST to the `/search` endpoint).

### Pagination and counting

| Parameter | Type | Effect |
|---|---|---|
| `page` | Integer | Page number to retrieve |
| `per` | Integer | Records per page (works with `page`) |
| `count` | Any | If present and non-empty (and no `page`), returns `{ "count": N }` instead of records (200 also when 0) |
| `always_ok` | Any | An empty result answers 200 `[]` instead of 404 `[]` |

The response header `Content-Range: <table> <from>-<to>/<total>` carries the total. A filter on a
field the server does not allow to search (`q[secret_eq]`, a typo) is ignored: you get the
unfiltered list, so check field names (the server logs the ignored keys).

### Ransack filters (`q` parameter)

The `q` parameter drives filtering via the [Ransack](https://github.com/activerecord-hackery/ransack) gem. Basic structure: `q[field_name_predicate]=value`.

| Predicate | Effect |
|---|---|
| `_eq` | Equal to |
| `_cont` | Contains (LIKE %value%, case-insensitive) |
| `_start` | Starts with |
| `_end` | Ends with |
| `_gt` / `_lt` | Greater than / Less than |
| `_gteq` / `_lteq` | Greater than or equal to / Less than or equal to |
| `_in` | Included in a list (accepts an array) |
| `_present` | Non-null values (`1` or `true`); use `_blank` for nulls |

Sorting: `q[s]=field_name asc` or `q[s]=field_name desc`.

See the [Ransack documentation](https://github.com/activerecord-hackery/ransack/wiki) for the full predicate reference.

### Client-side field selection (`a` parameter)

The `a` (or `json_attrs`) parameter lets the client specify exactly which fields to receive without changing any backend code:

| Key | Type | Effect |
|---|---|---|
| `only` | Array | Include only these fields |
| `except` | Array | Exclude these fields |
| `methods` | Array | Include results of these model methods (see the rules below) |
| `include` | Object | Include associated models (accepts the same keys recursively) |

Example — select specific fields and a method:

```bash
GET /api/v2/projects?a[only][]=id&a[only][]=name&a[methods][]=customer_id
```

Returns:

```json
[
  {
    "id": 12,
    "name": "Plant maintenance",
    "customer_id": 3
  }
]
```

What a client may ask for follows conventions (model_driven_api >= 3.18.0, its ADR 0006), with no list to maintain:

- `include` accepts real associations only.
- Secrets a model hides by default (a hidden column named like a secret, such as Devise's `encrypted_password`) never come back.
- `methods` serves the methods the model declares in `json_attrs[:methods]`, columns, associations, `<association>_ids`, and public methods written in the app or in a Thecore ATOM (not ending in `!` or `=`, without required arguments), which run read-only.

Anything else is dropped from the response and logged; the response stays 200. A frontend that needs another method asks for it to be declared in the model's `json_attrs[:methods]`.

---

## Practical Examples: GET vs POST

Since the filtering logic is identical for both methods, choose based on query complexity:

- **GET** — simple queries, easy to share as a URL.
- **POST** to `/search` — complex nested queries, avoids URL length limits, more readable.

### Scenario A — Simple search with pagination

Find users whose name contains "Mario", page 2, 10 per page.

**GET:**

```
GET /api/v2/users?q[name_cont]=Mario&page=2&per=10
```

**POST:**

```json
POST /api/v2/users/search

{
  "q": { "name_cont": "Mario" },
  "page": 2,
  "per": 10
}
```

### Scenario B — Advanced search with sorting and field selection

Find orders where `total_price > 50`, user email ends with `@test.com`, sorted by creation date descending, returning only `id`, `total_price`, and the associated user's `email`.

**GET:**

```
GET /api/v2/orders?q[total_price_gt]=50&q[user_email_end]=@test.com&q[s]=created_at desc&a[only][]=id&a[only][]=total_price&a[include][user][only][]=email
```

**POST:**

```json
POST /api/v2/orders/search

{
  "q": {
    "total_price_gt": 50,
    "user_email_end": "@test.com",
    "s": "created_at desc"
  },
  "a": {
    "only": ["id", "total_price"],
    "include": {
      "user": { "only": ["email"] }
    }
  }
}
```

### Scenario C — Multiple values (OR) with `_in`

Find products where status is `"new"` **or** `"refurbished"`.

**GET:**

```
GET /api/v2/products?q[status_in][]=new&q[status_in][]=refurbished
```

**POST:**

```json
POST /api/v2/products/search

{
  "q": { "status_in": ["new", "refurbished"] }
}
```

### Scenario D — Count only

Know how many active users exist without downloading data.

**GET:**

```
GET /api/v2/users?q[active_eq]=true&count=true
```

**POST:**

```json
POST /api/v2/users/search

{
  "q": { "active_eq": true },
  "count": true
}
```

Expected response:

```json
{ "count": 156 }
```

---

## API v3 (JSON:API)

The same models under `/api/v3/`, with [JSON:API](https://jsonapi.org) envelopes. Same login
(`POST /api/v3/authenticate`), same `Authorization: Bearer` token and renewal.

| Action | Method | URL |
|---|---|---|
| List | `GET` | `/api/v3/:model?filter[field]=x&sort=-name&page[number]=1&page[size]=20&include=users&fields[roles]=name` |
| Show | `GET` | `/api/v3/:model/:id` |
| Create | `POST` | `/api/v3/:model` with `{"data": {"attributes": {...}}}` |
| Update | `PATCH` (or `PUT`) | `/api/v3/:model/:id` with `{"data": {"attributes": {...}}}` |
| Delete | `DELETE` | `/api/v3/:model/:id` → 204 |

```json
{"data": [{"id": "10", "type": "roles", "attributes": {"name": "Admin"}, "relationships": {}}],
 "included": [], "meta": {"total": 1}}
```

- `filter[field]=x` matches exactly, `filter[field][]=a&filter[field][]=b` either; unknown or
  secret fields are ignored. `filter` that is not a hash → 400.
- `page[number]` from 1, `page[size]` default 20, at most 1000 (the server's
  `MODEL_DRIVEN_API_MAX_PAGE_SIZE`); a bad value → 400 naming it; a page past the last → 200 with
  empty `data`. An empty list is 200 (never 404).
- `include=` (empty) drops the default sideloads; an unknown relationship → 400.
- Attributes are the same fields v2 returns by default; secrets are never returned.
- Custom actions and raw/sql answer plain JSON on v3 too.

---

## Custom actions

A custom (non-CRUD) action is a method of the model's `Endpoints::<Model>` class, a
`NonCrudEndpoints` subclass, added with `class_eval` inside `to_prepare` (see
[GUIDE.md §5](GUIDE.md#custom-rest-actions-endpointstcpconnection)). It is reached through a
dedicated route, in v2 and v3 alike:

```
GET    /api/v2/:model/custom_action/:action_name        # no record id
GET    /api/v2/:model/custom_action/:action_name/:id    # with a record id
POST   /api/v2/:model/custom_action/:action_name
PUT    /api/v2/:model/custom_action/:action_name/:id
PATCH  /api/v2/:model/custom_action/:action_name/:id
DELETE /api/v2/:model/custom_action/:action_name/:id
```

or through the `do` query parameter on the CRUD routes (the CRUD check of that route runs first,
e.g. `can :show` on the record for `GET /:model/:id?do=`):

```
GET  /api/v2/:model?do=action_name          # collection-level action
GET  /api/v2/:model/:id?do=action_name      # member-level action
PUT  /api/v2/projects/7?do=bulk_update_rows # an action that writes
```

Examples:

```js
// the worked hours of a user
await api.get("/time_tables/custom_action/worked_hours", { params: { user_id: 12, from, to } });
// print a label
await api.get(`/printers/${printerId}`, { params: { do: "print_single_barcode", barcode: "B123" } });
```

Rules (model_driven_api 3.25.0):

- **Response**: the action's own JSON body and status, plain JSON also on v3 (never a JSON:API
  envelope). `a[...]` applies to it as to CRUD answers.
- **Unknown action**: `404 {"error": "Not found"}`. Only methods the endpoint defines are actions
  (generic Ruby methods such as `to_json` are not).
- **Authentication**: a JWT, except for actions the endpoint declares `public_action` (e.g. the push
  VAPID key, an OTP request): those need none, and never receive a `current_user_id` from the
  client. Subject actions (a person who is not a user, such as an employee) take the employee session token instead.
- **Authorization**: each action checks what it needs itself. An installation can additionally turn
  on the setting `security.authorize_custom_actions`: then every non-public action needs the CanCan
  permission named after it (`can :worked_hours, TimeTable`, `can :print_single_barcode, Printer`),
  otherwise **403**. It is **off** by default; it is turned on per installation only after the
  frontend developers confirmed the list of actions their app calls and the roles grant them. If you
  add a call to a new action, tell the backend team so the permission is granted.
- **Machine clients** may put their machine token in `do=<action>-<token>` (RFID readers); browsers
  use `Authorization: Bearer`.

---

## Printing labels (printers)

Where the installation has network printers (thecore_print_commons 3.5.0):

```js
// print one label on printer 3: each line of its template's translation matrix names a parameter
await api.post("/printers/custom_action/print_single_barcode", { id: 3, description: "Bolt M8", location: "A1" });
// same action on the printers route
await api.get(`/printers/${printerId}`, { params: { do: "print_single_barcode", description: "Bolt M8" } });
```

- **Answer**: `200 {"info": "Print job sent in background to <ip> on port <port>"}` means the label was
  queued, not printed (an unreachable printer fails later). `403` the user may not print on that
  printer (every signed-in user may, unless the installation restricts it), `404` no such printer,
  `422 {"error": "printer has no print template"}`.
- **Values**: each `$name` in the template is replaced by the parameter `name` (empty when you don't
  send it). `^` and `~` are removed from values (they are ZPL commands), and `token`, `request_url`,
  `remote_ip`, `request_verb`, `request_id` never reach a label.
- **`is_online`**: every printer in a CRUD answer carries `is_online`, refreshed at most every 30
  seconds per printer.

---

## Push notifications (Web Push)

All under `/api/v2/push_subscribers/custom_action/` (v3 works too).

| Method | Action | Who | Body | Answer |
|---|---|---|---|---|
| `GET` | `vapid_public_key` | anyone (no token) | — | `{"vapid_public_key": "<key>"}` |
| `POST` | `subscribe` | any signed-in user | `{endpoint, p256dh, auth, user_agent}` (the browser's `PushSubscription`) | 201 new / 200 updated, the subscriber **without** `p256dh`/`auth` |
| `POST` | `send_push` | users with `can :create, PushMessage` | `{push_subscriber_id, title, body, url?, icon?}` or `{push_subscriber_ids: [...], ...}` | 201 the message, or `{created: [...], failed: [ids]}`; 404 unknown subscriber; 422 missing title/body |
| `POST` | `broadcast_push` | users with `can :broadcast_push, PushMessage` | `{title, body, url?, icon?, message_type?}` | 201 `{enqueued: N}` |
| `POST` | `acknowledge` | the recipient only | `{push_message_id, received?: true, read?: true}` | 200 the message; 404 for a message that is not yours |

The sender of a message is always the signed-in user: a `sender_user_id` in the body is ignored. A
user without the permission gets 403; the roles that may send are configured per installation. A
failure answers `500 {"error": "Push could not be sent"}`. Subscribers' keys (`p256dh`, `auth`) are
never returned by any endpoint.

---

## Info API

These endpoints expose metadata about the application. All except `/version` require authentication
(`Authorization: Bearer`).

### Version

```
GET /api/v2/info/version
```

Returns the application version. No authentication required.

```json
{ "version": "3.2024.3.15" }
```

### Heartbeat

```
GET /api/v2/info/heartbeat
```

Returns a new token. Use to keep a session alive.

### Roles

```
GET /api/v2/info/roles
```

Returns all defined roles.

### Schema

```
GET /api/v2/info/schema
```

Returns all models accessible to the current user, with their field types, associations, and available custom actions:

```json
{
  "vehicles": {
    "id": "integer",
    "plate": "string",
    "status": "string",
    "associations": {
      "has_many": ["assignments"],
      "belongs_to": []
    },
    "methods": ["archive"]
  }
}
```

### DSL

```
GET /api/v2/info/dsl
```

Returns the `json_attrs` configuration for each model — which fields are included in list/show responses by default. Use this to drive automatic UI generation.

```json
{
  "vehicles": {
    "except": ["lock_version", "created_at", "updated_at"],
    "include": ["assignments"]
  }
}
```

### Translations

```
GET /api/v2/info/translations?locale=it
```

Returns all i18n translations for model and attribute names. The `locale` parameter defaults to `it`; a locale the server does not have answers the `it` translations. Use the `activerecord.models` and `activerecord.attributes` keys to align client-side labels with the backend.

### Settings

```
GET /api/v2/info/settings
```

Returns the application settings as `{namespace: {key: value}}`; secret settings have the value `null`.

### Server clock

```
GET /api/v2/info/ntp
```

`{"server_time_utc": "2026-12-13T10:26:10.224Z"}` (also with an employee session token).

### Swagger

```
GET /api/v2/info/swagger
```

Returns the self-generated OpenAPI/Swagger specification for all models in the application (alias
`/info/openapi`; `/api/v3/info/swagger` for v3). The spec reflects the actual models present at
runtime. Since model_driven_api 3.25.0 it **requires authentication**: a JWT, or a signed-in
RailsAdmin session in the same browser (the Swagger UI page below works for signed-in users).

#### Swagger UI page

`GET /info/swagger` (from `thecore_ui_commons` ≥ 3.7.0, public, no sign-in) redirects (`302`) to the
page of the highest API version the application serves, `/info/swagger/v3` when both v2 and v3 exist
(`/info/swagger/v2` when none is found). Sign in to RailsAdmin first: the spec needs a signed-in user. `/info/swagger/<version>` shows Swagger UI 5 on that version's
spec, with a link to each other version above it. It loads nothing from the Internet (Swagger UI is
served by the application itself at `/info/swagger-ui/<swagger-ui version>/`), so it also works on a
customer LAN without Internet access; it reads the spec from the same host
(`<RAILS_RELATIVE_URL_ROOT>/api/<version>/info/swagger.json`) and ignores `?url=` / `?configUrl=` in
the address bar. A version the application does not serve (`/info/swagger/v99`, `/info/swagger/V2`)
and `/info/swagger.json` answer `404`.

---

## Raw SQL

```
POST /api/v2/raw/sql
```

Executes a read-only SQL query directly on the underlying PostgreSQL database. Intended for complex reporting queries that cannot be expressed with Ransack.

**Restrictions:**

- Exactly one `SELECT` (CTEs allowed); no writes, no `FOR UPDATE`, no `SELECT INTO`, no locking or
  sleeping functions; at most 100 KB of SQL, 15 s, 10 MB of result.
- v2: the query **must** return a `result` key using `json_agg` or `jsonb_agg`; you get that value.
  v3 (`POST /api/v3/raw/sql`): you get the rows as a plain JSON array.
- It runs as a restricted database role: secret columns (`*password*`, `*token*`, `*_key*`, …), and
  the tables `users`' secrets, `ldap_servers`, `thecore_settings`, `used_tokens`, `push_subscribers`,
  `integration_logs` are not readable, so `SELECT *` / `json_agg(u)` on `users` is refused: list
  the columns you need.
- Where the server could not set the role up (the protection is reported by
  `GET /api/v2/info/raw_sql` as `reduced`), every query is refused with `protection_reduced` unless
  the installation explicitly allows it.

Errors (v2 always 400; v3 422, or 413 for a result too large), never PostgreSQL's own message:

```json
{"error": "raw_sql_rejected", "reason": "only_single_select"}
{"error": "raw_sql_rejected", "reason": "not_permitted"}
{"error": "raw_sql_rejected", "reason": "protection_reduced"}
{"error": "raw_sql_failed", "reason": "query_error", "sqlstate": "22012"}
{"error": "raw_sql_failed", "reason": "timeout"}
{"error": "Query must return a key called result"}
```

### Request body

```json
{
  "query": "SELECT json_agg(u) AS result FROM users u WHERE u.active = true"
}
```

### Simple example

```sql
SELECT json_agg(u) AS result
FROM users u
WHERE u.active = true;
```

### Complex example with CTE

For queries joining multiple tables, use a CTE to keep the logic readable and to allow the SQL engine to optimise each step independently:

```sql
WITH pick_data AS (
  SELECT
    p.id,
    p.quantity,
    COALESCE(SUM(pr.quantity), 0) AS quantity_detected,
    json_agg(
      jsonb_build_object('id', pr.id, 'quantity', pr.quantity)
    ) AS project_rows
  FROM picks p
  LEFT JOIN project_rows pr ON pr.pick_id = p.id
  WHERE p.project_id = 16130
  GROUP BY p.id
)
SELECT jsonb_agg(pick_data) AS result
FROM pick_data;
```

The outer `SELECT jsonb_agg(...) AS result` is mandatory — the API reads the `result` key from the query output.

---

## ActiveStorage: File Uploads and Deletions

Rails models using `has_many_attached` expose their attachments through the API. Uploads require `multipart/form-data`; deletions use a virtual `remove_<attribute>` attribute.

### Uploading files (POST / PATCH)

Use `FormData` — do **not** set `Content-Type: application/json`. The browser (or HTTP client) must generate the `multipart/form-data` boundary automatically.

```javascript
const formData = new FormData();
formData.append('product[title]', title);

// Append each file individually — passing an array directly does not work
selectedFiles.forEach(file => {
  formData.append('product[assets][]', file);
});

await fetch('/api/v2/products', { method: 'POST', body: formData });
```

> **Common pitfall:** Never set `Content-Type: multipart/form-data` manually. The browser must set it automatically so the correct `boundary` is included.

**Raw HTTP equivalent:**

```http
POST /api/v2/products HTTP/1.1
Content-Type: multipart/form-data; boundary=----WebKitFormBoundary7MA4YWxkTrZu0gW

------WebKitFormBoundary7MA4YWxkTrZu0gW
Content-Disposition: form-data; name="product[title]"

My New Product
------WebKitFormBoundary7MA4YWxkTrZu0gW
Content-Disposition: form-data; name="product[assets][]"; filename="photo.jpg"
Content-Type: image/jpeg

(binary data)
------WebKitFormBoundary7MA4YWxkTrZu0gW--
```

### Camera and gallery input (React / PWA)

```jsx
{/* Opens the rear camera directly on mobile */}
<input type="file" accept="image/*" capture="environment" multiple onChange={handleFileChange} />

{/* Lets the user choose between camera and gallery */}
<input type="file" accept="image/*" multiple onChange={handleFileChange} />
```

| `capture` value | Behaviour |
|---|---|
| `"environment"` | Opens rear camera directly |
| `"user"` | Opens front camera (selfie) |
| _(absent)_ | Device prompts: Take Photo or Photo Library |

### Deleting attachments (PATCH)

Send the ActiveStorage attachment IDs to remove via the `remove_<attribute>` virtual attribute:

```javascript
const formData = new FormData();

// New files to add (optional)
newFiles.forEach(file => formData.append('product[assets][]', file));

// IDs of existing attachments to delete
idsToRemove.forEach(id => formData.append('product[remove_assets][]', id));

await fetch(`/api/v2/products/${productId}`, { method: 'PATCH', body: formData });
```

**Raw HTTP equivalent:**

```http
PATCH /api/v2/products/100 HTTP/1.1
Content-Type: multipart/form-data; boundary=----WebKitFormBoundaryXyZ123

------WebKitFormBoundaryXyZ123
Content-Disposition: form-data; name="product[remove_assets][]"

12
------WebKitFormBoundaryXyZ123
Content-Disposition: form-data; name="product[remove_assets][]"

45
------WebKitFormBoundaryXyZ123--
```

---

## References

- [Billy Cheng](https://medium.com/@billy.sf.cheng/a-rails-6-application-part-1-api-1ee5ccf7ed01) — JWT implementation on top of Devise
- [Daniel](https://medium.com/@tdaniel/passing-refreshed-jwts-from-rails-api-using-headers-859f1cfe88e9) — Token refresh via response headers

License: [MIT](https://opensource.org/licenses/MIT)
