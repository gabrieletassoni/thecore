---
name: behaviour-inventory
description: Behaviour inventory of a Thecore ATOM (ADR 0013): draft proposed given/when/then entries from the code, confirm them with the maintainer one seam at a time, list the per-seam /tdd tickets. Use when adopting an ATOM, auditing it at a new release line, or writing entries for new behaviour.
---

# Behaviour inventory

The inventory is the ATOM's confirmed functional description: tests come from it, never from the code (thecore ADR 0013). This skill writes `docs/BEHAVIOUR_INVENTORY.md` in the ATOM's repository. The agent **drafts**; the maintainer **confirms**. A drafted entry is a hypothesis about intent, so its status is `proposed` until the maintainer says otherwise in a live exchange.

Pick the branch:

- **Draft**: adoption, the full audit at a new release line, or one seam asked by name. Run [Draft](#draft), then offer [Confirm](#confirm).
- **Confirm**: the inventory has `proposed` entries and the maintainer is here. Run [Confirm](#confirm), then [Tickets](#tickets).
- **New behaviour**: a feature ticket with agreed acceptance criteria. Run [New behaviour](#new-behaviour).

Before any branch, read the ATOM's `CLAUDE.md`, its `docs/agents/issue-tracker.md` (where bug tickets go: GitHub Issues for base ATOMs, private tracker for SPOT ATOMs), its gemspec (the dependency closure), its Dummy app (`test/dummy`) and the existing inventory if any. ADRs 0013 and 0014 live in `gabrieletassoni/thecore` `docs/adr/`.

## Format

The file starts with this header (`thecore:atom` writes it empty; keep its shape):

```markdown
# Behaviour inventory: <atom_name>

- **ATOM**: <atom_name>, release line <N> (<version>)
- **Last full audit**: <YYYY-MM-DD, or none>
- **Seams**: [<Seam>](#<anchor>) · [<Seam>](#<anchor>) · <Seam> (not drafted)
```

Then one section per **seam** (an endpoint, a public method or module, a job, a rake task, an initializer or hook): a one-paragraph scope naming its entry points, a table, then the entries.

```markdown
## <Seam>

<What the seam is and its entry points, with file paths.>

| id | risk | status | test |
| --- | --- | --- | --- |
| BGJ-001 | security | proposed | existing, not id-named: `test/jobs_monitor_test.rb` |

**BGJ-001 <Short title>.** Given <state with literal values>, when <action at the seam>, then <observable outcome with literal values>.
```

- **id**: the ATOM prefix plus a three-digit number (`SET-012`). Reuse the prefix already in the file; for a new file pick three letters from the ATOM name and say so in the Confirm exchange. Numbers only grow: a new entry takes the highest number in the file plus one, and a deleted id is never reused.
- **risk**: `security`, `data integrity`, `host contract`, `external integrations` or `other`. The first four are **critical**.
- **status**: `proposed`, `confirmed`, or `disputed: <bug ticket link>`. A `proposed` entry whose customer intent the maintainer can't settle carries `proposed (asked <who>, <where>)`.
- **test**: the test file once a test whose name starts with the id covers it. A test that already exercises the behaviour under another name is written `existing, not id-named: <file>`: the entry is still uncovered.
- **Entry text**: one observable behaviour, given / when / then, with the concrete values a test would assert (`"s3cret"`, `404`, the exact key list). A disputed entry states both: *Today*: what the code does. *Intended* (maintainer, <date>): what it should do, with the ticket link.
- **Open questions**: during drafting, a seam collects its uncertain points in a `**Open questions**` list under its table, each with its options. Confirm removes the list once every question is answered.
- **Optional integrations**: a final `## Optional integrations` section is a table of every guard on a non-Rails constant in the drafted seams: `guard` (file:line), `seam`, `kind` (A–D), `action`. Guards of seams not yet drafted are listed `not classified`.

## Draft

Work one seam at a time, finishing it before the next.

1. **Seam map.** List the seams with their entry points (`app/`, `config/` routes and initializers, `lib/`, rake tasks, generators). On adoption or a full audit, every shipped file belongs to a seam or is named as internal to one; the header's seam index lists them all, undrafted ones marked `(not drafted)`. On a one-seam run, draft that seam and list the others as `(not drafted)`.
2. **Read the seam.** Every branch in its code is a candidate entry: happy path, each guard's outcome, each error.
3. **Callers.** Find who calls the seam's entry points outside this ATOM: the gems that depend on it (in a host checkout, `bundle exec gem dependency -R '^<atom>$'`, then search each one's `bundle list --paths` source) and the host apps (`vendor/hosts`, `vendor/atoms`, Bancolini GitLab). Seeds, rake tasks and helpers count, not only views and controllers. Name each call site in the seam paragraph; an entry a caller relies on is risk `host contract`.
4. **Probe.** Run the code in the ATOM's Dummy app on PostgreSQL to settle what reading leaves open: odd inputs, nil and blank values, truthy non-booleans, missing env vars, unexpected HTTP verbs, paths and headers. Use a scratch test file under `test/`, write its output to a file outside the repo, and delete the scratch file when done. The values a probe prints become the entry's literal values. When the Dummy app can't run (no database, missing gems), say so in the seam paragraph and mark the values read-only.
5. **Write the entries** in the format above, all `proposed`, with risk class and test column. Each entry is phrased as intent-neutral fact about today's behaviour; a behaviour that looks wrong is still written as the code does it, with a question.
6. **Classify the guards.** Find every guard on a constant outside the gemspec's dependency closure in the seam (`defined?`, `const_defined?`, `safe_constantize`, `constantize`, `rescue NameError`, `respond_to?` on a host object, `request.env` keys a gem fills). Rails framework probes (`defined?(Rails::Server)`, `defined?(ActionController::Base)`) are not integrations. Classify each one per thecore ADR 0014:
   - **A. Downstream gem**: the code and its entries move to the ATOM that depends on both sides.
   - **B. Downstream ATOM constant**: the upstream ATOM exposes an extension point with a default; each side tests its half.
   - **C. Host constant**: a host contract; the Dummy app gets a minimal stub in `test/dummy/app/`, the entry (risk `host contract`) states the shape the host must provide, and both present and absent cases are entries.
   - **D. Dead branch**: no release/3 host lockfile resolves the gem; deleted at adoption, no entry.

   Record each in the Optional integrations table. A classification you aren't sure of becomes an open question. Also note there any gem the shipped code uses with no guard that is missing from the gemspec (it sits only in the Dummy app's Gemfile): that is a gemspec bug or an unclassified integration, and it goes in the open questions.
7. **Open questions.** Every entry whose intent the code can't settle gets a question with two to four concrete options (keep / change to X / drop). Write them under the seam's table.

Done when: every branch of the seam's code is an entry or is named in the seam paragraph as internal, every caller outside the ATOM is named, every guard has a row, every uncertain entry has a question, and the header's seam index is current. Commit the inventory alone (`docs: draft behaviour inventory for <seam>`) on a branch; the draft changes no code and no test.

## Confirm

A live exchange with the ATOM's maintainer, **one seam per exchange**. The maintainer's answer in this session is the only thing that changes a status.

1. Present the seam: its scope paragraph, then each open question one at a time with its options, then the rest of the seam's entries as a numbered list for one batch answer (confirm all, or name the ones to change).
2. Apply each answer:
   - **Intended as written** → `confirmed`.
   - **Intended differently** → rewrite the entry with *Today* and *Intended* (maintainer, date), file a bug ticket in the ATOM's tracker per its `docs/agents/issue-tracker.md` (title: the entry id and the gap; body: the entry text, today vs intended, how to reproduce from the probe, and "Check before releasing:" with every caller from Draft step 3 that relies on today's behaviour), and set `disputed: <link>`. A disputed entry gets no skipped or red test: its fix starts with `/tdd` from the entry.
   - **Behaviour to drop** → `disputed` with *Intended*: drop, and a ticket; the entry is deleted in the same commit that deletes the code.
   - **Depends on a customer** → stays `proposed (asked <who>, <where>)`; ask there and move on.
   - **Optional integration kind** → record the kind the maintainer chooses; kind A and B moves become execution tickets released as a pair (ADR 0014).
