# OpenBake

Open-source dev workspaces baked with Ansible, run with Docker and OpenTofu.

**You only need Docker** (≥ 25 with buildx: Docker Desktop, OrbStack, Colima or Docker Engine),
plus `make` and `git`. Ansible runs *inside* the image build and never ends up in an image.

Status: early. Building images and running them as workspaces with `make up` (OpenTofu) work
today, with locally built images. Published, signed images and setting up real machines with
`make host` are next.

## Images

| Image | Contents |
|---|---|
| `ws-minimal` | Ubuntu 24.04, user `user` (uid 1000), core packages, git, tini, ripgrep, fd, bat, tmux, direnv, jq, yq, gh |
| `ws-devbox` | minimal + Python and Node (mise), uv, Neovim, code-server |
| `ws-data` | minimal + Python, uv, PostgreSQL 16, a Streamlit + Dagster sample pipeline |
| `ws-agent` | minimal + Python, Node, Codex and Claude Code CLIs |
| `ws-custom` | any of the above plus your own roles from `custom/roles/` |

## Quick start

```sh
git clone https://github.com/rkholoniuk/openbake && cd openbake
make image                         # devbox, data, agent for this machine
make image PROFILE=agent           # or just one
make smoke PROFILE=agent           # check it
make up PROFILE=devbox             # start it; code-server on http://127.0.0.1:13337
make password NAME=devbox          # the generated code-server password
```

## Workspaces

`make up` starts a workspace from a locally built image on the current Docker endpoint.
OpenTofu runs in a container; its state stays in `.state/` in this checkout.

```sh
make up PROFILE=agent NAME=myapp REPO=https://github.com/me/myapp.git   # clone once, then start
make shell NAME=myapp              # bash in ~/workspace/myapp
make stop NAME=myapp               # container removed, home volume kept
make up NAME=myapp                 # back again: same home, same checkout
make ls                            # workspaces on this endpoint
make down NAME=myapp               # deletes the container and the home volume (asks first)
```

- **Home survives.** `/home/user` is a volume: files, the checkout (branch, untracked files,
  uncommitted edits) survive `make stop`, `make up` and an image rebuild. Running `make up`
  with the same `REPO=` again keeps the checkout as it is; nothing is fetched or reset.
- **`REPO=`** clones into `~/workspace/<repo-name>` (`DIR=` picks another name). Shells,
  `make shell` and code-server open the latest checkout. If `~/workspace/<dir>` already holds
  something else, `make up` stops without touching it; pick another `DIR=`. An interrupted clone
  is retried from scratch on the next `make up`.
- **Secrets** live only in the workspace env file, `~/.config/ws/<host-id>/<name>.env`
  (`make up` creates it with a random `PASSWORD` and prints its path). Add API keys there.
  For a **private repository**, add `GH_TOKEN=<token>` (github.com; a fine-grained token with
  read access to the repository is enough) or `GIT_TOKEN=<token>` plus `GIT_TOKEN_HOST=<host>`
  for another Git host, then `make up … REPO=https://…`. Git gets the token from a credential
  helper when it asks; it isn't written to `.git/config`, logs or OpenTofu state, and later
  `git pull`/`push` in the workspace use it too. Never put credentials in the URL (it is
  refused). After editing the env file, `make stop NAME=…` and `make up NAME=…` to apply it.
- **Ports** of the profile (`code-server` 13337; Dagster 3000 and Streamlit 8501 for `data`, sign
  in as `user`) bind to `127.0.0.1`. `BIND=0.0.0.0` exposes them to your network: only do that on
  purpose. Two workspaces of a profile with ports can't run at the same time on one host yet.
