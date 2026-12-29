# Agent template

One personal AI agent (Hermes or OpenClaw) for one person on one Docker endpoint:
- a network `agent-<name>-net` of its own;
- a data volume `agent-<name>-data` that stays until destroy;
- a container `agent-<name>`. Setting `running = false` removes the container and keeps the rest.

The deploy driver (slice D4) runs it. It renders the secrets, applies this module, sets the PID
limit, and runs the security checklist (`openbake.deploy.checklist`).

- **Kinds:** `kinds/<kind>.json` gives, for each kind:
  - the image, pinned by digest;
  - the UID, entrypoint, command and data path;
  - the non-secret env;
  - how the secrets reach the agent;
  - its audit command.

  A kind bump changes the tag and digest together; check them with `docker buildx imagetools inspect`.
- **Hardening:** every container gets:
  - a numeric non-root UID and a read-only root filesystem;
  - a `noexec` tmpfs `/tmp`;
  - `cap_drop ALL` and `no-new-privileges`;
  - memory, CPU and `nproc` limits;
  - bounded json-file logs;
  - no published ports. A local UI binds to `127.0.0.1` only.
- **Secrets:** they are files in `secrets_dir` on the Docker host, bind-mounted read-only at
  `/run/secrets`. Only the path reaches OpenTofu state. `env` refuses secret-looking keys unless
  they end in `_FILE` and point into `/run/secrets/`.
- **Labels:** every resource carries `ob.managed`, `ob.kind=agent`, `ob.agent`, `ob.name`,
  `ob.owner` and `ob.state-id`. Checklist C14 compares them with the deployment.
- **Providers** are the same exact pins and lock file as `templates/docker` (`make tofu-lock` updates both).
- **Tests:** `make test-template` runs `tofu test` with a mocked provider.

Design: [personal agent deployments](../../docs/superpowers/specs/2026-12-29-personal-agent-deployment-design.md).
