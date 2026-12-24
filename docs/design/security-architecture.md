# Security architecture: boundaries, least privilege, zero trust

*2026-12-23. Status: proposal, revision 6 (after five independent reviews, section 11). Applies to
the control plane in [ui-roadmap.md](ui-roadmap.md) and [control-plane.md](control-plane.md).
Where this note and those differ, this note wins.*

## 1. Goal and the promise we make

Every component has **one responsibility and only the privileges that responsibility needs**.
No component trusts another because of where it runs or which network it is on. Enforcement
points check signatures, digests and state themselves instead of taking the caller's word. The
model follows NIST SP 800-207: decisions are separate from enforcement, access is per request and
per stage, and network location grants no trust.

A small, named **trusted set** cannot be checked by anything else in a single-host stack. We
name it instead of pretending it away (owner decision, 2026-12-23). The promise:

> **Outside the trusted set, compromising any one component is not enough to obtain
> credentials that a human has not authorised:** credentials that can write to a server need a
> matching passkey approval or a signed template revision that allows them, and no component
> reads a workload secret it was not already handling. A job that has been given credentials is
> trusted to use them as authorised; the target's own permissions limit what it can do with them
> (section 7). A deceived approver is the other remaining path.

| Trusted set | Why it cannot be checked | How it is kept small |
|---|---|---|
| **T1. The stack host's Docker daemon, its administrator and its executor**, including the privileged job kinds `workspace` and `image-build`; also the daemon behind an `ssh://` workspace endpoint and its administrator, which the executor and `workspace` jobs reach over SSH | it controls every container on that daemon, the signer's and web's included | only our CLI runs in privileged jobs; rootless daemon under a dedicated user on Linux; nothing else on that host |
| **T2. The server-job daemon, its administrator and its executor** | it can read the memory and tmpfs of its jobs and controls future jobs | jobs hold credentials only for an active stage; a separate daemon from T1 where the platform allows (4.6) |
| **T3. The signer** | it is the identity Vault trusts | one job, no Docker, no egress, a few hundred lines; issuance audit; key rotation; optional HSM or KMS |
| **T4. The operator's tools and terminal**: `keygen`, `migrate`, root approver enrolment, provider pinning, recovery, backup and restore | they create, pin and restore every key and trust root | run only through `make` and `docker compose exec` by the person who owns the host |
| **T5. The checkpoint signer** (CP2) | it signs the audit log's checkpoints; whoever controls T1 can use its key | signs only a checkpoint that extends its durable head; its own key, role and volume; checkpoints are copied off the host and verified there against an externally pinned head (10a.2) |

Not used: SPIRE and a service mesh (section 10).

## 2. Invariants

| # | Rule |
|---|---|
| I1 | Outside the trusted set, no component holds more than one of: human sessions, Docker access, the identity signing key, workload secret values |
| I2 | Records that carry authority (template revisions, approver list, work orders, approvals, launch records) are signed by their author's own key and carry the installation, the recovery epoch, a nonce and an expiry. Other database rows (requests, snapshots, events) are advisory: no enforcement point acts on them alone. No shared symmetric secrets between components |
| I3 | Enforcement points verify the signed chain and their own observations (image digest, plan digest) before acting |
| I4 | The executor and the signer accept no connections from other services. The one exception is the signer's job-facing endpoint (4.5) |
| I5 | Workload secrets go from Vault/OpenBao to the job that uses them, and nowhere else. The control plane never fetches them. In CP1 the workspace password is shown only by the CLI (`make password`) |
| I6 | One key, one purpose, one holder; asymmetric (Ed25519 or ECDSA P-256) wherever a second party verifies |
| I7 | Fail closed: an unknown caller, claim, kind, image, mount, epoch or state means refuse |
| I8 | One secure path for every mode. Local HTTP mode trusts other listeners on the same machine and says so (ui-roadmap.md 7.1); there is no other relaxed mode |

## 3. Components and their single responsibility

| Component | Responsibility | Holds | Never holds |
|---|---|---|---|
| **edge** (Caddy, shared mode) | TLS termination | its certificate | database access |
| **web** | human login, sessions, pages; records requests; relays signatures made by passkeys | session key, MFA encryption key, `web_app` database role | Docker, any signing key, secret values |
| **worker** (orchestrator) | run state, queue, schedules; signs work orders | work-order key, `orchestrator` role | Docker, the identity key, secrets, sessions, egress |
| **executor** (one per daemon, 4.6) | starts and stops job containers that match a valid work order; publishes snapshots | Docker access to its own daemon only, launch-record key, `executor_<daemon>` role (functions only) | the identity key, secrets, sessions, any inbound listener |
| **signer** (T3, CP2) | mints per-stage identity tokens | identity key, `signer` role (views and one function) | Docker, secrets, sessions, egress |
| **notifier** (CP3) | sends email and webhooks to operator-configured destinations | channel credentials, `notifier` role | Docker, other components' keys |
| **postgres** | stores records and the queue | data | the ability to forge signed records |
| **job container** | one stage of one run | that stage's short-lived credentials | the database, other jobs, Docker (server jobs) |
| **Vault / OpenBao** (external) | stores secrets and decides who may read them | secrets, policies | anything of OpenBake's |

