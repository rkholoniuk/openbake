# Personal agent deployments: design

Status: accepted for implementation (2026-12-29). Builds on the phase 1 design and the
implementation plan (S2 Python core). Where this text and the phase 1 design differ, the phase 1
design is updated in the same PR.

## 1. Goal

From the OpenBake UI, one person deploys **their own** AI agent: Hermes Agent or OpenClaw. It runs
on their Mac, Linux or Windows machine, or on a remote Docker host over SSH. It talks to them on
Telegram and reads its keys from OpenBao. Before it counts as deployed, it passes a security
checklist, and the report is kept with the deployment.

First milestone ("personal agent first"): one personal agent, Telegram, local Docker, keys from
the bundled OpenBao, and a passing checklist. Work agents, WhatsApp and custom protocols come
later and reuse the same pieces.

## 2. Decisions (made with the user)

| Topic | Decision |
|---|---|
| Ownership | One person per agent, and one deployment per agent. Two people never share a gateway, a network, a data volume or a secret path. |
| Deployment engine | **A: OpenTofu modules driven by the Python core**, the same model as the devbox template (`templates/docker`). One module per agent kind: `templates/agent`. |
| Secrets | **OpenBao bundled** in the stack (MPL-2.0, Vault API). An existing HashiCorp Vault plugs in through the same settings (address, auth mount, KV mount). |
| Platforms | macOS (Colima, Docker Desktop, OrbStack), Linux, Windows with Docker Desktop on WSL2. Remote hosts use `DOCKER_HOST=ssh://`. |
| Channel | Telegram first, using long polling: outbound only, with no published port. |
| Tests | CI uses a fake LLM endpoint and a fake Telegram Bot API. A real-channel test runs locally or per release with the user's own test bot. |
| Scripts | New logic goes in Python (S2), not bash. A thin shell launcher stays on the host, because Docker is the only prerequisite. |

## 3. Non-goals and anti-goals

- Non-goal for the first milestone: work agents shared by a team, WhatsApp, custom protocols,
  Kubernetes, and auto-update of agent images.
- Anti-goal: an agent that can reach the Docker socket, the host network, another person's
  deployment, or the OpenBao root token. Anti-goal: secrets in OpenTofu state, `env`, labels,
  logs, build args or commits.
- Anti-goal: "latest" images. Agent images are pinned by digest and listed in
  `docs/security/supply-chain-policy.md`.

## 4. Shape

```
UI (Django) ──► Python core ──► OpenTofu: templates/agent ──► Docker endpoint (local or ssh://)
                    │                                              │
                    ├─► OpenBao: reads kv/agents/agent-<state-id>    ├─ network  agent-<name>-net (own)
                    │   renders a 0600 secrets dir on the host      ├─ volume   agent-<name>-data
                    └─► checklist: docker inspect + agent audit     └─ container agent-<name>
```

- **Module `templates/agent`:** one network, one data volume and one container per deployment.
  - Every resource carries the labels `ob.managed`, `ob.kind=agent`, `ob.agent`, `ob.name`,
    `ob.owner` and `ob.state-id`.
  - The container is hardened by default: a non-root UID, a read-only root filesystem, tmpfs
    `/tmp`, `cap_drop ALL`, `no-new-privileges`, memory, CPU and PID limits, no published ports,
    and its own bridge network.
  - Secrets reach the container only as a read-only bind mount of a host directory at
    `/run/secrets`. OpenTofu sees the path, never the values.
- **Secrets flow** (security-architecture.md I5: secrets go from OpenBao to the job that uses
  them, never through the control plane):
  - The **deploy job** (the Python core on the Docker host, not the web app) logs in with the
    deployment's AppRole and reads `kv/agents/agent-<state-id>`. The path is named by the state
    ID, so it is unambiguous. The owner and name are kept in the deployment record.
  - It writes the values as files (0400, owned by the agent UID) in the deployment's own
    directory, `.../agents/<name>/secrets`. Only that path goes to OpenTofu.
  - Changing a key means re-rendering the files and restarting the container.
  - Keys are written with `openbake agent secret set`, a CLI on the host, or with OpenBao's own
    tools, never through a web form.
  - Secrets in env vars are a fallback for an agent that can only read env, and C11 marks them
    as a warning.
