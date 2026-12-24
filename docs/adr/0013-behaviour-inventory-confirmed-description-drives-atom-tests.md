# Behaviour inventory: a confirmed functional description drives every ATOM test

Tests an agent writes by reading the code they test only restate that code, so a bug becomes the expected value. The coverage decision ([What maximal coverage means for an ATOM](https://github.com/gabrieletassoni/thecore/issues/28)) made each ATOM's **Behaviour inventory** both its functional description and its test backlog. This ADR fixes how the inventory works. Decided in the wayfinder ticket [Functional description before each ATOM test](https://github.com/gabrieletassoni/thecore/issues/32) (map #23).

**Decision**:

- **Home and format**: one Markdown file per ATOM, `docs/BEHAVIOUR_INVENTORY.md`, reviewed in the same diff as the code. Its header gives the ATOM, its release line, the date of the last full audit, and an index of seams. Entries are grouped by seam: endpoint, public method or module, job, rake task, initializer or hook.
- **Entry**: one observable behaviour at one seam, written as *given / when / then* with concrete expected values. For example: "given a Manutentore not assigned to the task, when POST `/api/v2/tasks/:id/progress`, then 403 and progress unchanged." Each entry has:
  - a stable id (ATOM prefix plus a number, for example `SET-012`);
  - a risk class (security, data integrity, host contract, external integrations, or other);
  - a status;
  - a test reference (the test file) once it is covered.
- **Statuses**:
  - `proposed`: drafted by the agent from the code.
  - `confirmed`: the maintainer said it is intended.
  - `disputed`: the code differs from the intent. The entry states the intended behaviour and links a bug ticket in the repo's tracker (GitHub Issues for base ATOMs, private tracker for SPOT ATOMs).

  A behaviour that is intentionally dropped has its entry deleted in the same commit.
- **Who confirms**: the ATOM's maintainer, one seam at a time in a live session, never in bulk. When customer-facing intent can't be settled by the maintainer, the entry stays `proposed`, with "asked <who>, <where>".
- **Tests**: only `confirmed` entries drive `/tdd`, and expected values come from the entry, never recomputed from the code. Every test covering an entry starts its name with the entry id (`test "SET-012 unassigned Manutentore gets 403"`). An entry may have several tests, and tests covering no entry are allowed.
  - A `disputed` entry gets **no** skipped or red test. Its bug fix starts with `/tdd` from the entry, so its first red test is the fix's first step.
  - Consistency is checked at `/code-review` through a rule in the ATOM's coding standards, not by tooling.
- **Existing code** (adoption, and the full audit at each new release line): the agent proposes, the maintainer confirms seam by seam. Then each seam with uncovered critical `confirmed` entries becomes **one** ticket ("cover SET-010..SET-015 with `/tdd`"). Uncovered non-critical entries stay in the inventory as backlog, with no ticket.
- **New behaviour** (feature work): entries are written before the code, `confirmed` straight away from the ticket's agreed acceptance criteria, with the ticket linked. Code, tests and inventory land in the same commit.
- **Where the rules live**: a "Behaviour inventory" section in `samples/ATOM_CLAUDE.md`, which every ATOM's `CLAUDE.md` comes from, plus one rule in the ATOM's coding standards. `thecore:atom` writes the empty file with its header (ADR 0012).

## Considered options

- **YAML inventory**: tools could read it, but people wouldn't read it in review, and review is where consistency is enforced.
- **Description held in test names or code comments only**: that is the code describing itself, the failure this ADR exists to avoid.
- **Skipped tests for disputed behaviour** (`skip "bug #n"`): CI noise, and against the "never skip silently" spirit of the standard. The entry and the bug ticket already carry the information.
- **One ticket per uncovered entry**: too many tickets. A seam is the natural unit of a `/tdd` session.
- **Existing third-party "rubber duck" skills**: they make the human explain to the agent, or explain code from the code itself.

## Consequences

- The adoption audit costs maintainer time per seam. [Prototype the functional-description flow on one ATOM](https://github.com/gabrieletassoni/thecore/issues/33) measures how much, and whether a dedicated skill is worth writing.
- On existing code many tests pass immediately. That is expected: only disagreements between the confirmed description and the code turn red, and those become `disputed` entries with bug tickets.

## Amendment 2026-12-24: where the rules live (thecore#57)

From `thecore_generators` 3.24.0 an ATOM's `CLAUDE.md` is short and only points to its `docs/BEHAVIOUR_INVENTORY.md`. The rules for the entries are this ADR and the `behaviour-inventory` skill of the `thecore-skills` plugin.