## 4. How the parts talk

### 4.1 Channels and networks

- **Postgres is the only channel between services.** Each service has its own login role.
  Records with authority are signed (I2), so whoever can write the database still cannot forge
  them.
- **Networks per pair:** `db-web`, `db-orch`, `db-exec`, `db-signer`, `db-notifier`, plus
  `db-migrate` for the one-shot jobs. Postgres joins all of them; each client joins only its
  own. All are `internal: true`. `edge` is published; egress networks exist only for Caddy
  (ACME), the notifier, the executor when an `ssh://` endpoint is set (to that SSH host and
  port only), and jobs.
- **Jobs** each get their own network. The route to the signer is the CP2 design task in 4.6.
- One host needs no mutual TLS between services. It is added when components span hosts (CP4).

### 4.2 Trust roots pinned outside the database

At setup (T4), the key inventory on the `keys` volume pins:
- the public keys of the worker, every executor and the signer;
- the installation ID and the **recovery epoch**: 128 random bits, new on every restore, never
  reused;
- **provider settings**: Vault/OpenBao address, CA certificate, JWT auth mount, audience, the
  mapping from stage operation to Vault role, and the list of secrets-engine mounts dedicated to
  this installation (`openbake-<installation>-aws/`, `openbake-<installation>-ssh/` and so on), set with `openbake-admin vault set` (T4), never
  from the UI or the database. The executor passes them to jobs from this file, and jobs refuse
  any other endpoint.

**Root approver enrolment** (T4), required before any approval is possible. Web, the
database and Caddy are not in the path:
1. `openbake-admin enroll-root` starts a one-shot container from the admin image and prints a
   one-time 128-bit capability, shown only in the terminal. The container serves an enrolment
   page for 10 minutes on a separate port, under the installation's WebAuthn RP ID. RP IDs are
   domains and ignore ports, so the RP ID is the same as the UI's.
   - Local mode: `http://openbake.localhost:<port>`, bound to loopback.
   - Shared mode: WebAuthn needs HTTPS on the RP ID's domain. The tool terminates TLS itself
     with the installation's certificate (read from `caddy-data`, T4) on
     `https://<OPENBAKE_HOSTNAME>:<port>`, bound to loopback. The operator reaches it through
     `ssh -L <port>:127.0.0.1:<port>` with the hostname mapped to `127.0.0.1` on their machine
     for that session; the tool prints both steps.
2. The page asks for the capability, then the operator registers a passkey. The tool itself
   creates the challenge and verifies the attestation and the response.
3. The terminal shows the credential ID, public-key fingerprint, authenticator model (AAGUID)
   and the time, and waits for the operator to confirm. Only then is the credential written to
   the pinned file. A caller without the capability cannot register, and a wrong registration
   is caught at the confirmation.

Replacing a lost root passkey is the same ceremony with `--replace`, and generates a new
recovery epoch (section 8). A TOTP-only installation has no root approver, so its approvals and
credentialed runs stay disabled.

Executors and the signer read these from files, never from the database. Each verifier also has
its own writable state volume (`executor-state`, `signer-state`, part of T1–T3) with the IDs of
consumed work orders, approvals, check grants and bootstraps. A row restored or replayed in
Postgres is therefore still refused. A verifier whose state volume is missing or empty while
the inventory says the installation is set up refuses to start; `openbake-admin
reset-verifier` (T4) recreates it and generates a new recovery epoch.

### 4.3 Template revisions and approvers

- **Template revision.** A template's inputs and the current recovery epoch form one canonical
  document:
  - repository and pinned commit;
  - inventory sources;
  - the **contents** (not only the version labels) of its variable groups;
  - secret reference paths and versions;
  - the target policy;
  - whether unattended credentialed checks (scheduled drift checks) are allowed;
  - the argument spec for survey answers (types, allowed values, ranges).

  A Template admin's passkey signs its digest. Plans, checks and applies run **only** for a
  signed revision, so a compromised web or database cannot point a template at other code.
  Survey answers given at run time must match the signed argument spec; the executor checks
  them before the plan job starts. The plan therefore runs only with inputs the revision allows,
  and only with plan credentials. Gate 1 then binds the exact answers. Runs on an unreviewed ref (a pull request) never get credentials. They
  run only as credential-free sandbox jobs under the revision's signed sandbox policy.
