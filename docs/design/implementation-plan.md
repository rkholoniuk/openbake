# Implementation plan: use cases and slices (CP0, CP1)

*2026-12-23. Status: proposal, revision 9 (after eight independent reviews, section 9); S0 is
implemented. Turns [ui-roadmap.md](ui-roadmap.md) section 12 (tasks R0–R14)
into use cases and vertical slices. The design is in ui-roadmap.md,
[security-architecture.md](security-architecture.md) and [web-app.md](web-app.md); this note only
says what is built in which order. Where they differ, the design documents win and this note is
fixed.*

## 1. How to read this

- A **use case** (UC) is something a person does with OpenBake, start to finish.
- A **slice** (S) delivers one or more use cases end to end, through every layer it needs. Each
  slice is merged on its own, keeps `make ci` green and leaves the product working.
- Each slice has tasks in four layers:

  | Layer | What | Where (ui-roadmap.md 3) |
  |---|---|---|
  | **FE** front end | Django templates, htmx partials, CSS from DESIGN.md, accessibility | `app/src/openbake/web/templates`, `static/` |
  | **API** back-end API | URL routes: pages, htmx partials, SSE streams, the JSON API under `/api/v1/`, health | `web/` views, `server/urls.py` |
  | **SVC** services | processes and libraries: core, CLI, `openbake-admin`, worker, executor, keygen, Compose and `make` targets | `core/`, `cli/`, `executor/`, `runs/`, `setup/`, `stack/` |
  | **DB** database | models, migrations, per-service roles, grants and functions | `*/models.py`, `*/migrations/`, `server/sql/` |

- **Days** are estimates before R0 and add up to the R tasks in ui-roadmap.md 12. R0 redoes them.
- A slice is **done** when its "Done when" check passes in `make ci`, the docs it changes are
  updated, and an independent review (AGENTS.md, CLAUDE.md) has no open findings. Each runnable
  check is wired into `make ci` and CI when its slice merges. Evidence that cannot run in CI (the
  S1 spike on Docker Desktop, Colima and OrbStack; the walkthrough in S12) is written into this
  note with the date and setup instead.

## 2. Actors

| Actor | Uses | Trust (security-architecture.md 1) |
|---|---|---|
| **Operator** | the terminal: `make start`, `openbake-admin`, backups | T4, operator tools |
| **Admin** | the browser, after setup; the only account in CP1 | a web session with a second factor |
| **Workspace user** | the CLI (`make up`, `make shell`); in CP1 the same person as the Admin | the caller's own Docker access |
| **Auditor** | evidence only: trust page, compliance kit, `make stack-verify` | none; reads and verifies |
| **Approver**, **Agent** | CP2, CP5 | section 8 (CP2 slices); agents in CP5 |

## 3. Use cases

| UC | Actor | Use case | Main flow | Slice |
|---|---|---|---|---|
| UC1 | Workspace user | Manage a workspace from the terminal | `make up/stop/down/ls/shell/password` run the Python CLI in the runner; same output and exit codes as `workspace.sh` | S2, S3 |
| UC2 | Operator | Start the stack | `make start` checks Docker, creates the installation and keys once, starts the services in order, prints the setup code or "already configured" | S0, S5 |
| UC3 | Operator, Admin | First-run setup | open `/setup`, enter the code, create the admin, enrol TOTP or a passkey, save recovery codes; progress is kept in an expiring pending record, and no account exists until the final commit | S4 |
| UC4 | Admin | Log in, log out, recover a lost factor | login with password and second factor; `openbake-admin recover` in the terminal issues a one-time code | S4 |
| UC5 | Admin | See all workspaces | list with status, profile, ports, last job, busy; workspaces made with the CLI appear; snapshot age shown, "stale" and "unknown" states | S6 |
| UC6 | Admin | Create a workspace | form: profile, name, repository, env keys, port check, image step; the job runs the same CLI as `make up` | S7 |
| UC7 | Admin | Follow and cancel a job | live log over SSE, pause following, cancel; `interrupted` and `uncertain` explained with the next step | S7, S9 |
| UC8 | Admin | Stop, start, delete a workspace | detail page; delete says what is kept and lost and needs the typed name; refused if the workspace changed since the page loaded | S8 |
| UC9 | Admin | Build a workspace image | the image step builds the profile with progress before T9; after T9 it pulls by verified digest | S8 |
| UC10 | Admin | Review activity | audit events (logins, setup, orders, completions, admin edits); JSON-lines export | S10 |
| UC11 | Admin, script | Read state through the API | read-only JSON API with personal tokens: workspaces, executions, events | S10 |
| UC12 | Operator | Recover after a crash | the worker reconciles: reattach, mark `interrupted` or `uncertain`, quarantine unknown containers; the Admin resolves | S9 |
| UC13 | Operator | Back up and restore the stack | `make stack-backup`, `make stack-restore FILE=` into maintenance mode | S11 |
| UC14 | Operator | Use the UI from another machine | `make start MODE=shared` with Caddy and TLS | S11 |
| UC15 | Operator, Auditor | Check that the stack is what was approved | signed expected-state manifest; `make stack-verify` on independent compute | S13 |
| UC16 | Auditor | Check OpenBake's security claims | the trust page and the compliance kit, each claim linked to its test or evidence | S14, S15 |

## 4. Data model for CP1

**Roles.** `openbake_owner` owns every object and cannot log in. The migrate service logs in
as `openbake_migrate`, which can only `SET ROLE openbake_owner`. Every other service has its own
login role with a SCRAM verifier made by keygen, so no service and no migration ever holds
another service's password (implemented in S0). Service roles get `EXECUTE` on named functions,
not table rights, unless a row below says otherwise; `make app-test` checks every denied
statement with the real login (security-architecture.md 5).

**Requests and state.** Web never writes state. It calls `submit_request(kind, args)`, which
validates the kind and an argument allowlist (no secret values), stores the request with the
fixed state `requested` and the actor, and returns its ID; `request_cancel()` and
`request_resolve()` work the same way. Only the worker moves an execution between states
(ui-roadmap.md 5.3). Orders, launch records and completion records are signed envelopes with
the fields of security-architecture.md 4.4–4.5 (installation, epoch, execution, stage, attempt,
nonce, expiry, signer key ID); the executor keeps its replay state (seen nonces, last attempt
per execution) in its `executor-state` volume, so a database restore cannot replay an order.
The epoch in the database (`current_epoch()`) is advisory: executors and the signer accept only
the epoch pinned in their own state (security-architecture.md 4.2, 8). Until the worker has
created the execution, the browser follows the request (`/requests/<id>`), which redirects to
the job page once it exists.

