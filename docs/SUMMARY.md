# Thecore Documentation

**Thecore** is a Ruby on Rails framework built around modular _ATOMs_ (Atomic Components). The documentation is organised into three layers:

---

## Primary documentation

| Document | Purpose |
|---|---|
| [GUIDE.md](GUIDE.md) | Complete developer reference: philosophy, commands, model anatomy, deploy, CI/CD |
| [WALKTHROUGH.md](WALKTHROUGH.md) | Step-by-step tutorial: build a full Thecore app from scratch |

Start with **WALKTHROUGH.md** if you are new to Thecore. Use **GUIDE.md** as your day-to-day reference.

---

## Reference documents

| Document | Purpose |
|---|---|
| [AUTHENTICATION.md](AUTHENTICATION.md) | How to turn on each sign-in method: local password, first admin, locked users, LDAP/Active Directory, Google, Microsoft Entra ID, API login, email OTP, failed-login limit |
| [REST_API.md](REST_API.md) | REST API: authentication, CRUD endpoints, search, schema, DSL, translations |
| [ACTIONCABLE.md](ACTIONCABLE.md) | ActionCable: topics, namespaces, Ruby and JavaScript client examples |
| [DEPLOYMENT.md](DEPLOYMENT.md) | Deploying a backend: frontend origins (CORS and WebSockets), reverse proxies |

---

## React frontend

| Document | Purpose |
|---|---|
| [REACT_FRONTEND.md](REACT_FRONTEND.md) | Connecting the thecore-auth library to a Thecore backend: configuration, session, API calls, admin pages, ActionCable |
| [REACT_FRONTEND_WALKTHROUGH.md](REACT_FRONTEND_WALKTHROUGH.md) | Step-by-step tutorial: build a full React frontend on top of a Thecore backend |

---

## Environment setup

The development environment, daily work and releases are documented in the [Workspace guide](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/README.md), in thecore_devcontainer.

| Document | Purpose |
|---|---|
| [SETUP_VSCODE.md](SETUP_VSCODE.md) | Pointer to the guide's Start section |
| [SETUP_VSCODE_LINUX.md](SETUP_VSCODE_LINUX.md) | Pointer to its Linux prerequisites |
| [SETUP_VSCODE_WINDOWS.md](SETUP_VSCODE_WINDOWS.md) | Pointer to its Windows prerequisites |
| [SETUP_VSCODE_MACOS.md](SETUP_VSCODE_MACOS.md) | Pointer to its macOS prerequisites |
| [Annexes](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/README.md) | The guide's pages for special cases: [Docker in WSL without Docker Desktop](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/docker-in-wsl.md), [SSH keys](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/ssh-keys.md), [several GitHub accounts](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/github-accounts.md), [the VS Code extension by hand](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/vscode-extension.md) |