- **Approver list.** A signed list of approver credentials: ID, public key, scope (templates
  and gates), version, previous-version hash and epoch. A change is proposed in the UI and
  signed by an existing approver, chained back to the root approver. An approver can grant only
  scopes it holds. A change takes effect only when the operator runs `openbake-admin approvers
  apply` (T4). The tool verifies the chain and writes the new head (version and hash) to the
  pinned file. Verifiers accept only the list matching the pinned head, so a database writer
  can neither roll the list back nor withhold a revocation. `openbake-admin revoke-approver`
  removes an approver at once, without a signature.

### 4.4 Work orders and approvals

**Work order (worker → executor).** One versioned envelope:
- installation, recovery epoch;
- run, execution, attempt, stage, kind;
- template revision digest, target, assigned executor, image digest;
- for a resume, the approval;
- nonce, and separate deadlines for claiming and for the stage.

The worker signs it. The executor claims it with a function that locks the row, checks it is
unclaimed and records the claim in one short transaction. It verifies the signature and the
epoch, then acts. A lost reply is resolved by re-reading the claim, never by claiming again.

**Approval (human → executor and signer).** The approver's passkey signs a WebAuthn assertion
over a challenge. The challenge contains fresh random bytes from the server, plus a digest of:
- installation, epoch, run, execution, attempt, gate;
- template revision digest;
- for Gate 1, the plan digest **as reported by the executor** (signed in its launch record),
  the survey answers and the variable contents;
- for Gate 2, the checked inputs (commit, variable-group versions, host list, secret versions)
  and the check result digest;
- expiry.

Each verifier checks the whole assertion offline:
- the original `clientDataJSON` and authenticator data;
- the expected origin and RP ID from its own config;
- user presence and user verification;
- that the credential is in the approver list matching the pinned head, with a scope covering
  this template and gate;
- that the challenge matches an outstanding challenge record.

Each verifier consumes the approval once, in its own state volume. A login assertion never
counts as an approval. Synced passkeys may not have a useful signature counter, so replay
protection relies on single-use challenges.

- There is no fallback approval key. If a platform cannot use passkeys (R0 checks this), its
  users can log in with TOTP but cannot approve.
- The approve page shows the digest and a summary. `openbake approve --show <run>` reads the
  signed launch record and template revision, verifies them with the pinned keys, and prints the
  digest from the CLI as an independent check.

### 4.5 Launch records and identity tokens

- When the executor starts a job, it writes a launch record and signs it:
  - the work order;
  - the container ID;
  - its own observations: image digest, and later the plan digest;
  - the SHA-256 of a one-time bootstrap secret.

  The job's fixed entrypoint waits until the executor has committed the record. The executor then
  delivers the bootstrap secret into the job's tmpfs.
- The job presents the bootstrap to the signer. The bootstrap proves "launched by this
  executor", which is in the trusted set for its daemon (T1, T2). It does not prove more.
- The signer checks the chain before it mints anything. The chain is:
  - the launch record and the work order inside it;
  - the epoch;
  - the signed template revision;
  - the run state;
  - for an apply stage, the approval.

  It then consumes the bootstrap for that stage with a conditional update, and only then mints.
- On resume, the executor issues a new bootstrap for the new stage.
- When a stage ends, the executor signs a **completion record**, keyed by execution, stage
  and attempt: installation, epoch, run, revision digest, the approval ID the stage ran under,
  exit status, the digest of the job's result file (5.6 in ui-roadmap.md), and for `tofu-apply`
  the digest of the inventory rendered from its outputs.
- **Which credentials need what.**
  - `tofu-plan`: a signed revision and survey answers that match its spec.
  - `tofu-apply`, `ansible-apply`: a matching Gate 1 or Gate 2 approval.
  - `ansible-check` after an apply: a **check grant**, the signed completion record of a
    successful `tofu-apply` under a consumed Gate 1 approval. The worker reads it through a
    restricted function and puts it in the check's work order. The check uses exactly the
    inventory digest in that record. The signer consumes the grant by its key (the apply's
    execution, stage and attempt), not by the order's nonce, in one conditional update. One
    apply therefore allows one check, however many orders a worker writes. A test sends two
    different orders for one apply and expects the second refused.
  - `ansible-check` for a scheduled drift check: a signed revision that allows unattended
    checks. No approval is involved.
  - `metadata-test`: an operator-pinned provider only (4.2).

  The check's Vault policy allows reading its secrets and `update` on one SSH signing path,
  `ssh/sign/<template>-check`, whose role permits only the check principal and a short TTL.
  That certificate can usually change the target, because Ansible check mode cannot stop every
  task. The grant or
  the revision's signature is the human authorisation for that.
- **Token:** EdDSA or ES256, issuer fixed, audience fixed by the operator (not by templates),
  lifetime 5 minutes, plus an `epoch` claim. The signer refuses to issue after the stage
  deadline. The JWT is only for the login; what the job then holds has its own lifetime (8). `sub` is an application-specific string:
  `openbake:<installation>:template:<id>@<revision>:run:<id>:stage:<op>:attempt:<n>`, where `op`
  is one of `tofu-plan`, `tofu-apply`, `ansible-check`, `ansible-apply` or `metadata-test`
  (the Test button, with its own role that can read metadata only). The structured claims
  (`template`, `revision`, `stage`, `executor`, `epoch`) are also present.
