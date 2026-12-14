# Deploying a Thecore backend

## Frontend origins: CORS and WebSockets

A Thecore backend usually serves a frontend (React, Vue) that lives on **another address**, for
example the backend at `https://api.company.com` and the frontend at `https://app.company.com`. The
browser treats them as two different *origins* (an origin is `scheme://host[:port]`: the address
without the path). Two browser rules apply, and **the backend handles both by itself**: with the
usual installation variables there is nothing to configure on nginx, on the customer's proxy or in
the frontend.

### 1. CORS: REST calls and file downloads

**What it is.** CORS (Cross-Origin Resource Sharing) is a rule of the *browser*, not of the server:
before a page on `https://app.company.com` may read an answer from `https://api.company.com`, the
browser asks the backend "do you accept calls from this origin?" and the backend answers with
`Access-Control-Allow-*` headers. Programs that are not browsers (curl, mobile apps, other servers)
ignore CORS completely.

**Who answers.** The backend itself (the `model_driven_api` ATOM, with `rack-cors`) is the **only**
place that answers CORS, for:

- the REST API (`/api/...`);
- the WebSocket endpoint (`/cable`);
- file downloads through Active Storage: `/blobs/...`, `/disk/...` and `/representations/...` on
  every SPOT installation (Active Storage under the app's routes prefix), `/rails/active_storage/...`
  elsewhere; both the download link (a redirect) and the file it points to (model_driven_api 3.25.2).

**No proxy needs CORS configuration**, and none should add it: two layers adding
`Access-Control-Allow-Origin` give the browser a duplicated header, which it refuses.

**Why "any origin" (`*`) is safe here.** By default the backend accepts calls from any origin. This
is safe because the API is authenticated with a **Bearer token** that the frontend sends in the
`Authorization` header, never with cookies: a malicious page on another site cannot read the
user's token, so it can call the API only as an anonymous visitor, exactly as curl could.

**Optional: `CORS_ORIGINS`.** An installation that wants to restrict it anyway lists the allowed
origins, comma-separated:

```env
CORS_ORIGINS=https://app.company.com,http://localhost:5173
```

### 2. WebSockets: real-time notifications

**What it is.** The WebSocket (`/cable`, Action Cable) carries real-time notifications. The browser
sends the page's origin in the `Origin` header when it opens the connection, and the backend
accepts only the origins it knows: this stops another website from opening a WebSocket in the
user's name.

**Automatic since thecore_backend_commons 3.20.0.** The backend accepts by itself:

| Origin | Where it comes from |
| --- | --- |
| the backend itself | its own address, also as seen through a reverse proxy (`X-Forwarded-Proto` / `X-Forwarded-Host`) |
| every frontend on a sibling subdomain (3.21.0) | the backend's own address: backend `api.company.com` accepts `https://planner.company.com`, `https://maintainer.company.com`, ... |
| the frontend(s) in `FRONTEND_URL` | the variable every installation already sets, one URL or a comma-separated list (`https://app.company.com/login` gives `https://app.company.com`) |
| local frontend dev servers | `http://localhost:5173`, `:3000`, `:8080` and the same on `127.0.0.1` |
| native and mobile apps | no `Origin` header, or `file://` |

**The sibling rule.** A sibling is any address that ends with the backend's address minus its first
part, on the same scheme: for the backend `mytask-admin.labs.company.com`, every
`https://<something>.labs.company.com`. Look-alikes are refused (`https://xlabs.company.com`,
`https://planner.labs.company.com.attacker.io`), and so is `http://` when the backend is on
`https://`. There is no sibling rule when the backend is reached by IP address (`https://10.0.0.5`)
or by a one-word name (`https://backend`): there only the addresses above count. Why this is safe
enough: the WebSocket is authenticated by the user's token anyway; the origin check is an extra
defence against *other* websites, and whoever controls a subdomain of the installation's domain
already controls the installation's domain.

**`ACTION_CABLE_ALLOWED_ORIGINS` is only for frontends on another domain**, never required.
Example: the backend at `api.company.com` and a frontend at `app.partner.com`.

```env
FRONTEND_URL=https://app.company.com
# only for a frontend on another domain (or list it in FRONTEND_URL):
ACTION_CABLE_ALLOWED_ORIGINS=https://app.partner.com
```

A blank or invalid `FRONTEND_URL` is reported as a warning in the backend log at boot. A refused
page shows `Request origin not allowed: <origin>` in the backend log: add that origin to
`ACTION_CABLE_ALLOWED_ORIGINS` if it is a legitimate frontend.

### 3. Behind a reverse proxy

Typical case: the customer's proxy → our nginx → the backend. Nothing about origins has to be set
on the customer's proxy. Check only that:

- the proxy forwards the `Origin`, `Authorization` and `Access-Control-Request-*` headers
  **unchanged** (proxies do by default) and does not add CORS headers of its own;
- `/cable` forwards the WebSocket upgrade (`Upgrade: websocket`, `Connection: upgrade`); without it
  the backend logs `Failed to upgrade to WebSocket`;
- `FRONTEND_URL` is the address users type in the browser for the frontend.

The backend recognises its own public address (and so its sibling frontends) from the `Host`
header, or `X-Forwarded-Host` / `X-Forwarded-Proto` when a proxy sets them: proxies forward `Host`
unchanged by default. If a proxy rewrites it or drops `X-Forwarded-Proto` in front of an `https`
site, the frontend in `FRONTEND_URL` still works; list the other frontends there too.

Quick check from any machine (expects `101 Switching Protocols` for the frontend and a refusal for
any other site):

```bash
curl -si --http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' \
  -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' \
  -H 'Origin: https://app.company.com' https://api.company.com/cable | head -1
```
