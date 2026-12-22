# Solid Queue replaces Sidekiq on release/3 in one step, and Redis leaves after it

**Status**: accepted (2026-12-04, [thecore_background_jobs#5](https://github.com/gabrieletassoni/thecore_background_jobs/issues/5); amended 2026-12-05: stage 2 timing; amended 2026-12-22: the failed-login count is in PostgreSQL)

Sidekiq is the only Licence exception on release/3 (ADR 0015: LGPL-3.0), and Sidekiq 7 caps `connection_pool < 3`, `rack < 3.3` and `redis-client < 1`, which holds back security updates of the whole bundle. Host ADR 0035 of mytask-imas had already decided the design (Solid Queue and Solid Cable in the app's own PostgreSQL, Mission Control, a separate worker), but only for release/4. Redis has just three consumers: Sidekiq, Action Cable and the failed-login limit. In the field it runs as Redis 6.2, KeyDB (unmaintained), Redis 7.4 (RSALv2/SSPLv1) and Redis 8 (AGPLv3), none of which the gem gate sees. Research: `docs/research/solid-queue-release3.md` in mytask-imas.

**Decision**: release/3 moves every Thecore app to Solid Queue **in one step**. There is no period with both backends and no compatibility shim, and release/4 inherits the result when it is cut. Every customer installation is updated with a **Cold-start update**: nothing the operator sees changes, and nothing pending or scheduled is lost.

- **Owner**: `thecore_background_jobs`. The production queue adapter, `JobFailurePolicy` and `DiscardedJobLogger` move here from `thecore_backend_commons`, and the two ATOMs are released together.
- **Every caller is converted, nothing is shimmed**: `sidekiq_options` leaves every job, native Sidekiq workers (`PrintWorker`, `ImportItemCodesFromXlsWorker`) become ActiveJob jobs, and `DemoWorker` is deleted. A test in each ATOM and host loads every job class.
- **Pending work migrates by itself**. The first boot of the new version reads the installation's own Sidekiq queues and `schedule` set from `REDIS_URL` (with `redis-client`, not `sidekiq`) and re-enqueues each job in Solid Queue with its time. Native-worker payloads are mapped to their new jobs, and Redis is cleared only after the commit. The import is idempotent and stays in the code until every installation has run it.
- **Schedules**: the `ThecoreSettings` `cron_for_<job>` are the only source, and a blank cron switches the job off. The same first boot writes each Setting from the effective schedule `sidekiq-scheduler` kept in Redis, falling back to the host's `sidekiq.yml`. A job that had a Setting but was not scheduled gets a blank one, so IMAS's `ExportTasksJob` stays off. Orphan Settings only log a warning.
- **Failures keep ADR 0029 and today's visibility**: an `around_perform` records the failure with the host's `JobFailureLog` (never the arguments) and re-raises. Solid Queue then keeps the failed execution, pruned to the latest `THECORE_FAILED_JOBS_KEPT` (default 1). `THECORE_JOB_RETRIES > 0` adds one `retry_on` applied by the ATOM, and hosts still never write `retry_on`. Jobs killed with their process are recorded from Solid Queue's event.
- **The one intended change in behaviour**: the scheduled integration jobs (`ImportAllJob`, `ExportTasksJob`, `ExportTimesJob`, `AnalyticsMonthlyExtractsJob`) get `limits_concurrency to: 1, duration: 1.hour, on_conflict: :discard`. A tick that finds the previous run still going is dropped, and the next tick starts fresh, which removes today's overlapping runs against the customer's system.
- **Monitor**: Mission Control – Jobs at `/jobs`, `/sidekiq` redirects there, and only users who pass today's admin constraint can see it or retry and discard jobs. `active_job_monitor` points to it.
- **Worker**: a separate `worker` container runs `bin/jobs`, with one scheduler per installation and no Puma plugin. Its healthcheck checks the process heartbeat in `solid_queue_processes`. Each installer's compose changes in a single release.
- **Versions**: every ATOM involved ships a **3.x minor**. Nothing changes for the operator, so the host app's version is a minor too. For code built on the ATOMs it is a breaking change (Gemfile, initializers, job classes, compose), stated in each CHANGELOG. This is accepted because the hosts are the only known consumers and they update together.
- **Redis leaves as a second stage**, only after Solid Queue runs in production everywhere:
  - Action Cable moves to Solid Cable on the app's own connection. The "valid: false" broadcast moves from `after_validation` to `after_rollback`, so a rolled-back save doesn't take its message with it.
  - RFID installations switch only after a load test on Labs passes: p95 from read to client under 300 ms, no lost reads.
  - The failed-login limit uses an in-memory store, exact with one Puma process per installation.
  - An installer removes the `cache` service on the update after a boot whose import found Redis empty.
- **Order**: hosts that live only on GitLab enter only after Phase 0 (thecore#41) has aligned them on Rails 8.1. A host never changes Rails, its ATOMs and its job backend in the same step.

## Considered options

- **Both backends in `thecore_background_jobs`, chosen per installation by an env var** (the research's recommendation): an opt-in path with rollback by restart, but two stacks to maintain and test, and the Sidekiq exception stays until the last installation switches.
- **A new `thecore_solid_jobs` ATOM**: Sidekiq would stay in every bundle through `thecore_backend_commons`' dependency.
- **Stay on release/4 as host ADR 0035 planned**: no change to release/3, but the licence exception and Sidekiq 7's caps last until every installation reaches 4.0.
- **Drain the Sidekiq queues by hand before the update**: a manual step in every runbook that a Cold-start update makes easy to forget.
- **Valkey in place of the Redis servers until stage 2**: two service changes per installation in a few months, for a service that leaves anyway.
- **Solid Cable on a separate connection**: keeps messages broadcast inside rolled-back transactions, but needs a hand-built `connects_to` without `database.yml`.

## Consequences

- Host ADR 0034 (mytask-imas) gains a third kind of change that release/3 receives, and host ADR 0035 keeps its design but points here for timing and migration. `thecore_backend_commons` ADRs 0001/0002 are amended when the adapter and policy move.
- ADR 0015's Sidekiq exception now ends with the 3.x release that removes Sidekiq, not with release/4. When Redis leaves, its image also leaves the SBOM.
- The "Redis rule" of map #23 (an ATOM depending on Sidekiq gets a Redis CI service) ends with this change. Adopting Solid Queue and Solid Cable is no longer out of that map's scope.
- Restoring a backup restores the queues too: each installation's restore runbook clears `solid_queue_ready_executions` and `solid_queue_scheduled_executions` after a restore.

## Amendment (2026-12-05): stage 2 starts before production everywhere

Phase 0 is done (every release/3 host on Rails 8.1), so the GitLab hosts move to Solid Queue now. The owner decided to start stage 2 at the same time, instead of waiting for stage 1 to run in production everywhere:

- Each host takes stage 1 and stage 2 in **one release**: Solid Queue, Solid Cable, the in-memory failed-login limit, no `redis` gem. `thecore_background_jobs` keeps the first-boot Redis import (`redis-client`), so the jobs still waiting in an installation's Redis are imported on its first boot as long as `REDIS_URL` is set.
- The gate moves from "stage 1 in production everywhere" to **each installation**: an installer drops `cache` and `REDIS_URL` only on the update after a boot whose import found Redis empty (installer tickets, one per installation). The devcontainer's Labs compose drops `cache` only after every Labs stack has booted the new version once.
- The RFID gate stays: De Petro's production moves to Solid Cable only after the Labs load test passes (p95 under 300 ms, no lost reads).

## Amendment (2026-12-22): the failed-login count is in PostgreSQL

Stage 2 put the failed-login limit in an in-memory store, "exact with one Puma process per installation". Nothing enforces that premise: Puma reads `WEB_CONCURRENCY` by itself, and the Thecore Installer already sets it to 5. With 5 workers and a limit of 20, 100 failed logins from one IP got through in a minute ([thecore_auth_commons#58](https://github.com/gabrieletassoni/thecore_auth_commons/issues/58)). The owner decided:

- The count lives in a small table owned by `thecore_auth_commons` (`login_failure_counts`, from 3.19.0), in the app's own PostgreSQL, one row per client IP and clock minute, shared by every process. No model, no scheduled cleanup.
- While the table can't be used, each process counts in memory, as stage 2 did, and logs a warning: the limit never turns a login into an error.
- An installation may run more than one Puma process, as far as this limit is concerned.

Rejected: Solid Cache on release/3 (a gem and a table in every host app for one counter; it stays the release/4 design, host ADR 0040) and requiring a single Puma process (it would block sizing Puma to the machine, [thecore_devcontainer#31](https://github.com/gabrieletassoni/thecore_devcontainer/issues/31)).
