# Compliance

How OpenBake helps the organisations that use it meet the frameworks they are audited against.
Status as of 2026-12-23: proposal. It covers the control plane in
[ui-roadmap.md](../design/ui-roadmap.md) and
[security-architecture.md](../design/security-architecture.md), and the images under
[supply-chain-policy.md](supply-chain-policy.md).

## 1. Position

Compliance is meant to be one of OpenBake's strengths, not an afterthought. An auditor should be
able to check every claim below from evidence that OpenBake produces itself, in standard formats
that the auditor's tools already read.

OpenBake holds no certification, and none of these frameworks certifies an open-source tool:
a SOC 2 report is a CPA firm's examination of an organisation's controls, ISO/IEC 27001
certifies an organisation's information security management system for a stated scope,
FedRAMP authorises a cloud service offering, and HHS recognises no HIPAA certification at all.
OpenBake does three things:
- designs its controls against NIST SP 800-53 Rev. 5, the common reference of published
  crosswalks (section 5), and says where coverage is partial;
- produces evidence for each control, signed where section 2 says so;
- provisions servers to recognised hardening baselines and records the scan results (C10).

Using OpenBake does not make an organisation compliant; it supplies evidence for some controls
in its area, and section 6 lists what stays with the operator.

**Rules for this document:**
- **Every row has a status.** *Planned*: a task in the plan, nothing built. *Implemented*: built,
  with its check named. *Verified*: its check passes in CI on the current release, with
  versioned evidence. *Partly implemented*: the status says which part is built and which is
  planned; each part is treated by its own status. Only verified rows (or verified parts) may
  be presented as claims, for example on the trust page (C13), and only those need evidence;
  other rows are shown with their status. A row with no task, check or artefact is not written
  here.
- **Standards, not our own formats.** Where a standard exists (SPDX, in-toto, SLSA, XCCDF/ARF,
  OSCAL, C2SP), OpenBake uses it.
- **Kept current.** A change that weakens a mapped control updates this document in the same
  pull request (AGENTS.md).

## 2. Must have

Each item has a task, a check and a status (section 1). The phases are those of
[control-plane.md](../design/control-plane.md) §11, and the tasks are in ui-roadmap.md §12 or
phase 1 (T9).

