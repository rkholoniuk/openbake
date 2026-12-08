# OpenBake

Open-source dev workspaces baked with Ansible, run with Docker and OpenTofu.

**You only need Docker** (≥ 25 with buildx: Docker Desktop, OrbStack, Colima or Docker Engine),
plus `make` and `git`. Ansible runs *inside* the image build and never ends up in an image.

Status: early. Building images works today. Running workspaces with `make up` (OpenTofu) and
setting up real machines with `make host` are next.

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
git clone https://github.com/rkh0x7EA/openbake && cd openbake
make image                         # devbox, data, agent for this machine
make image PROFILE=agent           # or just one
make smoke PROFILE=agent           # check it
make run-devbox                    # enter a password, then visit http://127.0.0.1:13337
```

For `make run-data`, enter a password and sign in as `user` on port 3000 (Dagster) or 8501
(Streamlit). Both launchers accept an exported `PASSWORD` for unattended use. Publish these
HTTP ports on loopback; use an SSH tunnel or TLS gateway for remote access.

**Upgrading existing workspaces.** Rebuild the image, stop the old container, and recreate it
with its existing home volume. PostgreSQL keeps its data and uses OS peer authentication on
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
docs/           design, guidelines, security policy
```

## Docs

- [Phase 1 design](docs/design/phase1-design.md)

## License

[Apache-2.0](LICENSE).