- **Remote Docker host:** `DOCKER_HOST=ssh://me@build-box make up PROFILE=agent` (the image must
  exist on that host: build it there, or `docker save | ssh build-box docker load`). The env file
  is copied there (mode 0644 in a 0700 directory) and removed by `make down`. Ports bind to the
  remote loopback; use `ssh -L 13337:127.0.0.1:13337 build-box`. OpenTofu connects with your
  `~/.ssh/config`, `~/.ssh/known_hosts` and SSH agent (load the key with `ssh-add`; on macOS this
  needs Docker Desktop or OrbStack, which forward the agent). This path isn't covered by CI yet.
- `IMAGE=` runs another image, for example `make custom` output: `IMAGE=ws-custom:local`.
  `WS_ENV='{"TZ":"UTC"}'` sets non-secret variables (keys that look like secrets are refused).
  `IMAGE`, `BIND` and `WS_ENV` stick: a later `make up NAME=…` reuses them until you pass new ones.

**Upgrading existing workspaces.** Rebuild the image (`make image`), then `make up NAME=…`:
the container is recreated from the new image with its existing home volume. PostgreSQL keeps its data and uses OS peer authentication on
a private Unix socket. Use `ws-postgres url analytics` for SQLAlchemy, or set
`PGHOST="$HOME/.local/state/ws-postgres/socket"` for `psql`. Local TCP clients and the former
`WS_PG_PASSWORD` / `WS_PG_LISTEN` settings must switch to the socket. The stock Dagster config
is migrated on startup; point customized configs at `DAGSTER_POSTGRES_URL`. External
warehouses supplied through `DATABASE_URL` continue to work.

Fresh devboxes ship plain Neovim until the plugin set has a reviewed lockfile. Rebuilding
preserves editor configuration and plugins in existing home volumes. Review those separately.

Your own roles:

```sh
cp -r custom/roles/hello_custom custom/roles/my_role    # edit it
make custom FROM=devbox ROLES=my_role                   # -> ws-custom:local
```

Pick versions with `WS_*` variables (they are listed in
[images/docker-bake.hcl](images/docker-bake.hcl); `versions.yml` replaces them in M3):

```sh
WS_PYTHON_VERSIONS='["3.13","3.12"]' WS_NODE_VERSIONS='["24"]' make image PROFILE=devbox
```

## Keeping images patched

A normal `make image` reuses cached layers, so it does **not** pick up new security updates.

```sh
make refresh PROFILE=devbox   # no cache: pinned base + today's security updates, then smoke, check, scans
```

CI runs `make refresh` for every image each Monday and opens an issue if a fresh build, check
mode or the Trivy/OSV gates fail. Don't `apt upgrade` inside a running workspace: only `/home/user`
survives a rebuild, so refresh the image instead.

## How it works

```text
images/Dockerfile   os ─► ansible (venv, bind-mounted only)
                    os ─► minimal ─► runtimes ─► devbox | data | agent
                    any ─► custom
ansible/apply.sh    runs roles: apply.sh base,git -e ws_target=image
ansible/roles/      base git cli_tools runtimes neovim code_server postgres data_sample agents
ansible/profiles/   minimal devbox data agent: roles in layer order, allowed targets, vars, ports
templates/docker/   OpenTofu template: one container + one home volume per workspace (make up)
```

Each role runs in its own `RUN` step, so editing one role rebuilds only the layers from that role
on. apt, npm, pip/uv and download caches are BuildKit cache mounts. The same roles will also set up
real Ubuntu machines (`ws_target=host`), which is why they are Ansible and not plain Dockerfile
steps.

## Repository layout

```text
ansible/        apply.yml, apply.sh, ansible.cfg, roles/, profiles/ (one file per image/host setup)
custom/roles/   your roles for `make custom`
images/         Dockerfile, docker-bake.hcl, smoke.sh
templates/      docker/: the OpenTofu workspace template and its tests
scripts/        workspace.sh (make up/stop/down/ls/shell/password), consistency and lock checks
tests/          workspace lifecycle, check mode, data auth
docs/           design, guidelines, security policy
```

## Docs

- [Phase 1 design](docs/design/phase1-design.md)

## License

[Apache-2.0](LICENSE).
