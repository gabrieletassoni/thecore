# Optional integrations: code lives where both sides are loaded

An ATOM's **Dummy app** declares only that ATOM, so it never loads a gem, ATOM or host class outside the ATOM's dependency closure. Behaviour guarded by `defined?(X)` or `const_defined?` on such a constant can't be tested there. The prototype [Prototype the functional-description flow on one ATOM](https://github.com/gabrieletassoni/thecore/issues/33) hit this case: thecore_settings' RailsAdmin masking of Secret settings (SET-007, SET-008) is confirmed security behaviour, but its Dummy app can't test it. Decided in the wayfinder ticket [Testing seams behind optional integrations (RailsAdmin) in a minimal Dummy app](https://github.com/gabrieletassoni/thecore/issues/36) (map #23).

**Decision**: an ATOM contains no code for a gem outside its dependency closure. Every guard on a non-Rails constant falls into one of four kinds, each handled one way. Rails framework probes (`defined?(Rails::Server)`, `defined?(ActionController::Base)`) are not integrations.

- **A. Downstream gem**: the code moves to the ATOM that depends on both sides, and so do its Behaviour inventory entries and tests. Example: thecore_settings' RailsAdmin config (`rails_admin_config.rb`, `rails_admin/main/_setting_value.html.erb`) moves to `thecore_ui_rails_admin`, whose Dummy app loads RailsAdmin and thecore_settings.
- **B. Downstream ATOM constant**: the upstream ATOM exposes an **extension point** (a configurable hook with its own default), and the downstream ATOM fills it at boot. Each side tests its half in its own Dummy app: the upstream tests the default and the hook contract, the downstream tests that its implementation is the one in use. Example: `thecore_backend_commons` stops probing `::JsonWebToken` and takes a JWT decoder hook (default: its own HS256 verify); `model_driven_api` registers its decoder.
- **C. Host constant**: a **host contract**. The Dummy app defines a minimal stub of the host class in `test/dummy/app/models`, which is Dummy app code, not a gem. Both the present and absent cases are tested. The entry (risk class *host contract*) states the shape the host must provide. Example: `model_driven_api`'s `IntegrationLog` (`severity`, `description`, `data`).
- **D. Dead branch**: a branch for a gem that no Thecore host loads is deleted at adoption, with no entry and no test. "No host loads it" is checked against the release/3 host lockfiles. Example: thecore_settings' Mongoid, Paperclip, CarrierWave, Rich and PaperTrail branches, and its never-run RSpec `spec/`.

**Enforcement**: one rule in each ATOM's coding standards, checked at `/code-review`. The adoption audit, and the full audit at each release line, classifies every such guard as A–D. There is no lint cop or CI grep: the guards are too varied for a reliable cop, and a false positive would block CI.

## Considered options

- **A test-only Gemfile group that adds the optional gem** to the owning ATOM's Dummy app: it breaks "the Dummy app declares only the ATOM" and hides real dependencies.
- **Entries kept in the owning ATOM, tests in the downstream ATOM**: this splits an entry from its test across repositories, against ADR 0013's rule that inventory, tests and code change in the same commit.
- **A CI matrix entry per optional gem**: it multiplies CI cost and still leaves the code outside its owner's dependency closure.
- **Leaving such seams uncovered as backlog**: SET-007/SET-008 show they can be security-critical.

## Consequences

- At adoption, code moves between ATOMs (kind A) and extension points are added (kind B). These are execution tickets from `/to-spec`, released together: the downstream ATOM requires the upstream version that no longer carries the moved code.
- Kind D shrinks thecore_settings substantially, the fork's legacy included.
- New term in `GLOSSARY.md`: **Optional integration**.