| Table | Columns (main) | Written by | Read by | Slice |
|---|---|---|---|---|
| `installation` | id, epoch, created_at; one row | migrate | others only through functions (`openbake_health()` in S0; `current_epoch()` from S6) | S0 |
| Django and allauth tables (`auth_user`, `mfa_authenticator`, `account_emailaddress`, `django_session`) | as shipped; TOTP seeds and recovery codes encrypted with the MFA key | web | web | S4 |
| `setup_code` | code_hash, expires_at, consumed_at, attempts | `openbake-admin` through `issue_setup_code()` | web through `check_setup_code()` | S4 |
| `pending_setup` | code_hash, username, password_hash, encrypted factor, expires_at | web | web | S4 |
| `actor` | actor_id (random UUID), user_id (nullable) | web | web | S4 |
| `cache_table` | Django's database cache, for shared rate limits | web | web | S4 |
| `audit_event` | id, ts, actor_id, kind, object_ref, data (JSON, allowlisted fields per kind, references only) | every service through its own `append_audit_event()`; nobody may update or delete, tested | web through the view `audit_event_v` | S4 |
| `execution_request` | id, kind, args (JSON, allowlisted), actor_id, created_at, state fixed at `requested` | web through `submit_request()`, `request_cancel()`, `request_resolve()` | worker | S6 |
| `execution` | id, kind, target (workspace name, host ID), state (ui-roadmap.md 5.3), attempt, generation, request_id, created_at, updated_at | worker only | web through the view `execution_v`, worker | S6, S7 |
| `work_order` | signed envelope: id, execution_id, stage, attempt, op, args, nonce, epoch, expires_at, key_id, signature; claimed_at | worker | executor through `claim_work_order()` only | S6 |
| `launch_record` | signed envelope: execution, stage, attempt, container ID, image digest, order ID | executor through `write_launch_record()` | worker; signer (CP2) | S7 |
| `completion_record` | execution_id, stage, attempt, status, counts, digest, signature; unique (execution, stage, attempt) | executor through `write_completion_record()` | worker through `read_completion_record()` | S7 |
| `log_chunk` | execution_id, seq, path, first_event, last_event, gap | worker | web | S7 |
| `job_event_inbox` | execution_id, attempt, seq, type, payload (bounded) | executor through `append_job_events()` | worker (moves to chunks, then deletes) | S7 |
| `snapshot` | executor_id, taken_at, payload (workspaces, containers, generations), signature | executor through `write_snapshot()` | web, worker | S6 |
| `quarantine` | container_id, labels, found_at, resolved_by, resolved_at | worker | web | S9 |
| `api_token` | id, actor_id, sha256, scope, created_at, expires_at, revoked_at | web | web | S10 |
| Procrastinate tables | queue and periodic tasks, in their own schema `queue` | worker (`orchestrator` has table rights on that schema only, and functions and views elsewhere) | worker | S6 |

**Personal data** (C15 in compliance.md). Audit events and log chunks carry the random
`actor_id`, never a name or email. That is pseudonymisation, not anonymisation: object
references, workspace names and timing can still point to a person, above all with one admin.
Other copies: `auth_user` and allauth's tables, `pending_setup` (username until it expires),
sessions, and backups. S4 constrains the logged fields per event kind; the inventory, retention
and erasure procedure, including backups, are CP2 work (S25).

## 5. API for CP1

Browser routes need a session with a second factor. The exceptions are `/healthz`, the login
pages and `/setup/*`: setup steps are authorised by the setup code and the pending setup record
instead. `/api/v1/` needs a bearer token and ignores cookies; a request with both is refused.
Browser mutations need the CSRF token and an `Origin` equal to the canonical origin; a missing
`Origin` is refused (ui-roadmap.md 7.3). SSE and log output are escaped as text; pages that show
secrets or recovery codes are excluded from htmx history.

| Route | Method | Returns | Slice |
|---|---|---|---|
| `/healthz` | GET | `ok` and the schema version; no data | S0 |
| `/setup`, `/setup/account`, `/setup/factor`, `/setup/recovery` | GET, POST | setup steps (UC3) | S4 |
| `/accounts/…` | GET, POST | allauth login, logout, MFA, re-authentication | S4 |
| `/` | GET | redirect to `/workspaces` | S6 |
| `/workspaces` | GET | list page; `?partial=rows` returns the table body for htmx polling | S6 |
| `/workspaces/new` | GET, POST | form; POST submits a request (`submit_request()`) and redirects to `/requests/<id>` | S7 |
| `/workspaces/<host>/<name>` | GET | detail page | S8 |
| `/requests/<id>` | GET | request status; redirects to the job page once the worker created the execution | S7 |
| `/workspaces/<host>/<name>/start`, `/stop`, `/delete`, `/retry` | POST | new request; carries the container ID and generation the page showed; `retry` repeats an interrupted clone | S8 |
| `/images/<profile>/build` | POST | submits an `image-build` request | S8 |
| `/jobs/<id>` | GET | job page | S7 |
| `/jobs/<id>/events` | GET | SSE stream with `Last-Event-ID` resume (ui-roadmap.md 5.6) | S7 |
| `/jobs/<id>/cancel` | POST | submits a cancel request (`request_cancel()`); the worker signs the order | S7 |
| `/jobs/<id>/resolve` | POST | submits a resolution for an `uncertain` execution (`request_resolve()`, a fixed list of outcomes); the worker applies it | S9 |
| `/quarantine`, `/quarantine/<id>/resolve` | GET, POST | unknown containers (UC12) | S9 |
| `/activity`, `/activity/export` | GET | audit events; JSON lines | S10 |
| `/settings/tokens` | GET, POST | create (shown once, after re-authentication) and revoke tokens | S10 |
| `/api/v1/workspaces`, `/api/v1/executions/<id>`, `/api/v1/executions/<id>/events` | GET | JSON; contract in `app/openapi/v1.yaml`, checked by a test | S10 |
| `/admin/` | GET, POST | Django admin through allauth's protected login | S4 |

Mutations through `/api/v1/` wait for CP5 (agents), with scopes and human approval.

