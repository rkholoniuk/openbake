# UI roadmap: Django stack, Compose launcher, Vault, UX milestones

*2026-12-23. Status: proposal, revision 5 (after three independent review rounds, section 14).
Builds on [control-plane.md](control-plane.md) (objects, run lifecycle, secrets, runners) and
replaces parts of [web-app.md](web-app.md) (section 1 lists which). Trust boundaries, keys and
component privileges are defined in [security-architecture.md](security-architecture.md), which
wins where the two differ.*

## 1. What this note decides

| # | Decision | Replaces |
|---|---|---|
| D1 | **Python and Django** for the server; the CLI stays Python and shares a core package that imports no Django and needs no database | FastAPI + Jinja2 (web-app.md); Rust and Go were considered (section 13) |
| D2 | **One Compose stack** started by `make start`: `keygen`, `postgres`, `migrate`, `web`, `worker`, `executor`, and `caddy` in shared mode | `make ui` with one service and SQLite (web-app.md 5.3) |
| D3 | **Postgres** is the server's only database; it also holds the job queue | SQLite (web-app.md 3.2, control-plane.md 5) |
| D4 | **One admin account with a second factor from the first release**; team accounts and roles in CP4 | login link with no accounts (web-app.md R5, 6) |
| D5 | The **executor** is the only long-running service with Docker access. It accepts no connections: it pulls signed work orders. Web and worker never have Docker; jobs that need it are privileged children (5.1) | the UI calling the core in process (web-app.md 3.2, 3.4) |
| D8 | One responsibility per component, a small named **trusted set** (stack Docker daemon, server-job daemon, signer, operator tools), a separate **signer** for per-stage identity tokens, and passkey-signed template revisions and approvals ([security-architecture.md](security-architecture.md)) | the executor signing tokens (revision 3) |
| D6 | **An existing Vault or OpenBao** is the main secret provider for server and image runs from CP2 | env file and SOPS first (control-plane.md 7) |
| D7 | UX milestones UX1–UX5 (section 10), tied to CP1–CP5 | pages per phase in control-plane.md |

**Still valid from web-app.md:** host facts detected on the host (3.1); where workspace state
lives (3.2; pages read the executor's snapshot instead of calling the core,
security-architecture.md 4.7); locks per
workspace (3.3, read "W8 before CP1" as "R4b before CP1"); the JSON log and result format and
cancel forwarding (3.4, second and fourth bullets); the CLI contract (3.5); how `make` runs the
CLI and its user and group handling (5.1, 5.2); the Docker setups that must work (5.4); tasks
W1–W4b as R1–R4b. **Historical, replaced here:** the introduction's `make ui`, requirement R5,
the diagram in 3, the rest of 3.4, 5.3, 6, 7, 8, the CP1 rows of 9 and 10, and 11 item 4.

## 2. What we learned from Semaphore UI