- **OpenBao layout** (`openbake.secrets.openbao`, `openbake.setup.bao`):
  - KV v2 at `kv/`; AppRole at `approle/`.
  - Each deployment gets an AppRole named `agent-<state-id>`. All of them share one
    **templated** policy, `agent-reader`, which setup writes. A login can read only
    `kv/agents/<its own role name>`, so a sibling path with the same prefix is refused. The
    AppRole issues single-use secret IDs that live 10 minutes, and tokens that live 10 minutes.
  - The deploy driver holds an **admin token**. It creates and deletes roles and writes secrets.
    Checked against OpenBao 2.7.4 (and repeated in `make stack-test`), it **cannot**:
    - write any policy;
    - read a value;
    - create a token;
    - set a role ID or a custom secret ID;
    - unbind or widen a role;
    - attach any policy except `agent-reader`;
    - change a role's lifetimes. Every role is pinned to secret IDs that work once and live
      10 minutes, and tokens that live 10 minutes (30 at most).

    It **can** issue a login for any deployment, so whoever holds it can read every agent's
    secrets that way, and nothing else in OpenBao. Protect it like the secrets themselves.
  - The root token is revoked after setup.
  - The stack unseals itself on start from a single key in the `baokeys` volume. That protects a
    copied data volume, not a compromised host (`docs/security/compliance.md`, SC-28).
  - OpenBao is reachable only on the internal `bao` network. `web` is not on it.
  - If Docker or the host restarts, OpenBao comes back sealed until the next `make start`.
    Deployments that need a key fail until then; running agents keep the files they already
    have.
- **Agent kinds:** a small, data-only catalogue (`templates/agent/kinds/*.json`). Each entry
  gives:
  - the image and digest;
  - the command;
  - the UID;
  - the writable paths;
  - the secret file names and how they map to the agent's config;
  - the audit command.

  Hermes and OpenClaw are the first two kinds.

## 5. Security checklist

Every deployment gets a checklist run after `apply` and on demand. Each check returns pass, warn
or fail with evidence. Any fail marks the deployment *not ready*, and the agent is stopped unless
the operator accepts the risk, which is recorded. The checks run against `docker inspect` output,
so they are the same locally and over SSH:

| ID | Check |
|---|---|
| C01 | the image is pinned by digest, and the digest is in the catalogue |
| C02 | it runs as a non-root UID |
| C03 | the root filesystem is read-only |
| C04 | all capabilities are dropped, and none is added back except an allowed one |
| C05 | `no-new-privileges` is set |
| C06 | the container is not privileged, and does not share the host's PID, IPC, UTS or user namespace |
| C07 | it does not use the host network and sits on its own network, with no other deployment's containers on it |
| C08 | no Docker socket or host-root bind mount, and every bind mount is in the allowed list |
| C09 | the secrets mount is read-only |
| C10 | no published ports, or only on 127.0.0.1 if the kind declares a local UI |
| C11 | no secret-looking values in env (name and value patterns) |
| C12 | memory, PID and CPU limits are set |
| C13 | the restart policy is bounded |
| C14 | its labels match the deployment (owner and state ID) |
| C15 | the agent's own audit passes, where the kind has one (OpenClaw: `openclaw security audit --json`) |
| C16 | the Telegram allowlist is not empty (only the owner can talk to the bot) |

## 6. Use cases and real-sample tests

| Use case | Where | Test |
|---|---|---|
| UC1: a personal Hermes on a Mac | Colima or Docker Desktop | e2e with a fake LLM and fake Telegram in CI (Linux); local run on the Mac |
| UC2: a personal OpenClaw on Linux | Docker Engine | the same e2e in CI on amd64 and arm64 |
| UC3: a personal agent on Windows | Docker Desktop with WSL2 | manual release check; the CI unit tests cover path handling |
| UC4: a personal agent on a remote host | `ssh://` | the e2e against a throwaway sshd and Docker host container |
| UC5: devbox next to an agent | any | the existing workspace lifecycle plus an agent; the checklist proves isolation (C07) |

Plan-level `tofu test` (mocked provider) and checklist unit tests (fixture `docker inspect` JSON)
run in `make test-template` and `make app-test`. Real deployments run in `make test-agent`.

## 7. Slices

| Slice | Content | Done when |
|---|---|---|
| D1 | `templates/agent` module, kinds catalogue, `tofu test` | the plan tests pass; hardening asserted per resource |
| D2 | checklist engine (`openbake.deploy.checklist`) with C01–C14, C16 | the unit tests pass on good and bad fixtures |
| D3 | OpenBao in the stack: init, unseal key file, KV v2, one templated `agent-reader` policy and an AppRole per deployment, a restricted admin token | the stack test reads one secret with a deployment's login, is refused another person's path, and every admin escalation is refused |
| D4 | Python deploy driver: render secrets, `tofu apply`, checklist, stop on fail; CLI `openbake agent up/down/check` | `make test-agent` with a fake LLM and fake Telegram passes |
| D5 | UI: templates list, deploy form, checklist report page | the web tests and a browser check pass |
| D6 | remote (`ssh://`) and Windows notes; the release-time real-Telegram check | UC3 and UC4 rows pass |

D1 and D2 have no dependencies. D3 needs the stack. D4 needs D1 to D3 and S2a's state helpers.
