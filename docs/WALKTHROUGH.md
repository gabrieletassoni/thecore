# Building a Thecore Application from Scratch

A step-by-step walkthrough for creating a complete Thecore application, from an empty folder to a running Rails API with a modular engine.

---

## Before you begin: the Thecore mindset

Thecore is designed around five principles that shape every decision in this walkthrough. Understanding them upfront makes every generated file and folder feel obvious rather than arbitrary.

### Convention over configuration

Every filename, folder, module namespace, and class name follows a predictable pattern. You will never choose where to put a model concern, a migration, or an admin action: Thecore generates it in the right place, with the right name, automatically. This consistency means that any developer familiar with Thecore can open any Thecore project and immediately navigate it without a README.

### High automation

No boilerplate is written by hand. Models, migrations, admin actions, ATOMs and whole apps all come from generators, which the `thecore_generators` gem adds to Rails' own (`rails generate model`, `rails generate thecore:root_action`, …). The VS Code extension's commands ("Thecore 3: Add a Model", "Thecore 3: Create an ATOM", …) run the same generators, so the result is identical from either side. The goal is that a feature domain — model, admin UI, API serialisation, custom endpoints — is ready to be filled with business logic within seconds.

### High standardisation

Every ATOM (modular engine) has the same internal layout. Every model gets the same default API serialisation and admin navigation behaviour with zero generated files, from gem-owned default modules included into `ApplicationRecord` automatically — a per-model `Api::`/`RailsAdmin::` concern exists only once a model needs to override that default (see "Default-first models, concerns only when customizing" in [GUIDE.md §1](GUIDE.md#1-philosophy)). Every root action has the same file structure. This makes the codebase predictable at scale: adding a tenth ATOM feels identical to adding the first one.

### Introspection-based development

Thecore generates code that configures itself by reading the model structure at runtime. Every `ApplicationRecord` subclass gets default JSON serialisation and default admin navigation automatically, from gem-owned default modules — no per-model file required for the common case. When a model needs to differ, an `Api::ModelName` or `RailsAdmin::ModelName` concern overrides just that piece: `Api::ModelName` uses `ModelDrivenApi.smart_merge` to compose the JSON serialisation configuration on top of the default; `RailsAdmin::ModelName` uses `rails_admin do` blocks, loaded dynamically after the default and so free to override it. You add a field to a migration and it appears in the API and admin UI without touching configuration files — whether or not a concern exists for that model.

### Sensible defaults

Everything generated is immediately functional. A new model is visible in the admin UI and serialised in the API before you write a single line of business logic; custom endpoints are added only when a model needs one. Defaults are designed to be correct for the common case and easy to override for the specific case.

---

## What you will build

This walkthrough creates a fictional **Fleet Management** application. It will have:

- A main Rails application (`fleet_app`)
- An ATOM called `vehicle_registry` that manages vehicles
- A root action for a fleet dashboard
- A member action, and an API endpoint, to archive a vehicle

Every command runs in a terminal of the Workspace. Each step also names the VS Code command that does the same: right-click the app's or the ATOM's folder in the Explorer, or run it from the Command Palette and pick the folder.

---

## Step 0 — Prerequisites

Docker, git, and VS Code with its Dev Containers extension: see [Prerequisites](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/start/prerequisites.md) in the Workspace guide. Its [annexes](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/annexes/README.md) cover the less common machines: Docker in WSL without Docker Desktop, SSH keys, several GitHub accounts.

---

## Step 1 — Open a Workspace

You develop Thecore apps in a **Workspace**, one folder and one devcontainer for all your apps and ATOMs. [Create the first one](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/start/first-workspace.md), or [clone your team's](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/start/clone-a-workspace.md), then [open it](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/start/open-a-workspace.md). Its container has Ruby, Rails, PostgreSQL, Node, `thecore-workspace` and the Thecore VS Code extension.

---

## Step 2 — Create the main application

From the Workspace's root:

```bash
thecore-workspace add-app --new fleet_app
```

In VS Code: **Thecore 3: Create an App**.

It generates the app, commits it on `release/3`, creates its repository on the forge named in your `WORKSPACE.md`, adds it to the Workspace as `apps/fleet_app` and creates its databases, `fleet_app_dev` and `fleet_app_test`. The options, and what to do if it fails, are in [Create a host app](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/new-app.md#2-create-it). What the app contains, and why, is in [GUIDE.md §3.2](GUIDE.md#32-create-the-main-application).

Then prepare its databases, load the first data and run its tests:

```bash
cd apps/fleet_app
bin/rails db:prepare
bin/rails thecore:db:seed
bin/rails test
```

The seed creates the first administrator, `admin@example.com`, with a random password that it writes to `storage/admin_initial_password`.

> **Sensible defaults in action:** the admin UI (`rails_admin`), authentication (`devise`), authorisation (`cancancan`), background jobs (Solid Queue, in the app's own PostgreSQL database), WebSockets (Action Cable on Solid Cable) and the REST API (`model_driven_api`) are all configured and working before you write a single line of business logic. So is the CI: tests with a coverage floor, lint, security, SBOM and licences, all blocking.

**From here on, work on a branch**, in the app and in the ATOM alike: the new repositories accept changes to `release/3` only through a merge request. The git side is in [From a ticket to release/N](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/ticket-to-merge.md).

---

## Step 3 — Create the first ATOM

The main application is intentionally thin. Feature domains live in ATOMs. Create one for vehicle management, from the Workspace's root:

```bash
thecore-workspace add-atom --new vehicle_registry \
  --summary "Manages the vehicle fleet and assignments" \
  --with thecore_ui_rails_admin,model_driven_api
```

In VS Code: **Thecore 3: Create an ATOM**.

`--with` names the Thecore ATOMs that this one builds on: it needs `thecore_ui_rails_admin` for the admin actions of Steps 6 and 7, and `model_driven_api` for the API action of Step 4. The ATOM is private, and its gem goes to your own gem server; add `--public` to publish it on RubyGems.org instead. The other options, and what a private ATOM needs in `WORKSPACE.md`, are in [Create an ATOM](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/new-atom.md#1-before-you-start).

**What is generated** (the main files; the empty folders are kept with a `.keep`):

```
atoms/vehicle_registry/
├── vehicle_registry.gemspec           ← gem metadata: authors, licence, dependencies, gem server
├── Gemfile                            ← gemspec plus the gems its tests need
├── CLAUDE.md                          ← what the ATOM is, its commands, its CI
├── .github/workflows/gempush.yml      ← or .gitlab-ci.yml: calls the ATOM CI line, all jobs blocking
├── .coverage-floor.yml                ← the coverage its tests must reach; only ever raised
├── .rubocop.yml                       ← the ATOM CI line's cops
├── app/
│   ├── models/concerns/
│   │   ├── api/                       ← Api:: concerns go here
│   │   └── rails_admin/               ← RailsAdmin:: concerns go here
│   ├── assets/                        ← the actions' JavaScript and styles
│   └── views/rails_admin/main/        ← the actions' views
├── config/
│   ├── initializers/
│   │   ├── abilities.rb               ← what the ATOM's models allow, merged into the app's Ability
│   │   ├── add_to_db_migration.rb     ← adds db/migrate to the app's migrations
│   │   ├── after_initialize.rb        ← requires the actions
│   │   └── assets.rb                  ← the assets to precompile
│   └── locales/                       ← en.yml, it.yml
├── db/
│   ├── migrate/                       ← the ATOM's migrations
│   └── seeds.rb                       ← the ATOM's seed data
├── docs/BEHAVIOUR_INVENTORY.md        ← what the ATOM does, confirmed entry by entry
├── lib/
│   ├── vehicle_registry.rb            ← requires the gems it depends on
│   ├── vehicle_registry/version.rb    ← 0.1.0: a new version on release/3 is a release
│   ├── root_actions/                  ← rails_admin pages in the main menu
│   ├── member_actions/                ← rails_admin buttons on each record
│   └── collection_actions/            ← rails_admin actions on a model's whole list
└── test/
    ├── dummy/                         ← the Dummy app: the minimal app the ATOM's tests run in
    ├── integration/, models/, …
    └── test_helper.rb
```

> **Why are migrations inside the ATOM?**
> The `add_to_db_migration.rb` initialiser adds the ATOM's `db/migrate/` path to Rails' migration lookup. This means `bin/rails db:migrate` in the main app finds and runs all ATOM migrations automatically. Keeping them inside the ATOM makes the domain self-contained: you can add this ATOM to another project and its schema comes with it.

> **Convention in action:** you chose one name, `vehicle_registry`. The folder, the gemspec, the module namespace (`VehicleRegistry`), the databases and the repository all follow from it.

Run its tests. They use its own databases, `vehicle_registry_dev` and `vehicle_registry_test`, never the app's:

```bash
cd atoms/vehicle_registry
bundle install
(cd test/dummy && bin/rails db:prepare)
bundle exec rake test
```

**Make the app use it.** No version is published yet, so link the app to the copy in `atoms/`:

```bash
thecore-workspace link vehicle_registry --app fleet_app
```

The app's `Gemfile` does not change. Until you unlink it, every `bin/rails` command of the app starts with a line saying that it is linked ([Trying an ATOM change](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/daily-work/try-an-atom.md)).

---

## Step 4 — Add a model to the ATOM

The vehicle registry needs a `Vehicle` model. The generators run in the app, and `--atom` tells them where to write:

```bash
cd apps/fleet_app
bin/rails generate model Vehicle plate:string make:string model:string year:integer status:string \
  --atom=vehicle_registry
```

In VS Code: **Thecore 3: Add a Model**, on `atoms/vehicle_registry`; it asks for the name (`Vehicle`) and the fields.

It writes four files, all inside `atoms/vehicle_registry/`:

- `db/migrate/…_create_vehicles.rb`
- `app/models/vehicle.rb`
- `test/models/vehicle_test.rb`
- `test/fixtures/vehicles.yml`

**The generated model:**

```ruby
# frozen_string_literal: true

# The Vehicle model (TODO: what it is and what it is for).
class Vehicle < ApplicationRecord
end
```

Replace the `TODO` with one line about your model.

No `include` lines, and no concern files — `Vehicle` is already serialisable through the API and visible in the `rails_admin` sidebar, driven entirely by the default modules every `ApplicationRecord` subclass picks up automatically (see "Default-first models..." in [GUIDE.md §1](GUIDE.md#1-philosophy)). The API exposes all non-sensitive fields, and the admin navigation uses a generic label and icon.

Create the table, in the app:

```bash
bin/rails db:migrate
```

**Customizing serialisation or admin UI.** The common case is realizing a model needs custom `json_attrs` or `rails_admin` configuration only *after* it already exists — add the concern by hand at that point rather than regenerating anything. This step is optional here.

`atoms/vehicle_registry/app/models/concerns/api/vehicle.rb`:

```ruby
# frozen_string_literal: true

module Api
  # What the API shows of Vehicle, and how.
  module Vehicle
    extend ActiveSupport::Concern

    included do
      cattr_accessor :json_attrs
      self.json_attrs = ::ModelDrivenApi.smart_merge(
        json_attrs || {}, { only: %i[id plate make model year status] }
      )
    end
  end
end
```

`atoms/vehicle_registry/app/models/concerns/rails_admin/vehicle.rb`:

```ruby
# frozen_string_literal: true

module RailsAdmin
  # How RailsAdmin shows Vehicle.
  module Vehicle
    extend ActiveSupport::Concern

    included do
      rails_admin do
        navigation_label I18n.t('admin.registries.label')
        navigation_icon 'fa fa-file'
      end
    end
  end
end
```

...then `include Api::Vehicle` / `include RailsAdmin::Vehicle` in `vehicle.rb`. Change the icon and label by editing this concern; no other file needs touching.

If the customization is already known at generation time instead, `--with-api-concern`/`--with-admin-concern` scaffold the same starter files and wire the `include` lines automatically:

```bash
bin/rails generate model Vehicle plate:string make:string model:string year:integer status:string \
  --atom=vehicle_registry --with-api-concern --with-admin-concern
```

**Custom API actions.** Nothing is generated for these: add one by hand, only when a real
non-CRUD action is needed. `model_driven_api` dispatches a custom action to a method of the
model's `Endpoints::<Model>` class, a `NonCrudEndpoints` subclass. Declare that class once, empty,
where the model lives:

`atoms/vehicle_registry/app/models/endpoints/vehicle.rb`:

```ruby
# frozen_string_literal: true

module Endpoints
  class Vehicle < NonCrudEndpoints
  end
end
```

Then add each action with `class_eval` inside `to_prepare`, in a dedicated initializer. `to_prepare`
runs at boot and again after every development code reload, which rebuilds the class
([ADR 0020](adr/0020-reloadable-classes-are-extended-in-to-prepare.md)):

`atoms/vehicle_registry/config/initializers/vehicle_endpoints.rb`:

```ruby
# frozen_string_literal: true

Rails.application.config.to_prepare do
  Endpoints::Vehicle.class_eval do
    desc 'Vehicle', :archive, {
      patch: {
        summary: 'Archive a vehicle',
        operationId: 'archive',
        tags: ['Vehicle'],
        parameters: [
          { name: 'id', in: 'path', required: true, schema: { type: 'integer' } }
        ],
        responses: { 200 => { description: 'The archived vehicle' }, 403 => { description: 'Not allowed' } }
      }
    }

    def archive(params)
      vehicle = Vehicle.find(params[:id])
      # Custom actions skip model_driven_api's CanCan check: authorize the caller here.
      return [{ error: 'You are not authorized to access this page.' }, 403] unless
        Ability.new(User.find(params[:current_user_id])).can?(:update, vehicle)

      vehicle.update!(status: 'archived')
      [vehicle, 200]
    end
  end
end
```

It answers `PATCH /api/v2/vehicles/custom_action/archive/:id` and appears in the OpenAPI
document. Every action returns `[body, http_status]`. Use `class_eval`, never `include` of a
module: `model_driven_api` finds the actions with `instance_methods(false)`, which doesn't see
methods that come from an included module. The same `class_eval` adds an action to an
`Endpoints::` class another ATOM or gem already defines, from the main app or from your ATOM.

> **Introspection-based development in action:** the API response for `GET /api/v2/vehicles` is built by `model_driven_api` reading the model's `json_attrs` configuration at runtime — the default one if no `Api::Vehicle` concern exists, the overridden one if it does. You never write a serialiser class either way. Add a field with a migration and run `db:migrate`, and it appears in the API response automatically.

> **Wiring a `references` column.** None of `Vehicle`'s own fields is a reference. When a later model has one, say `Trip` with `vehicle:references`, the generator also writes the inverse `has_many :trips` onto `Vehicle`. See [GUIDE.md §4.4.1](GUIDE.md#441-inverse-association-wiring-any-context) for the full mechanism and generated file.

---

## Step 5 — Add a standalone migration to the ATOM

Sometimes you need to alter the schema without creating a new model — for example, to add an index or a column to an existing table. In `apps/fleet_app`:

```bash
bin/rails generate migration AddMileageToVehicles mileage:integer --atom=vehicle_registry
bin/rails db:migrate
```

In VS Code: **Thecore 3: Add a DB Migration**, on `atoms/vehicle_registry`.

The generated file, in the ATOM's `db/migrate/`, follows the standard Rails migration format:

```ruby
class AddMileageToVehicles < ActiveRecord::Migration[8.1]
  def change
    add_column :vehicles, :mileage, :integer
  end
end
```

No further editing is required for simple additions. For complex migrations (custom SQL, data transforms) open the file and edit the `change` method directly.

If a field here had been a `references` column instead (e.g. `driver:references`), this same command would also wire the inverse association onto the referenced model — see [GUIDE.md §4.4.1](GUIDE.md#441-inverse-association-wiring-any-context) for the full mechanism.

---

## Step 6 — Add a root action (fleet dashboard)

A root action adds a section to the `rails_admin` main navigation sidebar. It is not tied to any model — it is a standalone page, ideal for dashboards, reports, or monitoring views. In `apps/fleet_app`:

```bash
bin/rails generate thecore:root_action fleet_dashboard --atom=vehicle_registry
```

In VS Code: **Thecore 3: Add a Root Action**, on `atoms/vehicle_registry`.

It writes:

```
atoms/vehicle_registry/
├── lib/root_actions/
│   └── fleet_dashboard.rb              ← RailsAdmin action definition
├── app/
│   ├── assets/
│   │   ├── javascripts/rails_admin/actions/
│   │   │   └── fleet_dashboard.js      ← ActionCable subscription, button handler
│   │   └── stylesheets/rails_admin/actions/
│   │       └── fleet_dashboard.scss    ← styles + loader animation
│   └── views/rails_admin/main/
│       └── fleet_dashboard.html.erb    ← ERB template
└── config/
    ├── initializers/
    │   ├── after_initialize.rb         ← now requires the action
    │   └── assets.rb                   ← now precompiles its assets
    └── locales/                        ← en.yml and it.yml, with the action's labels
```

The generated action answers "Hello World!" and works as it is. Give it the fleet's numbers by replacing the content of `lib/root_actions/fleet_dashboard.rb`:

```ruby
# frozen_string_literal: true

RailsAdmin::Config::Actions.add_action 'fleet_dashboard', :base, :root do
  show_in_sidebar true
  show_in_navigation false
  breadcrumb_parent [nil]
  link_icon 'fas fa-tachometer-alt'
  http_methods [:get]

  controller do
    proc do
      @vehicles_by_status = Vehicle.group(:status).count
      message = "#{Vehicle.count} vehicles"
      # Reaches every open dashboard over Action Cable
      ActionCable.server.broadcast('messages', { topic: :fleet_dashboard, status: 200, message: message })

      respond_to do |format|
        format.html { render @action.template_name }
        format.json { render json: { message: message } }
      end
    end
  end
end
```

`rails_admin` shows an action only to the users authorized for it, without a line of code. Now show the numbers, by adding this at the top of the view, `app/views/rails_admin/main/fleet_dashboard.html.erb`:

```erb
<ul class="list-group mb-3">
  <% @vehicles_by_status.each do |status, count| %>
    <li class="list-group-item"><%= status %>: <%= count %></li>
  <% end %>
</ul>
```

The generated button asks the action for its JSON and shows the message it gets.

**Updates without a page reload.** The generated JavaScript also subscribes to `ActivityLogChannel` and shows the message of every broadcast with the topic `fleet_dashboard`, like the one the controller above sends:

```javascript
received(data) {
    if(data["topic"] == "fleet_dashboard") {
        console.log("fleet_dashboard", data);
        document.getElementById('fleet_dashboard-response').textContent = data["message"];
    }
}
```

An installation has to turn that channel on first, with the Setting `action_cable.broadcast_record_changes`: see [ACTIONCABLE.md](ACTIONCABLE.md#record).

**The registration** is one explicit line per action, which the generator adds to `config/initializers/after_initialize.rb`:

```ruby
# frozen_string_literal: true

Rails.application.configure do
  config.after_initialize do
    require 'root_actions/fleet_dashboard'
  end
end
```

> **Why is the require its own explicit line, rather than an implicit autoload?**
> So that you control which actions are loaded and in which order: Thecore never auto-discovers action files by scanning the directory. To drop an action, remove its line. Re-running the generator for an action that already has its line is safe: it's never duplicated.

---

## Step 7 — Add a member action (archive vehicle)

A member action adds a button to each record of a model in `rails_admin`. It operates on that record. In `apps/fleet_app`:

```bash
bin/rails generate thecore:member_action archive_vehicle --atom=vehicle_registry
```

In VS Code: **Thecore 3: Add a Member Action**, on `atoms/vehicle_registry`.

It writes the same set of files as a root action, with the definition in `lib/member_actions/archive_vehicle.rb`. Replace its content:

```ruby
# frozen_string_literal: true

RailsAdmin::Config::Actions.add_action 'archive_vehicle', :base, :member do
  link_icon 'fas fa-archive'
  http_methods %i[get patch]
  # Only on vehicles, and only for the users authorized for it
  visible do
    authorized? && bindings[:object].is_a?(Vehicle)
  end

  controller do
    proc do
      if request.patch?
        @object.update!(status: 'archived')
        flash[:success] = I18n.t('admin.actions.archive_vehicle.success')
        redirect_to index_path(model_name: @abstract_model.to_param)
      else
        respond_to do |format|
          format.json { render json: { message: "#{@object.plate}: #{@object.status}" } }
          format.html { render @action.template_name }
        end
      end
    end
  end
end
```

`bindings[:object]` and `@object` are the current record: `rails_admin` finds it, you never write which model or which id.

The button on a vehicle opens the action's page, `app/views/rails_admin/main/archive_vehicle.html.erb`. The generated one has what this action needs: a form that sends the `PATCH` request, and a button that asks for the JSON and shows its message. Change only their labels, `Test` to `Archive` and `Test archive_vehicle` to `Show its status`.

Then add the message to the entry the generator wrote in `config/locales/en.yml`, and the same in `it.yml`:

```yaml
en:
  admin:
    actions:
      archive_vehicle:
        menu: Archive Vehicle
        title: Archive Vehicle
        breadcrumb: Archive Vehicle
        success: Vehicle archived     # add this line
```

For an action on a model's whole list rather than on one record, there is a third generator, `thecore:collection_action` ([GUIDE.md §4.8](GUIDE.md#48-add-a-collection-action)).

---

## Step 8 — Check and test the ATOM

**The practices.** `thecore:check_practices` audits an ATOM (or the main app) for the conventions the generators follow. Run it any time: after hand-editing a generated file, after pulling someone else's branch, before a merge request. It's a rake task, not a generator, so its flags go after a literal `--`.

To see it catch something, delete the dashboard's JavaScript, then audit the ATOM from `apps/fleet_app`:

```bash
rm ../../atoms/vehicle_registry/app/assets/javascripts/rails_admin/actions/fleet_dashboard.js
bin/rails thecore:check_practices -- --atom=vehicle_registry
```

```
<workspace>/atoms/vehicle_registry/app/assets/javascripts/rails_admin/actions/fleet_dashboard.js:
  [ERROR] fleet_dashboard: missing companion fleet_dashboard.js
```

The generators can write a missing file again, so this violation is fixable:

```bash
bin/rails thecore:check_practices -- --atom=vehicle_registry --fix
```

```
      create  app/assets/javascripts/rails_admin/actions/fleet_dashboard.js
✅ No violations found.
```

Not every violation is fixable this way: a marker missing inside an existing file is reported but left untouched, since writing the file again could lose your changes. `--json` prints the violations as data, and the task exits non-zero while an error remains. In VS Code: **Thecore 3: Check Practices**, which shows them as problems in the editor and offers the fix.

**The tests.** The ATOM's CI fails below the coverage in `.coverage-floor.yml`, so test what you wrote. The API action, in `test/models/vehicle_test.rb`:

```ruby
# frozen_string_literal: true

require 'test_helper'

class VehicleTest < ActiveSupport::TestCase
  setup { @vehicle = Vehicle.create!(plate: 'AB123CD', status: 'active') }

  test 'an administrator archives a vehicle' do
    assert_equal 200, archive_as(admin: true)
    assert_equal 'archived', @vehicle.reload.status
  end

  test 'a user without permissions cannot archive a vehicle' do
    assert_equal 403, archive_as(admin: false)
    assert_equal 'active', @vehicle.reload.status
  end

  private

  # The HTTP status the custom action answers with
  def archive_as(admin:)
    password = 'Str0ng-Passw0rd!'
    user = User.create!(email: 'someone@example.com', password: password, password_confirmation: password, admin: admin)
    Endpoints::Vehicle.new(:archive, id: @vehicle.id, current_user_id: user.id).result.last
  end
end
```

And the two admin actions, in a new file `test/integration/vehicle_actions_test.rb`:

```ruby
# frozen_string_literal: true

require 'test_helper'

class VehicleActionsTest < ActionDispatch::IntegrationTest
  include Devise::Test::IntegrationHelpers

  setup do
    password = 'Str0ng-Passw0rd!'
    sign_in User.create!(email: 'admin@example.com', password: password, password_confirmation: password, admin: true)
    @vehicle = Vehicle.create!(plate: 'AB123CD', status: 'active')
  end

  test 'the fleet dashboard counts the vehicles' do
    get '/app/fleet_dashboard', headers: { 'Accept' => 'application/json' }

    assert_equal "#{Vehicle.count} vehicles", response.parsed_body['message']
  end

  test 'archiving a vehicle from the admin UI' do
    get "/app/vehicle/#{@vehicle.id}/archive_vehicle", headers: { 'Accept' => 'application/json' }

    assert_equal 'AB123CD: active', response.parsed_body['message']

    patch "/app/vehicle/#{@vehicle.id}/archive_vehicle"

    assert_redirected_to '/app/vehicle'
    assert_equal 'archived', @vehicle.reload.status
  end
end
```

The Dummy app has no asset pipeline, so these tests ask for JSON instead of the HTML pages. Look at the pages in the app, in Step 10.

Run them, then the style check of the pipeline. The generated files already pass it, so what it reports is in the code you wrote:

```bash
cd atoms/vehicle_registry
(cd test/dummy && bin/rails db:prepare)     # after every new migration
bundle exec rake test
rubocop
```

`db:prepare` updates `test/dummy/db/schema.rb`. Commit it with the migration: without it the ATOM's CI has no tables to test on.

---

## Step 9 — Add a model directly to the main app

Not all models belong to a reusable ATOM. Configuration tables, app-specific join tables, or models that glue multiple ATOMs together belong in the main application. In `apps/fleet_app`, the same command without `--atom`:

```bash
bin/rails generate model FleetConfig key:string value:string
bin/rails db:migrate
```

In VS Code: **Thecore 3: Add a Model**, on `apps/fleet_app`.

The model, the migration, the test and the fixtures land in the app's own folders:

```
apps/fleet_app/
├── db/migrate/
│   └── 20261224063839_create_fleet_configs.rb
├── app/models/
│   └── fleet_config.rb
└── test/
    ├── fixtures/fleet_configs.yml
    └── models/fleet_config_test.rb
```

> **When to put a model in the main app vs. an ATOM?**
> Use the main app for models that exist only to configure or connect the application itself. Use an ATOM for any model that represents a feature domain that could, in principle, be reused in another Thecore project.

---

## Step 10 — Run the application

In `apps/fleet_app`:

```bash
bin/rails server
```

Open `http://localhost:3000/app` and log in as `admin@example.com`, with the password in `storage/admin_initial_password`. You will see:

- The **Vehicle** model in the sidebar
- The **Fleet Dashboard** page in the sidebar
- The **Archive Vehicle** button on each vehicle of the list

All of this works without a controller, a route, a serialiser or a policy file.

**The API** needs a token, which every answer renews. In another terminal, in `apps/fleet_app`:

```bash
TOKEN=$(curl -si http://localhost:3000/api/v2/authenticate -H 'Content-Type: application/json' \
  -d "{\"auth\":{\"email\":\"admin@example.com\",\"password\":\"$(cat storage/admin_initial_password)\"}}" \
  | grep -i '^token:' | cut -d' ' -f2 | tr -d '\r')

curl -s http://localhost:3000/api/v2/vehicles -H "Authorization: Bearer $TOKEN" \
  -H 'Content-Type: application/json' \
  -d '{"vehicle":{"plate":"AB123CD","make":"Fiat","model":"Ducato","year":2024,"status":"active"}}'

curl -s http://localhost:3000/api/v2/vehicles -H "Authorization: Bearer $TOKEN"
curl -s -X PATCH http://localhost:3000/api/v2/vehicles/custom_action/archive/1 -H "Authorization: Bearer $TOKEN"
```

They create a vehicle, list the vehicles and archive the first one. The rest of the API is in [REST_API.md](REST_API.md).

---

## Step 11 — The iteration cycle

From this point the development cycle for each new feature is:

1. **Decide where it belongs:** an existing ATOM, a new one (Step 3) or the main app.
2. **Take its ticket and create its branch** ([From a ticket to release/N](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/ticket-to-merge.md)), and link the ATOM to the app if you change one.
3. **Generate**, from `apps/<app>`, with `--atom=<atom>` for an ATOM:

   | To add | Command | VS Code command |
   |---|---|---|
   | a model | `bin/rails generate model` | Thecore 3: Add a Model |
   | a schema change | `bin/rails generate migration` | Thecore 3: Add a DB Migration |
   | an admin page | `bin/rails generate thecore:root_action` | Thecore 3: Add a Root Action |
   | a button on each record | `bin/rails generate thecore:member_action` | Thecore 3: Add a Member Action |
   | an action on a model's whole list | `bin/rails generate thecore:collection_action` | Thecore 3: Add a Collection Action |

4. **Write the business logic:** the action's controller block and view; a custom API action with `class_eval` (Step 4); the JSON output in `concerns/api/<model>.rb`; the admin UI in `concerns/rails_admin/<model>.rb`.
5. **Test it** in the ATOM and in the linked app, with `thecore-workspace test <atom>`, then `rubocop` and `check_practices`.
6. **Open the merge request**, and merge it when its pipeline is green.

Each step is independent. You can add a root action without touching the model. You can extend the API without touching the admin config. Concerns exist only where a model actually customizes something, keeping each responsibility isolated without paying for boilerplate files nobody edits.

---

## Step 12 — Publish the ATOM and use the published gem

While it is linked, only your copy of `fleet_app` uses `vehicle_registry`. To share it, publish it as a gem and let the app use the published version, like every other ATOM.

1. **Give the ATOM's repository the gem server's API key**, once, as a CI secret ([Create an ATOM](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/new-atom.md#3-first-steps-in-it)).
2. **Merge your work, then release a version:** a merge request that changes `lib/vehicle_registry/version.rb`. When it is merged into `release/3`, the ATOM CI line runs every job and, only if all are green, publishes the gem, then creates the tag and the forge's release with the SBOM and the reports. A merge that doesn't change the version publishes nothing. The steps are in [Releasing a gem](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/gem-release.md).
3. **Unlink the ATOM and add the published gem to the app**, on a branch of the app:

   ```bash
   thecore-workspace unlink vehicle_registry
   thecore-workspace add-atom <the ATOM's repository URL> --app fleet_app
   cd apps/fleet_app
   bundle install
   ```

   Commit `Gemfile` and `Gemfile.lock` ([Add what already exists](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/creating/add-existing.md#an-atom)).

From then on, every change to the ATOM follows the same loop: change it in `atoms/vehicle_registry` and try it linked, merge it, release it, then `bundle update vehicle_registry --conservative` in each app. Never patch the installed gem, and never work around an ATOM's bug from the app.

To put the app itself on a server, see [Releasing a host app](https://github.com/gabrieletassoni/thecore_devcontainer/blob/release/3/workspace-guide/releasing/host-app-release.md) and [GUIDE.md §6](GUIDE.md#6-deploy).

---

## Appendix A — Naming conventions

| What | Format | Example |
|---|---|---|
| Model name | PascalCase | `TcpConnection` |
| Migration name | PascalCase, descriptive | `AddTimeoutToConnections` |
| Root / member / collection action name | snake_case | `fleet_dashboard` |
| ATOM name | lowercase letters, digits and underscores, starting with a letter | `vehicle_registry` |
| Migration fields | `field:type` pairs | `plate:string year:integer` |

## Appendix B — Available field types

Standard Rails migration types accepted by the Add Model and Add Migration commands:

| Type | Ruby/DB mapping |
|---|---|
| `string` | VARCHAR |
| `text` | TEXT |
| `integer` | INT |
| `bigint` | BIGINT |
| `float` | FLOAT |
| `decimal` | DECIMAL |
| `boolean` | BOOLEAN |
| `date` | DATE |
| `datetime` | DATETIME / TIMESTAMP |
| `references` | Foreign key + index; also wires the inverse `has_many`/`has_one` on the target model (see GUIDE.md §4.4.1) |
| `json` / `jsonb` | JSON column (PostgreSQL) |

## Appendix C — What each concern file controls

None of these files exists by default — see [GUIDE.md §1](GUIDE.md#1-philosophy). Create the ones a given model needs (by hand, or via `--with-api-concern`/`--with-admin-concern` at generation time for the first two); the table below is what each controls once it exists.

| File | Controls | How to customise |
|---|---|---|
| `concerns/api/<model>.rb` | JSON fields in API responses | Edit `json_attrs`: use `only:`, `except:`, `methods:`, `include:` |
| `concerns/rails_admin/<model>.rb` | Admin sidebar label, icon, list/edit/show fields | Add `list do`, `edit do`, `show do` blocks inside `rails_admin do` |
| `app/models/endpoints/<model>.rb` + an initializer | Custom non-CRUD REST actions | Declare the empty `Endpoints::<Model> < NonCrudEndpoints` class, then add each action (OpenAPI `desc` + method) with `class_eval` inside `to_prepare` (see Step 4) |