- **Vault roles** use exact structured `bound_claims`, or `bound_claims_type=glob` on `sub`.
  There are separate roles per `op`, a fixed `bound_audiences`, allowed algorithms, key IDs and
  `token_ttl` and `token_max_ttl` at most the longest stage (for example 60 minutes), and
  `bound_claims` requiring the current `epoch`. Because TTLs are durations, not deadlines, a
  token can outlive its stage by up to that maximum; the run page shows this.
- The job logs in to Vault itself. Its entrypoint masks the exact values it fetched from
  everything it prints, like GitHub Actions does.

What this does not stop: a compromised signer (T3) can mint any token its Vault roles allow.
That is why it is in the trusted set, is kept tiny, and why Vault roles are narrow per `op`.

### 4.6 Daemons per platform

| Platform | Workspace jobs (T1) | Server jobs (T2) |
|---|---|---|
| Linux | the stack's rootless daemon | a second rootless daemon under another dedicated user, with its own executor (recommended), or the same daemon in single-daemon mode (T1 and T2 merge) |
| Docker Desktop, Colima, OrbStack | the VM's daemon | **single-daemon mode only:** the same VM. T1 and T2 merge, and the UI says so on every server run |
| Remote workspace endpoint (`ssh://`) | `workspace` jobs run on the stack's daemon, like the CLI, and drive the remote daemon over SSH (the SSH exception: the executor holds one more endpoint, and the remote daemon is in T1) | — |
| Runner host (CP4) | — | the runner's daemon and executor; mutual TLS to the stack |

Each executor has its own launch key, database role, allowed kinds and daemon socket. Neither
can reach the other's socket. The route from a second daemon's jobs to the signer needs a
listener the job network can reach, and only it: TLS with a pinned certificate on a dedicated
address. It is a CP2 design and spike item, tested for wrong-job, late, duplicate and
cross-job access.

### 4.7 Live workspace state

Pages read a status snapshot that the executor publishes:
- state, ports, image, endpoint;
- the container's immutable ID;
- a sequence number, the time of observation, and a partial-scan flag.

It refreshes after every job, every 10 seconds and on a `refresh` order. The page shows
"unknown" when the last refresh failed, and "stale" after 30 seconds. Destructive orders carry
the container ID and the resource generation the user saw (it changes only when the workspace
changes, not on every refresh). Under the workspace lock, the executor re-reads the real state
and refuses a mismatch, for example when a name has been reused. In CP1, workspace actions are
not passkey-signed: the worker is allowed to order them, so a compromised worker can stop or
delete local workspaces. That is a workspace, not a server, and is listed in section 6. Docker, `.state/` and the env files stay the
source of truth.

## 5. Database roles

Roles: `bootstrap` (initdb only), a non-login `owner` of the schema, and one login role per
service. Privileged functions are `SECURITY DEFINER`, owned by a restricted role, with
schema-qualified objects, `search_path` set with `pg_temp` last, and `EXECUTE` revoked from
`PUBLIC` in the same migration. Tests check that every role is denied direct table access it
should not have.

| Role | Can | Cannot |
|---|---|---|
| `migrate` (one-shot) | run migrations as `owner` | run in a long-running service |
| `web_app` | read runs, log chunks index, snapshots, templates, its own audit view; insert requests, challenges, passkey assertions, template-revision proposals, audit events; manage accounts, sessions and the cache table | change run state; update or delete audit events; read work orders or launch records |
| `orchestrator` | read requests, assertions, revisions and job events; `read_completion_record()` for its own runs; write run state, work orders, schedules, log chunk index, the outbox | manage accounts; read sessions or MFA data |
| `executor_<daemon>` | functions: `claim_work_order()` (returns the signed envelope and the evidence bundle it needs: approval, outstanding challenge, revision, signed approver list), `write_launch_record()`, `write_completion_record()`, `write_snapshot()`, `append_job_events()` | read any table directly |
| `signer` | views of launch records, completion records, revisions, the signed approver lists, outstanding challenges, approvals and run state; `consume_bootstrap_and_record_issuance()` | everything else |
| `notifier` | read and mark the outbox | everything else |

`NOTIFY` is only a wake-up: channel names carry no identifiers, and listeners re-read.

## 6. What a compromise gives an attacker