| ID | Requirement | Standard | Phase | Task | Evidence | Check | Status |
|---|---|---|---|---|---|---|---|
| C1 | Control mapping to NIST SP 800-53 Rev. 5 (section 5), kept true | NIST SP 800-53 Rev. 5 | CP1 | R13 | this document | review; each row names its test | planned |
| C2 | SBOM for every published image, including the stack's server and runner images | SPDX (BuildKit `--sbom=true`) | CP1 | T9, extended to the stack images | SBOM attestation for each platform's image manifest | `make test-published` verifies, for every platform, the attestation's signature, the subject digest and the release identity (phase 1 6.6), and fails on a missing or changed predicate | planned |
| C3 | Build provenance for every published image | target: SLSA Build L2 (BuildKit `--provenance=mode=max` on GitHub-hosted runners, signed with keyless cosign); claimed only once `make test-published` shows the provenance was generated and signed by the hosted builder | CP1 | T9 | provenance attestation for each platform's image manifest | as C2, plus the builder ID; negative tests with an unsigned and a re-signed predicate | planned |
| C4 | Vulnerability handling: private reporting, acknowledgement within 3 working days, advisories, OpenVEX for accepted findings | EU CRA Annex I part II; OSPS Baseline VM controls | CP1 | R13 (OpenVEX: v0.2 in supply-chain-policy.md) | `SECURITY.md`, GitHub advisories, OpenVEX files next to the SBOM | review | partly implemented: `SECURITY.md` (private reporting, 3-working-day acknowledgement) covers the images today; control-plane scope added 2026-12-23; OpenVEX planned |
| C5 | Project security self-assessment published | OpenSSF OSPS Baseline Level 1 (version 2026-08-28) | CP1 | R13 | `docs/security/osps-baseline.md`, one row per control: met, not met, why | review at each release | planned |
| C6 | Repository security score measured | OpenSSF Scorecard | CP1 | R13 | weekly score as a CI artefact | `make scorecard` in `weekly.yml`; a drop opens an issue | planned |
| C7 | The stack's own container settings checked | CIS Docker Benchmark v1.9.0 (Docker 29.x), container and Compose sections | CP1 | R13 | report, exceptions listed with reasons | `make stack-cis` in `make stack-test`; fails on an unlisted finding | planned |
| C8 | Expected state of the stack signed and verifiable from outside the host | in-toto Statement v1 in DSSE | CP1 | R12 | signed manifest in the operator's git repository | `make stack-verify` (security-architecture.md 10a.1) | planned |
| C9 | Tamper-evident audit log, with checkpoints kept off the host | RFC 6962; C2SP tlog-checkpoint and signed-note | CP2 | CP2 plan | log, checkpoints and their off-host copy | `make audit-verify` (security-architecture.md 10a.2) | planned |
| C10 | **Compliance profiles for server templates.** A template can declare a profile: CIS Level 1 or 2 server, or DISA STIG, for Ubuntu 24.04 or RHEL 9 and 10. The run applies a vendored, commit-pinned hardening role (Ansible Lockdown, or the ComplianceAsCode playbook for that profile) through the normal gates, then runs an OpenSCAP scan on the target | CIS Benchmarks; DISA STIG; XCCDF 1.2 and ARF results | CP2 | CP2 plan | the ARF result, signed in the stage's completion record and linked from the run | a test host reaches the profile's pass threshold in `make executor-test` | planned |
| C11 | **Compliance drift.** Scheduled drift checks also re-run the profile's OpenSCAP scan, without changing anything, and report new failures | same as C10 | CP3 | CP3 plan | a dated ARF result per check | UX3 acceptance (a changed setting is reported) | planned |
| C12 | **Evidence export.** `openbake evidence export --from --to` writes one bundle: audit-log extract with checkpoints and inclusion proofs, signed manifests, approvals, SBOM and provenance references, scan results | in-toto attestations; the formats above | CP3 | CP3 plan | the bundle | a verifier in `make app-test` checks a bundle offline | planned |
| C13 | **Trust page.** A static page generated from this document and the evidence: each verified row with its check, planned rows marked planned, the OSPS self-assessment, the latest Scorecard result, SBOM, provenance and signatures per release, `SECURITY.md` and advisories. Data flows: OpenBake is self-hosted and the project operates no service that receives users' data; the page lists every outbound connection OpenBake makes (image pulls, git, Vault, notification targets) and who configures it. GitHub and GHCR distribute releases | OpenSSF Scorecard, OSPS Baseline; links to SPDX and SLSA evidence | CP1 | R14 | the generated page, published to GitHub Pages after approval | `make trust-page` fails on a verified row without a passing check or artefact; `make stack-test` checks that an idle stack opens no outbound connection | planned |
| C14 | **Compliance kit for customers' audits.** Mapping tables from OpenBake's controls (section 5) to the frameworks its users are audited against, with the evidence each one produces and what stays with the customer | AICPA Trust Services Criteria (SOC 2), ISO/IEC 27001:2022 Annex A, HIPAA Security Rule §164.308–316 (technical safeguards §164.312), GDPR Art. 25 and 32 | CP1 | R14 | `docs/security/kit/` | review; each row names a section 5 control, so a change to section 5 shows up in the kit | planned |
| C15 | **Personal data handling** (pseudonymisation, GDPR Art. 4(5), Recital 26). Audit events and logs carry a random actor ID, never a name or email, and logged fields are allowlisted per event kind. Deleting the actor mapping makes events harder to link to a person; it is not anonymisation, because object references, workspace names and timing can still identify someone, above all with one admin. CP2 adds an inventory of every copy (accounts, pending setup, sessions, backups), retention settings, access and export of one person's data, deletion with stated exceptions (records the operator must keep), and what happens when an older backup is restored. The operator is the controller and keeps the record of processing (Art. 30); OpenBake supplies the inventory | GDPR Art. 4(5), 5(1)(c) and (e), 15, 17, 20, 25; Recital 26 | actor IDs and field allowlists CP1 (S4); the rest CP2 | S4; CP2 plan (S25) | data inventory in `docs/security/kit/`; the export file | `make app-test`: no name or email in audit events or log chunks; CP2: after deletion, `make audit-verify` still passes and a restored older backup is re-processed by the deletion log | planned |