## 6. Slices

### S0. Walking skeleton (R0 part) — 3 days — implemented

The smallest stack that starts, migrates and answers: everything later slices build on. The
runner image and host facts are not in S0; they are the first part of S1.

| Layer | Built |
|---|---|
| FE | `web/templates/web/base.html` and a home page using the prototype's CSS and fonts, collected at build and served by WhiteNoise; enforced CSP, no inline script or style |
| API | `/` and `/healthz` (status and schema version, nothing else; 503 without detail when the database or installation row is missing). `CanonicalHostMiddleware` runs first and refuses with 400 any `Host` that is not exactly the origin's host and port (with or without the default port when the origin uses it, as browsers omit it), including static files; a wrong Host is not logged at all, and other refused requests (4xx from `django.request`, CSRF failures from `django.security.*`) are logged only as the logger name and status, through a redacting handler, so no client-chosen path, query, Origin or Referer reaches the log; Uvicorn's access log is off |
| SVC | `app/` with `pyproject.toml` (ruff and pytest settings; not installed, `src/` is on `PYTHONPATH`); `app/requirements/server.txt` and `dev.txt` pinned with hashes, wheels only; `openbake-server` and `openbake-server-test` bake targets in `app/Dockerfile` on the pinned Ubuntu 24.04 base; `stack/compose.yaml`: `keygen` (no network), `postgres` 18.7 by digest with `stack/postgres/entrypoint.sh`, `migrate`, `web` (Uvicorn); read-only root, `cap_drop: ALL`, `no-new-privileges`, memory limits, health checks, own UID each. `scripts/stack.sh` behind `make start`, `stack-stop`, `stack-status`, `stack-logs`: resolves one local endpoint (a remote `DOCKER_HOST` is ignored; a remote or unknown context is refused) and pins every later call to it; Engine 28 or later, Compose 2.20 or later, port 1–65535 in decimal; one start at a time per installation; installation identity in `.state/stack/installation` (ID and checkout path); Compose project `openbake-<12 characters>`; Compose gets the image ID the build itself reported, and exported Compose variables cannot override the generated env file. `stack-test`'s teardown (`down-test`) runs only on a marked temporary state directory. `make app-lock` regenerates the lockfiles in a container with the 3-day cooldown, writing through stdout |
| DB | `installation`; `openbake_health()` (security definer, qualified names, `pg_temp` last) is the only thing `web_app` may call; roles as in section 4. `pg_hba.conf`: the superuser only on the local socket; service roles from the stack's networks (`samenet`), so roles are separated by their credentials, not by network. Postgres never copies a failed statement into its log, during bootstrap as well. Its health check is a peer-authenticated query over the socket, passing only after the init permit is gone, so it causes no rejected logins. Postgres's bootstrap writes a one-row `openbake_bootstrap` record with the installation ID. Migrate runs in one transaction: identity check first (an installation row for another installation stops it; with no installation row, only a matching bootstrap record lets it continue, so a lost schema is never migrated as a new database), then roles, schema, grants and the installation row, and the bootstrap record is dropped in the same transaction, so a crash leaves nothing half done. A restart after the cluster was renamed into place but before the permit was removed clears the stale permit |
| Keys | the keys volume holds `inventory.json` (format, installation, marker `incomplete` or `complete`, each key's name, version, reader, status) and one 0700 directory per reader UID. Postgres and migrate get SCRAM verifiers, read from files, never another service's password or a command-line argument. A complete inventory is accepted only if its key records are exactly the expected ones (name, version, reader, status), every key is a regular file with mode 0400 owned by its reader, and every verifier matches its password. keygen writes a one-time init permit into the database volume; Postgres initialises an empty data directory only with that permit, in a side directory renamed into place at the end, so a crash leaves no half-initialised cluster and a lost database volume stops the start instead of creating an empty database. Before an incomplete bootstrap is repeated, keygen checks both volumes and changes nothing if they hold anything it did not write: the database volume may hold only an old permit (a regular file holding this installation's ID), and the keys volume only the inventory, the reader directories with their own key files, and the staging file of an interrupted write (one fixed name each: `.inventory.json.staging` and `.openbake-init-permit.staging` in the volume roots, `.<file>.staging` in reader directories, as regular files; a look-alike backup is data). Any other file stops the restart and is left in place. Only after that check passes does a resumed bootstrap take the database volume back from postgres, remove the staging leftovers, write new keys and a new permit, and hand the volume over again. Bake tags each installation's build only as `openbake-server:openbake-<12 characters>`, never a shared name, so another build cannot move the tag or leave the image Compose points at without a name (the containerd store may then remove it); test helpers use the image ID each installation recorded |
| Tests | `make app-test` (60 tests, against Postgres 18.7): keygen states and refusals (lost database, other installation, exposed, symlinked or missing key, wrong verifier, wrong inventory; staging leftovers on a fresh and an incomplete restart, look-alike backups kept and refused, a staging name in the wrong volume, a directory or symlink at a staging name; unknown files in the keys root or a reader directory, a symlinked reader directory and an old permit that is a directory, a symlink or another installation's, refuse an incomplete restart and leave the keys as they were), the bootstrap record check for a missing installation table (matching, foreign, empty and absent record), log redaction including records from child loggers, verifier format and correctness through a real login, every denied statement for `web_app`, identity checks before writes, settings fail closed, canonical Host including port, default port and static files, CSP. `make stack-test`: one local endpoint (a remote `DOCKER_HOST` ignored, or refused when the current context is not local, an unknown context refused, a local `DOCKER_HOST` ahead of `DOCKER_CONTEXT`); fresh start; second start keeps installation and keys and ignores stale exported variables; two installations side by side, each installation's own tag and running web container on the image ID it recorded; the probe fails on a response that stalls after its status line, within its deadline; wrong Host or port refused with 400 and a cross-origin POST with 403, with a sentinel in Host, path, query and Origin that appears in no log; no key value or verifier in any container's environment, command, entrypoint or logs; services cannot read each other's keys; roles, ownership and memberships, and web's actual database session with `SET ROLE` refused; a failed statement's text not in the Postgres log, and no rejected logins from the health check; hardened containers, loopback only; a lost database volume refused; a stale permit after the rename cleared on restart; migrate refuses a database whose installation table is gone; keygen resumes an interrupted bootstrap with the real container UIDs. `make scan-stack`: Trivy and OSV on the server, server-test and Postgres images (two expiring exceptions in `security/trivyignore-postgres.yaml`, used only for the pinned Postgres digest: `gosu`, which never runs, and the image's unused snakeoil key). `ruff` in `make lint`; both lockfiles in `make scan`'s OSV gate. CI job `app` runs `app-test`, `stack-test` and `scan-stack`; `make ci` runs them in the same order |
| Done when | met on 2026-12-23 on Docker 29.5 (Colima, macOS arm64, containerd image store): `make start` gives a healthy stack on `http://openbake.localhost:7080/healthz`, and `make app-test`, `make stack-test`, `make scan-stack` and `make lint` pass. Not yet run on a Linux CI runner |

Known limits, carried into later slices: the health function is owned by the owner role, which
has `CREATEROLE` (a dedicated function owner is an S5 task); a crash between `initdb` and the
rename is covered by design but not yet by a fault-injection test (S12); there is no test with a
stub Docker CLI beyond the selector cases in `stack-test`; `stack-test` probes the published port
with a Bash `/dev/tcp` client (bounded reads; a body must match `Content-Length` or end with the
connection before the deadline), so it needs nothing on the host beyond Bash and Docker (a
container cannot reach the host's loopback on every platform); two concurrent builds with
different outputs are not exercised, only that each installation's own tag and web container
use the image ID it recorded.

Found while building S0: on Colima, files written into a bind mount from a container can be
truncated on the host, and a container may read a stale copy of a file just changed on the host.
Every container that sees the working tree mounts it read-only, and formatting runs on the host.
S1 checks the other Docker setups for the same problem.

### S1. Runner and spike evidence (R0 rest, R1) — 4 days, time-boxed

| Layer | Tasks |
|---|---|
| FE | throwaway pages for passkey and TOTP enrolment and login on `openbake.localhost`, per browser |
| API | allauth routes with the pinned version |
| SVC | **R1:** the runner as a pinned bake target (web-app.md W1), `scripts/host-facts.sh`, supply-chain policy rows, smoke test, runner and server images in `make scan`. **Spike:** the current `workspace.sh` inside the runner with the 5.1 contract (web-app.md) on Linux amd64 and arm64, rootless, Docker Desktop, Colima, OrbStack, and `ssh://` from Linux and macOS; the stack on the host facts' local socket instead of the current context; one executor job that streams a log line by line |
| DB | none beyond S0 |
| Done when | the runner builds, smokes and scans in CI; spike findings written into this note with dates and setups; estimates redone; anything not reached listed |

**Status 2026-12-26: R1 built, spike partly done.**

| Layer | Built |
|---|---|
| SVC | `runner` stage in `images/Dockerfile` (bake target `runner`, `ws-runner:local`) on the `tofu` stage: OpenTofu, openssh-client with a fixed-path `ssh` wrapper (`runner/ssh`) that reads the caller's config and known_hosts, Python, and the Docker CLI 29.10.2 with buildx 0.39.1 unpacked from Docker's signed apt repository (key by sha256, exact versions, client binaries only); `runner/ws-runner-init`; `PYTHONUNBUFFERED=1`. `scripts/host-facts.sh` prints the facts of web-app.md 3.1 plus the local endpoint, the socket, run-as and socket group, and refuses an endpoint URL with a password; `--local` prints only the local endpoint, for the stack. `scripts/runner.sh` runs the image ID its build reported (`--pull=never`) with the 5.1 contract (same-path mounts, facts as an env file, read-only root, tmpfs `/tmp`, `cap_drop: ALL`, `no-new-privileges`, `--init` with `TINI_KILL_PROCESS_GROUP=1`, stdin always attached and a terminal only with one). `workspace.sh` takes the facts only with `OPENBAKE_IN_RUNNER=1` and is unchanged otherwise; `make up … WS_RUNNER=1` runs it in the runner. `stack.sh` takes its local endpoint from `host-facts.sh --local` (a remote `DOCKER_HOST` of any transport is ignored, `npipe://` accepted) and records it in `.state/stack/facts.env` |
| Tests | `make runner-test` (CI job `app`): facts complete, a remote `DOCKER_HOST` kept apart from the local daemon, and a password in it refused and not echoed; tools present; root mounted read-only, no capabilities, no new privileges, the expected uid; the build's image ID run under a `WS_REGISTRY` override; piped stdin; exported `OPENBAKE_*` values ignored on the host; `ssh -G` in the runner reads a synthetic config and known_hosts; the daemon and buildx reachable through the socket; `make ls` sees the same state from host and runner; all three log lines arrive as written and the producer exits 0. `stack-test` adds a `tcp://` `DOCKER_HOST` and one with a password to the selector cases. `make scan-stack` scans the runner. CI job `images` adds `make test-workspace PROFILE=devbox WS_RUNNER=1` on amd64 and arm64 |

Spike findings (2026-12-26):

| Setup | Result |
|---|---|
| Colima 0.10.3, `vz` VM with `sshfs` mounts, macOS arm64, Docker 29.5.2 | host path 60 of 60 checks, again after the second review fixes; through the runner 60 of 60 in one run and 59 of 60 in four others, the last after the second review fixes. The failures are reads of a file the test had just moved on the host (`workspace.tfvars.json`, `ID`): `sshfs` caches attributes, so the runner saw a file that was gone. `stored()` now treats a vanished file as absent; the remaining cases are `sshfs` itself (see the `virtiofs` row) |
| Colima 0.10.3, `vz` VM with `virtiofs` mounts, macOS arm64, Docker 29.5.2 (a second Colima profile; Colima cannot change the mount type of an existing VM, so moving to `virtiofs` means `colima delete` and `colima start --mount-type virtiofs`; since Colima 0.9 the container data is on a separate disk that `colima delete` keeps unless `--data` is given) | through the runner 60 or 61 of 61 in five of six runs. The sixth hit a stale read of the same kind: the runner still saw `ID` in the state directory the test had just moved on the host, so the ownership check accepted a second state instead of refusing it, and the later `make down` found the volume in use. A probe (a file created, then moved, on the host; read from a container right after) measured the window: `virtiofs` showed a new file after 0.5 s and dropped a moved one after about 1 s; `sshfs` showed new files at once but still showed a moved file after 3 s in 9 of 10 tries. Neither share is coherent at once, so the runner must not decide on state the host changed within the last seconds; `virtiofs` has the shorter window and remains the recommended Colima setup. Interim guard (phase 1 design 6.8, state snapshot): `scripts/runner.sh` passes the host's view of every state ID, `make up` decides ownership from it, and `up`, `stop` and `down` refuse when the share disagrees; A state the host no longer has but the share still shows is refused too, as is an `ID` that cannot be read; the snapshot lists every state directory and takes an ID only from a regular file, no symlinks, holding exactly one lowercase UUID. `make runner-test` forges each case (no state on the host, another ID, no valid ID, only the directory left, an unreadable `ID`) and checks that `up`, `stop` and `down` refuse and change nothing. With the guard: 61 of 61 through the runner three times on `virtiofs` and twice on `sshfs`, 61 of 61 on the host path |
| Linux amd64 and arm64 (GitHub-hosted runners, CI job `images`) | the full lifecycle through the runner passed on both, 2026-12-26 (commit `dcd673d`) |
| Interrupted clone | the faster `virtiofs` VM showed that after Ctrl-C git's helper `git remote-https` outlived `git clone` and held the clone lock for more than 3 s, so an immediate retry was refused ("another clone is running") and the download went on in the background. Fixed with cancellation per invocation and without signals from `make up` (phase 1 design 6.4, `REPO=`): `make up` writes a cancel request for its `WS_CLONE_ID` and waits up to 15 s for that invocation's exit record; `ws-repo` polls for the request, stops git's whole process group (TERM, KILL after 5 s), confirms it is gone and releases the lock before publishing the record; if the group survives KILL it exits 75 and leaves `repo.stuck` (the group and the container start), which blocks later clones while that group lives in the same container start. Probed in a throwaway container: an unrelated process with the lock file open survives; cancelling a refused second invocation answers in milliseconds and leaves the first clone running; a request made before a delayed start stops it before git runs; 20 cancels timed 0 to 0.3 s after start all confirmed, with the lock free at the answer and nothing left; a git and helper that ignore TERM are killed and the cancel confirmed in 6 s; a TERM straight to `ws-repo` stops git; cleanup removes only this protocol's old records. Not specific to `virtiofs`; the Python CLI (S2b) must use the same protocol |
| Signals | Ctrl-C through `docker run --init` reached only tini's child, so a `docker exec` clone in the workspace ran on (2 checks failed); fixed with `TINI_KILL_PROCESS_GROUP=1` |
| Log streaming | Python's default buffering delivered all lines at exit (3 lines at 3.5 s); unbuffered they arrive 1 s apart. The runner sets `PYTHONUNBUFFERED=1`; `runner-test` checks it |
| Image scan | Ubuntu's `docker.io` and `docker-buildx` are built with Go 1.24.4 and fail the Trivy gate (CVE-2025-68121, gRPC CVE-2026-33186 and CVE-2026-37236); Docker's repository builds pass |

Not reached, carried forward: an actual executor job streaming its log (only the transport from a process in the runner was measured); the SSH agent through the runner to a tool container; rootless Docker; Docker Desktop; OrbStack; `ssh://` from Linux and macOS (mounts are wired, no remote host was available); the throwaway passkey and TOTP pages per browser (FE and API rows), which need a browser session. Estimates: S2a gains half a day for VM file-share reads (retry or tolerate a vanished file at every read of state), so the CP1 total becomes 47.5; the rest are unchanged until the setups above are run.

### S2. Python core and CLI (R2–R4) — 8.5 days

| Sub-slice | SVC tasks | Tests | Days |
|---|---|---|---|
| S2a | core: host facts, state paths, per-workspace locks, env file (keys only), Docker helpers; reads of state that tolerate a VM file share's stale attributes, and ownership decisions that rest on Docker's `ws.state-id` labels rather than on a state file the host may have just changed (S1: `virtiofs` lags about 1 s, `sshfs` more than 3 s): every mutation (`up`, `stop`, `down`) checks the named container and home volume against the host's state ID, and an inspection error is not taken as absence (today `stop` and `down` do not inspect, and any `inspect` error on `up` counts as absent; found in the S1 review) | unit tests with Docker faked | 2.5 |
| S2b | core: `up` (OpenTofu, ownership checks, `REPO=` clone with cancel), `stop`, `down`, `ls`, `shell`, `password`; JSON logs (web-app.md 3.4) | unit tests; output matches `workspace.sh` | 4 |
| S2c | CLI behind `WS_CLI=py`; phase 1 design 6.1, 6.4, 6.8 and the decision log updated | `tests/workspace.sh` unchanged, with both CLIs | 2 |

FE, API and DB: none. Done when: `make test-workspace WS_CLI=py` passes on every setup S1 reached.

### S3. Python CLI by default (R4b) — 0.5 days

`WS_CLI=sh` stays as a fallback. **The release condition for the UI**: only the Python CLI takes
the locks the UI relies on. Done when: `make ci` is green with the new default.

### S4. Setup, login and audit (R5) — 4 days

UC3, UC4.

| Layer | Tasks |
|---|---|
| FE | setup steps, login, second-factor pages, recovery codes page, error and expiry states; keyboard and screen-reader pass |
| API | `/setup/*`, allauth routes, `secure_admin_login`, database cache for rate limits; canonical origin, `Host` and `Origin` checks, cookie flags (ui-roadmap.md 7.2, 7.3) |
| SVC | `openbake-admin setup-code` (printed to the terminal only), `openbake-admin recover`; keygen adds the MFA encryption key (a new key through the inventory's explicit add path, ui-roadmap.md 4.4); migrate creates the cache table |
| DB | `setup_code`, `pending_setup` (expires with the code; no account until the final transaction), `actor`, `audit_event` with per-kind field allowlists and the view `audit_event_v`, `cache_table`, allauth tables; pending TOTP seed encrypted before it is stored |
| Tests | browser test: after logout, Back and history restore show no recovery codes or setup pages (htmx history excluded, `Cache-Control: no-store`); `make security-test` first cases: direct admin login refused, factor removal and recovery, CSRF, missing `Origin`, enforced CSP with `DEBUG` off, setup code expiry, reuse and concurrent use, code absent from logs; `make app-test`: no role can update or delete `audit_event`, and no name or email reaches it |
| Done when | UC3 and UC4 work from a fresh `make start`; an abandoned setup leaves no account |

### S5. Keys, roles and networks (R8 part) — 2 days

UC2 completed.

| Layer | Tasks |
|---|---|
| SVC | the work-order and launch-record keys (Ed25519) and their public halves, added through the inventory's explicit add path; per-pair internal networks; the executor's key in its own volume, because it runs as root in its container on some daemons and could read every reader directory |
| DB | login roles `orchestrator` (plus the `queue` schema) and `executor_local` (functions only); a dedicated `NOLOGIN` owner without `CREATEROLE` for every security-definer function, including S0's `openbake_health()` |
| Tests | `make stack-test`: incomplete bootstrap, missing key, migration failure, a service connecting with another service's role is refused; each service's actual `session_user` and `current_user`, and `SET ROLE` to any other role refused, except `openbake_migrate` to `openbake_owner`, its only permitted role, which is checked to be its only membership |
| Done when | each service can read only its own key files and reach only its own networks |

### S6. Executor, orders and the workspace list (R6 part, R7 part) — 3.5 days

UC5.

| Layer | Tasks |
|---|---|
| FE | Workspaces page from the prototype: status, profile, ports, last job, busy, snapshot age, "stale" after 30 s, "unknown" after a failed refresh; empty, denied and error states |
| API | `/workspaces` and its `rows` partial (htmx polling) |
| SVC | needs S2c (the Python core reads workspace state). Worker: Procrastinate, signs `list` and `refresh` orders; executor: pulls orders, verifies them, refuses unsigned, expired, replayed and old-epoch orders, keeps its replay state in `executor-state`, publishes a signed snapshot every 10 s and after each job |
| DB | `execution_request`, `execution`, `work_order`, `snapshot`; functions `submit_request()`, `claim_work_order()`, `write_snapshot()`, `current_epoch()`; views `execution_v` |
| Tests | `make executor-test` first cases: each refusal above, and a replay after the executor restarts; denied SQL for `orchestrator` and `executor_local`; a workspace made with `make up` appears |
| Done when | the list shows CLI-made workspaces within 10 s, and stops being "fresh" when the executor stops |

### S7. Create a workspace and follow the job (R6 part, R7 part) — 4.5 days

UC6, UC7.

| Layer | Tasks |
|---|---|
| FE | New workspace form (profile, name, repository with private-repo help, env keys, port check); when the profile's image is missing, the form says so and links to the build (S8) or the `make image` command; job page with live log, pause following, cancel, status announcements, the `interrupted` and `uncertain` states with what to do |
| API | `/workspaces/new`, `/jobs/<id>`, `/jobs/<id>/events` (SSE with `Last-Event-ID`), `/jobs/<id>/cancel` |
| SVC | needs S2c with the per-workspace locks. Worker: execution states, `start` and `cancel` orders, moving events into log chunks with `NOTIFY`; a lost container marks the execution `interrupted` or `uncertain`, and `uncertain` blocks the next mutating run on the target; executor: kind `workspace` (a runner container with the CLI's mounts), image check before the env file is written, signed launch record, terminal record at each stage boundary, signed completion record |
| DB | `launch_record`, `job_event_inbox`, `log_chunk`, `completion_record`; functions `write_launch_record()`, `append_job_events()`, `write_completion_record()`, `read_completion_record()`, `request_cancel()` |
| Tests | the `up` cases of `tests/workspace.sh` repeated through the UI; secrets sentinel over queue rows, events, chunks and pages; a reconnect resumes without lost or repeated lines; log text with HTML is shown as text; killing the executor mid-`up` leaves `uncertain`, never `done` |
| Done when | a workspace created in the UI is identical to one from `make up`, and its log streams live |

### S8. Workspace actions and image build (R6 part, R7 part) — 2.5 days

UC8, UC9.

| Layer | Tasks |
|---|---|
| FE | Workspace page: links, shell command and `make password` command with a correctly quoted Copy button, start and stop, delete with what is kept and lost and the typed name, interrupted-clone retry, "clone settings" (prefilled New form); image step with build progress |
| API | `/workspaces/<host>/<name>` and its actions, including retry; `/images/<profile>/build` |
| SVC | executor: destructive orders carry the container ID and generation and are refused on a mismatch under the workspace lock; kind `image-build` (no credentials); after T9, a verified pull by digest instead of a build |
| DB | `execution.generation` checks in the order function |
| Tests | every `tests/workspace.sh` case repeated through the UI; delete of a workspace changed since the page loaded is refused; a build on an empty cache shows progress and lands on the right daemon |
| Done when | every workspace action gives the same result as the CLI |

### S9. Crash recovery (R6 part) — 1 day

UC12, UC7 (`uncertain`).

| Layer | Tasks |
|---|---|
| FE | resolve form for `uncertain` executions (a fixed list of outcomes, no free text in the audit log); Quarantine page |
| API | `/jobs/<id>/resolve` through `request_resolve()`, `/quarantine` |
| SVC | worker reconcile on start and after a lost heartbeat (ui-roadmap.md 5.4) |
| DB | `quarantine` |
| Tests | `make executor-test`: kill and restart at launch and at both stage boundaries; duplicate dispatch; a container with no record is quarantined, never stopped |
| Done when | no crash point leaves a run `done` without a completion record |

### S10. Activity and the read-only API (R7 part, R5 part) — 1.5 days

UC10, UC11.

| Layer | Tasks |
|---|---|
| FE | Activity page with filters; Tokens page (created after re-authentication, shown once) |
| API | `/activity`, `/activity/export`; `/api/v1/` read-only routes; OpenAPI 3.1 document in `app/openapi/v1.yaml` |
| SVC | none new |
| DB | `api_token` (SHA-256 of a 256-bit value, scope `read`, expiry, revocation) |
| Tests | the OpenAPI document matches the routes and responses; a revoked or expired token is refused; a cookie alone gets nothing from `/api/v1/`, and a request with both a cookie and a token is refused |
| Done when | a script with a token can list workspaces and follow an execution's events |

### S11. Backup, restore and shared mode (R8 rest) — 2 days

UC13, UC14.

| Layer | Tasks |
|---|---|
| SVC | `make stack-backup-init`, `stack-backup`, `stack-restore` into maintenance mode (ui-roadmap.md 4.6); `compose.shared.yaml` with Caddy; Caddy certificate renewal |
| DB | dump without session rows; restore bumps the epoch, empties the queue, expires codes and tokens |
| FE | maintenance-mode page |
| Tests | `make stack-test`: populated backup and restore (a revoked token, an in-flight job); the missed-schedule case waits for CP3 |
| Done when | a restored stack refuses every order signed before the restore |

### S12. Test suites and accessibility (R10) — 4 days

`make stack-test`, `executor-test`, `security-test` and `ui-test` completed to ui-roadmap.md 11
(CP1 cases only; CP2 refusals wait for CP2), browser tests with axe checks and 320 px reflow,
empty, denied and error states of every page, the documented cookie residual, and the
accessibility fixes they find. The UX1 walkthrough (three people, clean machine, empty image
cache, ui-roadmap.md 10) is run and recorded here. Done when: all four run in `make ci` and in
CI, and the walkthrough is recorded.

### S13. Expected-state manifest (R12) — 2.5 days

UC15. `openbake-admin manifest sign` with a key outside the host, `manifest observe` behind a
forced-command SSH key, `make stack-verify` on independent compute, its CI job
(security-architecture.md 10a.1). The manifest covers the Compose files and image digests and,
from `manifest observe`, each container's effective mounts, user, capabilities and flags in a
normalised form; subjects for CP2 services are listed as absent. The accepted manifest version
and digest are kept in the operator's repository, not in CI state. Done when: changing one image
digest, mount or flag on the host makes `stack-verify` exit 1 with a report that names it.

### S14. Compliance must-haves (R13) — 2 days

C1, C4–C7 in [compliance.md](../security/compliance.md): the mapping kept true, vulnerability
handling with OpenVEX, the OSPS Baseline Level 1 self-assessment, `make scorecard` in
`weekly.yml`, `make stack-cis` in `stack-test`.

### S15. Trust page and compliance kit (R14) — 2 days

UC16. C13 and C14 in compliance.md. Needs S14, and T9 for release evidence; until T9 the page
lists release evidence as planned.

| Layer | Tasks |
|---|---|
| FE | static trust page (DESIGN.md styles, no scripts) |
| SVC | `make trust-page` generates it from compliance.md, the OSPS self-assessment, the latest Scorecard result and release evidence (SBOM, provenance, signatures); a CI job publishes it to GitHub Pages only after approval; the kit's mapping tables in `docs/security/kit/` |
| Tests | evidence is required only for rows shown as verified: a passing check from the current release and versioned evidence. Planned and implemented rows (and the implemented part of a partly implemented row) are shown with their status and need no artefacts. The build fails on a verified row whose evidence is missing or failing |
| Done when | the page is generated in CI and each row shown as verified resolves to passing evidence |

### D. Personal agent deployments (design: `docs/superpowers/specs/2026-12-29-personal-agent-deployment-design.md`)

One person per agent and one deployment per agent; Hermes or OpenClaw on Telegram; keys from the bundled OpenBao; the OpenTofu module `templates/agent` driven by the Python core (approach A, chosen 2026-12-29).

| Slice | Content | Check | Status |
|---|---|---|---|
| D1 | `templates/agent`: own network, data volume, image pulled by digest and run by ID, hardened container (non-root UID, read-only root, `cap_drop ALL`, `no-new-privileges`, memory and CPU limits, no swap, no published ports, secrets as a read-only bind of the deployment's own `.../agents/<name>/secrets` at `/run/secrets`); the PID limit is applied by the driver (`docker update --pids-limit`; the provider has none); kinds catalogue `templates/agent/kinds/{hermes,openclaw}.json` pinned by digest | `make test-template` (13 plan tests); `make test-agent` on a real daemon with a stand-in image: the checklist on real `docker inspect` output (only C12 fails before the PID limit, ready after), no drift on a second plan, data volume writable and root read-only, two deployments that cannot resolve each other, stop and destroy | done |
| D2 | `openbake.deploy.checklist`: C01–C16 on `docker inspect` output (container, network, image), failing closed; evidence never holds env values; `python -m openbake.deploy.checklist` (JSON or summary) | `make app-test` (`tests/test_checklist.py`, 51 tests) | done |
| D3 | OpenBao 2.7.4 in the stack (`openbao`, `bao-keys`, `bao-setup`; integrated storage, one node, internal `bao` network only): init with one key share, unseal on every start, KV v2 and AppRole, one templated `agent-reader` policy (a login reads only `kv/agents/<its role name>`), an admin token restricted by `allowed_parameters` (no policy writes, no value reads, no token creation, only `agent-reader` attachable; it can still issue any deployment's login), root token revoked, resume after a crash at any step; an AppRole `agent-<state-id>` per deployment, deleted with its whole secret subtree (`openbake.secrets.openbao`) | `make stack-test`: a login reads its own path and is refused another's and a same-prefix sibling (403), the admin token reads no values and every escalation tried by the D3 review is refused, a secret ID works once, a job cannot write policies, a deleted deployment has no login and no secrets, web can neither see the keys nor reach OpenBao, no secret value in the logs, OpenBao unsealed again after a restart; `make scan-stack` covers the image | done |
| D4 | deploy driver: render secrets (0600, agent UID), `tofu apply`, `docker update --pids-limit` (the provider has no `pids_limit`), the checklist, stop on fail; `openbake agent up/down/check`; render each kind's config (Hermes `config.yaml` with `secrets.command`, `TELEGRAM_ALLOWED_USERS`; OpenClaw `openclaw.json` with `dmPolicy: allowlist`, `tokenFile`, a gateway auth token); `make scan-agents`. Probed already (2026-12-29): both real images run under the module's hardening (Hermes with the s6 bypass as UID 10000; OpenClaw with `--bind loopback` as UID 1000), and unconfigured OpenClaw's audit reports `gateway.loopback_no_auth` as critical, so C15 fails until the token is set | `make test-agent` with a fake LLM and a fake Telegram Bot API | |
| D5 | UI: agent templates, deploy form, checklist report | web tests and a browser check | |
| D6 | remote (`ssh://`), Windows (Docker Desktop on WSL2) notes, a release-time check with a real Telegram test bot | UC3 and UC4 in the design | |

## 7. Order and dependencies

```text
S0 ─► S1 ─► S2a ─► S2b ─► S2c ─► S3 ──────────────────────────┐
 │                         │                                  ▼
 └──► S4 ─► S5 ────────────┴─► S6 ─► S7 ─► S8 ─► S9 ─► S10 ─► S11 ─► release CP1
                                                              ▲
S12 runs beside S6–S11 and finishes last ─────────────────────┤
S13 and S14 after S5; S15 after S14 (and T9 for release evidence)
```

S4 and S5 can run beside S2: one touches the server, the other the CLI. S6 needs S2c; S7 needs
S2c with the locks. CP1 is released only after S3 (ui-roadmap.md 12, R4b).

Deferred and outside the total: R9 (delete `workspace.sh`, after T5) and R11 (Django 6.2 LTS).

| Slices | Days | R tasks |
|---|---|---|
| S0, S1 | 7 | R0, R1 |
| S2, S3 | 9 | R2–R4b |
| S4 | 4 | R5 |
| S5–S11 | 17 | R6, R7, R8 |
| S12 | 4 | R10 |
| S13, S14, S15 | 6.5 | R12, R13, R14 |
| **CP1 total** | **47.5** | |

## 8. CP2 slices (outline, estimated with CP2)

| Slice | Use case | FE | API | SVC | DB |
|---|---|---|---|---|---|
| S20 Templates and signed revisions | a Template admin defines a server template | Templates with views as tabs, survey variables, revision diff | `/templates/*` | passkey signing of revisions (security-architecture.md 4.3); approver list pinned by T4 | `template`, `revision`, `approver_list` |
| S21 Plan, Gate 1, apply (credentialed runs need S22) | an Admin plans and applies a server change | Run page with stages, plan summary, approvals inbox | `/runs/*`, approval endpoints | kinds `tofu-plan`, `tofu-apply`; resume after a verified approval | `run`, `stage`, `approval` |
| S22 Signer and Vault | a job gets credentials only for its stage | Vault settings (read-only), secret references with Test | `/settings/vault`, `/secrets/*` | signer, per-stage JWT, `openbake-admin vault set`, `metadata-test` | signer functions, `secret_ref` |
| S23 Check, Gate 2, Ansible apply | an Admin reviews a per-host diff | Gate 2 diff per host | `/runs/<id>/gate2` | `ansible-check` with a check grant, SSH certificates, `ansible-apply` | `check_grant` |
| S24 Audit log | an Auditor verifies the log | log status page | `/audit/checkpoints` | checkpoint signer (T5), export, `make audit-verify` (C9) | leaf storage, checkpoint state |
| S25 Personal data | a person asks for their data or its deletion | personal data page | export and delete actions | inventory of every copy, retention settings, deletion of the `actor` mapping and account data with stated exceptions, re-applying deletions after a restore (C15) | retention settings, deletion log |
| S26 Compliance profiles | a template applies CIS or STIG and records the scan | profile picker, scan result | — | vendored hardening role, OpenSCAP ARF in the completion record (C10) | `scan_result` |

## 9. Review

| Round | Reviewer | Result |
|---|---|---|
| 1 (revision 1) | Codex (gpt-6.3-astra, xhigh), read-only, 2026-12-23 | 14 findings across this note, compliance.md and security-architecture.md. Applied here: database authority (owner without login, typed request inbox, worker-only state, functions only, launch records, replay state), slice order and dependencies, S0 without the runner, R1 in S1, unique ports for two installations, setup and bearer route exemptions, mixed credentials, escaped SSE, Copy command, clone retry and settings, verified pulls, page states and the walkthrough, CP2 and CP3 fixtures outside CP1, R9 and R11 outside the total, the manifest's runtime subjects |
| 2 (revision 2 and the S0 code) | Codex, read-only; ran `make app-test`, `stack-test`, `lint` | 4 high and 6 medium in S0, all fixed (local endpoint, image and variable binding, bootstrap recovery, Engine and Compose minimums, readiness, role boundaries, key metadata, secrets in arguments and logs, canonical Host and logs, stack image scans); 8 round 1 items partly fixed, completed in revision 3 |
| 3 (revision 3 and the S0 fixes) | Codex, read-only; ran the four checks | 7 fixed, 12 partly fixed, 1 new high (bootstrap resume after the volume was handed to postgres) and 4 new medium (teardown scope, selector test isolation, health check log noise, scan exception scope); all addressed in revision 4 |
| 4 (revision 4 and the S0 fixes) | Codex, read-only; ran the four checks | 13 fixed, 4 partly fixed, 3 new medium (interrupted temporary writes blocking a restart, a stale permit after the rename, CSRF failures logging the client's Origin and path); the lost schema (round 2, H3) was still open. Addressed in revision 5: the bootstrap record, stale-permit clearing, leftover cleanup, a redacting handler for `django.request` and `django.security.*`, selector baseline, the `/dev/tcp` probe, per-installation image tags, the S5 `SET ROLE` exception |
| 5 (revision 5 and the S0 fixes) | Codex, read-only; ran the four checks | 6 of 7 open items fixed, the earlier fixes holding; 2 medium (temporary-file cleanup deleting look-alike files, a race between the shared tag and the per-installation tag) and 3 low (selector test without a local context, an unbounded probe, this record). Addressed in revision 6: exact staging names per volume with type and owner checks, the build tagged only per installation, the selector fallback, bounded reads, bootstrap-record tests in `app-test` |
| 6 (revision 6 and the S0 fixes) | Codex, read-only; ran the four checks and a second selector run | 4 fixed, 1 low partly fixed (Bash 3.2 reports a read timeout like end of file, so a stalled response could pass); 1 new medium (an incomplete restart could delete unknown files in reader directories) and 1 low (the tag test covered one installation only). Addressed in revision 7: the keys volume checked before a resumed bootstrap, fixed staging names for key files, a probe that requires complete responses with a stall regression, both installations' tags and web containers checked |
| 7 (revision 7 and the S0 fixes) | Codex, read-only; ran the four checks | 2 fixed; 3 low (a timed-out read could reuse its previous line, the stall fixture could pass for the wrong reason, the restart sentence joined refusal and recovery). Addressed in revision 8: a timeout fails before any input is used, the stall server signals readiness and confirms it answered the timed request with complete headers and a missing body, the restart text split into check and recovery |
| 8 (revision 8 and the S0 fixes) | Codex, read-only; ran the four checks | 3 fixed; S0 meets its local done rule (Linux CI not yet run); 1 low (an old permit accepted by name alone, so a directory there failed after the keys were replaced). Addressed in revision 9: the permit must be a regular file with this installation's ID before a resume, with tests that the keys stay intact |