[Semaphore UI](https://github.com/semaphoreui/semaphore) (MIT, Go + Vue) is the closest product.
Reviewed at commit
[`bfc3bd1b70f2`](https://github.com/semaphoreui/semaphore/tree/bfc3bd1b70f2dc461bd916fc3d8d544a0a7c42c0)
(2026-12-22, after release v2.20.26 of 2026-12-16); paths are in that tree.

| Semaphore | OpenBake |
|---|---|
| OpenTofu: plan, wait for confirmation, then `apply -auto-approve -lock=false` with no saved plan file (`db_lib/TerraformApp.go`) | `plan -out`, approval bound to the plan digest, apply of that file, locking on (control-plane.md 6) |
| No encryption key set means secrets stored unencrypted (`util/keyring.go`); sample Compose files ship a fixed key and admin password (`deployment/compose/`) | No workload secret values in the database; keys generated per installation; no default passwords |
| API tokens stored in plain text (`db/sql/session.go`); runner token file 0644 (`services/runners/job_pool.go`) | Tokens stored as SHA-256 of random values; runner credential 0600 |
| Runners receive decrypted secrets in the job payload (`services/runners/types.go`) | Jobs receive references and short-lived credentials for one stage (section 8) |
| Jobs run as server subprocesses; Docker and Kubernetes executors are paid (`pro/services/tasks/docker/config.go` is a stub) | Every job in its own container, started by the executor |
| In-memory task pool (`services/tasks/TaskPool.go`), Redis only in the paid HA mode; a row per log line (`task__output`) | Queue in Postgres; log chunks in files |
| `ANSIBLE_HOST_KEY_CHECKING=False` (`db_lib/AnsiblePlaybook.go`); tools downloaded without checksums (`deployment/docker/server/Dockerfile`) | Host keys checked; everything pinned |

Taken from it: templates with survey variables, views (tabs of templates), a run page with live
coloured logs and Approve/Reject, run history with rerun, schedules, inbound webhooks with
signatures, first-run setup.

## 3. Stack

| Part | Choice | Why |
|---|---|---|
| Web framework | Django 6.1 now; 6.2 LTS (April 2027) as a separate task | ORM, migrations, admin, auth, sessions, CSRF, forms; built-in CSP and template partials (6.0) |
| Pages | Django templates + htmx 2 and its SSE extension, vendored and pinned by sha256; `django-htmx` | server-rendered, no Node toolchain |
| Server | Uvicorn (ASGI) | async views for log streaming |
| Static files | WhiteNoise, collected at image build | works with and without Caddy |
| Job queue | Procrastinate (MIT, Postgres) | no extra service; stalled-job detection |
| Ansible | `ansible-runner` in the job container | structured per-task events |
| Login | Django auth + `django-allauth` (TOTP, passkeys; OIDC in CP4) | MFA without our own crypto |
| Admin pages | Django admin behind allauth's protected login | CRUD for rare setup objects |
| Vault client | `hvac`, or direct HTTP for the small API subset used (KV v2 read, JWT login, SSH sign, lease revoke); chosen in CP2 | |
| Packages | `app/requirements/*.txt` pinned with hashes (`uv pip compile --generate-hashes`), wheels only, as `images/requirements/` | supply-chain policy; one lockfile format in the repo's OSV gate |

```text
app/src/openbake/
  core/      workspace lifecycle, locks, host facts, CLI contract. No Django, no database.
  cli/       `openbake up|stop|down|ls|inspect|password|...`
  executor/  the executor service: Docker access, job kinds, checks. No Django.
  server/    Django project: settings, urls, asgi
  web/       pages, htmx partials, SSE
  runs/      models (run, stage, execution, schedule), Procrastinate tasks, schedule dispatcher
  setup/     first-run setup, keys, backup and restore commands
```

## 4. Compose stack

### 4.1 Installation identity

`make start` creates `.state/stack/installation` once: a random installation ID and the checkout
path. The Compose project is `openbake-<installation id, 12 characters>`, its volumes carry the
same prefix, and every container the executor starts is labelled
`openbake.installation=<id>`. The endpoint-derived host ID (web-app.md 3.1) stays the key for
workspace state. Two checkouts aimed at one Docker host are two installations and never touch
each other's jobs.

### 4.2 Services

| Service | Kind | Does | Docker | Networks |
|---|---|---|---|---|
| `keygen` | one-shot | key inventory (4.4) | none | none |
| `postgres` | long-running, health check | data and queue | none | every `db-*` network |
| `migrate` | one-shot, after `postgres` is healthy | migrations with the owner role, including the cache table | none | `db-migrate` |
| `web` | long-running | human login, pages, API, SSE | none | `db-web`, `edge` |
| `worker` (the orchestrator) | long-running | queue, schedule dispatcher, run state; signs work orders | none | `db-orch` |
| `executor` | long-running | pulls work orders, starts and stops job containers (section 5) | the launcher's daemon; over SSH, the `ssh://` workspace endpoint if one is set | `db-exec`; egress only to that SSH host and port |
| `signer` | long-running, CP2 | per-stage identity tokens for jobs | none | `db-signer`, plus a per-job route (security-architecture.md 4.1) |
| `notifier` | long-running, CP3 | email and webhooks from the outbox | none | `db-notifier`, egress |
| `caddy` | shared mode only | TLS | none | `edge` (published 443, or 8443 rootless), egress (ACME) |

Start order: `keygen` completed → `postgres` healthy → `migrate` completed → the rest. Networks
exist per pair and are `internal: true` except `edge` and the egress networks
(security-architecture.md 4.1). Postgres publishes no port.

Long-running services: `read_only: true`, `cap_drop: [ALL]`, `no-new-privileges`, health checks,
`restart: unless-stopped`, memory limits.

| Service | UID | Writable | Read-only mounts |
|---|---|---|---|
| `keygen` | 0, with only `CHOWN`, `FOWNER` and `DAC_READ_SEARCH`; no network | `keys`, `pgdata` (ownership and the init permit only) | — |
| `postgres` | image's `postgres` (999) | `pgdata` at `/var/lib/postgresql`, tmpfs `/tmp`, `/var/run/postgresql` | its superuser password file, the migrate role's SCRAM verifier |
| `migrate` | 10006 | tmpfs `/tmp` | its DB password, the service roles' SCRAM verifiers |
| `web` | 10001 | tmpfs `/tmp` | `logs`, `SECRET_KEY`, MFA key, its DB password |
| `worker` | 10002 | `logs`, tmpfs `/tmp` | work-order signing key, its DB password |
| `executor` | as the CLI runner (web-app.md 5.2): the caller's UID, or 0 inside the container on rootless and VM-backed daemons | `executor-state`, tmpfs `/tmp` | the Docker socket, SSH config for an `ssh://` endpoint, host facts, the repo and `.state/` at the same paths, `~/.config/ws/` (env files), its launch-record signing key, the worker's public key, pinned trust roots, its DB password |
| `signer` | 10004 | `signer-state`, tmpfs `/tmp` | identity signing key, the worker's and executors' public keys, pinned trust roots, its DB password |
| `notifier` | 10005 | tmpfs `/tmp` | its channel credentials (SMTP, webhook secrets), its DB password |
| `caddy` | 10003 | `caddy-data` at `/data`, `caddy-config` at `/config` | `Caddyfile` |

`keygen` sets volume ownership before the restricted services start. Each service reads only its
own key files: one 0700 directory per reader UID in the `keys` volume. Postgres and migrate get
SCRAM verifiers of the other roles' passwords, never the passwords, and the database owner role
cannot log in (implementation-plan.md S0). A service that runs as root in its container (the
executor on some daemons) gets its keys from its own volume instead.

### 4.3 Modes, start and stop

| | Local (default) | Shared, one admin (CP1–CP3) | Team (CP4) |
|---|---|---|---|
| Origin | `http://openbake.localhost:7080` | `https://<OPENBAKE_HOSTNAME>[:8443]` | same as shared, plus OIDC |
| Compose files | `compose.yaml` | `compose.yaml` + `compose.shared.yaml` (removes web's published port with `!reset`, adds Caddy) | same |
| Workspaces | the configured workspace endpoint: this machine's Docker, or an `ssh://` endpoint (4.2 step 4) | the same; the admin accepts that the UI can start containers on that endpoint | runner hosts only; the server's `workspace` kind is off |
| Workspace links | `http://127.0.0.1:<port>` | not clickable from another machine: the page shows the `ssh -L` command | through the runner host |

Each mode has one canonical origin; Host checks, CSRF trusted origins, redirects and the setup
link all come from it.

```sh
make start                  # local
make start MODE=shared      # needs OPENBAKE_HOSTNAME
make stack-stop | stack-logs | stack-status | stack-backup | stack-restore FILE=...
```

`make start`:

1. Runs `scripts/host-facts.sh` and writes `.state/stack/facts.env` (web-app.md 3.1).
2. Checks Docker (Engine 28 or later, see 7.1; required on every platform, since VM-backed
   daemons ship newer engines anyway) and Compose (2.20 or later; 2.24 or later in shared mode,
   for `!reset`).
3. Builds the stack images locally until T9 publishes them (`openbake-server:local` and
   `ws-runner:local` from the bake file), records their image IDs, and after T9 pulls them by
   digest and verifies signatures (phase 1 6.8).
4. Runs Compose on the **local** daemon (`--context default` or the local socket from the host
   facts), whatever `DOCKER_HOST` says. An `ssh://` endpoint is never the stack's host. As with
   the CLI, `workspace` jobs run on the local daemon and drive the remote daemon over SSH, so
   remote bind paths, checkouts, state and locks are handled exactly as `make up` handles them
   today (phase 1 T7). That remote daemon and its administrator are part of T1
   (security-architecture.md 1, 4.6).
5. Waits for health, then runs `docker compose exec web openbake-admin setup-code`. It prints a
   code on the first start and "already configured" (exit 0) afterwards.

Plain `docker compose up` without the facts file starts web and the database only; the executor
refuses to start and the UI says "run `make start`".

### 4.4 Keys

`.state/stack/` and the `keys` volume hold a versioned key inventory: each key's name, version,
reader and status, plus a bootstrap marker (`incomplete` or `complete`).

| Key | Reader |
|---|---|
| Postgres passwords, one login role per service (SCRAM; security-architecture.md 5) | each service its own |
| Django `SECRET_KEY` | web |
| MFA encryption key (allauth's encryption hook for TOTP seeds and recovery codes) | web |
| Work-order signing key (Ed25519) | worker; the executor and signer hold the public key |
| Launch-record signing key (Ed25519) | executor; the signer holds the public key |
| Pinned trust roots and the recovery epoch (security-architecture.md 4.2) | executors, signer |
| Backup manifest signing key (operator tool, T4) | `stack-backup`, `stack-restore` |
| Identity signing key (created by `openbake-admin enable vault`, CP2) | signer only |
| Backup recipient: an age public key | `stack-backup` |

- No marker, and `pgdata` and `keys` are empty: fresh installation, create everything. No
  marker but either holds data: stop and point to `stack-restore`; never re-create keys over
  existing data. Marker `incomplete`: repeat the bootstrap. Marker `complete` and a key
  missing: stop and point to `stack-restore`. New features add their
  keys through an explicit command, never implicitly.
- Postgres is initialised with `initdb --pwfile` through a small wrapper, because the official
  image's entrypoint exports file-loaded passwords into its environment. R0 confirms this with
  the pinned image.
- **Backup recipient:** `make stack-backup-init` runs a container that either accepts the
  operator's own age recipient or generates a key pair and prints the private key once to the
  terminal. The stack keeps only the public key. A trial backup and decrypt must succeed before
  the UI shows backups as configured.

What is sensitive, and where:

- **Workload secrets** (role and OpenTofu credentials): never in the database, logs, events,
  queue rows or backups; references only (control-plane.md 7). The one exception is the
  workspace password, which only the CLI shows in CP1 (`make password`).
- **Login material**: Argon2 password hashes, encrypted TOTP seeds and recovery codes, passkey
  public keys, token hashes. In the database and the backup. Session rows are not backed up.
  allauth keeps a pending TOTP seed in the session during enrolment. That seed is encrypted
  with the MFA key before it is stored, sessions use the database backend, and abandoned
  enrolments expire after 10 minutes. R5 checks this against the pinned allauth.
- **OpenTofu state** of server templates: secret; not in the stack's database (open question 2).
- **Workspace data** (home volumes, `.state/`, env files): not in the stack backup; recovered as
  today.

### 4.5 First run and recovery

The setup code goes to the operator's terminal through `docker compose exec`, never to container
logs. It is 128-bit random, valid 30 minutes, stored as a hash and rate-limited. A new code
revokes the previous one. The operator opens `<origin>/setup`, enters the code, creates the admin
and enrols TOTP or a passkey, then saves the recovery codes. Until the last step, progress is
kept in a pending setup record that expires with the code. The account, its factor and the
consumed code are written only in the final transaction; an abandoned setup leaves no account.
After it, `setup-code` reports "already configured".

Lost the only second factor: `openbake-admin recover` through `docker compose exec`, which needs
shell access to the host, issues a one-time recovery code.

### 4.6 Backup and restore

`make stack-backup` writes one file to `~/.local/share/openbake/backups/`, outside the repository
and every job mount: `pg_dump` without session rows, the global roles, the `logs` volume up to the
dump's snapshot time, and the service keys, all encrypted with age to the backup recipient.

`make stack-restore FILE=` needs the private key, given through a file path read by a container,
never as an argument or environment variable. It restores into **maintenance mode**:

1. Every service stops, including the signer, notifier and all executors. The backup
   manifest's signature, installation, schema and versions are verified, and the recovery epoch
   is bumped, so every signed record from before the restore is refused
   (security-architecture.md 8).
2. The queue is emptied; waiting approvals, setup and recovery codes expire; missed schedules
   and pending notifications are dropped; all sessions end.
3. All API, agent and runner tokens are invalidated and must be reissued. A backup cannot prove
   which tokens were revoked after it was taken.
4. The executor lists this installation's containers; executions are reconciled (5.4).
5. The admin reviews users and second factors, then leaves maintenance mode.

## 5. Running jobs

### 5.1 The executor

Starting a container is root-equivalent on that Docker host, so one small service holds that
power and decides what it starts:

- **No callers.** It listens on nothing. It pulls work orders signed by the worker
  (security-architecture.md 4.4) through a claim function of its database role, and refuses
  unsigned, expired, replayed or older-epoch ones. Orders: `start`, `resume`, `cancel`,
  `list`, `refresh`. There is one executor per Docker daemon, each with its own key, role and
  allowed kinds (security-architecture.md 4.6).
- **It checks for itself:** the order's signature; allowed images and mounts; and for an apply,
  that it is a resume of a waiting execution of this installation, that the approver's passkey
  signature is valid (4.4 there) and that the plan digest it computes matches.
- **Kinds.** A request names a kind and arguments; the executor validates them and builds the
  container itself.

  | Kind | Phase | Image | Docker inside | Network |
  |---|---|---|---|---|
  | `workspace` (`up`, `stop`, `down`, clone) | CP1 | runner | yes (privileged child): the CLI's socket mount, web-app.md 5.1 | the CLI's |
  | `image-build` (`make image PROFILE=`) | CP1 | runner | yes (privileged child): BuildKit with the daemon's own builder, so the image lands on that daemon | the build's download sources |
  | `tofu-plan` (resumed for apply), `ansible-check` (resumed for apply) | CP2 | runner | none; on a separate daemon from the two kinds above where the platform allows, otherwise single-daemon mode (security-architecture.md 4.6) | its own network: a route to the signer, git, registry, Vault, state backend, target hosts |

- **Containers.** Runner image by digest after T9, or the image ID recorded by `make start`
  before it; fixed entrypoint; mounts only under fixed roots; read-only root; `cap_drop: ALL`;
  `no-new-privileges`; tmpfs for secrets and plan files; CPU and memory limits; logging driver
  `none` (logs go through the executor, 5.6); labels with installation, epoch, execution, stage
  and attempt.
- **Workspace images.** Before a `workspace` job writes the env file, the executor checks that
  the workspace image is the profile's recorded local build or verified published digest.
- **Rootless.** Preferred on Linux: the stack and jobs on rootless Docker under a dedicated user
  that owns nothing else. Podman is not verified.

### 5.2 Live state and the workspace password

Pages read the executor's **status snapshot** (security-architecture.md 4.7). It refreshes after
every job, every 10 seconds and on a `refresh` order. The page shows its age, "stale" after 30
seconds and "unknown" when a refresh failed. Destructive orders carry the container ID and
the resource generation the user saw, and the executor refuses a mismatch under the workspace
lock (security-architecture.md 4.7).

The workspace password is not shown in the UI in CP1. The workspace page shows the command
`make password NAME=<name>`. A browser reveal needs its own design (security-architecture.md
10).

### 5.3 Execution states

| State | Meaning | After a crash |
|---|---|---|
| `pending` | intent recorded, container not yet requested | safe to start |
| `starting`, `running` | container exists | reattach |
| `waiting` | at a gate, container alive (5.5) | reattach; void if gone |
| `done`, `failed`, `rejected`, `cancelled` | finished | none |
| `interrupted` | lost during a stage without side effects (a plan without credentials, a clone of a new checkout) | rerun allowed |
| `uncertain` | lost during a stage that may have side effects (`up`, `down`, a credentialed plan or check, apply) | **never retried automatically.** Blocks the next mutating run on the same target until a human inspects it and marks it resolved |

The worker records `pending` before asking for a container, with an idempotent execution and
attempt ID, so a repeated request starts nothing twice. A stale worker cannot change a newer
attempt.

### 5.4 Reconciling

On start and after a lost heartbeat, the worker asks for this installation's containers:

- a container with a matching record: reattach;
- a record whose container is gone: `interrupted` or `uncertain` (5.3);
- a container of this installation with no record (for example after restoring an older
  backup): **quarantined**, never stopped automatically. The admin sees it and decides.

Containers of other installations are never touched. Cancel goes to the executor, which signals
the container's process group; the CLI forwards it to `tofu` and the clone (web-app.md 3.4).

### 5.5 Waiting at a gate

A plan's container stays alive while it waits for Gate 1, for at most the approval window
(default 24 hours), holding the plan file in its tmpfs and **no credentials** (8.3). It holds no
queue worker while it waits. Approval makes the worker sign a `resume` order; the executor verifies
the approver's passkey signature, recomputes the plan file's digest, compares it with the
approved one, and runs the apply in that same container.
If the container is gone, the window has expired or the digest differs, the approval is void and
the run must plan again. Gate 2 works the same way for `ansible-check`, bound to the commit,
variable-group versions, host list and the secret versions used (8.4).

### 5.6 Logs and diffs

- Jobs write JSON lines (web-app.md 3.4 format). The executor reads them from the container,
  drops anything that is not a known event type, and appends them in bounded batches through its
  `append_job_events()` function.
- The worker moves them into numbered chunks on the `logs` volume, commits, then sends a
  `NOTIFY` wake-up with no identifiers; listeners re-read. A gap the executor could not read
  (for example after it restarted) is shown as a visible gap marker.
- **Terminal record.** Each job writes a small redacted result file (status, counts, plan or
  inventory digest; no values) to a per-job result volume, apart from its log output, at
  **every stage boundary**: before it waits at a gate, and on exit. At each boundary the
  executor reads that file, signs the completion record (security-architecture.md 4.5), writes
  it to its state volume, then to the database through an idempotent function keyed by
  execution, stage and attempt. A gate opens, and a waiting container resumes, only after that
  commit. `make executor-test` kills the executor at both boundaries. A container and its result volume are removed only
  after that commit. If either is gone and no record exists, the stage counts as having no
  evidence: `interrupted` or `uncertain` by the rules in 5.3, never `done`.
- Gate 2 diffs are a separate event type produced by our Ansible callback. Tasks with
  `diff: false` or `no_log` produce "changed, diff hidden". The four stored event fields (task,
  host, status, changed) plus this diff event are all that is kept from `ansible-runner`; its
  private data dir and artifacts stay in the job's tmpfs with output files off.
- Web streams with an async `StreamingHttpResponse`. Each web process has one autocommit
  listener connection and runs `LISTEN` before reading history. A new page replays from the
  start (or the last 2,000 lines, with a link to the full log); a reconnect sends
  `Last-Event-ID` and gets the chunks after it. Web also re-reads every few seconds in case a
  notification was missed, drops slow clients, and re-checks the session and the user's access to
  the run on every chunk.
- The secrets sentinel test (phase 1 G6) also checks queue rows, stored events, log chunks, diffs
  and rendered pages, including failed runs.

## 6. Schedules

One fixed Procrastinate periodic task runs every minute, reads due schedules from the database in
a transaction, and creates runs deduplicated by schedule and occurrence time. Schedules have a
time zone. At a DST fallback the repeated hour runs once. After downtime a missed occurrence runs
once, not once per missed slot. A run of a template waits while another run of it is active, and
a paused schedule creates nothing. Inbound webhooks have their own authentication (signature or
token), a delivery ID and a 5-minute replay window, and are outside session authentication.

## 7. Security

### 7.1 Browser and network

- **Cookie boundary.** Browsers send cookies by hostname, not by port. The UI has its own
  hostname, `openbake.localhost`. Workspace links use `127.0.0.1`, which is a different site.
  Session cookies are host-only and `SameSite=Strict`, so requests from a workspace page to the
  UI carry no cookie. **Remaining risk in local mode:** cookies ignore ports, so any page on
  `openbake.localhost:<workspace port>` receives the UI's cookie. A workspace can get there by
  redirecting the browser, then reading the cookie on its next same-site request. The UI does
  not generate such links, and `make security-test` demonstrates the residual so the docs stay
  honest. Local mode therefore assumes workspaces run the user's own code. Closing this needs
  HTTPS with a certificate that workspaces cannot present: shared and team modes have it, and an
  optional local HTTPS mode with a locally trusted CA is a later item.
- **Engine 28 or later on Linux** for the stack: older engines let hosts on the same LAN reach
  ports published on `127.0.0.1`.
- **Shared mode:** Caddy terminates TLS; web's own port is not published; Caddy strips client
  `X-Forwarded-*` headers and web trusts them only from Caddy. Rootless hosts use 8443 or lower
  `ip_unprivileged_port_start`.

### 7.2 Login and sessions

- Public signup off. Access only after a second factor is enrolled. TOTP always available.
- Passkeys: R0 tests real enrolment, login and re-authentication on `openbake.localhost` in each
  supported browser, and the root enrolment ceremony on a separate port in both modes
  (security-architecture.md 4.2). A passkey belongs to its hostname, so moving from local to shared mode needs
  re-enrolment, with TOTP as the bridge.
- Django admin login goes through allauth's `secure_admin_login`. Rate limits use the database
  cache, shared by all web processes.
- Cookies: host-only, `HttpOnly`, `SameSite=Strict`; `Secure` in shared and team modes. CP4
  keeps `Strict` if the chosen OIDC providers' callbacks pass with it, else `Lax`. Idle timeout 8
  hours, counted from user actions, not from open log streams. Re-authentication before showing a new
  token. Template revisions and gate approvals are signed with a passkey
  (security-architecture.md 4.3, 4.4). TOTP-only accounts can log in but cannot approve.

### 7.3 Pages

- CSRF: browser mutations need Django's CSRF token and an `Origin` header that matches the
  mode's canonical origin, including the port; a missing `Origin` is refused. htmx sends it from `hx-headers` on `<body>`,
  rendered by Django and refreshed after login. Bearer-token API endpoints (`/api/`) and webhooks
  (`/hooks/`) do not use session cookies at all, so they need no CSRF token and get their own
  authentication.
- CSP: `default-src 'self'`, no inline scripts or styles. Allowed scripts are listed from the
  pinned packages: htmx, its SSE extension, allauth's WebAuthn scripts, Django admin's scripts and
  a small copy-to-clipboard script. All vendored and same-origin. R5 tests the enforced CSP with
  `DEBUG` off.
- Logs and diffs are escaped as text; htmx `selfRequestsOnly`, `allowEval: false`,
  `allowScriptTags: false`; pages with secrets are excluded from htmx history.

### 7.4 Accounts, tokens, audit

| Area | Rule |
|---|---|
| Tokens (API, agent, runner) | 256-bit random, shown once, stored as SHA-256, with scope, expiry and revocation |
| Team mode (CP4) | Rules first for who sees, deletes and approves, who edits secret references and who manages runners; enforced on pages, API, SSE and the executor's callers; tested for cross-user access and revocation. Default: users see only their own workspaces |
| Audit | `event` table: the app role may insert and read, never update or delete; logins, setup, revisions, approvals, token changes, admin edits; JSON-lines export |
| Supply chain | Server, runner, Postgres and Caddy images by digest; `app/requirements/*.txt` and every stack image in the existing `make scan` gates; vendored scripts by sha256; new sources added to the supply-chain policy |

### 7.5 Later options

- Passkeys only, no passwords, for admin accounts.
- Approval by a second person for production templates (CP4).
- Signed run records (commit, plan digest, approvers), checkable outside the database.
- gVisor (`runsc`) for job containers on Linux hosts that have it.
- An egress allowlist for job containers.
- Local HTTPS mode (7.1).

## 8. Vault and OpenBao (CP2)

### 8.1 Scope

From CP2, an **existing** Vault or OpenBao server is the main secret provider for server and
image runs. The rule of control-plane.md 7 stays: OpenBake stores references, never values.
A reference names a KV v2 object and a version:
`secret://vault/<mount>/<path>?version=<n>`. Vault policies authorise whole paths, so values
with different access go into different objects; a field selector is not a security boundary.

A bundled OpenBao in the Compose stack is **not** in CP2. It needs its own design: seal mode,
Raft snapshots and their recovery, an admin path after the root token is revoked, and the cloud
secret engines, which OpenBao ships as separate plugins to pin and scan.

Workspaces keep the env file. Copying Vault values into a workspace's env file is deferred: it
would turn a short-lived job credential into a long-lived one inside workspace code.

### 8.2 Per-stage identity

The **signer** mints a 5-minute JWT for one stage of one run. It does so only after verifying:
- the executor's launch record;
- the worker's work order;
- the run state;
- for an apply, the approver's passkey signature (security-architecture.md 4.4).

The claims come from those records, and the audience is set by the operator. Pull request refs
get nothing. The job presents a one-time bootstrap secret to the signer and logs in to Vault
itself, so the control plane never sees the secrets.

Vault roles bind the `sub` pattern: roles for plan and check can read secrets, and the check
role can also sign SSH keys on one restricted path; separate roles serve apply. A check's SSH
certificate can still change a host, so checks need a check grant or an unattended-check
revision (security-architecture.md 4.5). Vault verifies the JWT with the signer's public key on its JWT auth mount; rotate it with
`openbake-admin rotate identity`. Remote runners (CP4) get their own trust domain, decided in
the CP4 design.

### 8.3 Credentials per stage

- A job logs in when a stage starts, fetches what that stage needs, and revokes its Vault token
  and leases when the stage ends or is cancelled. Some credentials cannot be revoked early (AWS
  STS from Vault, SSH certificates without a revocation list on the target); their remaining
  validity is shown on the run page.
- While a run waits at a gate it holds **no** credentials. On resume it logs in again.
- The account, role, region, inventory and KV versions that change behaviour are part of the
  approved inputs; if any differs on resume, the approval is void.
- **SSH:** the job creates a key pair in its tmpfs, Vault's SSH engine signs it for the permitted
  principal, valid for the stage. Target hosts trust the Vault SSH CA (set up separately, by the
  host template). Host key checking stays strict; the certificate does not replace it.
- **Cloud credentials** for OpenTofu from Vault's AWS, GCP or Azure engines, leased per stage.

### 8.4 How values reach the tools

- **Ansible:** a 0600 vars file in the job's tmpfs. Roles do not call Vault lookups; the Vault
  collections come from Galaxy, which is out until collections can be pinned (control-plane.md
  open question 5).
- **OpenTofu:** a `-var-file` in tmpfs, not `TF_VAR_*` environment variables. OpenTofu 1.13
  (the pinned version) supports ephemeral variables, which stay out of plan and state; they must
  be supplied again at apply, so the job reads the same KV versions again on resume. Provider
  support for ephemeral resources and write-only attributes is checked per provider. Anything a
  provider writes to state stays there: state is secret.
- Audit events record reference IDs and versions, never values.

### 8.5 Setup

The operator pins the Vault address, CA certificate, JWT auth mount, audience and role mapping
in the terminal with `openbake-admin vault set` (security-architecture.md 4.2). The Settings
page shows them read-only, with the JWT auth config (the signer's public key) and example
policies and roles to apply. "Test" runs a `metadata-test` login and reads one reference's
metadata, never its value.

Licence: Vault is BUSL-1.1; OpenBake only calls its API. OpenBao is MPL-2.0 with the same API for
the features used here; R0 of CP2 tests both.

## 9. Local and shared (summary)

See the table in 4.3. Shared mode in CP1–CP3 means one admin reaching the UI from another
machine. Team mode waits for CP4.

## 9a. Walkthrough

**A workspace from the UI (CP1).**
1. The user fills in New workspace. Web writes a request.
2. The worker turns it into a signed `start` order of kind `workspace`.
3. The executor pulls the order, verifies it, checks the profile's image and builds a runner
   container with the CLI's mounts.
4. Inside, the same CLI as `make up PROFILE=devbox NAME=x` takes the lock, runs OpenTofu,
   creates the workspace and clones the repository.
5. Log lines go executor → database → worker → web (SSE) → browser.
6. The executor's snapshot shows the workspace and its links.

**A new server (CP2).** A server template creates a VM with OpenTofu and configures it with
Ansible.

| Step | Where | Credentials |
|---|---|---|
| Plan: `tofu plan -out` | job on the run daemon, no Docker | logs in to Vault with a `plan` token from the signer; read-only role; given back at stage end |
| Gate 1 | the approver's passkey signs the plan digest | none; the job waits with the plan file only |
| Apply: `tofu apply plan.bin`; outputs become the inventory | same container, resumed after the executor verifies the approval and the digest | new `apply` token, issued only with a valid approval |
| Check: `ansible-playbook --check --diff` | new job, on the inventory in the apply's signed completion record | `ansible-check` token, issued for a single-use check grant (the consumed Gate 1 approval plus that record); SSH certificate for a key made in the job; host keys checked |
| Gate 2 | passkey signs the diff's inputs | none |
| Ansible apply, then a check that must report no changes | same container, resumed | `apply` token, new SSH certificate |

Outside a small trusted set (the Docker daemons and their executors, the signer and the
operator's tools), no component can obtain server credentials without a human's authorisation:
web, the worker and the database each hold one piece. What an authorised job does with its credentials is limited
by the target's permissions (security-architecture.md 1, 6, 7).

## 10. UX roadmap

Where a supported CLI equivalent exists, the UI offers a correctly quoted "Copy command" with no
secret values. Errors show the responsible part's reason and the next step. Every page defines
its empty, denied and error states. DESIGN.md is the design system; `prototype/` is the starting
point of each milestone.

| Milestone | Phase | Pages and flows | Done when |
|---|---|---|---|
| **UX1 First run and workspaces** | CP1 | `make start` output and setup (4.5). Workspaces list: status, profile, ports, last job, busy, made from the CLI. New workspace: profile, name, repository with private-repo help, env keys, port-conflict check, **image step** (local image, or build with progress before T9; verified pull after). Workspace page: links (4.3), shell command, start/stop, delete with what is kept and lost and typed confirmation, the `make password` command, interrupted-clone retry, "clone settings". Job page: live log, pause following, cancel, `uncertain` state with what to do. Activity | three people go from `git clone` on a clean machine with an empty image cache to an editor in a running workspace without docs; every workspace action gives the same result as the CLI (`tests/workspace.sh` cases repeated through the UI) |
| **UX2 Runs and servers** | CP2 | Templates (views as tabs, survey variables) with revisions signed by a Template admin's passkey, approver list, Repositories, Inventories, Variable groups (schema errors inline), Vault settings (read-only, pinned in the terminal) and Secret references with Test (`metadata-test`), Run page with stages, Gate 1 plan summary, Gate 2 diff per host, approvals inbox, rejection reasons, run history with search and filters, rerun with fresh gates, Servers | a human-requested two-gate run works on a test host; a changed plan, commit, variable or KV version, or host list each void an approval; rejected, cancelled, expired, interrupted and uncertain runs show correctly; a run waiting at a gate holds no Vault token |
| **UX3 Schedules and drift** | CP3 | Schedules with time zone, next run and history; drift badges; Review drift → Restore; notifications (email, webhook) with delivery failures and retry; inbound webhooks | a scheduled drift check finds a changed file and Restore fixes it; a missed or duplicate trigger runs once; a paused schedule does not run |
| **UX4 Team, runners, roles** | CP4 | Users, OIDC, group mapping; roles Admin, Template admin, Operator, Viewer (7.4); Runners (one-time token, tags, version, revoke); saved workspace recipes (PRODUCT.md) | a Viewer cannot approve; another user's workspace is not visible; a revoked runner gets no jobs |
| **UX5 Agents** | CP5 | Agent identities and scoped tokens; agent requests wait for a human; MCP endpoint page; the prototype's run #148 | an agent can plan but not approve or apply; agent credentials cannot edit or sign templates (browser, bearer and MCP surfaces each have their own allowlist) |

Accessibility, every milestone: WCAG 2.2 AA; reflow at 320 CSS pixels; keyboard use of gates and
dialogs, focus restored after htmx swaps; short status announcements for progress, not every log
line; log following can be paused without stopping the job; stop and delete clearly different; a
manual keyboard and screen-reader pass beside the automated checks.

## 11. Testing

Containerised make targets, called by `make ci` and the CI workflow in the same order:

| Target | Covers |
|---|---|
| `make app-test` | core, CLI, executor validation, Django tests against Postgres |
| `make stack-test` | fresh start, second start ("already configured"), incomplete bootstrap, migration failure, missing key, setup code (expiry, reuse, concurrent use, absent from logs), two installations on one daemon, populated backup and restore (a revoked token, an approved run, an in-flight apply, a missed schedule) |
| `make executor-test` | kill and restart at launch, at both gates and during apply; duplicate dispatch; quarantine; refused images, mounts and callers |
| `make security-test` | direct admin login, factor removal and recovery, CSRF, enforced CSP, generated links never use the UI hostname, the documented cookie residual on `openbake.localhost:<workspace port>`, secrets sentinel; refusals (CP2): a check without a grant, a reused grant or approval, a pull-request ref asking for a token, an old-epoch JWT at Vault, `metadata-test` reading a value, survey answers outside the spec, a verifier with an empty state volume |
| `make ui-test` | browser tests of UX flows, axe checks, 320 px reflow |

## 12. Plan for CP0 and CP1

The use cases and the slices that deliver them, split into front end, API, services and
database tasks, are in [implementation-plan.md](implementation-plan.md).

| Task | Content | Days |
|---|---|---|
| R0 | Spike, time-boxed; an evidence checkpoint, with anything not reached listed. The current script in the runner on Linux (amd64, arm64), rootless, Docker Desktop, Colima, OrbStack, `ssh://` from Linux and macOS; a Compose skeleton with the hardened settings and two installations; `initdb --pwfile`; one executor job streaming a log; passkey and TOTP on `openbake.localhost` per browser. **All later estimates are redone from its results** | 5 |
| R1 | Runner bake target, supply chain, CI (W1); `make app-test` | 2 |
| R2–R4 | Core and CLI port behind `WS_CLI=py`, phase 1 doc updates (W2–W4) | 8 |
| R4b | The Python CLI becomes the default: **the release condition for the UI**, because only it takes the locks | 0.5 |
| R5 | Django: settings, allauth with MFA and protected admin, setup code, recovery, CSP, audit | 4 |
| R6 | Executor: work-order pull and verification, kinds including credential-free `image-build`, snapshots, logs; worker: signed orders, execution states, reconcile, cancel; per-pair networks and database roles; SSE | 7 |
| R7 | UX1 pages, including the image step; Activity, API tokens and the read-only JSON API `/api/v1/` | 6 |
| R8 | Compose files, `make start` and `stack-*`, installation identity, local image builds before T9, key inventory, shared mode, backup, restore into maintenance mode | 4 |
| R10 | `stack-test`, `executor-test`, `security-test`, `ui-test`, accessibility fixes; Caddy certificate renewal in shared mode | 4 |
| R12 | Expected-state manifest (in-toto Statement in DSSE, fixed subject names, canonical encoding), `openbake-admin manifest sign` with a key outside the host, `manifest observe` behind a forced-command SSH key, `make stack-verify` on independent compute, the CI job (security-architecture.md 10a.1) | 2.5 |
| R13 | Compliance must-haves for CP1 (security/compliance.md 2): C1 mapping kept true, C4 vulnerability handling, C5 OSPS Baseline Level 1 self-assessment, C6 `make scorecard` in `weekly.yml`, C7 `make stack-cis` in `stack-test` | 2 |
| R14 | Trust page and compliance kit (security/compliance.md C13, C14) | 2 |
| | **CP1 total (estimate, before R0)** | **47** |
| R11 | Django 6.2 LTS upgrade, after its release (April 2027) | 0.5 |
| R9 | Delete `workspace.sh` after the remote CI job, which needs T5. Until then `WS_CLI=sh` must not run while the UI changes the same workspace (no locks) | 1 |

Vault (section 8), the signer, passkey approvals and the separate run daemon are CP2 work and
are estimated with CP2.

## 13. Alternatives considered

| Option | Decision |
|---|---|
| **Rust** (Axum + SQLx + Askama + apalis; Loco 1.4; Cot 0.8) | Rejected for now. Axum is stable but leaves admin, CSRF, forms and scaffolding to us. Cot is closest to Django and has an admin, but is pre-1.0, mostly one maintainer, and has no CSRF or background jobs (issues #112, #302). Loco 1.4 has jobs, generators and CSRF middleware but no admin. The usual gain, one static CLI binary, does not apply: Docker is the only prerequisite and the CLI runs in the runner image, which needs Python for Ansible anyway. Revisit for a small remote-runner agent in CP4 |
| FastAPI (web-app.md) | Replaced: we would rebuild auth, sessions, CSRF, admin and migrations |
| Go, like Semaphore | Same trade-off as Rust; no team experience |
| Adopt Semaphore UI | Rejected in control-plane.md 3; its gate and secrets model are the weak points in section 2 |
| SQLite and one service | Replaced: a durable queue, concurrent writers and a separate Docker client need Postgres and several services |
| Redis + Celery | Rejected: one more service; Procrastinate does this on Postgres |
| WebSocket (Channels) for logs | Rejected: logs are one-way; SSE needs no channel layer |
| Raw Docker socket or a socket proxy in the worker | Rejected: a proxy can limit API paths but not images, mounts or privileges; the executor decides those itself |
| Terraform actions starting Ansible | Not used: needs HCP Terraform and Ansible Automation Platform and would skip Gate 2; our run lifecycle does the same hand-off with gates |
| Bundled OpenBao in CP2 | Deferred (8.1) |

## 14. Review

Independent design reviews by Codex (GPT-6.3-Astra), 2026-12-23:

- **Round 1 (revision 1):** 8 high, 14 medium, 5 low findings.
- **Round 2 (revision 2):** 13 of those fixed, 14 partly fixed; 15 new findings, mainly about:
  - cookies on loopback
  - shared mode
  - job ownership across installations
  - approval authority
  - key lifecycle
  - restore replay
  - Vault identity and credential lifetimes
  - bundled OpenBao

Revision 3 answers them:
- cookies: 7.1, with the remaining risk stated
- modes: 4.3
- installation identity: 4.1
- executor trust and kinds: 5.1
- execution states and reconciliation: 5.3, 5.4
- key inventory and backup recipient: 4.4
- restore in maintenance mode: 4.6
- Vault scope, identity and credentials: 8
- logs and diffs: 5.6
- browser rules: 7.3
- audit reads: 7.4
- tests and estimate: 11, 12
- web-app.md pointers: section 1

Revision 4 adds [security-architecture.md](security-architecture.md):
- one responsibility per component, with a separate signer;
- signed work orders that the executor pulls;
- passkey-signed approvals;
- per-pair networks and database roles;
- a separate Docker daemon for server jobs;
- the competitor comparison.

Round 3 (revision 4 and security-architecture.md revision 1): 8 high, 8 medium, 3 low.
Several trust points could not be checked by anything else. The owner chose to name a small
trusted set rather than build the strict model. Revision 5 follows security-architecture.md
revision 2:
- the trusted set;
- signed template revisions and approver list;
- no approval fallback;
- the password in the CLI only;
- one executor per daemon;
- the recovery epoch;
- per-service database roles.

## 15. Open questions

1. Port 7080 and the hostname `openbake.localhost`; confirm.
2. OpenTofu state for server templates: a separate Postgres database with its own role, or an
   S3-compatible bucket. Either way the web role has no access.
3. Approval window for a waiting plan: 24 hours by default, configurable per template?
4. Is self-approval by the single admin allowed (control-plane.md open question 3)? This note
   assumes yes until team mode, with the approval shown as self-approved.
5. Drift notification: email and webhook in UX3, in addition to or instead of the GitHub issue of
   phase 1 section 9 item 2a?