3. Remove the seam's open questions list, update the header (on a full audit, set **Last full audit** once every seam is settled), and commit (`docs: confirm behaviour inventory for <seam>`).
4. Ask whether to go on to the next seam. Each seam gets its own exchange; a batch answer covers one seam only.

## Tickets

After Confirm, for each seam: its **uncovered critical confirmed** entries are the `confirmed` ones with a critical risk class and no id-named test. Output one ticket proposal per seam that has any:

```markdown
Title: Cover <first id>..<last id> (<Seam>) with /tdd
Body:
- Entries: <ids, one line each with its title>
- Test file: <test/…_test.rb>; test names start with the entry id; expected values copied from the entry.
- Existing tests to rename or replace: <files marked "existing, not id-named">
- Dummy app stubs needed (ADR 0014 kind C): <host classes, or none>
- Raise the coverage floor by hand after it lands.
```

Uncovered non-critical entries stay in the inventory as backlog, with no ticket. Create the tickets in the ATOM's tracker when the maintainer says Phase B of this ATOM starts; until then the proposals are the output.

## After a fix

When `/tdd` lands a disputed entry's fix, the same commit rewrites the entry as plain given/when/then (no *Today* / *Intended*), ending with "Fixed in <version> (<ticket>): before it, <old behaviour>.", and sets it `confirmed` with its test file. A dropped behaviour's entries are deleted with the code, and the seam paragraph names the removal and says the ids are not reused. Edit entries with `scripts/entry.py` (in this skill's base directory), run from the ATOM's root:

```bash
python3 <skill dir>/scripts/entry.py confirm SET-027 test/setting_model_test.rb < paragraph.md
python3 <skill dir>/scripts/entry.py delete SET-016 SET-017
```

## New behaviour

Write the entries from the ticket's agreed acceptance criteria before the code, `confirmed` straight away with the ticket linked in the entry text. Code, tests (names starting with the ids) and inventory land in the same commit.