**CP1 cost:** R13 is 2 days (C1, C4–C7) and R14 is 2 days (C13, C14), on top of R12 (C8).
C2 and C3 are already part of T9. The slices are in
[implementation-plan.md](../design/implementation-plan.md) (S13–S15).

## 3. Nice to have (later)

| Option | Standard | Why later |
|---|---|---|
| **FIPS profile:** ES256 instead of Ed25519 for every signature, images with the OpenSSL 3 FIPS provider, Vault Enterprise with "FIPS Inside" builds (FIPS 140-3, 1.19.4 and later), hosts in RHEL FIPS mode | FIPS 140-3: only modules on NIST's validated list, used in their approved operating mode, on every cryptographic path (signing, TLS, database, Vault) | CP4. The design already allows ES256. OpenBao has no FIPS validation, so organisations that need FIPS must use Vault Enterprise |
| OSCAL component definition for OpenBake, published with each release (generated with Compliance Trestle) | NIST OSCAL | CP4, once section 5 is stable; organisations can import it straight into their system security plan |
| SLSA Build L3: builds in an isolated reusable workflow, with provenance the build steps cannot forge | SLSA v1.1 (L3: isolated builds, unforgeable provenance) | after T9 is stable |
| OSPS Baseline Level 2, then Level 3 | OpenSSF | Level 2 needs at least two maintainers |
| OpenSSF Best Practices badge | OpenSSF | low cost once C5 is done |
| Policy as code between plan and gate (for example "no public buckets") | OPA or Conftest | security-architecture.md 10; plan JSON may hold sensitive values, so it runs inside the job |
| Mapping to the DISA STIG for the Ansible automation controller, as a reference for organisations that must use STIG products | DISA STIG | that STIG applies to Red Hat AAP, not to OpenBake; useful only as a checklist |
| Witnessed public transparency log | C2SP tlog-tiles, tlog-witness | CP3/CP4 (security-architecture.md 10a.3) |
| TPM host attestation | Keylime, TPM 2.0 | optional; it needs Linux with a TPM, which conflicts with "Docker is the only prerequisite" |
| **Company certifications and reports** (a SOC 2 Type 1 or 2 report, ISO/IEC 27001:2022 certification, a third-party HIPAA assessment, which is not a certification) and a hosted trust centre (Vanta, Drata or SafeBase) | AICPA TSC; ISO/IEC 27001:2022 | only if an organisation hosts OpenBake or sells support. These reports, assessments and certifications concern that organisation, not the tool (section 1); the kit (C14) is its starting evidence |

## 4. What the dependencies provide

| Dependency | What it holds | What the operator chooses |
|---|---|---|
| HashiCorp Vault | SOC 2 Type II and ISO 27001 (HashiCorp/IBM); Vault Enterprise 1.19.4 and later conformant with FIPS 140-3 in its FIPS builds; HCP Vault Dedicated PCI DSS 4.0.1 | Vault Community, Vault Enterprise or HCP Vault; FIPS needs Enterprise |
| OpenBao | none (community project, MPL-2.0) | fine where no certified secret store is required |
| Red Hat Ansible Automation Platform | not used. Its automation controller has a DISA STIG; FIPS comes from RHEL | — |
| Ansible Lockdown, ComplianceAsCode | community-maintained CIS and STIG content; no guaranteed update time | which profile, which version (pinned commit) |
| Docker Engine | CIS Docker Benchmark v1.9.0 covers it | rootless mode on Linux (recommended in ui-roadmap.md 5.1) |

## 5. Control mapping (NIST SP 800-53 Rev. 5)

Only controls that OpenBake implements or supports are listed. "Phase" is when the control
becomes true.

