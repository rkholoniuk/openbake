# Docker workspace template

One workspace on one Docker endpoint: a container `ws-<name>` from a workspace image and a home
volume `ws-<name>-home` mounted at `/home/user`. `running = false` removes the container and keeps
the volume. Use it through `make up`, `make stop` and `make down` (see the top-level README);
`scripts/workspace.sh` runs OpenTofu from the `ws-tofu` tool image and keeps state in
`.state/<host-id>/<name>/`.

- **Inputs:** see `variables.tf`. No input is a secret: the env file is bind-mounted read-only at
  `/run/ws/env` by path, so its contents never reach OpenTofu state. `env` refuses keys that look
  like secrets.
- **Ports** come from `workspace.ports` in `ansible/profiles/<profile>.yml` and bind to
  `bind_address` (default `127.0.0.1`). Profiles without `image` in `targets` are refused.
- **Labels** `ws.managed`, `ws.name`, `ws.profile` and `ws.state-id` on the container and the
  volume let `make up` refuse a second state for the same name and let `make ls` find orphans.
- **Providers** are pinned exactly in `versions.tf`, with hashes for linux amd64 and arm64 in
  `.terraform.lock.hcl`. After a version change run `make tofu-lock` and commit the lock file.
- **Tests:** `make test-template` (fmt, validate, `tofu test` with a mocked provider) and
  `make test-workspace` (the full lifecycle against the local daemon).

Design: [phase 1, section 6.4](../../docs/design/phase1-design.md#64-docker-template-and-runtime-contract).