| Component | Gains | Does not gain |
|---|---|---|
| edge | sessions in transit; can alter pages (like web) | approvals without a passkey |
| web | acts as logged-in users: request plans, workspace actions; can show a misleading approve page | a signed template revision or approval without a passkey; secret values; Docker |
| worker | signs orders for allowed kinds, including stopping or deleting local workspaces | applies (no approval), credentials for unsigned revisions, secrets, Docker |
| postgres or any database writer | all metadata; can delete or reorder advisory rows | valid signatures; replay of consumed authority or rollback of the approver list, epoch or provider settings (pinned in files and verifier state) |
| notifier | its channel credentials | everything else |
| a job | its own stage's credentials, and whatever the target lets them do | other runs, the database, Docker (server jobs), a different Vault endpoint |
| **T1** stack daemon | root-equivalent on its host; local workspaces; the stack's services | — (trusted) |
| **T2** server-job daemon | credentials of jobs running at that moment | — (trusted) |
| **T3** signer | any token its Vault roles allow | Docker; secrets it does not fetch itself |
| **T4** operator tools | every key | — (trusted) |

## 7. Residual risks

- **A deceived approver.** A compromised web or edge shows one change and asks to sign another.
  The passkey cannot display the challenge. Mitigations: the CLI check in 4.4, short approval
  windows, and later a separate approval client.
- **Authorised jobs use their credentials.** A plan runs provider code; Ansible check mode
  can run tasks that ignore it; an approved apply can do more than the approved diff, within the
  target's permissions. The promise in section 1 covers who gets credentials, not what an
  authorised job does with them. Mitigations:
  - credentialed runs only for signed revisions;
  - the check gate rules in 4.5;
  - least-privilege target principals in the template's target policy;
  - a lost check counts as `uncertain`;
  - no clean-check auto-apply.

  Enforcing allowed operations at the target itself (for example restricted sudo rules per
  principal) is a later option.
- **Same container for plan and apply.** The container is trusted for its own lifetime. It
  holds no credentials while it waits, and the approval window is 24 hours or less.
- **Job output.** Reviewed job code is trusted not to leak on purpose. Accidents are handled
  by:
  - masking of fetched values;
  - an allowlist of event fields applied before anything is persisted;
  - Gate 2 diffs only from our callback, with tasks marked `diff: false` or `no_log` hidden.

  Free-text diffs can still contain sensitive data if a role marks nothing, so the guarantee
  holds only for roles that follow docs/ansible-guidelines.md. The secrets sentinel test checks
  those paths; it is not proof against a malicious job.
- **Local HTTP mode.** Other listeners on the same machine can receive the session cookie if
  reached through the UI's hostname (ui-roadmap.md 7.1).

## 8. Restore and the recovery epoch

A restore (T4):
1. stops every service, including the signer, notifier and all executors;
2. verifies the backup manifest's signature (backup key, T4), installation, schema and versions;
3. generates a new random recovery epoch in the key inventory (never a counter that a second
   restore of the same archive could repeat);
4. **fences old jobs:** each executor starts first in fence mode. Every job container
   carries labels for installation, epoch, execution, stage and attempt (ui-roadmap.md 5.1).
   For containers of this installation:
   - epoch label different from the new epoch: stop it and mark its execution `uncertain`;
   - labels missing or unreadable, but the container claims this installation: stop it,
     record it as quarantined, and keep the stack in maintenance until the operator resolves
     it.

   Containers of other installations are not touched. Fencing takes precedence over the
   no-automatic-stop rule of reconciling (ui-roadmap.md 5.4), which applies only after a
   restore is complete;
5. **blocks old logins:** prints the Vault role change that requires the new `epoch` claim.
   `openbake-admin vault verify` confirms it is applied. From then on a JWT minted before the
   restore is refused, even if it is still within its 5 minutes;
6. **ends old grants**, by type:

   | Grant | Ended by | Longest wait if not revoked |
   |---|---|---|
   | Vault tokens from the installation's own JWT auth mount (`auth/openbake-<installation>/`), and dynamic leases from its dedicated secrets-engine mounts (pinned list, 4.2) | `sys/leases/revoke-prefix` with `sync=true` on each whole mount path, which Vault treats as a literal prefix (needs a sudo policy the operator holds); then `sys/leases/lookup` on each must list none. A mount missing from the pinned list, or any error, stops the restore | none |
   | AWS STS and other non-revocable cloud credentials | waiting | the engine's configured maximum (`max_sts_ttl` or equivalent) |
   | SSH certificates | a key revocation list on targets, if the host template installs one; otherwise waiting | the SSH role's `max_ttl` |

   The tool prints the latest expiry from the configured maxima. Services stay in maintenance
   until then; there is no override. Templates should therefore keep non-revocable lifetimes
   short;
7. **re-authorises:** the root approver (pinned, T4) signs a new approver-list version for the
   new epoch, applied with `openbake-admin approvers apply`, and a Template admin with scope for
   each template re-signs its revision. Templates not re-signed stay disabled.

Each step must succeed before the next starts, and the stack leaves maintenance only after
all seven.

