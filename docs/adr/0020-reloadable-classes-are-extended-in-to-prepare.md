# Reloadable classes are extended in `to_prepare`, never in `after_initialize`

`config.after_initialize` runs once per boot. In development Zeitwerk rebuilds every reloadable class at each code change, and a class extended there comes back without its concerns, associations, validations and custom actions until the server restarts. Tests and production never reload, so nothing caught it: twenty private ATOMs and three host apps did it, and our own guides taught it for custom actions. ADR 0003 (amendment 2026-12-13) had already fixed it for the generated inverse associations only. Decided on 2026-12-23 (private ticket 7868).

**Decision**: whatever changes a reloadable class (a model, a controller, `Ability`, `ApplicationCable::Connection`, an `Endpoints::` class), with `include`, `prepend`, `extend`, `class_eval` or the like, runs from `to_prepare`, which runs at boot and after every code reload. It applies to every ATOM and every host app.

- **Models.** The `to_prepare` block is registered by an initializer that runs after every gem's default modules (`ThecoreBackendCommons::DefaultModuleRegistry`). A block registered from a `config/initializers` file runs before them: it loads the model too early, and its `json_attrs` can change.

  ```ruby
  initializer "<name>.model_concerns", after: "thecore_backend_commons.default_modules" do |app|
    app.config.to_prepare do
      User.include UsersConcern
    end
  end
  ```

  In an ATOM it is the last initializer of the engine (`lib/<atom>/engine.rb`): the ones declared after it would wait for it too. **In a host app it is the same initializer, in the `Application` class of `config/application.rb`.** Rails sorts the app after its engines, so the blocks run in the order `after_initialize` gave them: each ATOM in bundle order, then the app.
- **Every other class** (`Endpoints::`, controllers, `Ability`): `Rails.application.config.to_prepare` in a `config/initializers` file, in ATOMs and host apps. Custom actions are still added with `class_eval`, never `include`: Swagger discovery reads `instance_methods(false)`.
- **What stays in `after_initialize`**: the `require` of RailsAdmin action files, `ThecoreUiRailsAdmin.configure_rails_admin`, and work done once at boot. `ThecoreSettings::Setting` is not reloaded, so extending it there is right.
- **Tests.** Each ATOM that extends a reloadable class has an inventory entry and a test that reloads its Dummy app in a development process, and checks that the class was rebuilt and still has its concern.
- **Enforcement.** `rails thecore:check_practices` (thecore_generators 3.23.0) reports the violation as an error. The ATOM CI line runs the same check on every push of ATOMs and host apps. It only reports until every repo is clean, then it blocks.

## Considered options

- **Host apps: `to_prepare` in `config/initializers/after_initialize.rb`**, the smallest change. Rejected for models: it runs before the default modules, which is the ordering problem above, and before the ATOMs' own concerns, so the app's concern would no longer be the last one.
- **A helper in `thecore_backend_commons`** (`extend_models { ... }`) callable from `config/initializers`: one more interface to learn, to save three lines that Rails already gives.
- **An engine inside each host app**: only to have a place for one initializer that `config/application.rb` already offers.
- **A RuboCop cop**: it needs a plugin gem in every repo. The check reads the sources with Ruby's own parser and the CI line can run it alone.

## Consequences

- The check sees calls written inside the block. It does not follow a method the block calls or a file it requires; the reload test covers those.
- A `to_prepare` block runs many times in development: it must be safe to repeat. `include` and `class_eval` on a rebuilt class are; appending to a global list is not.
- ADR 0003 is amended: the generator registers inverse associations in the `model_concerns` initializer.