| Control | OpenBake mechanism | Where | Proof | Phase |
|---|---|---|---|---|
| AC-2 Account management | one admin account, then team roles; no public signup | ui-roadmap.md 7.2, 7.4 | `make security-test` | CP1; roles CP4 |
| AC-3 Access enforcement | executors and the signer enforce signed orders and approvals, not web | security-architecture.md 4.4, 4.5 | `make executor-test` | CP1; CP2 |
| AC-5 Separation of duties | **partial.** Components are separated (keys, roles, networks). Human duties are not separated until CP4: with one admin, the requester can approve their own run. A second approver for production templates is a CP4 option; the operator names incompatible duties | security-architecture.md 2, 4.3; ui-roadmap.md 7.5 | refusal cases in `make security-test` | components CP1–CP2; human duties CP4 |
| AC-6 Least privilege | one AppRole per agent deployment under a templated policy that reads only that deployment's `kv/agents/agent-<state-id>`, with single-use 10-minute secret IDs; the deploy driver's admin token creates roles and writes secrets but cannot write policies, read values, create tokens or attach another policy (`make stack-test`). **Partial:** it can issue a login for any deployment, so its holder can read every agent's secrets; web is not on the OpenBao network; per-service database roles; the executor calls named functions only; web calls functions and reads named views; it uses Django's and allauth's tables directly for login, sessions, MFA and the cache, and OpenBake's own `pending_setup`, `actor` and `api_token` tables directly; `setup_code` only through `issue_setup_code()` and `check_setup_code()`; the worker uses functions, its views and the queue schema; per-stage, per-operation Vault roles | security-architecture.md 4.5, 5; implementation-plan.md 4 | denied-statement tests per role in `make app-test` | CP1 (web in S0); CP2 |
| AU-2, AU-3 Event logging and content | **partial.** Security events with references, never values; actors as random IDs (C15). Each event kind records what happened, when, the component (source), the target (location) and the outcome; `make app-test` checks those fields per kind. Which events the organisation must log is the operator's choice | security-architecture.md 10a.2 | secrets sentinel test; `make app-test` checks each event kind's source, target, time and outcome fields (S4) | CP1; CP2 |
| AU-9 (2) Store on a separate system | checkpoints and entries copied off the host | security-architecture.md 10a.2 | `make audit-verify` from outside the host | CP2 |
| AU-9 (3) Cryptographic protection of audit information | Merkle log with signed checkpoints | security-architecture.md 10a.2 | `make audit-verify` | CP2 |
| AU-10 Non-repudiation | approvals are WebAuthn assertions signed by the approver's passkey | security-architecture.md 4.4 | offline verification in `make executor-test` | CP2 |
| CM-2 Baseline configuration | signed expected-state manifest; signed template revisions | security-architecture.md 4.3, 10a.1 | `make stack-verify` | CP1; CP2 |
| CM-3 Configuration change control | two gates; no auto-apply; approvals bound to inputs | control-plane.md 6 | UX2 acceptance | CP2 |
| CM-6 Configuration settings | compliance profiles with OpenSCAP results | C10 | `make executor-test` | CP2 |
| CM-7 Least functionality | hardened containers (read-only root, dropped capabilities, no new privileges), including OpenBao and each agent deployment; agents also run as a numeric non-root UID with memory, CPU and PID limits, no swap, no published ports and a network of their own, checked by the security checklist C01–C16 after every apply | ui-roadmap.md 4.2, 5.1; agent deployment design 5 | `make stack-cis`; `make stack-test`; `make test-agent` | CP1; D1–D2 |
| IA-2 (1), (2) Multi-factor authentication | second factor required for every login (CP1); passkeys for approvals (CP2) | ui-roadmap.md 7.2 | `make security-test` | CP1; approvals CP2 |
| IA-5 Authenticator management | Argon2 hashes, encrypted TOTP seeds, recovery through the terminal only | ui-roadmap.md 4.4, 4.5 | `make security-test` | CP1 |
| IR-6 Incident reporting | **partial:** vulnerabilities in OpenBake are reported privately and published as advisories. Reporting the organisation's own incidents is the operator's (section 6) | SECURITY.md | review | CP1 |
| RA-5 Vulnerability monitoring | Trivy and OSV on every PR, nightly rescan, weekly rebuild | supply-chain-policy.md 4 | CI gates | in place; rescan v0.2 |
| SA-11 Developer testing | the `make ci` gates | AGENTS.md | CI | in place |
| SC-8 Transmission confidentiality | TLS in shared and team modes; local HTTP mode documented as a residual risk | ui-roadmap.md 7.1 | `make security-test` | CP1 |
| SC-12, SC-13 Key management and cryptography | key inventory, one key per purpose, Ed25519 or ES256; FIPS profile later | ui-roadmap.md 4.4; security-architecture.md 2 | `make stack-test` | CP1; FIPS later |
| SC-28 Protection of information at rest | **partial.** Server-run secrets only in Vault (CP2); encrypted stack backups (age). Agent deployments keep their keys in the bundled OpenBao (D3), whose storage is encrypted with a key the stack unseals itself: the single unseal key sits in the `baokeys` volume on the same host, so this protects a copied `baodata` volume or backup, **not** a compromised host or Docker daemon (an external Vault with a cloud or HSM seal does). Not covered: workspace env files are plaintext on the host (mode 0600), the rendered agent secrets directory is plaintext on the Docker host while the agent runs (D4), and OpenTofu state holds what providers write | security-architecture.md 2 (I5); ui-roadmap.md 4.6, 8.4; agent deployment design 4 | secrets sentinel test; backup test; `make stack-test` (OpenBao section) | CP1; CP2; D3 |
| SI-7 Software integrity | image digests and signatures verified before use; manifest comparison | phase 1 6.8; security-architecture.md 10a.1 | `make test-published`, `make stack-verify` | CP1 |
| SR-3, SR-4 Supply chain controls and provenance; SR-11 **partial** | pins, gates, SBOM, provenance, cosign. SR-11's counterfeit reporting covers only what OpenBake publishes (SECURITY.md) | supply-chain-policy.md | CI gates; `make test-published` | CP1 (T9) |