Every signed record from an older epoch is refused: orders, approvals, launch records,
completion records, bootstraps, revisions, approver lists, and tokens (by their epoch claim).
Missed schedules and pending outbox messages are dropped. Running containers are reconciled
(ui-roadmap.md 5.4). The restore operator and the backup private key are part of T4.

## 9. Competitors

Checked at the commits and documentation pages listed in the research notes of 2026-12-23. These
are summaries; configuration matters.

| Product | Useful pattern | Weak point in the default or documented setup |
|---|---|---|
| **AWX + Receptor** | only control nodes need the database; work-submission tokens expire after a configurable time (1 minute in the operator's template); container-group job pods do not mount a service-account token; optional per-job OIDC for Vault in recent source | web and task mount the same `SECRET_KEY`, so either can decrypt stored credential fields; Vault lookups usually run in the control plane |
| **Semaphore UI** | separate runner processes polling outbound; one-time registration tokens stored hashed; an environment allowlist for local child processes; an optional per-task JWT with JWKS | the built-in executor runs tasks as server subprocesses; runner tokens are stored as plain values; runners receive decrypted keys in their job payload; isolated executors are paid |
| **Terrakube** | scoped, short-lived internal tokens minted by the API; unknown subjects refused; plan or apply phase as a claim; a one-use "zero-secret executor" mode | the legacy default shares one symmetric secret between components; the API logs in to Vault for the job; the Vault address can come from workspace settings |
| **Coder** | external provisioners with organisation- and tag-scoped keys | built-in provisioners run on the control-plane host; Terraform state is stored in the database; its own guide warns that a malicious database write can lead to owner takeover |
| **HCP Terraform** | per-phase workload identity tokens; separate Vault roles for plan and apply can be configured; polling agents; policy checks before apply | hosted control plane (Terraform Enterprise is the separate self-hosted product) |
| **Spacelift** | worker pools generate their own private key and CSR; run state encrypted to the pool; OIDC `read` scope until a tracked run is approved, then `write`; workloads can log in to Vault themselves | the relying party must enforce the scopes; available hosted or self-hosted |
| **Atlantis** | webhook secrets, repository allowlists, policy checks | the server environment may hold both VCS and infrastructure authority; pull requests can run code during automatic plans unless that is turned off |

What we combine:
- from AWX, signed short-lived work orders (OpenBake's executors are restricted to database
  functions; AWX execution nodes have no database access at all);
- from HCP Terraform, Spacelift and Terrakube, per-stage identities and Vault roles;
- from Spacelift, the job logging in to Vault itself;
- from HCP agents, Spacelift and Semaphore runners, outbound-only executors.

We add two things beyond that:
- passkey-signed template revisions and approvals, with trust roots pinned outside the database;
- separate daemons for workspace jobs and server jobs where the platform allows.

## 10. Later options and what we do not use

| Option | Status |
|---|---|
| Policy as code (OPA or Conftest) between plan and gate, as a credential-free job kind | later; plan JSON can hold sensitive values, so it stays in the job's tmpfs |
| Signer key in an HSM or KMS | later |
| A separate approval client that shows the challenge independently of web | later, removes the residual risk in section 7 |
| A check in front of Vault that verifies approvals itself | later; extra infrastructure (owner chose the trusted-set model) |
| A fresh container for each apply, consuming a sealed plan | later |
| Mutual TLS and SPIFFE IDs | CP4, when components span hosts |
| SPIRE on one host | not used: a CA, a datastore and an agent; Unix or systemd attestors avoid Docker access, but it is still more than six workloads on one host need |
| The control plane fetching secrets for jobs | not used (I5) |
| One shared HMAC between services | not used (I2, I6) |
| Password reveal in the browser | not in CP1; the CLI shows it. A later design needs intent bound to the recipient key and a trusted client |

## 10a. Tamper evidence

Signatures (section 4) stop forged authority. This section is about **noticing** changes: a
configuration that no longer matches what was approved, or history that was rewritten. It uses
existing standards so that other organisations can verify OpenBake with their own tools.

**What detection can prove.** Whoever controls T1 controls Docker's answers, the mounted files
and any verifier container on that daemon. SSH authenticates the connection, not the answers.
So:
- a check on the stack host proves nothing against T1;
- a check from independent compute (CI, the operator's laptop, a second machine) proves that
  **the values the host reports** agree with the approved baseline. It does not prove the host
  is intact; that needs independent evidence (section 10, TPM attestation);
- only history already anchored outside the host is protected. An event that was never logged,
  or a false report made at the time, is not detected.

### 10a.1 Expected-state manifest (CP1)

- **Subjects:** image digests of every stack service and of the runner; hashes of the Compose
  files and Caddyfile; the pinned public keys; the root approver's fingerprint; the
  approver-list head; the recovery epoch; provider settings and Vault role definitions (CP2);
  the digest of each signed template revision (CP2). Each subject has a fixed name from the
  predicate version's list. Non-file values (keys, settings, epoch) are encoded as RFC 8785
  canonical JSON, and their subject digest is the SHA-256 of those bytes.
- **Format:** an [in-toto Statement v1](https://github.com/in-toto/attestation/blob/main/spec/v1/statement.md)
  with predicate type `https://github.com/rkholoniuk/openbake/predicates/stack-manifest/v1`,
  in a [DSSE](https://github.com/in-toto/attestation/blob/main/spec/v1/envelope.md) envelope
  with payload type `application/vnd.in-toto+json`. The predicate carries the installation ID,
  a manifest version that only increases, and the time. cosign and in-toto tools verify the
  signature; the policy below is OpenBake's.
- **Signing key:** a dedicated manifest key held **outside T1**, on the operator's machine or a
  hardware key, used by `openbake-admin manifest sign` there. The approved baseline lives in a
  git repository the operator controls, with protected history.
- **Observation:** `openbake-admin manifest observe` on the host writes an unsigned
  observed-state document with the same subjects. Outside verifiers fetch it through an SSH key
  restricted with a forced command to that one command, never through general Docker access.
  Provider settings and Vault roles are read from Vault directly with the verifier's own
  read-only token, or reported as "cannot verify".
- **`make stack-verify`** runs on independent compute. It checks the signature with the pinned
  manifest key; the installation ID; that the manifest version is not older than the last one it
  accepted; and that the subject sets are equal (a missing, extra or renamed subject fails).
  Then it compares the digests. Exit codes: 0 agrees, 1 differs (listing subjects), 2 cannot
  verify. In shared mode a scheduled CI job runs it. Tests cover renamed, missing, extra and
  stale subjects, not only bad signatures.

### 10a.2 Audit log (CP2)

- **Entries:** security events (logins, approvals, revisions, approver-list changes, orders,
  launch and completion records, issuances, restores, manifest changes), with references only,
  never values. People appear as random actor IDs, never names or emails; the mapping from
  actor ID to account is an ordinary table outside the log. Deleting a mapping makes that
  person's entries harder to link to them without breaking the tree. It is pseudonymisation,
  not erasure: references and timing in entries can still identify someone
  (security/compliance.md C15).
- **Leaf format, frozen in CP2:** versioned RFC 8785 canonical JSON, at most 16 KiB, stored as
  the length-prefixed entry bundles of [C2SP tlog-tiles](https://c2sp.org/tlog-tiles), so a
  later move to served tiles needs no conversion.
- **Pipeline:**
  - services append through an `append_audit_event()` function of their own database role;
  - the **checkpoint signer** (T5, its own role, key and `checkpoint-state` volume) reads new
    entries in order under one advisory lock, extends the tree with
    [RFC 6962](https://www.rfc-editor.org/rfc/rfc6962#section-2.1) hashing, and signs a
    [C2SP tlog-checkpoint](https://c2sp.org/tlog-checkpoint) as a
    [signed note](https://c2sp.org/signed-note) only if it extends its durable head;
  - it pushes the checkpoint and new entries over its own egress network to one off-host
    target: an append-only git remote with protected history, or object storage with
    write-once retention (S3 Object Lock).
- **Correctness:** our Python Merkle code is cross-checked in `make app-test` against a pinned
  independent implementation (`transparency-dev/merkle`, run in a container) for roots,
  inclusion proofs and consistency proofs.
- **`make audit-verify`** runs on independent compute. It pins the installation, the log
  origin, the checkpoint signer's full verification key and the last accepted size and root.
  It requires a consistency proof from that head to the new checkpoint and inclusion of every
  new entry, then advances its pinned head. It fails if the newest exported checkpoint is older
  than the export interval allows (default 1 hour), so a stopped export is noticed.
- **Restore:** the log resumes from the externally pinned head. If the restored log is behind
  it, T4 appends a signed discontinuity entry naming the lost range; the verifier accepts it only
  with consistency to the pinned head.
- **What T1 can still do:** use T5's key to sign new checkpoints. It cannot rewrite anchored
  history without the outside verifier seeing an inconsistency. Showing different histories to
  different verifiers (a split view) is caught once witnesses exist (10a.3).

### 10a.3 Public verification and witnesses (CP3/CP4)

- **Serving:** tiles in the [C2SP tlog-tiles](https://c2sp.org/tlog-tiles) layout, from our
  own code or [Trillian Tessera](https://github.com/transparency-dev/tessera) (v1, the library
  behind Sigstore's Rekor v2). Tessera is a Go library, so it needs a small Go application and
  a storage backend; a migration test re-serves an existing log and checks its old checkpoints.
- **Witnesses:** checkpoints are cosigned under [C2SP tlog-witness](https://c2sp.org/tlog-witness)
  and [tlog-cosignature](https://c2sp.org/tlog-cosignature), after the log origin is enrolled
  with each witness. Verifiers pin each witness's distinct key and verify every cosignature.
  With `n` witnesses of which at most `f` may be dishonest, the quorum `q` must satisfy
  `2q − n ≥ f + 1`, so any two quorums share an honest witness: for example 3 of 4 tolerates one
  dishonest witness (2 of 3 does not).
- **Privacy:** entry tiles stay private, served only to authorised verifiers. Only checkpoints
  and approved commitments may be public. Rekor v2 entries include a signature and a public key
  or certificate as well as the digest, so an operator must see what is disclosed before
  opting in. Nothing about servers or users goes to a public log.
- **Images:** published images keep cosign signatures in Sigstore (phase 1 6.8).
- **Host integrity:** TPM-based attestation (Keylime) remains an optional later item for Linux
  hosts with a TPM. It is not required, because it conflicts with "Docker is the only
  prerequisite".

### 10a.4 Not used

- journald Forward Secure Sealing: Linux only, with past forgery flaws
  ([IACR 2023/867](https://ia.cr/2023/867)).
- immudb: another stateful service with its own trust model.
- pgaudit alone: records events, but whoever controls the host can edit them.

## 11. Review

Revision 1 was reviewed by Codex (GPT-6.3-Astra) on 2026-12-23. It found 8 high, 8 medium and 3
low issues, and corrected several competitor details. The owner chose the trusted-set model over
a strict "no single point" model.

Round 7 checked revision 5 and the new section 10a: 10 of 13 fixed, 3 partly fixed, 3 new high
and 5 medium problems. Revision 6 changes:
- revocation per whole dedicated mount, with a pinned mount list (4.2, 8);
- an explicit statement of what detection proves against T1; verifiers on independent compute,
  a manifest key outside T1, a forced-command observation export (10a);
- audit continuity from an externally pinned head, consistency and inclusion checks, export
  freshness and restore discontinuity entries (10a.2);
- results committed at every stage boundary (ui-roadmap.md 5.6);
- the manifest policy: payload type, canonical encoding, fixed subject names and completeness;
- a CP2 log pipeline with a frozen leaf format and cross-checks against an independent
  implementation;
- a witness quorum rule with a stated fault budget, and privacy limits for public logs.

Round 6 checked revision 4: 12 of 18 fixed, 6 partly fixed, and 4 new high and 3 medium
problems. Revision 5 changes:
- enrolment needs a terminal-only capability and a final terminal confirmation, with a
  shared-mode HTTPS route that keeps the RP ID (4.2);
- the check grant is the signed apply completion record, consumed once by its own key (4.5);
- completion records keyed by stage, with a separate result file (4.5, ui-roadmap.md 5.6);
- the check role may sign SSH keys on one restricted path (4.5);
- fencing by epoch inequality with full job labels, and precedence over reconciling (8);
- revocation on dedicated per-installation Vault prefixes, verified, with no override (8);
- `ssh://` endpoints follow the CLI: jobs run on the stack's daemon and drive the remote one
  (4.1, 4.6).

Round 5 checked revision 3: 3 fixed, 10 partly fixed, 1 not fixed, plus 4 new inconsistencies.
Revision 4 changes:
- root enrolment through a one-shot T4 page with web out of the path (4.2);
- the approver-list head pinned by T4, and verifiers that fail closed without their state (4.2,
  4.3);
- survey answers checked against a signed argument spec before the plan (4.3);
- a single-use check grant built from the Gate 1 approval and a signed completion record (4.5);
- restore that fences old jobs, blocks old logins, ends each grant type by its own rule, and
  re-authorises from the pinned root (8);
- roles that can read what they verify (5), and fixes in ui-roadmap.md and control-plane.md
  (executors per endpoint, mounts, setup, cookie residual, logs, provider setup, tests).

Revision 2 was reviewed again in round 4: 4 fixed, 13 partly fixed, 2 not fixed. The main
point was that the section 1 promise was too broad for authorised jobs. Revision 3 changes:
- narrows the promise to credential issuance (section 1, 4.5, 7);
- adds root approver enrolment confirmed in the terminal (4.2);
- moves consumed authority and the approver-list head into verifier state outside Postgres
  (4.2);
- pins provider settings through T4 (4.2);
- binds variable contents and survey answers (4.3, 4.4);
- adds the epoch claim enforced by Vault and a new random epoch per restore (4.5, 8);
- defines worker power over workspaces (4.7, 6);
- narrows the log guarantee (7);
- adds a metadata-only Test operation (4.5);
- keeps pull-request runs credential-free (4.3).

Revision 2 addresses the round 3 findings as follows:
- the trusted set: section 1
- template revisions and the approver list: 4.2, 4.3
- the work-order and approval envelope: 4.4
- launch and bootstrap: 4.5
- daemons per platform: 4.6
- snapshots: 4.7
- database roles and functions: 5
- the residual risks, honestly stated: 7
- restore with the recovery epoch: 8
- corrected competitor facts: 9
- password reveal moved to the CLI for CP1: I5
