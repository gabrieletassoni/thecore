# CLAUDE.md — Thecore Framework Repository

**Thecore** is a documentation and framework scaffolding repository for building modular Ruby on Rails applications using **ATOMS** (Atomic Task-Oriented Modules). It is **not a Rails application itself**: it holds the developer docs (`docs/`, published to GitHub Pages), two samples (`samples/`), and the Pages workflow. The framework gems and tools are published separately.

## Where things are

```
docs/            developer docs (GUIDE, WALKTHROUGH, AUTHENTICATION, REST_API, ACTIONCABLE, DEPLOYMENT, REACT_FRONTEND*,
                 SETUP_VSCODE*: pointers to the Workspace guide), SUMMARY.md (index), index.html (hand-edited landing page),
                 GUIDE.html/WALKTHROUGH.html (render the .md in the browser), images/, adr/, agents/
plugins/        Claude Code plugins of the marketplace in .claude-plugin/ (thecore-skills: behaviour-inventory)
samples/         test/: system tests a host app copies by hand (ADR 0010); ATOM_CLAUDE.md: still read by
                 thecore_generators before 3.24.0. An app's or ATOM's own files (CI, CLAUDE.md, .gitignore)
                 ship in thecore_generators, the devcontainer in thecore_devcontainer
.github/workflows/pages.yml   link check of docs/ (blocking; also on pull requests), then deploy to GitHub Pages from main/master only
bin/check-docs-links          the link check, relative links and links to the Workspace guide; tests in test/docs-links.sh
GLOSSARY.md  README.md
```

## Read before working on…

| Topic | File |
| --- | --- |
| Full repository tree, doc-change workflow, branch/PR conventions, writing conventions, which file to edit for which task | `docs/agents/documentation-workflow.md` |
| What the docs describe: ATOMs, gem stack, model anatomy, Docker services/images, version scheme, auth, REST API, ActionCable, app/ATOM CI, external resources | `docs/agents/framework-architecture.md` |
| Security scanning (CodeQL, secret push protection, Dependabot) | `docs/agents/security-scanning.md` |
| Issues (GitHub), triage labels, glossary/ADR layout | `docs/agents/issue-tracker.md`, `triage-labels.md`, `domain.md` |

`docs/agents/` is published with the rest of `docs/` but is not linked from `index.html` or `SUMMARY.md`; keep it that way.

## Rules for every change

- Making documentation changes:
  1. Edit files in `docs/` directory
  2. Update `docs/SUMMARY.md` if adding/removing files
  3. Update `docs/index.html` manually if the landing page needs changes (it is NOT auto-generated from markdown)
  4. HTML versions (`GUIDE.html`, `WALKTHROUGH.html`) are not generated: they `fetch` the markdown file and render it in the browser (`marked`), so a markdown change shows there as is. Only `GUIDE.html`'s sidebar table of contents is hand-written: update it when you add, remove or renumber a `GUIDE.md` section
- All docs live in `docs/` — do not put docs in the repo root (except README.md and CLAUDE.md)
- No numeric prefixes on filenames; `UPPERCASE.md` for primary docs, `SETUP_VSCODE_PLATFORM.md` for setup guides.
- Fenced code blocks always carry a language tag (`ruby`, `bash`/`sh`, `json`, `yaml`).
- Naming: **ATOM** always uppercase; **Thecore** capitalized, not "thecore" or "TheCore"; gem names lowercase (**rails_admin**, **devise**, **cancancan**); concerns `Api::ModelName`, `RailsAdmin::ModelName`, `Endpoints::ModelName`.
- Custom non-CRUD endpoints in the docs are added with `class_eval` inside `to_prepare`, never `include`; no reloadable class is ever extended in `after_initialize` (ADR 0020).
- Commit messages: `docs: <description>`; PRs are merged into `master`.
- Setup, daily work, releases and the working rules live in the Workspace guide (`workspace-guide/` in thecore_devcontainer): link to it on its `release/3`, never restate it here.
- Run `bin/check-docs-links` before pushing (blocking in `pages.yml`), and `bash test/docs-links.sh` when you change it. There is no other test, and no `Gemfile`, `.gemspec` or `Rakefile` (`docs/agents/documentation-workflow.md`, "Link check").
- Nothing generated comes from `samples/` any more: from 3.24.0 `thecore_generators` ships its files in the gem (`lib/generators/thecore/repo_files/`), so change them there. Earlier releases read the `samples-<date>` tag they pin (tags are never moved or deleted) and `samples/ATOM_CLAUDE.md` from `master`: delete that file once no one runs a `thecore_generators` before 3.24.0.
- When behaviour or structure described here changes, update `CLAUDE.md` or the `docs/agents` file it points to in the same change.
- Secret scanning with push protection rejects a push containing a recognised secret. If it fires on a real secret, remove it from the commit and rotate the secret; never bypass it.

## Agent skills

### Issue tracker

Tasks, issues, bugs, tickets and specs for this repository live **only** in its GitHub Issues
(`gabrieletassoni/thecore`), handled with the `gh` CLI. See `docs/agents/issue-tracker.md`.

**Mandatory rule.** Whenever a skill or development work creates, reads, updates, comments on,
assigns, blocks or closes a task, issue, bug, ticket or spec (for example /to-tickets, /to-spec,
/triage, /wayfinder, /implement, /diagnosing-bugs, /code-review, closing a piece of work, a bug found
during a session), do it in this repository's GitHub Issues following `docs/agents/issue-tracker.md`.
Never use private tracker, `.scratch/` or local Markdown files as a tracker: private tracker is only for the repositories
on Bancolini's GitLab. `#123` means a GitHub issue number of this repository. If `gh` doesn't work,
stop and say so instead of falling back to another tracker.

### Triage labels

The five canonical triage roles map to GitHub labels with the same name (`needs-triage`,
`needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root, created lazily when the first
term or decision is resolved. See `docs/agents/domain.md`.

### Skills

Matt Pocock's skills come from the `mattpocock-skills` Claude Code plugin installed on the
developer's **host** (`claude plugins install mattpocock-skills`, official marketplace), never
vendored here: no `.agents/skills/`, `.claude/commands/` or `skills-lock.json`. Its `ask-matt` skill
maps how the skills connect.

Thecore's own skills ship from this repository as a plugin marketplace: `.claude-plugin/marketplace.json`
lists the `thecore-skills` plugin in `plugins/thecore-skills/` (manifest in its `.claude-plugin/plugin.json`,
skills under `skills/<name>/SKILL.md`). Developers install it on the host like `mattpocock-skills`
(`claude plugin marketplace add gabrieletassoni/thecore`, then `claude plugin install thecore-skills@thecore`),
so the devcontainers' bind-mounted `~/.claude` exposes it in every ATOM and app; the marketplace reads
`master`. Skills today: `behaviour-inventory` (ADR 0013 flow: draft `proposed` entries, with every caller
outside the ATOM, confirm them with the maintainer seam by seam, list the per-seam `/tdd` tickets, and
rewrite entries after a fix with its `scripts/entry.py`). Bump `plugin.json`'s `version` when a
skill changes, and check with `claude plugin validate .`.
