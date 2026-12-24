# Control plane: workspaces, servers and runs (proposal)

Status: **proposal**, not scheduled. This is the "separate small design" for
[phase 1 design](phase1-design.md) section 9 item 5. Nothing here is built. Phase 1 stays
CLI-only (`make up/stop/down`, and `make host` once T5 ships), and nothing in this note changes phase 1 behaviour.

A clickable mock of the UI lives in [`prototype/`](../../prototype/) (static HTML, mock data, no
backend). Commands it shows that do not exist yet are labelled "planned".

## 1. Problem

Phase 1 gives a team two tools that share Ansible roles:

- **Workspaces (built):** OpenTofu runs workspace containers built from Ansible-baked images.
- **Servers (planned, T5/T6):** `make host` will configure real machines with the same roles
  (`ws_target=host`), and section 6.0 hands OpenTofu outputs to Ansible as an inventory.

Both are run from a terminal by someone who knows the inventories, the env files and the order of
steps. There is no shared record of who changed what, no approval between plan and apply, no
schedule for drift checks (section 9 item 2a), and no safe way to let an AI agent propose
changes. The control plane adds those, without becoming a second source of truth.

## 2. Goals and non-goals

Goals:

1. One place to create and manage workspaces and servers, with the same result as the CLI.
2. Every change is a **run**: plan, wait for a human, apply, record the outcome.
3. Inventories, variables and secret references are named, reusable objects, not files passed by hand.
4. Scheduled checks (drift, image rebuilds, idle workspaces) without cron on someone's laptop.
5. Agents (Claude Code, OpenCode, Goose, CI bots) can read and request runs; only humans approve
   an apply, and agents cannot change what a run executes (section 9).

Non-goals:

- A general CI system or a general-purpose Ansible UI (AWX, Semaphore UI and Rundeck exist).
- Running arbitrary playbooks from arbitrary repositories. Templates run OpenBake roles and
  profiles, plus custom roles that pass the same lint and scan gates.
- Storing secret values. The control plane stores references only.
- Multi-tenant SaaS, billing, cost estimates.

## 3. Prior art and what we take from it

| Project | Licence | What we reuse | What we avoid |
|---|---|---|---|
| Semaphore UI | MIT (Pro features separate) | The object model: a template points at a repository, inventory, variable groups and keys; OpenTofu inventory type; plan, then `waiting_confirmation`, then apply; schedules; pull-based runners | Decrypted secrets in runner poll responses; one inventory per template; Vault/OpenBao, project runners and the Docker executor are listed as Pro features (to re-check before relying on it); tasks left "running" after a runner dies |
| AWX | Apache-2.0 | Job templates, surveys, approval nodes | Needs Kubernetes; no release since 24.6.1 (July 2024) |
| Terrakube, Atlantis | Apache-2.0 | Plan comment, explicit apply, state locking, per-run logs | Terraform/OpenTofu only, no Ansible; Terrakube is a separate server, Atlantis a pull-request bot |
| Coder | AGPL-3.0 | Templates with versions and presets for workspaces (already the model for phase 1) | Server install and template authoring in Terraform |

We build a small control plane on top of the existing `make` targets instead of adopting one of
these, because none of them runs OpenBake's image path, its signed-runner model, or its secrets
rules, and each would become a second place where inventories and variables live.

## 4. Objects

The UI groups objects by how often people use them.

**Use** (daily):

| Object | What it is | Backed by |
|---|---|---|
| Workspace | One `ws-<name>` container and its home volume | `templates/docker`, OpenTofu state |
| Server | A named set of hosts that a template configures | an inventory plus the template's last run |
| Run | One execution of a template: stages, logs, approvals, outcome | runner output, stored by the control plane |
| Schedule | A template run on cron, once at a time, or on a trigger (new base image digest) | the control plane's scheduler |

**Setup** (when something changes):

