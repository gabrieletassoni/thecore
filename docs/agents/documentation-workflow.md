# Documentation workflow and conventions

> Moved verbatim from `CLAUDE.md` on 2026-11-11 (repository structure, development workflow, documentation conventions, key files). `CLAUDE.md` points here; keep this file accurate whenever the behaviour it describes changes.

## Repository Structure

```
thecore/
├── .github/workflows/pages.yml   # Link check of docs/, then GitHub Pages deploy from master
├── bin/check-docs-links           # The link check (see "Link check" below)
├── test/docs-links.sh, test/fixtures/docs-links/ # Its tests
├── docs/                          # All documentation (deployed via GitHub Pages)
│   ├── SUMMARY.md                # Documentation index / table of contents
│   ├── GUIDE.md                  # Primary developer reference
│   ├── WALKTHROUGH.md            # Step-by-step tutorial (Fleet Management example)
│   ├── AUTHENTICATION.md         # Auth integrations: Local, LDAP, Google, Entra ID
│   ├── REST_API.md               # REST API reference (JWT, Ransack, filters, uploads)
│   ├── ACTIONCABLE.md            # WebSocket/ActionCable channel documentation
│   ├── DEPLOYMENT.md             # deploying a backend: frontend origins (CORS, WebSockets), reverse proxies
│   ├── REACT_FRONTEND.md         # React frontend reference (thecore-auth library)
│   ├── REACT_FRONTEND_WALKTHROUGH.md # React frontend tutorial (+ .html renderer)
│   ├── SETUP_VSCODE.md           # One-line pointer to the Workspace guide's Start section
│   ├── SETUP_VSCODE_LINUX.md     # Pointer to its Linux prerequisites
│   ├── SETUP_VSCODE_WINDOWS.md   # Pointer to its Windows prerequisites
│   ├── SETUP_VSCODE_MACOS.md     # Pointer to its macOS prerequisites
│   ├── index.html                # Documentation landing page (manually maintained)
│   ├── GUIDE.html                # Renders GUIDE.md in the browser (hand-written sidebar TOC)
│   ├── WALKTHROUGH.html          # Renders WALKTHROUGH.md in the browser
│   ├── images/                   # Documentation images
│   ├── adr/                      # Architecture decision records
│   └── agents/                   # Agent topic files CLAUDE.md points to (published too)
├── samples/
│   ├── ATOM_CLAUDE.md            # Still read from master by thecore_generators before 3.24.0
│   └── test/application_system_test_case.rb, test/system/sign_in_test.rb # On-demand system tests, copied by hand (ADR 0010)
├── .claude-plugin/marketplace.json # Claude Code plugin marketplace "thecore"
├── plugins/thecore-skills/        # Plugin: .claude-plugin/plugin.json + skills/behaviour-inventory/SKILL.md
├── GLOSSARY.md                    # Domain glossary
└── README.md                      # Project overview and philosophy
```

## Development Workflow for This Repo

### Making Documentation Changes

1. Edit files in `docs/` directory
2. Update `docs/SUMMARY.md` if adding/removing files
3. Update `docs/index.html` manually if the landing page needs changes (it is NOT auto-generated from markdown)
4. HTML versions (`GUIDE.html`, `WALKTHROUGH.html`) are not generated: they `fetch` the markdown file and render it in the browser (`marked`), so a markdown change shows there as is. Only `GUIDE.html`'s sidebar table of contents is hand-written: update it when you add, remove or renumber a `GUIDE.md` section (the link check fails on an entry without its section)

### Branch & PR Conventions

- Work on feature branches with descriptive names; work that spans several Thecore repos uses the same branch name in each
- PRs are merged into `master`
- Commit messages: `docs: <description>` for documentation changes

### Link check

`bin/check-docs-links` (Ruby, standard library only) checks every Markdown and HTML page under `docs/`: relative links and images (never out of `docs/`, the only folder the site publishes: link a sample by its GitHub URL), `#anchors` (GitHub's heading anchors, which the `*.html` renderers also give their headings), and the links to the Workspace guide, whose pages and anchors it checks in a fresh clone of thecore_devcontainer's `release/3`. Other external links are not checked. `pages.yml` runs it, with its tests, on every pull request and on every push to `master`/`main`, where a broken link stops the deploy (`master` has no branch protection: a red pull request can still be merged, so look at it).

- Run it before pushing: `bin/check-docs-links`, and `bash test/docs-links.sh` when you change the check.
- Guide links always say `release/3`. To try links to guide pages not merged there yet, read the guide at another branch: `bin/check-docs-links --guide-ref <branch>`, or a manual run of the workflow with its `guide_ref` input (it never deploys). A pull request does so by itself when its branch also exists in thecore_devcontainer: name both branches alike for a change across both repos, and merge thecore_devcontainer's first. The page must reach `release/3` before the link is merged here.
- A guide page renamed or a heading changed in thecore_devcontainer turns the next run here red: fix the link here.

### Other tests

There are none. `samples/test/` is copied into a host app, whose services it needs: run it there.

### No Gemfile / No Bundler

This is not a Ruby gem or Rails application. There is no `Gemfile`, `.gemspec`, or `Rakefile` to run.

## Key Conventions in Documentation

When writing or updating documentation for this repo, follow these conventions:

### Naming

- **ATOM** — always uppercase, full form is "Atomic Task-Oriented Module"
- **Thecore** — capitalized, not "thecore" or "TheCore"
- **rails_admin**, **devise**, **cancancan** — lowercase, as gem names
- Model concerns: `Api::ModelName`, `RailsAdmin::ModelName`, `Endpoints::ModelName` — note the double-colon namespacing

### File Structure in Docs

- All docs live in `docs/` — do not put docs in the repo root (except README.md and CLAUDE.md)
- No numeric prefixes on filenames (they were removed; see commit `605e01a`)
- Filenames: `UPPERCASE.md` for primary docs, `SETUP_VSCODE_PLATFORM.md` for setup guides

### Content Structure

Each major doc should have:
1. A clear intro explaining what it covers
2. Prerequisites or context
3. Practical examples with code blocks
4. Links to related docs

### Code Blocks

Use fenced code blocks with language tags:
- `ruby` for Ruby/Rails code
- `bash` or `sh` for shell commands
- `json` for JSON/API examples
- `yaml` for YAML configs

## Key Files for AI Assistants

When asked to modify or extend documentation:

| Task | File(s) to edit |
|---|---|
| Framework philosophy / architecture | `docs/GUIDE.md`, `README.md` |
| Step-by-step tutorial | `docs/WALKTHROUGH.md` |
| Authentication docs | `docs/AUTHENTICATION.md` |
| REST API docs | `docs/REST_API.md` |
| WebSocket docs | `docs/ACTIONCABLE.md` |
| Deployment: frontend origins (CORS, WebSocket origins), reverse proxies | `docs/DEPLOYMENT.md` |
| Development environment, setup, releases, working rules | the Workspace guide, `workspace-guide/` in thecore_devcontainer; here only links to it |
| Landing page | `docs/index.html` (hand-edited HTML) |
| Doc index | `docs/SUMMARY.md` |
