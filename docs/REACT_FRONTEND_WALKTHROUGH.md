# React Frontend Walkthrough: Fleet Management App

This walkthrough builds a React frontend for the **Fleet Management** backend of [WALKTHROUGH.md](WALKTHROUGH.md), on the [thecore-auth](https://github.com/SantiGalvan/thecore-auth) library. By the end you will have:

- a login page on Thecore's JWT authentication
- a private page listing vehicles, with search and pages
- a modal to create, edit and delete them
- a page for admins only
- live updates over ActionCable
- your own colours

---

## Prerequisites

- The backend of [WALKTHROUGH.md](WALKTHROUGH.md) running at `http://localhost:3000`, with its `Vehicle` model (`plate`, `make`, `model`, `year`, `status`)
- Node.js 20.19+ or 22.12+ (what Vite 8 asks for)
- React and JSX

The backend accepts a frontend on `http://localhost:5173`, for the API and for WebSockets, with nothing to configure ([DEPLOYMENT.md, Frontend origins](DEPLOYMENT.md#frontend-origins-cors-and-websockets)).

---

## Step 1 — Create the project

```bash
npm create vite@latest fleet-frontend -- --template react --no-interactive
cd fleet-frontend
npm install
npm install thecore-auth @rails/actioncable
```

npm installs React Router with thecore-auth: import it from `thecore-auth`, and never add `react-router-dom` to your `package.json`, or the app would hold two routers.

A frontend is a repo of its own. Once it has one on your forge, add it to the Workspace as a **companion**, in `companions/fleet-frontend/`: `thecore-workspace add-companion <the repo's URL>` ([the guide](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/add-existing.md#a-companion)).

---

## Step 2 — Create `public/config.json`

thecore-auth reads this file when the page loads, so you can change it without building again.

```json
{
  "baseUri": "http://localhost:3000",
  "authenticatedEndpoint": "/api/v2/authenticate",
  "usersEndpoint": "/api/v2/users",
  "heartbeatEndpoint": "/api/v2/info/heartbeat",
  "firstPrivatePath": "/dashboard/",
  "firstPrivateTitle": "Vehicles",
  "defaultTitle": "Fleet Manager",
  "infiniteSession": false,
  "timeDeducted": 60000,
  "renewTokenFromResponse": true,
  "trustedOrigins": [],
  "alertTimeout": 4000,
  "axiosErrors": {
    "unauthorized": "Session expired. Please sign in again.",
    "notFound": "Resource not found.",
    "defaultMessage": "An unexpected error occurred."
  },
  "clearLoginFormOnError": true,
  "autoLogin": false,
  "stopLoaderOnFinish": true,
  "routes": [{ "path": "/admin", "title": "Users" }],
  "configRoutes": []
}
```

- `firstPrivatePath` ends with `/`: after the login the user goes to it plus their own id (`/dashboard/1`).
- `renewTokenFromResponse` keeps the token that the backend renews at every answer, so a session lasts as long as the user works.
- `trustedOrigins: []` sends the token to `baseUri` only.

[REACT_FRONTEND.md](REACT_FRONTEND.md#configuration) describes the keys that matter to a Thecore backend.

---

## Step 3 — Providers, in `src/main.jsx`

```jsx
// src/main.jsx
import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import {
  AlertProvider,
  AuthProvider,
  BrowserRouter,
  ConfigProvider,
  LoadingProvider,
  LoginFormProvider,
  ModalProvider,
} from 'thecore-auth';
import App from './App.jsx';
import './index.css';

createRoot(document.getElementById('root')).render(
  <StrictMode>
    <BrowserRouter>
      <ConfigProvider>
        <LoadingProvider>
          <AlertProvider>
            <AuthProvider>
              <LoginFormProvider title="Fleet Manager" buttonText="Sign in">
                <ModalProvider>
                  <App />
                </ModalProvider>
              </LoginFormProvider>
            </AuthProvider>
          </AlertProvider>
        </LoadingProvider>
      </ConfigProvider>
    </BrowserRouter>
  </StrictMode>,
);
```

---

## Step 4 — Styles

```css
/* src/index.css */
@import url('../node_modules/thecore-auth/dist/thecore-auth.css');

:root {
  --color-primary: #1d4ed8;
  --color-primary-hover: #1e40af;
  --color-primary-text: #ffffff;
  --title-display: block;
  --form-radius: 1.25rem;
}

.page { padding: 1.5rem; }
.page table { width: 100%; border-collapse: collapse; margin: 1rem 0; }
.page th, .page td { border: 1px solid #d1d5db; padding: 0.5rem; text-align: left; }
.topbar { display: flex; gap: 1rem; align-items: center; padding: 0.75rem 1.5rem; background: #1d4ed8; color: #fff; }
.topbar strong { margin-right: auto; }
.vehicle-form { display: grid; gap: 0.75rem; }
.vehicle-form input, .vehicle-form select, .page input { border: 1px solid #d1d5db; border-radius: 0.25rem; padding: 0.5rem; }
```

The variables are thecore-auth's own ([the full list](https://github.com/SantiGalvan/thecore-auth/blob/main/docs/en/css/css-variables.md)). You can delete `src/App.css`.

---

## Step 5 — The top bar

```jsx
// src/components/TopBar.jsx
import { Link, useAuth, useAuthStorage, useConfig } from 'thecore-auth';

export default function TopBar() {
  const { logout } = useAuth();
  const { user } = useAuthStorage();
  const { defaultTitle, firstPrivatePath } = useConfig();

  return (
    <header className="topbar">
      <strong>{defaultTitle}</strong>
      <Link to={`${firstPrivatePath}${user?.id}`}>Vehicles</Link>
      {user?.admin && <Link to="/admin">Users</Link>}
      <button type="button" onClick={logout}>Sign out</button>
    </header>
  );
}
```

---

## Step 6 — Routes, in `src/App.jsx`

```jsx
// src/App.jsx
import { AuthAdmin, PackageRoutes, RouteProvider } from 'thecore-auth';
import TopBar from './components/TopBar.jsx';
import AdminPanel from './pages/AdminPanel.jsx';
import Dashboard from './pages/Dashboard.jsx';

const privateRoutes = [
  { path: '/admin', element: <AuthAdmin><AdminPanel /></AuthAdmin> },
];

export default function App() {
  return (
    <RouteProvider privateRoutes={privateRoutes}>
      <PackageRoutes firstPrivateElement={<Dashboard />} headerComponent={<TopBar />} />
    </RouteProvider>
  );
}
```

`PackageRoutes` brings the login page at `/`, puts `firstPrivateElement` at `firstPrivatePath`, and asks for a login on every route in `privateRoutes`. `AuthAdmin` also asks for an admin. It only hides the page: what a user may read or change is always decided by the backend's abilities.

---

## Step 7 — Talk to the API

```jsx
// src/api/useVehicles.js
import { useCallback, useState } from 'react';
import { useAuth, useLoading } from 'thecore-auth';

const PER_PAGE = 20;

export function useVehicles() {
  const { createAxiosInstances } = useAuth();
  const { setIsLoading } = useLoading();
  const [vehicles, setVehicles] = useState([]);
  const [pages, setPages] = useState(1);

  const load = useCallback(async (search = '', page = 1) => {
    setIsLoading(true);
    try {
      const api = await createAxiosInstances();
      // always_ok: a list with no records answers 200 with [], not 404
      const filter = search ? { 'q[plate_or_make_or_model_cont]': search } : {};
      const list = await api.get('/api/v2/vehicles', {
        params: { ...filter, 'q[s]': 'plate asc', page, per: PER_PAGE, always_ok: true },
      });
      const total = await api.get('/api/v2/vehicles', { params: { ...filter, count: true } });
      setVehicles(list.data);
      setPages(Math.max(1, Math.ceil(total.data.count / PER_PAGE)));
    } catch {
      // the instance has already shown the alert
    } finally {
      setIsLoading(false);
    }
    // the functions of thecore-auth's contexts change at every render
    // oxlint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const save = async ({ id, ...vehicle }) => {
    const api = await createAxiosInstances();
    return id
      ? api.patch(`/api/v2/vehicles/${id}`, { vehicle })
      : api.post('/api/v2/vehicles', { vehicle });
  };

  const remove = async (id) => (await createAxiosInstances()).delete(`/api/v2/vehicles/${id}`);

  return { vehicles, pages, load, save, remove };
}
```

`createAxiosInstances` gives an Axios instance that knows `baseUri`, sends the token, shows an alert on an error and signs the user out on a `401`.

The query parameters are Thecore's: `q[…]` is a [Ransack](REST_API.md#ransack-filters-q-parameter) filter, `page` and `per` choose the page, and `count` answers `{ "count": N }` instead of the records ([REST_API.md](REST_API.md#pagination-and-counting)).

---

## Step 8 — The form

The modal is drawn by the layout, outside the page that opens it, so the form reads and writes its values with `useModal`.

```jsx
// src/components/VehicleForm.jsx
import { useModal } from 'thecore-auth';

export default function VehicleForm() {
  const { modalData, handleChange, handleSubmit } = useModal();

  return (
    <form id="vehicle-form" className="vehicle-form" onSubmit={handleSubmit}>
      <label>Plate <input name="plate" value={modalData.plate ?? ''} onChange={handleChange} required /></label>
      <label>Make <input name="make" value={modalData.make ?? ''} onChange={handleChange} /></label>
      <label>Model <input name="model" value={modalData.model ?? ''} onChange={handleChange} /></label>
      <label>Year <input name="year" type="number" value={modalData.year ?? ''} onChange={handleChange} /></label>
      <label>
        Status{' '}
        <select name="status" value={modalData.status ?? 'active'} onChange={handleChange}>
          <option value="active">Active</option>
          <option value="archived">Archived</option>
        </select>
      </label>
    </form>
  );
}
```

---

## Step 9 — Live updates

```jsx
// src/hooks/useRecordChanges.js
import { useEffect, useRef } from 'react';
import { createConsumer } from '@rails/actioncable';
import { useAuthStorage, useConfig } from 'thecore-auth';

// Calls onChange({ action, class, id, success, … }) after a record of `model` is saved or destroyed.
export function useRecordChanges(model, onChange) {
  const { baseUri } = useConfig();
  const { token } = useAuthStorage();
  const callback = useRef(onChange);

  useEffect(() => { callback.current = onChange; });

  useEffect(() => {
    if (!token || !baseUri) return undefined;

    const consumer = createConsumer(`${baseUri.replace(/^http/, 'ws')}/cable?token=${token}`);
    consumer.subscriptions.create('ActivityLogChannel', {
      received(data) {
        if (data.topic === 'record' && data.class === model && data.success) callback.current(data);
      },
    });
    return () => consumer.disconnect();
  }, [baseUri, token, model]);
}
```

The backend sends these messages only when its installation turns them on: in the admin UI, under Settings, set `action_cable.broadcast_record_changes` to `true`. They are off by default, and then the subscription is refused and the page simply doesn't update by itself. A message says which record changed and never carries its data, so the page reads the list again ([ACTIONCABLE.md](ACTIONCABLE.md#record)).

---

## Step 10 — The vehicles page

```jsx
// src/pages/Dashboard.jsx
import { useEffect, useState } from 'react';
import { useAlert, useModal } from 'thecore-auth';
import { useVehicles } from '../api/useVehicles.js';
import VehicleForm from '../components/VehicleForm.jsx';
import { useRecordChanges } from '../hooks/useRecordChanges.js';

export default function Dashboard() {
  const { vehicles, pages, load, save, remove } = useVehicles();
  const { activeAlert } = useAlert();
  const { openModal, closeModal } = useModal();
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);

  useEffect(() => { load(search, page); }, [load, search, page]);
  useRecordChanges('Vehicle', () => load(search, page));

  const run = async (action, message) => {
    try {
      await action();
      activeAlert('success', message);
      load(search, page);
    } catch {
      // the instance has already shown the alert
    }
  };

  const edit = ({ id, plate, make, model, year, status = 'active' }) => openModal({
    title: id ? `Edit ${plate}` : 'New vehicle',
    type: 'submit',
    formId: 'vehicle-form',
    modalData: { id, plate, make, model, year, status },
    component: <VehicleForm />,
    style: { confirmButtonText: 'Save', cancelButtonText: 'Cancel' },
    onConfirm: (vehicle) => run(() => save(vehicle), 'Vehicle saved.'),
  });

  const confirmDelete = (vehicle) => openModal({
    title: `Delete ${vehicle.plate}?`,
    type: 'delete',
    style: { confirmButtonText: 'Delete', cancelButtonText: 'Cancel' },
    onConfirm: () => {
      closeModal();
      run(() => remove(vehicle.id), 'Vehicle deleted.');
    },
  });

  return (
    <section className="page">
      <h1>Vehicles</h1>
      <input
        type="search"
        aria-label="Search"
        placeholder="Plate, make or model"
        value={search}
        onChange={(e) => { setSearch(e.target.value); setPage(1); }}
      />
      <button type="button" onClick={() => edit({})}>New vehicle</button>

      <table>
        <thead>
          <tr><th>Plate</th><th>Make</th><th>Model</th><th>Year</th><th>Status</th><th>Actions</th></tr>
        </thead>
        <tbody>
          {vehicles.map((v) => (
            <tr key={v.id}>
              <td>{v.plate}</td><td>{v.make}</td><td>{v.model}</td><td>{v.year}</td><td>{v.status}</td>
              <td>
                <button type="button" onClick={() => edit(v)}>Edit</button>{' '}
                <button type="button" onClick={() => confirmDelete(v)}>Delete</button>
              </td>
            </tr>
          ))}
        </tbody>
      </table>

      <button type="button" disabled={page <= 1} onClick={() => setPage(page - 1)}>Previous</button>
      {' '}Page {page} of {pages}{' '}
      <button type="button" disabled={page >= pages} onClick={() => setPage(page + 1)}>Next</button>
    </section>
  );
}
```

The modal's own button labels are in Italian: `style` replaces them.

---

## Step 11 — The admin page

```jsx
// src/pages/AdminPanel.jsx
import { useEffect, useState } from 'react';
import { useAuth } from 'thecore-auth';

export default function AdminPanel() {
  const { createAxiosInstances } = useAuth();
  const [users, setUsers] = useState([]);

  useEffect(() => {
    createAxiosInstances()
      .then((api) => api.get('/api/v2/users'))
      .then(({ data }) => setUsers(data))
      .catch(() => {}); // the instance has already shown the alert
    // oxlint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  return (
    <section className="page">
      <h1>Users</h1>
      <ul>
        {users.map((u) => <li key={u.id}>{u.email}{u.admin && ' (admin)'}</li>)}
      </ul>
    </section>
  );
}
```

---

## Step 12 — Run it

```bash
npm run dev
```

Open `http://localhost:5173` and sign in as the backend's admin. Create a vehicle, edit it, search for it. Then change it from the backend's admin UI at `http://localhost:3000/app`: with the live updates on, the list follows.

---

## Step 13 — Build for production

```bash
npm run build
```

The result is in `dist/`, a static site for any web server. `config.json` is copied there and read at runtime, so the same build serves every installation: write the installation's own file at deployment, with its `baseUri`.

The browser asks the server for `/dashboard/1` when a page is reloaded, and that file doesn't exist: the server must answer `index.html` for unknown paths. With nginx:

```nginx
server {
  listen 80;
  root /usr/share/nginx/html;

  location / { try_files $uri /index.html; }
  location = /config.json { add_header Cache-Control "no-store"; }
}
```

Where the backend and the frontend may live, and the origins the backend accepts, are in [DEPLOYMENT.md](DEPLOYMENT.md#frontend-origins-cors-and-websockets).

---

## Next steps

- Upload files: [REST_API.md, ActiveStorage](REST_API.md#activestorage-file-uploads-and-deletions)
- Turn on LDAP, Google or Microsoft sign-in on the backend: [AUTHENTICATION.md](AUTHENTICATION.md)
- The rest of the library: [thecore-auth's own documentation](https://github.com/SantiGalvan/thecore-auth#readme)