| Object | What it is | Backed by |
|---|---|---|
| Template | What to run. Kind `workspace`, `server` or `image`; a repository, inventories, variable groups, secret references, a runner tag | a row in the control plane; the code lives in the repository |
| Repository | A git URL plus a pinned ref (commit SHA); roles and profiles come from here | git. Galaxy collections are a new source under the supply-chain policy and `ansible-galaxy` has no hash lockfile, so they are out until a pinning mechanism is chosen (open question 5) |
| Inventory | Hosts to run against. Types: `docker` (the Docker host of a workspace), `static` (INI or YAML), `file` (a path in the repository), `tofu` (rendered from a run's OpenTofu outputs) | 6.0 hand-off for `tofu` |
| Variable group | Named non-secret values, validated against the roles' `meta/argument_specs.yml` before a run | the control plane; passed as an extra-vars file |
| Secret reference | `secret://<provider>/<path>`, never a value | resolved on the runner (section 7) |
| Runner | A machine that executes runs, connecting outbound to the control plane | the signed runner image (T9/T10) |
| Profile | The existing Ansible profiles | `ansible/profiles/` |

**Admin:** Agents (identities, scopes) and Activity (audit log).

## 5. Data model (sketch)

```text
repository   id, url, ref (commit SHA; a tag or branch is resolved to a SHA when saved),
             last_sync, status
inventory    id, name, type (docker|static|file|tofu), source,
             generated_from_run (tofu only), hosts_cache
var_group    id, name, version, values (YAML), schema_ok, schema_errors
secret_ref   id, name, provider, path, last_test_ok          # no value column
template     id, name, kind (workspace|server|image), repository_id,
             playbook | tofu_dir, inventory_ids[], var_group_ids[], secret_ref_ids[],
             runner_tag, signed_revision (security-architecture.md 4.3)
run          id, template_id, requested_by (user|agent), reason, status, stages[],
             approved_by[], started_at, finished_at, commit, plan_digest,
             var_group_versions[], resolved_hosts[]
stage        run_id, kind (tofu_init|tofu_plan|gate|tofu_apply|inventory|
             ansible_check|ansible_apply), status, log_ref, summary
schedule     id, template_id, cron | run_at | trigger, mode (check|apply), enabled
runner       id, name, tags[], version, last_seen, status
agent        id, name, scopes (read|plan|request_apply), owner
event        id, at, actor, action, object, detail                # append-only
```

Run status: `queued → running → waiting_approval → running → success | failed | drift |
rejected | cancelled | uncertain`. A run that loses its runner during a stage without side
effects moves to `failed` after a heartbeat timeout; during a stage that may have side effects
(credentialed plan or check, apply) it becomes `uncertain`, which blocks the next mutating run on
the same target until a human resolves it (ui-roadmap.md 5.3). It never stays `running`.

Storage: Postgres ([ui-roadmap.md](ui-roadmap.md) D3). No workload secret values; login material
(password hashes, encrypted second-factor seeds) is listed in ui-roadmap.md 4.4.

## 6. Run lifecycle (server template)

1. **OpenTofu:** `tofu init`, `tofu plan -out=plan.bin`. The plan file holds variable values in
   plain text: it stays on the runner in a tmpfs, is deleted when the run ends, and the apply runs
   on the same runner. Only its digest and a summary go to the control plane.
2. **Gate 1:** a human approves or rejects the plan. Approval is bound to `plan_digest`; if the
   plan changed, the apply refuses.
3. **OpenTofu apply** with state locking on (never `-lock=false`). State lives in a shared
   backend with locking (for example `pg` or an S3-compatible bucket), so any runner sees the
   same state and two runs cannot apply at once.
4. **Inventory:** OpenTofu outputs render the `tofu` inventory (section 6.0 hand-off), then
   `wait_for_connection`.
5. **Ansible check:** `ansible-playbook --check --diff` (`make host … CHECK=1`).
6. **Gate 2:** a human approves the diff. Approval is bound to the commit, the variable-group
   versions, the secret versions and the resolved host list used for the check; if any differs,
   the apply refuses.
   Gate 2 is not skipped when the check reports no changes, because check mode does not reliably
   predict changes (tasks that depend on earlier ones). There is no auto-apply after a clean
   check (security-architecture.md 7).
7. **Ansible apply**, then a second check that must report `changed=0` (idempotence).

Workspace templates use the same model with the `docker` inventory and usually no gate. Image
templates run `make image`, `make smoke`, `make check` and the scan gates. Publishing from the
control plane is deferred: it needs its own `image-publish` operation and gate, and until then
publishing stays the CI release job (phase 1 T9).

A **drift check** is a run in mode `check`: `tofu plan -refresh-only` plus `ansible-playbook
--check --diff`, ending in `drift` if either reports changes. "Restore" creates an apply run with
the same gates.

## 7. Secrets

- The control plane stores `secret://provider/path` references. The runner resolves them at run
  time, writes them to a 0600 file in a tmpfs, and deletes it when the run ends.
- Providers: `env-file` (today's per-workspace env file) for local workspaces; **Vault or
  OpenBao** (same API for the features used) as the main provider for server and image runs
  from CP2, with per-stage JWT identities, SSH certificates and leased cloud credentials
  ([ui-roadmap.md](ui-roadmap.md) 8); SOPS + age (files in git) and Infisical (MIT outside `ee/`)
  in CP4. Vault is BUSL-licensed: OpenBake calls its API and ships neither; a bundled OpenBao is
  deferred (ui-roadmap.md 8.1). The Bitwarden
  Secrets Manager SDK licence restricts use outside Bitwarden; not supported until that changes.
- Jobs authenticate to the secret provider with a per-stage identity from the signer
  (Vault/OpenBao JWT, [security-architecture.md](security-architecture.md) 4.5) or, for other
  providers, the runner's own identity. The control plane never
  stores or forwards secret values, and they are never in the event log.
- Run logs, the plan summary, the Gate 2 diff and OpenTofu state are **best effort**: they stay
  free of secrets only if roles follow 6.5 (`no_log`, `diff: false`) and OpenTofu values are
  marked `sensitive`. Resource attributes can still land in state, so state is treated as secret.
- A runner can resolve any secret its identity can read, so which template may use which secret
  is enforced twice: the control plane only sends allowed references, and runners are split by
  tag so that a runner's identity only reaches the secrets of the templates routed to it.
- Ansible tasks that handle secrets keep `no_log: true` (`docs/ansible-guidelines.md`). The UI
  says plainly that a role without `no_log` can still print a value; the sentinel test (G6) is the
  check.
- "Test" on a secret reference only checks that the runner can resolve it; it never returns the
  value.

## 8. Runners

- Runners connect outbound to the control plane (long poll or WebSocket); they need no inbound
  port. They do need SSH out to the servers they configure.
- A job sent to a runner contains template, refs and variables, never secret values.
- Runner registration uses a one-time token; the runner keeps its credential in a 0600 file.
  Credentials can be revoked from the UI and rotate on a schedule.
- Runners pull work orders over mutual TLS from the control plane URL they registered with,
  and accept only orders signed by the worker for a signed template revision
  (security-architecture.md 4.3, 4.4); jobs carry the template's commit SHA, and the runner
  checks out that commit itself.
- Runners run the signed runner image (T9/T10, planned) and verify it as `make` will.
- Tags route runs (`amd64`, `hcloud`, `lab`). A runner older than the control plane's minimum
  version is shown as outdated and receives no runs.

## 9. Agents

The control plane is agent-first in the sense that one application service backs the UI, the
bearer-token API and an MCP server, each with its own allowlist of operations: template edits,
template signing and approvals are browser-only and need a passkey (security-architecture.md
4.3, 4.4). It is not agent-first in the sense of agents acting
alone.

**A plan is code execution.** `tofu plan` runs provider code and `external` data sources;
`ansible-playbook --check` runs lookups and any task with `check_mode: false`. Both run on the
runner with the template's secrets resolved: the plan before Gate 1, the check after Gate 1 but
before Gate 2 (security-architecture.md 4.5). So the boundary is not "plan vs
apply" but "who controls what the run executes":

- Only humans change a template's repository ref, inventories, variable groups or secret
  references; the agent API has no endpoint that edits them. Until roles exist
  (CP4), "humans" means the single admin account (ui-roadmap.md D4); from CP2 on, the template
  edit endpoints are UI-session only, and a minimal Template Admin role (phase 1 section 9
  item 5) lands no later than CP4, before agents in CP5.
- Plan and check runs with secrets use only the template's pinned ref.
- Runs on an unreviewed ref (a pull request) go to an isolated runner with **no** secret
  references resolved; providers that need credentials fail, and that is the expected result.
- The approval gates protect apply. They do not protect against code that runs during plan; the
  rules above do.

Scopes:

- Agent identities have scopes: `read`, `plan` (start check or plan runs, within the rules above),
  `request_apply` (start a run that stops at a gate). There is no scope to approve or to edit
  templates.
- A run started by an agent records the agent, its stated reason and the human it acts for. The
  UI marks it.
- Agents never receive secret values. Secret references are visible by name only.
- Repository text (READMEs, role comments, commit messages) is data, not instructions. This is a
  rule for the skills and the system prompt; the control plane cannot enforce it, so the
  protection is the scopes, the pinned refs and the gates above.
- Skills (the SKILL.md format) for OpenTofu, Ansible, security review and operations ship with the
  repo and describe how to use the API and the `make` targets. External MCP servers that can help
  in planning: the Ansible MCP server (`@ansible/ansible-mcp-server`, MIT), the OpenTofu registry
  MCP (read-only), Trivy MCP. Each needs the same pinning and review as any other dependency;
  Trivy MCP comes from Aqua Security, whose GitHub Actions were compromised (CVE-2026-33634, see
  AGENTS.md), so it needs extra scrutiny before use.

## 10. Build vs reuse

| Part | Decision |
|---|---|
| Run Ansible from Python | reuse `ansible-runner` (Apache-2.0) |
| OpenTofu outputs to inventory | reuse the 6.0 `local_file` hand-off; evaluate the `cloud.terraform` inventory plugin (OpenTofu compatibility not verified) |
| Run history and per-task results | build; optionally ARA (GPL-3.0) as a separate, opt-in service |
| Secret providers | reuse SOPS + age and OpenBao clients |
| Scheduler | build (small: cron parsing plus a queue in the same database) |
| API, MCP server, CLI | build, as one Python core shared by the CLI, the HTTP API and the MCP server |
| UI | build, from the prototype |

## 11. Phasing

1. **CP0, Python core:** port `scripts/workspace.sh` to the Python core and CLI with the same
   behaviour and tests (`tests/workspace.sh` keeps passing).
   Architecture and task plan for CP0 and CP1: [web-app.md](web-app.md), revised by
   [ui-roadmap.md](ui-roadmap.md) (Django, Compose stack, UX milestones).
2. **CP1, local UI for workspaces:** a Compose stack started by `make start`, loopback by
   default, one admin account. Workspaces and profiles (UX1 in ui-roadmap.md 10).
3. **CP2, runs and servers:** after T5/T6 ship `make host`. Run model, gates, inventories
   (`static`, `file`, `tofu`), variable groups with argument-spec validation, the local runner,
   Vault and OpenBao as secret provider (ui-roadmap.md 8), and the Merkle audit log with signed
   checkpoints copied off the host (security-architecture.md 10a.2), compliance profiles
   for server templates with OpenSCAP evidence (security/compliance.md C10), and personal
   data export and deletion (C15).
4. **CP3, schedules and drift:** section 9 item 2a moves here. Compliance drift and evidence
   export (security/compliance.md C11, C12).
5. **CP4, further secret providers (SOPS, Infisical), remote runners, team accounts and roles,**
   and the audit log served as C2SP tlog-tiles with witness cosigning (security-architecture.md
   10a.3).
6. **CP5, agents:** API scopes, MCP server, skills.
7. **Accounts:** one admin with a second factor from CP1; team accounts and roles in CP4
   ([ui-roadmap.md](ui-roadmap.md) D4).

## 12. Open questions

1. Do teammates on one shared host see each other's workspaces? Authentication is settled in
   ui-roadmap.md 7.2; the visibility rules are part of team mode (7.4 there).
2. Should drift on a server open a GitHub issue (as in section 9 item 2a), a UI notification, or
   both?
3. Is approval by the same person who requested the run allowed for a solo user, and how is that
   shown?
4. Which inventory plugin renders the `tofu` inventory: our `local_file` output or
   `cloud.terraform`?
5. If Galaxy collections are allowed, how are they pinned (vendored into the repository with a
   checksum, or a mirror)?
6. Where does OpenTofu state live for server templates, and who can read it?
