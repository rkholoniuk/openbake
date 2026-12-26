# Web app: architecture and build plan (CP0, CP1)

Status: **proposal**, revised after review. **Partly replaced by [ui-roadmap.md](ui-roadmap.md)
(2026-12-23):** Django instead of FastAPI; a Compose stack with Postgres and a separate Docker
executor, started by `make start`, instead of `make ui` with one service and SQLite; one admin
account with a second factor instead of the login link. Section 1 of ui-roadmap.md lists exactly
which parts of this note still apply and which are historical. The text below is unchanged except
for test names. This note covers the first two steps of the
[control-plane proposal](control-plane.md) (section 11): **CP0**, a Python core and CLI that
take over from `scripts/workspace.sh`, and **CP1**, a local web UI for workspaces started with
`make ui`. It also fixes the shape that CP2 and later (runs, servers, gates) build on. The UI
mock is in [`prototype/`](../../prototype/).

`make up/stop/down/ls/shell/password` keep their arguments, text output and exit codes (0, 1,
and 130 for an interrupted clone). `scripts/workspace.sh` stays the default until the Python
CLI matches it on every Docker setup in section 5.4, including `ssh://`.

## 1. Requirements

| # | Requirement | From |
|---|---|---|
| R1 | Docker is the only prerequisite; everything runs in containers through `make` (`NATIVE=1` stays the opt-out) | AGENTS.md, phase 1 6.8 |
| R2 | The UI and the CLI read and write the same state; anything created in one shows up in the other | PRODUCT.md |
| R3 | Long operations (pull, clone, apply) show live progress and can be followed after a page reload | PRODUCT.md |
| R4 | Secret values never pass through the API, job logs or the database; the workspace password is shown only on an explicit request | PRODUCT.md principle 4, phase 1 6.5 |
| R5 | Loopback only, no accounts in CP1 | control-plane.md 11 |
| R6 | Every dependency pinned (image digests, hash-locked Python packages, sha256 for downloads) | AGENTS.md, supply-chain policy |
| R7 | `tests/workspace.sh` keeps passing unchanged against the new CLI | control-plane.md 11 |
| R8 | Existing workspaces keep their state: the host id (`<kind>-<sha12 of endpoint>`) does not change | `scripts/workspace.sh`, `scripts/docker-endpoint.sh` |

## 2. How DevPod does it

