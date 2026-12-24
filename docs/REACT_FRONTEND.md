# React Frontend with Thecore

How to connect a React frontend to a Thecore backend with the [thecore-auth](https://github.com/SantiGalvan/thecore-auth) npm package, which brings the login page, the JWT session, protected routes, alerts and modals.

This page covers only what is specific to a Thecore backend. Every component, hook and `config.json` key is in [the library's own documentation](https://github.com/SantiGalvan/thecore-auth#readme), which follows its releases. What is written here was checked with version 0.0.242.

To build a whole application step by step, follow [REACT_FRONTEND_WALKTHROUGH.md](REACT_FRONTEND_WALKTHROUGH.md).

---

## Prerequisites

- A running Thecore backend ([WALKTHROUGH.md](WALKTHROUGH.md))
- React 19, and Node.js 20.19+ or 22.12+ for Vite 8

```bash
npm install thecore-auth
```

React Router comes with it as a peer dependency. Import it from `thecore-auth` (`BrowserRouter`, `Link`, `useNavigate`, …), and don't add `react-router-dom` to your `package.json`.

In a [Thecore Workspace](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/README.md) a frontend is a **companion**: a repo of its own, in `companions/<name>/` ([how to add it](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/add-existing.md#a-companion)).

---

## Configuration

The library reads `public/config.json` when the page loads. These are the values for a Thecore backend:

| Key | Value | Why |
|---|---|---|
| `baseUri` | the backend's URL, e.g. `https://fleet-admin.example.com` | every call starts there |
| `authenticatedEndpoint` | `/api/v2/authenticate` | the JWT login |
| `usersEndpoint` | `/api/v2/users` | the user's record |
| `heartbeatEndpoint` | `/api/v2/info/heartbeat` | gives a new token, used with `infiniteSession` |
| `firstPrivatePath` | e.g. `/dashboard/`, with the final `/` | after the login the user goes to it plus their id |
| `renewTokenFromResponse` | `true` | Thecore sends a new token with every answer: the session lasts as long as the user works |
| `infiniteSession` | `false`; `true` only where a screen must never sign out | with `true` the heartbeat renews the token by itself |
| `timeDeducted` | e.g. `60000` | milliseconds before the expiry when the token counts as expired |
| `trustedOrigins` | `[]`, or the other backends you call | the only origins, besides `baseUri`, that receive the token |
| `axiosErrors` | `unauthorized`, `notFound`, `defaultMessage` | the alerts' texts; the key is required |

A complete file is in [Step 2 of the walkthrough](REACT_FRONTEND_WALKTHROUGH.md#step-2--create-publicconfigjson).

The file is not part of the bundle: one build serves every installation, each with its own `config.json`. It is public, so never write a secret in it. `backendToken`, used by the automatic login, is readable by anyone who opens the page.

---

## Session

1. The login page sends `POST /api/v2/authenticate` with `{ "auth": { "email", "password" } }`.
2. The backend answers with the user in the body and the JWT in the `Token` header.
3. Each request carries `Authorization: Bearer <token>`.
4. Each successful answer brings a new token, kept when `renewTokenFromResponse` is `true`.
5. A `401` clears the session and shows the login page.

How long a token lasts is the backend's setting, `SESSION_TIMEOUT_IN_MINUTES` ([REST_API.md](REST_API.md#3-sliding-expiration-token-renewal)). Users who sign in with LDAP use the same login page ([AUTHENTICATION.md](AUTHENTICATION.md)).

---

## Calls to the API

`createAxiosInstances`, from `useAuth`, gives an Axios instance with the address, the token and the error alerts already in place. It is asynchronous:

```jsx
import { useAuth } from 'thecore-auth';

const { createAxiosInstances } = useAuth();

const api = await createAxiosInstances();

// a page of a filtered list
const { data: vehicles } = await api.get('/api/v2/vehicles', {
  params: { 'q[make_cont]': 'fiat', 'q[s]': 'plate asc', page: 1, per: 20, always_ok: true },
});

// how many there are
const { data: { count } } = await api.get('/api/v2/vehicles', {
  params: { 'q[make_cont]': 'fiat', count: true },
});

// create, change, delete: the attributes go under the model's name
await api.post('/api/v2/vehicles', { vehicle: { plate: 'AB123CD' } });
await api.patch(`/api/v2/vehicles/${id}`, { vehicle: { status: 'archived' } });
await api.delete(`/api/v2/vehicles/${id}`);

// a custom action
await api.patch(`/api/v2/vehicles/custom_action/archive/${id}`);
```

- An empty list answers `404` in v2, which the instance would report as an error: `always_ok: true` makes it a `200` with `[]`.
- Count with `count`: the total in the `Content-Range` header is not exposed to a frontend on another origin.

Filters, field selection, status codes and uploads are in [REST_API.md](REST_API.md).

---

## Admin pages

`AuthAdmin` shows its children only when the signed-in user has `admin: true`:

```jsx
import { AuthAdmin, PackageRoutes, RouteProvider } from 'thecore-auth';

const privateRoutes = [
  { path: '/admin', element: <AuthAdmin><AdminPanel /></AuthAdmin> },
];

<RouteProvider privateRoutes={privateRoutes}>
  <PackageRoutes firstPrivateElement={<Dashboard />} />
</RouteProvider>
```

It is a convenience for the user, not a protection: the backend's abilities decide what each user may read and change.

---

## ActionCable

thecore-auth has no WebSocket client: add Rails' own, `npm install @rails/actioncable`, and connect with the token in the address:

```jsx
import { createConsumer } from '@rails/actioncable';

const consumer = createConsumer(`${baseUri.replace(/^http/, 'ws')}/cable?token=${token}`);

consumer.subscriptions.create('ActivityLogChannel', {
  received(data) {
    if (data.topic === 'record' && data.class === 'Vehicle') reload();
  },
});
```

`baseUri` comes from `useConfig()` and `token` from `useAuthStorage()`. A complete hook is in [Step 9 of the walkthrough](REACT_FRONTEND_WALKTHROUGH.md#step-9--live-updates).

The backend refuses `ActivityLogChannel` until its Setting `action_cable.broadcast_record_changes` is on, and its messages never carry the record's data. Every channel and message is in [ACTIONCABLE.md](ACTIONCABLE.md).

---

## Security

- The JWT is in `localStorage`, readable by any script on the page: serve a strict Content Security Policy, and never render HTML that you didn't clean. The risks the library accepts, and what it asks of your application, are in its [threat model](https://github.com/SantiGalvan/thecore-auth/blob/main/docs/en/security/threat-model.md).
- Use HTTPS, and `wss` with it.
- The backend owns CORS: an nginx in front of it must not add `Access-Control-*` headers ([DEPLOYMENT.md](DEPLOYMENT.md#frontend-origins-cors-and-websockets)).

---

## Related documentation

| Document | Topic |
|---|---|
| [REACT_FRONTEND_WALKTHROUGH.md](REACT_FRONTEND_WALKTHROUGH.md) | A complete frontend, step by step |
| [REST_API.md](REST_API.md) | Endpoints, JWT, filters, pagination, uploads |
| [ACTIONCABLE.md](ACTIONCABLE.md) | Channels and messages |
| [AUTHENTICATION.md](AUTHENTICATION.md) | Ways to sign in on the backend |
| [thecore-auth](https://github.com/SantiGalvan/thecore-auth#readme) | The library's reference |
