# Product

<!-- impeccable:product-schema 1 -->

## Platform

web

## Stack

Prototype: static HTML/CSS/JS with mock data, no build step (user choice). The real app will be a
local web UI served by a Python API (core + CLI + HTTP API, replacing `scripts/workspace.sh`) and
run in a container through `make`, so Docker stays the only prerequisite.

## Users

A small team of developers sharing one Docker host (a server or a beefy machine), each creating and
using their own dev workspaces; a solo developer on a laptop is the degenerate case of the same
setup. They are technical (comfortable in a terminal) but do not want to write OpenTofu or Ansible
to get a working environment. The job: get a ready-to-code workspace for a repo in minutes, get
into it (terminal or browser IDE), and stop or throw it away without fear of losing work.

## Product Purpose

OpenBake turns Ansible-built workspace images and an OpenTofu template into workspaces anyone on
the team can create, start, stop, delete, clone and reuse from a UI, with the same result as the
`make up/stop/down/ls/shell/password` commands. Success: a new teammate opens the UI, picks a
profile and a repo, and is typing code in the workspace without reading the README.

## Positioning

Unlike Docker Desktop or Rancher Desktop it manages workspaces, not the container engine; unlike
hosted Codespaces/Gitpod it runs on hardware the team already owns; unlike Coder it needs no
server install and no Terraform authoring. The UI is a thin, honest front for real, pinned,
reviewable OpenTofu and Ansible: the same state the CLI uses, never a second source of truth.

## Operating Context

- Workspace = one container (`ws-<name>`) plus a persistent home volume that survives stop, image
  upgrades and recreation; deleted only on an explicit delete.
- Profiles (images, built from Ansible roles): `minimal`, `devbox` (code-server on port 13337),
  `data`, `agent`. Images are pinned and scanned.
- Optional repo: cloned into `~/workspace/<repo-name>`; an existing checkout is never reset.
- Access: terminal via `docker exec` (`make shell NAME=…`), browser IDE via code-server on a
  loopback port, a generated password per workspace. Ports bind to 127.0.0.1 by default.
- Secrets (git tokens, API keys) live only in a per-workspace env file on the host; they never go
  through the UI, OpenTofu state, logs or labels.
- Docker hosts: local or remote over `ssh://`.
- Terminal and UI must stay interchangeable: anything created in one shows up in the other.

## Capabilities and Constraints

- Lifecycle: create (`up`), start, stop, delete (`down`, confirmed), list, connect, password.
- Clone a workspace: new name, same settings; files are not copied.
- Save as template: a settings recipe (profile, image, repo, folder, ports/bind, non-secret env
  keys); never includes home-volume data or secrets.
- Long operations (image pull, clone, apply) take seconds to minutes and must show progress.
- Proposed next scope (docs/design/control-plane.md): servers configured with the same roles
  (`make host`), every change as a run with plan, human approval gates and apply; inventories
  (Docker host, static, file, OpenTofu outputs), variable groups, secret references, schedules
  (drift checks), runners and agents that can plan but never approve.
- Two workspaces of a profile with published ports currently collide on the host port (issue #3).
- Open: whether teammates see each other's workspaces on a shared host, and any auth beyond
  loopback access.

## Brand Commitments

Name: OpenBake. No logo or brand assets exist yet.

## Evidence on Hand

No customers, testimonials, metrics or screenshots of OpenBake exist; do not fabricate any.
Reference screenshots of DevPod Desktop supplied by the user as a competitor reference only.

## Product Principles

1. Show what will happen before it happens (plan before apply), and what is happening while it does.
2. Work is never lost by accident: say plainly what survives stop, rebuild and delete.
3. One source of truth: the UI and the CLI read and write the same state.
4. Secrets never cross the UI. One exception: the generated workspace password is shown on
   explicit request, as `make password` prints it.
5. Defaults get a teammate to a working workspace; advanced options stay out of the way until asked.