[DevPod](https://github.com/loft-sh/devpod) (MPL-2.0, Go) is the closest open-source tool:
workspaces from `devcontainer.json` on Docker, Kubernetes, SSH hosts or cloud VMs, with a CLI and
a desktop app. Checked at commit `5a0efcb` (2025-11-14).

| What DevPod does | Where | Take or leave |
|---|---|---|
| **The CLI is the contract.** The desktop app (Tauri + React) runs the `devpod` binary as a bundled sidecar for every action and parses `--output=json` results and `--log-output=json` log lines; it sets `DEVPOD_UI=true` so the CLI knows who called | `desktop/src/client/command.ts`, `constants.ts` | **Take.** Our worker runs the `openbake` CLI the same way, so a UI action and a terminal command run the same code path |
| **No server, no database.** All state is files under `~/.devpod/` (contexts, providers, workspaces); the UI only reads them through the CLI | `pkg/config/dir.go` | **Take** for workspace state (`.state/`, env files, Docker labels). We add a small SQLite only for job history and logs, never as the source of workspace truth |
| **File locks** around workspace operations, so the CLI and the UI cannot run `up` and `delete` on one workspace at once | `pkg/client/clientimplementation/workspace_client.go` | **Take.** One lock file per workspace in `.state/` |
| **Providers** are declarative `provider.yaml` files with options and `exec` commands; Docker, Kubernetes and SSH are providers | `providers/docker/provider.yaml` | **Later.** Our templates (`templates/docker`, later Kubernetes and VMs) play this role through OpenTofu |
| **Agent injected** into each workspace (`devpod agent`), reached over an SSH tunnel through `docker exec` or the provider; git and Docker credentials are forwarded from the laptop on demand, and an inactivity timeout stops idle workspaces | `pkg/agent/inject.go`, `pkg/credentials/` | **Leave for now.** Phase 1 uses `docker exec` and a per-workspace env file. Credential forwarding and idle stop are good ideas for CP3 |
| **Desktop app** installed natively (dmg, msi, AppImage) | `desktop/src-tauri` | **Leave.** A native install breaks R1, and a shared team host needs a browser UI. A desktop wrapper around the same web UI stays possible later |
| `devcontainer.json` as the workspace spec | `pkg/devcontainer` | **Proposed** (section 11, item 1): OpenBake writes a `devcontainer.json` that opens its own image, published or built from source; reading a repository's own file is not proposed |

Project health: Loft's last release is `v0.7.0-alpha.34` (2025-06-23) and the last commit is
2025-11-14; the community fork `skevetter/devpod` is the active one (pushed 2026-12-09). We
reuse ideas, not code.

## 3. Architecture

```text
 Browser (127.0.0.1:7080, login token)
   │  HTML pages (htmx), JSON API, server-sent events for logs
   ▼
 ┌──────── ws-runner container, `openbake serve` (make ui) ────────┐
 │  web: FastAPI + Jinja2 pages, API, SSE                           │
 │  worker: one job at a time per workspace; a job is a subprocess  │
 │          `openbake <cmd> --output json --log-format json`        │
 │  core: openbake Python package (the same code as the CLI)        │
 │  tools: OpenTofu, docker CLI + buildx, openssh (phase 1 6.8)     │
 │  db: SQLite in a bind-mounted directory (jobs, job events)       │
 └──────┬─────────────────────────────────┬────────────────────────┘
        │ /var/run/docker.sock             │ files at the host's own paths:
        ▼                                  ▼ <repo>/  <repo>/.state/  ~/.config/ws/
 Docker daemon: workspace containers ws-<name> + home volumes
```

The terminal path is the same image and core without the web layer: `make up …` runs
`openbake up …` in a `ws-runner` container (section 5.1). There is one tool image, the phase 1
runner (6.8), not a second one for the UI. OpenTofu runs inside the runner, so the sibling
`ws-tofu` container that `workspace.sh` starts today goes away with the switch.

### 3.1 Host facts: detected on the host, passed in

Inside a container, the Docker endpoint, the OS, the user's `HOME` and the SSH agent all look
different from the host. `workspace.sh` detects them on the host today, and some of them decide
where state lives (R8). So detection stays on the host, in a small script that `make` calls
(`scripts/host-facts.sh`, the logic of `docker-endpoint.sh` and `setup_tofu()` today), and the
results go into the container as variables. The core never re-detects them.

| Variable | Value | Used for |
|---|---|---|
| `OPENBAKE_ENDPOINT` | `DOCKER_HOST`, or the active Docker context's endpoint | host id (R8); `ssh://` endpoints are also passed as `DOCKER_HOST` |
| `OPENBAKE_HOST_ID` | `<kind>-<sha12>`, computed as today | `.state/<host-id>/`, `~/.config/ws/<host-id>/` |
| `OPENBAKE_HOST_OS` | `uname -s` | macOS-specific paths |
| `OPENBAKE_VM_BACKED`, `OPENBAKE_ROOTLESS` | as `setup_tofu()` detects them | uid handling (5.2) |
| `OPENBAKE_HOME` | the host's `$HOME` | host paths of `~/.config/ws`, `~/.ssh` |
| `OPENBAKE_REPO` | the repo's absolute path | the same-path mount check |

`tests/workspace.sh` computes the state and env-file paths with the same host-side logic, so it
keeps matching (R7).

### 3.2 Source of truth

| Data | Lives in | Written by |
|---|---|---|
| Workspace settings, OpenTofu state | `.state/<host-id>/<name>/` (as today) | core |
| Secrets (tokens, `PASSWORD`) | `~/.config/ws/<host-id>/<name>.env` (as today) | core; the API reads key names only, and `PASSWORD` only for the password action |
| Container and volume state | Docker, labels `ws.*` (as today) | OpenTofu |
| Jobs, job events | SQLite in `.state/ui/` | web and worker |

The UI never caches workspace state: list and detail pages call `core.ls()` / `core.inspect()`,
which read Docker and `.state/`. A workspace created with `make up` therefore appears on the
next page load.

### 3.3 Locks

- One lock file per workspace at `.state/<host-id>/.locks/<name>.lock`, outside the workspace's
  own directory: `up` creates that directory only after its ownership checks, and `down`
  deletes it while holding the lock.
- The CLI tries the lock once and, if another operation holds it, fails with exit 1 and
  "workspace <name> is busy (<operation> since <time>)". The UI does not call a locked CLI: its
  worker queues jobs per workspace, so a second click waits in the queue.
- `flock` is reliable between callers on one kernel. All runner containers on one Docker host
  share the daemon's kernel, so the CLI and UI paths lock each other. `workspace.sh` takes no
  lock (macOS has no `flock` binary), so the UI is released only after the Python CLI is the
  default (W8 before CP1, section 8). `NATIVE=1` callers on a
  Mac run on the Mac's kernel and would not see those locks; mixing `NATIVE=1` and the runner
  on one Docker endpoint at the same time is documented as unsupported.

### 3.4 Jobs, logs and cancel

- A job is one CLI call: `up`, `stop`, `down`, and later `plan`, `apply`, `check`. `password`,
  `ls` and `inspect` are not jobs: the web layer calls the core in process, and nothing they
  return is stored.
- The CLI emits one JSON object per line on stderr with `--log-format json`:
  `{"ts": "...", "level": "info", "stage": "plan", "msg": "...", "progress": 0.4}`. Stages match
  the UI step list (check image, plan, create, clone, ready). The final result is one JSON
  object on stdout with `--output json`; failures carry a `reason` (`busy`, `refused`,
  `conflict`, `failed`) while the exit code stays 1.
- The worker stores each line as a job event and pushes it over SSE; a reloaded page replays
  stored events, then follows live ones (R3).
- **Cancel** sends SIGTERM to the subprocess. The core forwards it to `tofu` (which stops
  cleanly and releases its state lock) and, during a clone, does what `workspace.sh` does today:
  stops `ws-repo` and `git` inside the workspace container. Since OpenTofu runs in the same
  container, no orphaned tool container is left behind.
- **Restart:** if the UI container stops mid-job, the subprocess dies with it. On start, the
  worker marks such jobs `failed (interrupted)` and runs `inspect` on the workspace, so the page
  shows the real state; a half-applied workspace is fixed by running `up` again, as from the
  terminal.

### 3.5 CLI contract

The CLI mirrors the make targets; `make` keeps calling it.

```text
openbake up --profile devbox [--name N] [--image REF] [--bind ADDR] [--env JSON] [--repo URL] [--dir D]
openbake stop N | down N [--yes] | ls | shell N | password N | inspect N | serve | health
common: --output text|json   --log-format text|json
exit codes: as today: 0 ok, 1 failed or refused, 130 interrupted clone
```

Text output stays byte-for-byte what `workspace.sh` prints where `tests/workspace.sh` checks it.

## 4. Code layout

```text
app/
  pyproject.toml  uv.lock          # hash-locked
  src/openbake/
    core/    hostfacts.py state.py lock.py envfile.py docker.py tofu.py repo.py workspaces.py
    cli/     main.py               # argparse; no CLI framework dependency
    web/     app.py api.py pages.py sse.py auth.py templates/*.html static/{app.css,htmx.min.js,fonts/}
    worker/  jobs.py
    db/      schema.sql store.py   # stdlib sqlite3
  tests/                           # pytest: core, CLI contract, API
runner/Dockerfile  runner/ws-runner-init   # phase 1 6.8, plus the openbake package
scripts/host-facts.sh
ui/compose.yaml
```

| Part | Choice | Why |
|---|---|---|
| Language | Python 3.12 (Ubuntu 24.04's, as in the runner) | owner decision 2026-12-13 (one core for CLI, API, MCP); `ansible-runner` for CP2 is Python |
| Web | FastAPI + Uvicorn + Jinja2 | small, typed, async SSE; the API doubles as the MCP surface later |
| Front end | server-rendered pages + htmx (vendored, sha256 pinned) | the prototype's HTML and CSS carry over; no Node toolchain or npm tree to pin and scan |
| Database | stdlib `sqlite3` | no ORM dependency; Postgres only for the team setup (CP4) |
| CLI | stdlib `argparse` | fewer dependencies |
| Docker | `docker` CLI with buildx (pinned, sha256) | the same commands `workspace.sh` runs, so behaviour does not drift; no Docker SDK |

## 5. Packaging and local start

### 5.1 How `make` runs the CLI

`make up/stop/down/ls/shell/password` become:

```sh
docker run --rm --init $(tty flags) --env-file <(scripts/host-facts.sh) \
  -u <per 5.2> -v "$OPENBAKE_SOCKET:/var/run/docker.sock" \
  -v "$REPO:$REPO" -v "$HOME/.config/ws:$HOME/.config/ws" \
  [ssh: -e DOCKER_HOST -v <agent socket> -v ~/.ssh/known_hosts:ro -v ~/.ssh/config:ro] \
  ws-runner:local openbake <cmd> …
```

- `--init` (tini) forwards Ctrl-C and SIGTERM; Python is not PID 1.
- `-i` always, so piped input reaches `make shell` (the `down` prompt still needs a terminal or
  `CONFIRM=yes`); `-t` only when stdin
  and stdout are both terminals (`make shell`, the `down` prompt, a clone's progress), so
  `tests/workspace.sh`'s pty and SIGINT cases behave as today (S1).
- The socket mount, SSH agent paths (`$SSH_AUTH_SOCK` on Linux,
  `/run/host-services/ssh-auth.sock` on Docker Desktop and OrbStack) and `known_hosts`/`config`
  mounts are the ones `setup_tofu()` uses today and 6.8 specifies.
- `OPENBAKE_SOCKET` comes from host facts: the local endpoint's socket on native Linux and
  rootless Docker (`$XDG_RUNTIME_DIR/docker.sock`), `/var/run/docker.sock` on VM-backed daemons.
- In CP0 the runner is **built locally** as `ws-runner:local` and rebuilt when its inputs change
  (as `ensure_tofu_image` does for ws-tofu today), so a `git pull` never leaves a stale core.
  Publishing it by digest with cosign verification stays T9/T10. CP0 brings the runner forward
  for the workspace targets only; moving every other target onto it stays T10.

### 5.2 User, group and file ownership

The rule from `setup_tofu()` stays: **on a native Linux daemon (not VM-backed, not rootless)**
the container runs as the caller's uid/gid with the socket's group added, and a passwd file
generated on the host is bind-mounted read-only (as `setup_tofu()` does today), so nothing has to
write `/etc/passwd` in a read-only container. **On VM-backed daemons** (Docker Desktop, Colima, OrbStack) and **rootless
Docker** it runs as root in the container, and the daemon's file sharing or user namespace maps
written files to the caller. The socket group is read on the host with a portable command
(`stat -c` on Linux only; it is not needed on VM-backed daemons). `HOME=/tmp/ws-home` and
`DOCKER_CONFIG=/tmp/ws-home/.docker` sit on a tmpfs, so a read-only root file system works with
buildx.

### 5.3 The web app: Compose behind make

Compose ships with Docker Desktop and Docker's Linux packages (`docker-compose-plugin`), so R1
holds; `make ui` checks `docker compose version` and says how to install the plugin if needed.

```make
make ui          # host-facts, then docker compose -f ui/compose.yaml up -d --wait; prints the URL
make ui-down     # stop the UI; workspaces keep running
make ui-logs
```

```yaml
# ui/compose.yaml (sketch); make ui writes .state/ui/compose.env from host-facts.sh
services:
  openbake:
    image: ws-runner:${WS_TAG:-local}
    init: true
    command: ["openbake", "serve", "--port", "7080"]
    ports: ["127.0.0.1:${OPENBAKE_PORT:-7080}:7080"]
    user: "${OPENBAKE_RUN_AS}"          # per 5.2
    group_add: ["${OPENBAKE_SOCKET_GID:-0}"]   # native Linux only, per 5.2
    env_file: [../.state/ui/compose.env]
    volumes:
      - ${OPENBAKE_SOCKET}:/var/run/docker.sock
      - ${OPENBAKE_REPO}:${OPENBAKE_REPO}          # includes .state/ and .state/ui/ (SQLite)
      - ${OPENBAKE_HOME}/.config/ws:${OPENBAKE_HOME}/.config/ws
      - ${OPENBAKE_PASSWD}:/etc/passwd:ro           # native Linux only, per 5.2
    read_only: true
    tmpfs: [/tmp]
    cap_drop: [ALL]
    security_opt: ["no-new-privileges:true"]
    healthcheck: { test: ["CMD", "openbake", "health"] }
```

SQLite lives in `.state/ui/`, a bind-mounted directory the caller owns, not a fresh named
volume. Because that directory is on a VM file share on Docker Desktop, Colima and OrbStack,
SQLite runs with `journal_mode=DELETE` (no WAL, no shared-memory mmap) and only the `serve`
process writes it; job subprocesses report through stdout and stderr. Rootless Docker: `OPENBAKE_SOCKET` is the rootless socket
(`$XDG_RUNTIME_DIR/docker.sock`), not `/var/run/docker.sock`.

### 5.4 Docker setups that must work

Linux Docker Engine (amd64, arm64), rootless Docker on Linux, Docker Desktop for Mac, Colima,
OrbStack, and an `ssh://` endpoint from Linux and from a Mac. W0 (section 8) proves each before
any port; the remote `ssh://` check becomes a CI job before `workspace.sh` is retired.

## 6. Security

| Risk | Control |
|---|---|
| The Docker socket gives the UI root on the host | Stated in the README and the UI's about page, as in 6.8 for the runner. Loopback bind only. A socket proxy adds little, since the core must create containers with bind mounts |
| Other local processes, and code inside workspaces, can reach the port (on Docker Desktop, containers reach the host's loopback through `host.docker.internal`) | **The token is the real control.** Every route requires it, including GET pages, the API and SSE. `Host` and `Origin` checks only stop browsers |
| Browser attacks: CSRF, DNS rebinding, other loopback services | `Host` must be `127.0.0.1:<port>` or `localhost:<port>`; on every non-GET request `Origin` must be present and equal to the UI's origin **including the port** (workspaces serve pages on 127.0.0.1:13337, 3000, 8501, which count as same-site); no CORS |
| Token leaks | The server keeps its session secret in `.state/ui/` (0600); nothing goes into environment variables, compose config or logs. `make ui` runs `openbake login-url` in the container, which prints a single-use code that expires in 5 minutes; the server swaps it for an `HttpOnly`, `SameSite=Strict` session cookie and redirects to a URL without it |
| Secret values reach the browser, logs or SQLite | The API returns env-file key names only. `password` runs in process, is a POST, returns the value once and is never stored. The core never prints env-file values; OpenTofu output stays hidden unless a step fails, as today. The secrets sentinel test (G6) also checks job events, SQLite and HTML |
| Untrusted input (names, repo URLs, env keys) | Validated in the core with the same rules as `workspace.sh`; Jinja2 autoescape on; htmx fragments never inject server data with `innerHTML` |
| Container escape from the runner | read-only root file system, all capabilities dropped, `no-new-privileges`; non-root where 5.2 allows |

## 7. Testing

| Level | What | Make target |
|---|---|---|
| Lint | `ruff` on `app/` | `make lint` |
| Unit | core modules with Docker and OpenTofu calls faked; host-facts parsing | `make test-app` (pytest in the runner image) |
| CLI contract | `tests/workspace.sh` unchanged against `WS_CLI=py`; JSON output per command | `make test-workspace WS_CLI=py` |
| Remote | `ssh://` lifecycle against a throwaway host (the pending remote template job, T7) | `make test-workspace-remote` |
| API | FastAPI test client: list, up, stop, down, password; token, Host and Origin checks reject bad requests, including GET and SSE without a token | `make test-app` |
| End to end | `make ui`, then through the API create a workspace, follow its SSE log to `ready`, stop, delete; a workspace created with `make up` shows in `GET /api/workspaces` | `make test-ui` |
| Secrets | a sentinel value in the env file never appears in job events, SQLite or HTML | `make test-ui` |
| Supply chain | `app/uv.lock` in `OSV_LOCKFILES`; runner image smoke and scan | `make scan` |

All of them become `make ci` steps and CI jobs (AGENTS.md: CI is a thin wrapper over make).

## 8. Plan

| # | Task | Check | Days |
|---|---|---|---|
| W0 | **Spike:** a minimal runner (Ubuntu 24.04, Python, OpenTofu, docker CLI + buildx, openssh, `ws-runner-init`) and `scripts/host-facts.sh`. `workspace.sh` learns to take the `OPENBAKE_*` facts when they are set (unset on the default path, so nothing changes there) and runs inside the runner with the 5.1 contract **and** the hardened settings (`read_only`, `cap_drop: ALL`, `no-new-privileges`) | `tests/workspace.sh` passes on every setup in 5.4 that is available (Linux, rootless, Docker Desktop, Colima, OrbStack), including `ensure_env_file`'s `chmod` on VM file shares; `ssh://` by hand; findings written into this note | 3.5 |
| W1 | Runner as a bake target with pins (base by digest, tool versions plus sha256 where the existing pins live, `versions.yml` once T3 lands); supply-chain policy rows for new sources (PyPI packages through `uv.lock`, the docker static binaries, htmx); `app/` skeleton, `ruff`, `make app-test`, CI jobs | image builds, smokes and scans; OSV reads `uv.lock`; `make ci` green | 2 |
| W2 | Core: host facts, state paths, locks, env file (keys only), Docker helpers | unit tests | 2 |
| W3 | Core: `up` (OpenTofu in-process, ownership checks, `REPO=` clone with cancel), `stop`, `down`, `ls`, `shell`, `password`; JSON logs | unit tests; output matches `workspace.sh` | 4 |
| W4 | CLI behind `WS_CLI=py` (default stays `workspace.sh`); phase 1 design 6.1, 6.4 and 6.8 and the decision log updated in the same PR | `tests/workspace.sh` passes unchanged with both CLIs on the 5.4 setups; `ssh://` by hand from Linux and a Mac | 2 |
| W4b | **Switch the default** to the Python CLI; `WS_CLI=sh` keeps `workspace.sh` as a fallback. `NATIVE=1` keeps `workspace.sh` until `bootstrap.sh` (T5) can install the Python CLI in its venv | `make ci` green with the new default; README | 0.5 |
| W5 | Web: FastAPI app, token login, Host/Origin checks, SQLite store, worker, SSE | API tests | 2.5 |
| W6 | Pages from the prototype: Workspaces, New, Detail, Profiles, Templates (saved settings) | headless page check in `make test-ui`; manual walk-through | 3.5 |
| W7 | `ui/compose.yaml`, `make ui/ui-down/ui-logs` | `make test-ui` on Linux in CI; by hand on Docker Desktop and Colima | 1.5 |
| W8 | Delete `workspace.sh` and `WS_CLI=sh`, after `make test-workspace-remote` (the remote template job) is green; that job waits for T5's `host.yml`, so W8 does too | remote job green; `make ci` green | 1 |
| | **Total** | | **22.5** |

W0–W4b are CP0: a second implementation behind a flag, and the default switches only after
both pass the same tests. W5–W7 are CP1, released after W4b, so the UI and the terminal always
share the Python CLI and its locks. W8 is clean-up and depends on T5.

## 9. Alternatives considered

| Option | Decision |
|---|---|
| Native desktop app (Tauri, as DevPod) | rejected for CP1: a native install breaks R1 and does not serve a shared team host. Possible later as a wrapper around the same web UI |
| A separate `ws-app` image for the UI | rejected: a second socket-mounting image beside the 6.8 runner, with its own pins and trust anchors |
| Detect host facts inside the container | rejected: changes the host id on VM-backed daemons (R8) and gets macOS paths wrong |
| React or Vue single-page app | deferred: adds a Node build and an npm tree to pin and scan; revisit if htmx limits the run and gate views in CP2 |
| UI calls the core in process for every action | rejected for long actions: a subprocess per job gives the CLI's exact behaviour, clean cancel and crash isolation (DevPod's model). Reads and `password` stay in process |
| UI shells out to `make` | rejected: `make` output is not a stable contract |
| Docker SDK for Python | rejected for now: two Docker clients would drift |
| Store workspaces in the database | rejected: a second source of truth (R2) |

## 10. Decisions this note asks for

1. The Python core and CLI run in the phase 1 runner image; host facts are detected on the host
   and passed in. (The move to Python itself is the owner's decision of 2026-12-13; W4 records
   it in the phase 1 decision log.)
2. `workspace.sh` stays the default until the Python CLI passes the same tests on every setup in
   5.4 (with `ssh://` checked by hand), and the UI ships only after the switch. `workspace.sh` is
   deleted once the remote CI job exists (after T5).
3. Compose behind `make ui` for the local web app; one service, SQLite in `.state/ui/`.
4. FastAPI + Jinja2 + htmx, no Node toolchain in CP1.
5. A login token on every route, Host and Origin checks, loopback only.

## 11. Open questions

1. **`devcontainer.json`**, the most visible gap against DevPod and Codespaces. Ansible roles
   stay the only definition of what is in an image: phase 1 section 8 rejects devcontainer
   Features, and that still holds. `devcontainer.json` is only a way to open an OpenBake image
   in VS Code, JetBrains, Codespaces or DevPod. Proposed answer, three ways to get the image,
   in order of preference:

   | Way | `devcontainer.json` | When |
   |---|---|---|
   | **Published image** | `"image": "ghcr.io/<owner>/openbake/ws-<p>@sha256:…"`, a digest, never a tag | default once T9 publishes; what runs is exactly what CI scanned and signed |
   | **Build from source** | `"build"` pointing at `images/Dockerfile` with `"target": "<p>"` | the OpenBake repo itself, teams without registry access, and before T9 |
   | **Local image** | `"image": "ws-<p>:local"` | one machine only; not shareable, not pinned |

   **Build from source** in detail:

   ```jsonc
   // .devcontainer/devcontainer.json in an application repo
   {
     "build": {
       "dockerfile": "../openbake/images/Dockerfile",
       "context": "../openbake",        // the build reads ansible/roles/ from here
       "target": "devbox",              // profile = Dockerfile stage
       "args": {}                       // optional WSV_* version overrides, never secrets
     },
     "remoteUser": "user"
   }
   ```

   - **Pinning:** the build context must be a local path, so another repo adds OpenBake as a git
     submodule (here `openbake/`) at a fixed commit. That commit is the version of the whole
     environment. It pins the base image by digest, downloaded binaries by sha256, and the
     PyPI and npm lockfiles.
   - **Same build as `make image`:** the same Dockerfile, stages and roles, with no second
     definition to keep in sync. The optional mise GitHub token goes in as a BuildKit secret
     (`build.options`), never as a build arg.
   - **Not identical images.** The `os` stage runs `apt-get upgrade` against the live Ubuntu
     archive, and mise resolves Python and Node patch releases at build time until `mise.lock`
     (M3). Two machines building the same commit a week apart get different packages. Pinning
     apt to a `snapshot.ubuntu.com` date would close the apt part; it is not planned yet.
   - **No checks.** Trivy and OSV gate every CI build (`make scan`), and a ClamAV scan is planned
     for the weekly publish (v0.2). A devcontainer build runs none of them, and
     `devcontainer.json` has no post-build hook to add them.
   - **Cost:** every machine runs the full build (minutes) and needs network access to the
     download sources. Once T9 exists, `cacheFrom` can cut this, but only if `images.yml` also
     exports a registry cache (`cache-to type=registry,mode=max` to a separate ref); T9 does not
     plan that yet. The build needs BuildKit with Dockerfile frontend 1.6 or later
     (`RUN --mount`, `ADD --checksum`), as `make image` does.
   - **Outside `make up`:** no OpenTofu state, no `ws.state-id` conflict check, no env file (so
     no `PASSWORD` or API keys) and no data-image auth proxy. The IDE's own server replaces
     code-server. `overrideCommand` defaults to true and skips our `ws-init` entrypoint; whether
     it should run instead is for the spike, which also checks that each client (VS Code,
     Codespaces, DevPod) initialises the submodule before building.

   Not proposed: reading a repository's own `devcontainer.json` to build or start a workspace.
   Its Features are install scripts run as root at build time, outside our gates, and pinned
   only if the repo opts in; its lifecycle commands
   (`postCreateCommand` and the rest) run code from the branch, which for a PR is untrusted.
   A safe subset (ports, editor extensions) can be imported later.

   Work: a `make devcontainer PROFILE= [FROM=image|source]` target that writes the file, plus
   the spike. About 1.5 days, not in the W0–W8 total; it does not depend on the Python CLI.
2. Desktop IDEs over SSH (VS Code Remote, JetBrains Gateway): an SSH server in the devbox image
   plus `make ssh-config`?
3. Idle stop and credential forwarding (DevPod's agent): CP3 or later?
4. Port for the UI: 7080 is free of the profiles' ports (13337, 3000, 8501); confirm.
