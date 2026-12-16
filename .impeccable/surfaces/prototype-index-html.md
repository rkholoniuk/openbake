---
version: 1
slug: "prototype-index-html"
primary_target: "prototype/index.html"
related_targets: []
---

# Surface: OpenBake workspace manager (prototype)

Scope: clickable static prototype of the local OpenBake UI. Mode: Operate.
Audience/job: developers on a small team sharing a Docker host; create a workspace from a repo, template or profile, list theirs and teammates', start/stop/delete, connect (browser IDE first, terminal command second, password), clone, save as template, see live provisioning (OpenTofu apply + Ansible-built image + repo clone).
Constraints: secrets never shown or entered; every action shows its make/CLI equivalent; clear "what survives" language; mock data labeled synthetic.
Competitor pains answered: stuck/opaque states, hidden logs, data loss surprises, git auth failures, drift, port conflicts, disk invisibility.
Unresolved: auth beyond loopback on a shared host; whether "clone with data" ever ships (prototype offers settings-only clone).

## Direction contract

THESIS: Every workspace is a numbered frame on one contact sheet; the only expressive mark is a red grease-pencil circle on what needs you. Refuses the white-canvas, purple-accent card grid of DevPod/Docker Desktop.
OWN-WORLD: black film-rebate rail with sprocket edges and amber edge-code numerals (frame IDs, counts); warm-neutral white sheet #f6f6f2; ink #121212; amber #f2a900 for in-progress; pencil red #d7261e only for attention/selection; fix green #2f7d4f for healthy. Archivo / Archivo Narrow, JetBrains Mono only for code, IDs, sizes, timings.
STORY: The visitor sees at once which workspaces run, which need attention and why, gets into one in one click, and creates or reuses one without knowing OpenTofu; destructive steps state what survives.
FIRST VIEWPORT: 232px black rail left (brand, nav with edge-code counts, host health at the foot); sheet right: title + New workspace (primary) and From template; tabs Yours/Team; table of frames with frame number, name+path, profile+digest, state, step-timing bar, row actions with Open IDE primary; failing row circled in pencil with a plain fix line.
FORM: assigned direction, position 7 of my grounded list; seed:5a073965d24a449b. Signature move: grease-pencil circle marks the one row/field that needs attention; raises: step bars sized to exact duration (labanotation), rows restyle in place (split-flap), one strict cell grid (Crouwel).
FINISH: unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