## 6. What the operator still owns

OpenBake does not cover:
- the host's own hardening and patching;
- the Vault deployment and its audit device (the bundled OpenBao has no audit device enabled; an operator who needs one enables it or uses their own Vault);
- the identity provider (CP4);
- off-host storage for backups and checkpoints;
- physical security, staff and training;
- the organisation's incident response.

The C10 profiles are for targets. Running one against the stack's own host gives that run
control of the host, which is T1 (security-architecture.md 1); it is not offered by default and
needs an explicit operator decision.

## 7. Sources

Checked on 2026-12-23:
- NIST SP 800-53 Rev. 5 and SP 800-218 (SSDF) at nist.gov;
- slsa.dev, spec v1.1;
- OpenSSF OSPS Baseline, version 2026-08-28 (baseline.openssf.org);
- CIS Docker Benchmark v1.9.0 (CIS update of November 2026);
- HashiCorp's Vault compliance page and FIPS documentation (developer.hashicorp.com/vault/docs/enterprise/fips);
- Red Hat AAP 2.5 hardening guide, and the DISA automation controller STIG (ncp.nist.gov);
- Ansible Lockdown (github.com/ansible-lockdown) and ComplianceAsCode (github.com/ComplianceAsCode/content);
- NIST OSCAL component definition model (pages.nist.gov/OSCAL).

EU Cyber Resilience Act: OpenBake is a non-commercial open-source project, so it is at most an
open-source software steward (supply-chain-policy.md 1); whether that role applies depends on
the Commission's criteria for stewards
(digital-strategy.ec.europa.eu/en/policies/cra-open-source). Reporting obligations apply to
manufacturers from 11 September 2026 and to stewards from 11 December 2027, according to the
Commission's reporting page (digital-strategy.ec.europa.eu/en/policies/cra-reporting; cited by
the round 9 review, not re-read by us). An organisation that places a product
including OpenBake on the EU market may be its manufacturer, depending on its role. C2, C4 and
C12 are the inputs we can give such an organisation; whether they suffice is for it to assess.
