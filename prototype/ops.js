/* OpenBake UI prototype: servers, runs, schedules and the setup objects
   (templates, repositories, inventories, variables, secrets, runners, agents).
   Loaded after app.js; reuses its helpers (ic, esc, S, V, toast, copy, ring). */
"use strict";

Object.assign(P, {
  clock: "M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM12 7v5l3 3",
  vars: "M7 4c-2 0-3 1-3 3v2l-1 3 1 3v2c0 2 1 3 3 3M17 4c2 0 3 1 3 3v2l1 3-1 3v2c0 2-1 3-3 3M9 9l6 6M15 9l-6 6",
  lock: "M6 11h12v10H6zM8 11V7a4 4 0 0 1 8 0v4",
  list: "M8 6h12M8 12h12M8 18h12M4 6h.01M4 12h.01M4 18h.01",
  cpu: "M7 7h10v10H7zM10 3v4M14 3v4M10 17v4M14 17v4M3 10h4M3 14h4M17 10h4M17 14h4",
  bot: "M5 9h14v10H5zM12 5v4M9 14h.01M15 14h.01M12 3a1 1 0 1 0 0 2 1 1 0 0 0 0-2z",
  gate: "M5 4v16M19 4v16M5 9h14M5 15h14",
});

/* ---------- data (synthetic) ---------- */
S.templates.forEach((t) => (t.kind = "workspace"));
S.templates.push(
  { kind: "server", name: "staging-web", desc: "Hetzner VMs from tofu/hcloud-vm, then hardened-server and site.yml on them.", repo: "github.com/acme/infra", tofu: "tofu/hcloud-vm", playbook: "site.yml", profile: "hardened-server", inv: "staging", vars: "staging", secrets: ["hcloud-token", "ops-ssh-key"], runner: "local", by: "jonas", uses: 14 },
  { kind: "server", name: "build-hosts", desc: "Existing build servers: hardened-server profile only, no OpenTofu.", repo: "github.com/acme/openbake", tofu: null, playbook: "ansible/apply.yml", profile: "hardened-server", inv: "build-hosts", vars: "build-hosts", secrets: ["ops-ssh-key"], runner: "local", by: "you", uses: 22 },
  { kind: "image", name: "all-images", desc: "Build, smoke-test, scan and sign the four workspace images.", repo: "github.com/acme/openbake", profile: "minimal, devbox, data, agent", runner: "build-01", by: "you", uses: 31 },
);

S.repos = [
  { name: "openbake", url: "github.com/acme/openbake", branch: "main", commit: "c93a94e", msg: "Add OpenTofu workspace lifecycle", synced: "12 min ago", roles: 13, playbooks: 1, modules: 1, profiles: 6, req: "4 collections, all pinned", key: "deploy-key", used: ["acme-api", "forecast-notebook", "build-hosts", "all-images"] },
  { name: "infra", url: "github.com/acme/infra", branch: "main", commit: "8d1f02a", msg: "staging: allow 443 from the load balancer", synced: "1 h ago", roles: 3, playbooks: 2, modules: 2, profiles: 1, req: "2 collections, all pinned", key: "deploy-key", used: ["staging-web"] },
  { name: "lab", url: "github.com/acme/lab", branch: "main", commit: "—", msg: "", synced: "failed", roles: 0, playbooks: 3, modules: 0, profiles: 0, req: "", key: "deploy-key", used: [], err: "requirements.yml: community.general has no version. Pin it (for example 10.2.0) and push." },
];

S.inventories = [
  { name: "build-hosts", type: "static", fmt: "YAML, typed here", key: "ops-ssh-key", used: ["build-hosts"], hosts: [["build-01", "10.0.0.5", "builders"], ["build-02", "10.0.0.6", "builders"]],
    text: "all:\n  children:\n    builders:\n      hosts:\n        build-01: { ansible_host: 10.0.0.5 }\n        build-02: { ansible_host: 10.0.0.6 }" },
  { name: "staging", type: "tofu", fmt: "Outputs of staging-web, rendered after every apply", from: "run 141", key: "ops-ssh-key", used: ["staging-web"], hosts: [["web-1", "10.0.1.11", "web"], ["web-2", "10.0.1.12", "web"], ["db-1", "10.0.1.21", "db"]],
    text: "# generated from `tofu output -json` of staging-web (run 141), do not edit\noutput \"hosts\" = {\n  web = [\"10.0.1.11\", \"10.0.1.12\"]\n  db  = [\"10.0.1.21\"]\n}" },
  { name: "lab", type: "file", fmt: "inventories/lab/hosts.ini in repository lab", key: "ops-ssh-key", used: [], hosts: [], err: "Repository lab failed to sync, so this file can't be read." },
];

S.vargroups = [
  { name: "dev-defaults", used: ["acme-api", "forecast-notebook"], vars: [["ws_timezone", "extra var · str", "Europe/Berlin", "base"], ["LOG_LEVEL", "env", "debug", ""]] },
  { name: "staging", used: ["staging-web"], vars: [["vm_count", "TF_VAR · number", "3", "tofu/hcloud-vm"], ["firewall_allow", "extra var · list of {port, from}", "[{port: 443}, {port: 22, from: 10.0.0.0/8}]", "firewall"], ["auto_updates_reboot", "extra var · bool", "true", "auto_updates"], ["hcloud_token", "secret", "hcloud-token", ""]] },
  { name: "build-hosts", used: ["build-hosts"], vars: [["firewall_allow", "extra var · list of {port, from}", "[{port: 22, from: 10.0.0.0/8}]", "firewall"]], draft: ["firewall_allow", '[{port: "x"}]', "firewall_allow[0].port must be an int (argument_specs of role firewall)"] },
];

S.secretProviders = [
  { name: "env-file", desc: "One env file per workspace, on the Docker host", where: "~/.config/ws/<host>/<name>.env", ok: true },
  { name: "sops", desc: "age-encrypted files in a repository", where: "infra: secrets/*.enc.yaml · age key on runner local", ok: true },
  { name: "openbao", desc: "OpenBao at https://bao.lan:8200", where: "runners log in with their own AppRole", ok: true },
  { name: "infisical", desc: "Not connected", where: "—", ok: false },
];
S.secretRefs = [
  { name: "github-token", ref: "secret://env-file/GH_TOKEN", why: "Clone private repositories", used: ["agent-sandbox", "api-server"], last: "11:58 · runner local · missing in agent-sandbox's env file", bad: true },
  { name: "deploy-key", ref: "secret://openbao/ssh/deploy-key", why: "Read repositories over SSH", used: ["openbake", "infra", "lab"], last: "12:01 · runner local · ok" },
  { name: "ops-ssh-key", ref: "secret://openbao/ssh/ops", why: "SSH into servers as ops", used: ["build-hosts", "staging", "lab"], last: "02:30 · runner local · ok" },
  { name: "hcloud-token", ref: "secret://sops/infra/secrets/staging.enc.yaml#hcloud_token", why: "Hetzner API for OpenTofu", used: ["staging-web"], last: "11:41 · runner local · ok" },
];

S.runners = [
  { name: "local", where: "this machine · openbake-runner container", ver: "0.3.0", digest: "sha256:7a0c19d4…e2", seen: "2 s ago", jobs: 1, tags: ["docker", "local"], reach: ["env-file", "sops", "openbao"], ok: true },
  { name: "build-01", where: "build-01.lan · systemd service", ver: "0.3.0", digest: "sha256:7a0c19d4…e2", seen: "4 s ago", jobs: 0, tags: ["amd64", "big-disk"], reach: ["openbao"], ok: true },
  { name: "build-02", where: "build-02.lan · systemd service", ver: "0.2.4", digest: "sha256:19ee03b1…7c", seen: "3 days ago", jobs: 0, tags: ["amd64"], reach: ["openbao"], ok: false },
];

S.schedules = [
  { id: "s1", name: "Drift check · staging", tpl: "staging-web", when: "0 2 * * *", human: "Every night at 02:00", mode: "check only", last: "02:00 · no drift", on: true },
  { id: "s2", name: "Drift check · build hosts", tpl: "build-hosts", when: "30 2 * * *", human: "Every night at 02:30", mode: "check only", last: "02:30 · 1 change on build-02", run: "147", attn: true, on: true },
  { id: "s3", name: "Rebuild images when the base changes", tpl: "all-images", when: "on new digest", human: "When ubuntu:24.04 gets a new digest", mode: "build, smoke, scan", last: "Dec 12 · 4 images rebuilt", run: "144", on: true },
  { id: "s4", name: "Stop idle workspaces", tpl: "workspaces", when: "*/15 * * * *", human: "Every 15 min, stops after 8 h idle", mode: "stop, home kept", last: "never ran", on: false },
];

S.agents = [
  { name: "claude-code", who: "you · laptop", scopes: ["read", "plan", "request apply"], last: "11:40 · requested run 148", exp: "Jan 13" },
  { name: "ci-bot", who: "GitHub Actions on acme/infra", scopes: ["read", "plan"], last: "Dec 12 · plan on pull request 88 (isolated runner, no secrets)", exp: "Mar 1" },
];

S.servers = [
  { name: "staging", tpl: "staging-web", inv: "staging", profile: "hardened-server", runner: "local" },
  { name: "build-hosts", tpl: "build-hosts", inv: "build-hosts", profile: "hardened-server", runner: "local" },
];

/* runs: steps grouped by tool; a gate step waits for a person */
const st = (g, k, label, d, detail, s = d, state = "done") => ({ g, k, label, d, detail, s, st: state });
const serverSteps = (n) => [
  st("OpenTofu", "init", "Init", 3, "providers from the lock file, state in the runner's backend"),
  st("OpenTofu", "plan", "Plan", 6, `+1 to add <code>hcloud_server.web[2]</code>, 0 to change, 0 to destroy`),
  st("OpenTofu", "gate1", "Approve plan", 0, "", 0, "gate"),
  st("OpenTofu", "apply", "Apply", 34, "<code>hcloud_server.web[2]</code> created, 10.0.1.13"),
  st("Inventory", "inv", "Render inventory", 1, `staging: ${n} hosts → ${n + 1} hosts, groups web and db`),
  st("Ansible", "check", "Check", 12, "<code>--check --diff</code>: web-3 41 changes, web-1 web-2 db-1 none"),
  st("Ansible", "gate2", "Approve changes", 0, "", 0, "gate"),
  st("Ansible", "apply2", "Apply hardened-server, then site.yml", 58, "web-3: ok=88 changed=41"),
  st("Ansible", "again", "Run again", 14, "second run: changed=0 on every host"),
];
S.runs = [
  { id: "148", tpl: "staging-web", target: "staging", kind: "server", who: "claude-code", via: "agent, for you", ask: "Add a third web node for Friday's load test.", started: "11:41", status: "waiting",
    steps: serverSteps(3).map((x, i) => (i < 2 ? x : { ...x, s: 0, st: i === 2 ? "gate" : "wait" })) },
  { id: "147", tpl: "build-hosts", target: "build-hosts", kind: "check", who: "schedule", via: "nightly drift check", started: "02:30", status: "drift",
    steps: [st("Ansible", "check", "Check hardened-server", 11, "<code>--check --diff</code>: build-01 0 changes, <b>build-02 1 change</b>")],
    diff: "--- build-02: /etc/ssh/sshd_config (on the server)\n+++ build-02: /etc/ssh/sshd_config (hardened-server role)\n@@ line 58 @@\n-PasswordAuthentication yes\n+PasswordAuthentication no" },
  { id: "146", tpl: "staging-web", target: "staging", kind: "check", who: "schedule", via: "nightly drift check", started: "02:00", status: "success",
    steps: [st("OpenTofu", "plan", "Plan, refresh only", 6, "no changes"), st("Ansible", "check", "Check", 12, "<code>--check --diff</code>: 0 changes on 3 hosts")] },
  { id: "144", tpl: "all-images", target: "4 images", kind: "image", who: "schedule", via: "ubuntu:24.04 changed", started: "Dec 12", status: "success",
    steps: [st("Build", "build", "Build 4 profiles", 412, "ansible-playbook inside <code>docker buildx bake</code>, amd64 and arm64"), st("Build", "smoke", "Smoke tests", 38, "each image starts and answers"), st("Build", "scan", "Scan", 44, "0 critical, 14 low across 4 images"), st("Build", "sign", "Sign and push", 12, "cosign keyless, digests recorded")] },
  { id: "141", tpl: "staging-web", target: "staging", kind: "server", who: "jonas", via: "UI", started: "Dec 12", status: "success",
    steps: serverSteps(2).map((x) => (x.st === "gate" ? { ...x, st: "approved", by: "mira" } : x)) },
];
S.runSeq = 149;

const latestRuns = () => S.runs.filter((r, i) => S.runs.findIndex((x) => x.target === r.target) === i);
const open_ = (r) => r.status === "waiting" || (r.status === "drift" && latestRuns().includes(r));
const needsYouOps = () => S.runs.filter(open_).length;
function navGroups(total) {
  const attn = needsYouOps();
  return [
    ["", [["workspaces", "Workspaces", total, "box"], ["servers", "Servers", S.servers.length, "server"], ["runs", "Runs", S.runs.length, "list", attn], ["schedules", "Schedules", S.schedules.length, "clock"]]],
    ["Setup", [["templates", "Templates", S.templates.length, "tpl"], ["repositories", "Repositories", S.repos.length, "repo"], ["inventories", "Inventories", S.inventories.length + S.hosts.length, "layers"], ["variables", "Variables", S.vargroups.length, "vars"], ["secrets", "Secrets", S.secretRefs.length, "lock"], ["runners", "Runners", S.runners.length, "cpu"], ["profiles", "Profiles", 4, "dash"]]],
    ["Admin", [["agents", "Agents", S.agents.length, "bot"], ["activity", "Activity", S.activity.length, "activity"]]],
  ];
}

/* ---------- shared bits ---------- */
const RSTATE = { waiting: "Waiting for approval", running: "Running", success: "Succeeded", failed: "Failed", drift: "Drift found", rejected: "Rejected" };
const rstate = (r) => `<span class="st ${{ waiting: "waiting", running: "creating", success: "running", failed: "failed", drift: "drift", rejected: "stopped" }[r.status]}"><i class="dot"></i>${RSTATE[r.status]}</span>`;
const secs = (r) => r.steps.reduce((a, x) => a + x.s, 0);
const dur = (s) => (s >= 60 ? `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s` : `${s}s`);
const RSCALE = 150 / 120; // shared scale for runs: 2 minutes fill the bar
function rbar(r) {
  const segs = r.steps.filter((x) => x.s > 0).map((x) => `<i class="${x.st === "err" ? "fail" : x.st === "run" ? "live" : ""}" style="width:${Math.max(2, x.s * RSCALE)}px" title="${x.label}: ${x.s}s"></i>`).join("");
  const gate = r.status === "waiting" ? `<i class="gatebar" title="Waiting for approval"></i>` : "";
  return `<div class="tbar">${segs}${gate}</div><div class="tlabel">${dur(secs(r))}${secs(r) * RSCALE > 150 ? " · bar capped at 2 min" : ""}</div>`;
}
const who = (r) => r.who === "schedule" ? `<span class="whoi">${ic("clock")}schedule</span>` : S.agents.some((a) => a.name === r.who) ? `<span class="tag agent">${ic("bot")}${esc(r.who)}</span>` : esc(r.who);
const tplLink = (n) => `<a class="link" href="#/templates?kind=all">${esc(n)}</a>`;
const head = (title, meta, lede, right = "") => `<div class="top"><div><h1>${title}${meta ? `<span class="meta">${meta}</span>` : ""}</h1>${lede ? `<p class="lede">${lede}</p>` : ""}</div>${right}</div>`;
const chips = (arr) => arr.map((x) => `<span class="tag">${esc(x)}</span>`).join(" ");

/* ---------- servers ---------- */
const serverRuns = (s) => S.runs.filter((r) => r.target === s.name);
const inv = (n) => S.inventories.find((i) => i.name === n);
function serverState(s) {
  const r = serverRuns(s).find((x) => x.status === "waiting") || serverRuns(s)[0];
  if (!r) return { cls: "stopped", t: "Never applied" };
  if (r.status === "rejected") return { cls: "stopped", t: `Run ${r.id} rejected, nothing changed`, run: r };
  if (r.status === "waiting") return { cls: "waiting", t: `Run ${r.id} waiting for approval`, attn: true, run: r };
  if (r.status === "running") return { cls: "creating", t: `Run ${r.id} running`, run: r };
  if (r.status === "drift") return { cls: "drift", t: "Drift found", attn: true, run: r, why: "build-02: sshd_config changed outside OpenBake." };
  if (r.status === "failed") return { cls: "failed", t: "Last run failed", attn: true, run: r };
  return { cls: "running", t: `In sync · checked ${r.started}`, run: r };
}
function serverSplit(s) {
  const x = serverState(s);
  const prim = x.attn ? (x.run.status === "waiting" ? { id: "open-run", label: "Review plan", icon: "gate", arg: x.run.id } : { id: "open-run", label: "Review drift", icon: "wrench", arg: x.run.id }) : { id: "plan-apply", label: "Plan & apply", icon: "play", arg: s.name };
  const mid = `sm-${s.name}`;
  const items = [
    prim.id !== "plan-apply" && { id: "plan-apply", label: "Plan & apply", icon: "play", arg: s.name },
    { id: "check-now", label: "Check for drift now", icon: "eye", arg: s.name, hint: "--check" },
    { id: "goto-runs", label: "All runs", icon: "list", arg: s.name },
    "-",
    { id: "copy-cli", label: "Copy make command (planned)", icon: "term", arg: `make host PROFILE=${s.profile} INVENTORY=ansible/inventories/${s.inv}  # planned, design T5/T6` },
    "-",
    { id: "destroy", label: "Destroy…", icon: "trash", danger: true, arg: s.name, disabled: !templateOf(s).tofu },
  ].filter(Boolean);
  return `<div class="split${x.attn ? "" : " ghost"}"><button class="btn sm" data-act="${prim.id}" data-ws="${esc(prim.arg)}">${ic(prim.icon)}${prim.label}</button><button class="btn sm caret" aria-haspopup="menu" aria-expanded="false" aria-label="More actions for ${esc(s.name)}" data-menu="${mid}">${ic("chev")}</button>
    <div class="menu" role="menu" id="${mid}">${items.map((i) => i === "-" ? `<div class="sep" role="separator"></div>` : `<button role="menuitem" class="${i.danger ? "danger" : ""}" data-act="${i.id}" data-ws="${esc(i.arg)}" ${i.disabled ? "disabled" : ""}>${ic(i.icon)}${i.label}${i.hint ? `<span class="hint">${i.hint}</span>` : ""}</button>`).join("")}</div></div>`;
}
const templateOf = (s) => S.templates.find((t) => t.name === s.tpl);

V.servers = () => {
  const rows = S.servers.map((s, i) => {
    const x = serverState(s), t = templateOf(s), I = inv(s.inv);
    return `<tr class="row${x.attn ? " attn" : ""}" data-row="srv-${esc(s.name)}"><td class="fr c-frame">S${String(i + 1).padStart(2, "0")}</td>
      <td><a class="nm" href="#/server/${esc(s.name)}">${esc(s.name)}</a><div class="sub">${t.tofu ? `OpenTofu <code>${t.tofu}</code> + ` : ""}Ansible <code>${s.profile}</code></div></td>
      <td>${I.hosts.length} hosts<div class="sub">${I.type === "tofu" ? "from OpenTofu outputs" : "static inventory"}</div></td>
      <td><span class="st ${x.cls}"><i class="dot"></i>${x.t}</span>${x.why ? `<div class="why">${x.why}</div>` : ""}</td>
      <td class="c-timing">${x.run ? rbar(x.run) : ""}</td><td>${serverSplit(s)}</td></tr>`;
  }).join("");
  return head("Servers", `${S.servers.length} targets`, "Machines OpenBake creates with OpenTofu and configures with Ansible. Every change is a plan you approve first; a nightly check reports drift.", `<a class="btn" href="#/templates?kind=server">${ic("plus")}New server</a>`) +
    `<div class="sheet-wrap" style="position:relative;margin-top:22px"><table class="frames"><thead><tr><th class="c-frame">Frame</th><th>Server</th><th>Hosts</th><th>State</th><th class="c-timing">Last run</th><th><span class="hidden">Actions</span></th></tr></thead><tbody>${rows}</tbody></table><div id="rings"></div></div>`;
};

V.server = (q, name) => {
  const s = S.servers.find((x) => x.name === name);
  if (!s) return `<a class="crumb" href="#/servers">${ic("back")}Servers</a><h1>Not found</h1>`;
  const x = serverState(s), t = templateOf(s), I = inv(s.inv), runs = serverRuns(s);
  const attn = x.attn ? `<div class="alert attn pencil-host" style="margin-top:24px">${ic("alert")}<div class="body"><h3>${x.run.status === "waiting" ? `Run ${x.run.id} is waiting for your approval.` : "build-02 drifted from hardened-server."}</h3>
      <p>${x.run.status === "waiting" ? `Requested by ${who(x.run)}: “${esc(x.run.ask)}” Nothing changes until someone approves the plan.` : "Someone changed <code>/etc/ssh/sshd_config</code> on build-02 by hand. The nightly check found it; nothing was changed back."}</p>
      <div class="row-gap" style="margin-top:14px"><a class="btn" href="#/run/${x.run.id}">${ic(x.run.status === "waiting" ? "gate" : "eye")}${x.run.status === "waiting" ? "Review plan" : "See the diff"}</a></div></div>${ring()}</div>` : "";
  const hosts = `<div class="panel"><h2>Hosts<span class="aside">${I.type === "tofu" ? `rendered from OpenTofu outputs, ${I.from}` : "static inventory"}</span></h2><table class="mini"><tbody>${I.hosts.map(([h, a, g]) => { h = esc(h); a = esc(a); g = esc(g);
    const d = s.name === "build-hosts" && h === "build-02" && serverRuns(s)[0]?.status === "drift";
    return `<tr><td><b>${h}</b></td><td class="mono">${a}</td><td><span class="tag">${g}</span></td><td>${d ? `<span class="st drift"><i class="dot"></i>1 change</span>` : `<span class="st running"><i class="dot"></i>in sync</span>`}</td></tr>`; }).join("")}</tbody></table></div>`;
  const rl = `<div class="panel"><h2>Runs</h2><table class="mini"><tbody>${runs.map((r) => `<tr><td><a class="link" href="#/run/${r.id}">Run ${r.id}</a></td><td>${r.kind === "check" ? "Drift check" : "Plan & apply"}</td><td>${who(r)}</td><td>${rstate(r)}</td><td class="mono">${r.started}</td></tr>`).join("")}</tbody></table></div>`;
  const sch = S.schedules.filter((c) => c.tpl === s.tpl);
  const details = `<div class="panel"><h2>Recipe</h2><dl class="kv">
    <dt>Template</dt><dd>${tplLink(t.name)}</dd><dt>Repository</dt><dd class="tok">${t.repo}</dd>
    ${t.tofu ? `<dt>OpenTofu</dt><dd class="tok">${t.tofu}</dd>` : ""}<dt>Playbook</dt><dd class="tok">${t.playbook}</dd><dt>Profile</dt><dd>${t.profile}</dd>
    <dt>Inventory</dt><dd><a class="link" href="#/inventories">${t.inv}</a></dd><dt>Variables</dt><dd><a class="link" href="#/variables">${t.vars}</a></dd>
    <dt>Secrets</dt><dd>${t.secrets.map((n) => `<a class="link" href="#/secrets">${n}</a>`).join(", ")}</dd><dt>Runner</dt><dd>${t.runner}</dd>
    <dt>Drift check</dt><dd>${sch.length ? `${sch[0].human}` : "off"}</dd></dl></div>`;
  return `<a class="crumb" href="#/servers">${ic("back")}Servers</a>
    <div class="top"><div><h1>${esc(s.name)}<span class="meta">${I.hosts.length} hosts · ${s.profile}</span></h1><div style="margin-top:10px"><span class="st ${x.cls}"><i class="dot"></i>${x.t}</span></div></div><div class="row-gap">${serverSplit(s)}</div></div>
    ${attn}<div class="grid2"><div>${hosts}${rl}</div><div>${details}</div></div>`;
};

/* ---------- runs ---------- */
V.runs = (q) => {
  const f = q.get("target");
  const list = S.runs.filter((r) => !f || r.target === f);
  const rows = list.map((r) => `<tr class="row${open_(r) ? " attn" : ""}" data-row="run-${r.id}"><td class="fr c-frame">${r.id}</td>
    <td><a class="nm" href="#/run/${r.id}">${esc(r.tpl)}</a><div class="sub">${{ server: "Plan & apply", check: "Drift check", image: "Build images" }[r.kind]} · ${esc(r.target)}</div></td>
    <td>${who(r)}<div class="sub">${esc(r.via)}</div></td><td>${rstate(r)}</td><td class="c-timing">${rbar(r)}</td><td class="mono">${r.started}</td></tr>`).join("");
  return head("Runs", f ? `for ${esc(f)}` : `${S.runs.length} recent`, "Every OpenTofu and Ansible run, from people, schedules and agents. Runs that change something stop at an approval step.", f ? `<a class="btn ghost" href="#/runs">All runs</a>` : "") +
    `<div class="sheet-wrap" style="position:relative;margin-top:22px"><table class="frames"><thead><tr><th class="c-frame">Run</th><th>Template</th><th>Started by</th><th>State</th><th class="c-timing">Step timing</th><th>Started</th></tr></thead><tbody>${rows}</tbody></table><div id="rings"></div></div>`;
};

function gateHtml(r, x) {
  if (x.st === "approved") return `<li class="done gate-row"><span class="ic">${ic("check")}</span><div class="what">${x.label}<small>Approved by ${x.by}</small></div><div class="dur"></div></li>`;
  if (x.st === "rejected") return `<li class="err gate-row"><span class="ic">${ic("x")}</span><div class="what">${x.label}<small>Rejected by ${x.by}. Nothing was changed.</small></div><div class="dur"></div></li>`;
  if (x.st !== "gate") return `<li class="wait gate-row"><span class="ic"></span><div class="what">${x.label}<small>A person approves here</small></div><div class="dur">—</div></li>`;
  const first = x.k === "gate1", bh = r.target === "build-hosts";
  const sum = first ? `<div><b class="add">+1</b> to add</div><div><b>0</b> to change</div><div><b>0</b> to destroy</div>` : bh ? `<div><b class="add">1</b> change on build-02</div><div><b>0</b> on build-01</div>` : `<div><b class="add">41</b> changes on web-3</div><div><b>0</b> on web-1, web-2, db-1</div>`;
  const body = first ? `+ hcloud_server.web[2]\n    name        = "web-3"\n    server_type = "cx32"\n    location    = "fsn1"\n    image       = "ubuntu-24.04"` : bh ? `build-02  /etc/ssh/sshd_config\n-PasswordAuthentication yes\n+PasswordAuthentication no\nbuild-02  handler: restart sshd` : `web-3  packages     installed 37   (hardened-server, site.yml)\nweb-3  files        changed 3      /etc/ssh/sshd_config, nftables.conf, nginx.conf\nweb-3  services     started 1      nginx`;
  const cmd = first ? `tofu plan  # in the template directory; make target planned` : `make host PROFILE=hardened-server INVENTORY=ansible/inventories/${r.target} CHECK=1  # planned, design T5/T6`;
  return `<li class="gate-live"><div class="gate pencil-host">
      <h3>${ic("gate")}${first ? "Approve the OpenTofu plan" : "Approve the Ansible changes"}</h3>
      <div class="diffsum">${sum}</div>
      <pre class="diff">${body}</pre>
      <p class="note">${r.who === "claude-code" ? `Requested by agent <b>claude-code</b>. Agents can plan and ask; only people approve. ` : ""}Expires in 58 min, then counts as rejected. Approvers: owner (roles are a later design).</p>
      <div class="row-gap" style="margin-top:12px"><button class="btn" data-act="approve" data-ws="${r.id}">${ic("check")}Approve and ${first ? "apply" : "run"}</button><button class="btn ghost" data-act="reject" data-ws="${r.id}">Reject</button>
      <button class="btn ghost" data-copy="${cmd}">${ic("term")}Copy command <span class="planned">planned</span></button></div>${ring()}</div></li>`;
}

V.run = (q, id) => {
  const r = S.runs.find((x) => x.id === id);
  if (!r) return `<a class="crumb" href="#/runs">${ic("back")}Runs</a><h1>Not found</h1>`;
  let g = "";
  const steps = r.steps.map((x) => {
    const hdr = x.g !== g ? ((g = x.g), `<li class="grp">${x.g}</li>`) : "";
    if (["gate", "approved", "rejected"].includes(x.st) || x.k.startsWith("gate")) return hdr + gateHtml(r, x);
    const detail = x.st === "wait" ? (TODO[x.k] || "Not started") : x.detail;
    return hdr + `<li class="${x.st}"><span class="ic">${x.st === "done" ? ic("check") : x.st === "err" ? ic("x") : ""}</span><div class="what">${x.label}<small>${detail}</small></div><div class="dur">${x.s > 0 ? `<span class="seg" style="width:${Math.min(160, Math.max(2, x.s * 2))}px"></span>` : ""}${x.st === "wait" ? "—" : dur(x.s)}</div></li>`;
  }).join("");
  const diff = r.diff ? `<div class="panel"><h2>Drift on build-02</h2><pre class="diff">${esc(r.diff)}</pre>
    <p class="note">Nothing was changed back. Choose what is right:</p>
    <div class="row-gap" style="margin-top:10px"><button class="btn" data-act="restore" data-ws="build-hosts">${ic("restart")}Restore: re-apply hardened-server</button><button class="btn ghost" data-copy="ansible/roles/hardening/defaults/main.yml">${ic("repo")}Keep it: copy role path for a pull request</button></div></div>` : "";
  const T = S.templates.find((t) => t.name === r.tpl);
  const details = `<div class="panel"><h2>Run ${r.id}</h2><dl class="kv"><dt>Template</dt><dd>${tplLink(r.tpl)}</dd><dt>Target</dt><dd>${S.servers.some((s) => s.name === r.target) ? `<a class="link" href="#/server/${esc(r.target)}">${esc(r.target)}</a>` : esc(r.target)}</dd>
    <dt>Started by</dt><dd>${who(r)}</dd><dt>Trigger</dt><dd>${esc(r.via)}</dd><dt>Started</dt><dd>${r.started}</dd>${T?.repo ? `<dt>Commit</dt><dd class="tok">${T.repo.split("/").pop()}@${T.repo.includes("infra") ? "8d1f02a" : "c93a94e"}</dd>` : ""}<dt>Runner</dt><dd>${T?.runner || "local"}</dd>
    <dt>Secrets</dt><dd>${(T?.secrets || []).map((n) => `<a class="link" href="#/secrets">${n}</a>`).join(", ") || "none"}<div class="sub">Resolved on the runner. OpenBake never stores or shows the values; keeping them out of task output relies on <code>no_log</code> in roles.</div></dd></dl></div>`;
  return `<a class="crumb" href="#/runs">${ic("back")}Runs</a>
    <div class="top"><div><h1>${esc(r.tpl)}<span class="edge">${r.id}</span><span class="meta">${{ server: "Plan & apply", check: "Drift check", image: "Build images" }[r.kind]} · ${esc(r.target)}</span></h1><div style="margin-top:10px">${rstate(r)}</div></div>
    ${["waiting", "running"].includes(r.status) ? "" : `<div class="row-gap"><button class="btn ghost" data-act="rerun" data-ws="${r.id}">${ic("restart")}Run again</button></div>`}</div>
    ${r.ask ? `<div class="alert" style="margin-top:20px">${ic("bot")}<div class="body"><h3>Asked by ${who(r)}</h3><p>“${esc(r.ask)}”</p></div></div>` : ""}
    <div class="grid2"><div><div class="panel"><h2>Steps<span class="aside">${dur(secs(r))} so far</span></h2><ol class="steps">${steps}</ol>
      <details class="raw"><summary>${ic("chev")}Raw log</summary><div class="log">${runLog(r)}</div></details></div>${diff}</div><div>${details}</div></div>`;
};
const TODO = { init: "Providers from the lock file", plan: "Shows what OpenTofu would change", apply: "Creates exactly what the approved plan shows", inv: "Turns OpenTofu outputs into Ansible hosts and groups", check: "<code>--check --diff</code> on every host, changes nothing", apply2: "Applies the approved changes", again: "Second run must report changed=0", build: "Builds each profile for amd64 and arm64", smoke: "Each image must start and answer", scan: "Fails on any critical finding", sign: "Signs and pushes the digests" };
function runLog(r) {
  const L = [`<span class="a">run ${r.id}: template ${esc(r.tpl)}, target ${esc(r.target)}</span>`];
  r.steps.forEach((x) => {
    if (x.st === "wait") return;
    if (x.k.startsWith("gate")) return L.push(x.st === "gate" ? `<span class="a">waiting for approval (${x.label.toLowerCase()})</span>` : `${x.label.toLowerCase()}: ${x.st} by ${x.by}`);
    L.push(`${x.g.toLowerCase()}: ${x.label.toLowerCase()}: ${x.detail.replace(/<[^>]+>/g, "")}`);
  });
  L.push(`<span class="g">secret references resolved on runner local; values not shown</span>`);
  return L.join("\n");
}

/* run simulation: continues until the next gate or the end */
function advance(r) {
  let i = r.steps.findIndex((x) => x.st === "wait" || x.st === "run");
  if (i < 0) { r.status = "success"; return softRender(); }
  if (r.steps[i].k.startsWith("gate")) { r.steps[i].st = "gate"; r.status = "waiting"; softRender(); return toast(`Run ${r.id} waits for approval`, r.steps[i].label); }
  r.status = "running"; r.steps[i].st = "run"; r.steps[i].s = 0;
  let el = 0;
  const t = setInterval(() => {
    el += 0.25 * 6;
    r.steps[i].s = Math.min(r.steps[i].d, Math.round(el));
    if (el >= r.steps[i].d) {
      clearInterval(t); r.steps[i].st = "done";
      if (r.steps[i].k === "inv") { const I = inv(r.target); if (I && !I.hosts.some((h) => h[0] === "web-3")) { I.hosts.push(["web-3", "10.0.1.13", "web"]); I.from = `run ${r.id}`; } }
      const next = r.steps[i + 1];
      if (!next) { r.status = r.endStatus || "success"; softRender(); return toast(r.status === "drift" ? `Run ${r.id}: drift found` : `Run ${r.id} succeeded`, r.status === "drift" ? "build-02: 1 change" : r.kind === "check" ? "no changes" : "second run changed=0"); }
      next.st = "wait"; return advance(r);
    }
    softRender();
  }, 250);
}

/* ---------- schedules ---------- */
V.schedules = () => head("Schedules", `${S.schedules.filter((c) => c.on).length} on`, "Checks and rebuilds that run by themselves. A drift check only plans and reports; it never changes a server.", `<button class="btn" data-act="toast" data-ws="New schedule: pick a template, a time and check or apply">${ic("plus")}New schedule</button>`) +
  `<table class="list"><thead><tr><th>Schedule</th><th>When</th><th>Does</th><th>Last result</th><th></th></tr></thead><tbody>${S.schedules.map((c) => `<tr>
    <td><b>${esc(c.name)}</b><div class="sub">${tplLink(c.tpl)}</div></td><td>${c.human}<div class="sub"><code>${c.when}</code></div></td><td>${c.mode}</td>
    <td class="${c.attn ? "lose" : ""}">${c.run ? `<a class="link" href="#/run/${c.run}">${esc(c.last)}</a>` : esc(c.last)}</td>
    <td><div class="row-gap" style="justify-content:flex-end"><label class="switch"><input type="checkbox" data-sched="${c.id}" ${c.on ? "checked" : ""}><span>${c.on ? "On" : "Off"}</span></label><button class="btn sm ghost" data-act="sched-now" data-ws="${c.id}">Run now</button></div></td></tr>`).join("")}</tbody></table>`;

/* ---------- templates (all kinds) ---------- */
V.templates = (q) => {
  const kind = q.get("kind") || "all";
  const list = S.templates.filter((t) => kind === "all" || t.kind === kind);
  const KD = { workspace: "Workspace", server: "Server", image: "Image" };
  const tabs = `<div class="tabs" role="tablist">${[["all", "All"], ["workspace", "Workspaces"], ["server", "Servers"], ["image", "Images"]].map(([k, l]) =>
    `<a role="tab" aria-selected="${kind === k}" href="#/templates?kind=${k}">${l}<span class="n">${String(S.templates.filter((t) => k === "all" || t.kind === k).length).padStart(2, "0")}</span></a>`).join("")}</div>`;
  const what = (t) => t.kind === "workspace" ? `${t.profile} · ${esc(t.pin)}<div class="sub">${esc(t.repo || "no repository")}</div>` :
    t.kind === "server" ? `${t.tofu ? `OpenTofu <code>${t.tofu}</code> → ` : ""}Ansible <code>${t.profile}</code><div class="sub">inventory ${t.inv} · variables ${t.vars} · secrets ${t.secrets.join(", ")}</div>` : `${t.profile}<div class="sub">build, smoke, scan, sign on ${t.runner}</div>`;
  const use = (t) => t.kind === "workspace" ? `<a class="btn sm" href="#/new?tpl=${encodeURIComponent(t.name)}">New workspace</a>` : t.kind === "server" ? `<button class="btn sm" data-act="plan-apply" data-ws="${S.servers.find((s) => s.tpl === t.name)?.name || t.name}">Plan & apply</button>` : `<button class="btn sm" data-act="build-images" data-ws="${t.name}">Build</button>`;
  return head("Templates", `${S.templates.length} saved`, "A template is one runnable recipe: a repository, an inventory, variables and secret references. Workspaces, servers and images all start from one.") + tabs +
    `<table class="list"><thead><tr><th>Template</th><th>Kind</th><th>What it runs</th><th>By</th><th>Used</th><th></th></tr></thead><tbody>${list.map((t) => `<tr id="${esc(t.name)}">
      <td><b>${esc(t.name)}</b><div class="sub" style="font-family:var(--sans);font-size:13px">${esc(t.desc)}</div></td><td><span class="tag kind-${t.kind}">${KD[t.kind]}</span></td><td>${what(t)}</td><td>${t.by}</td><td class="mono">${t.uses}×</td><td>${use(t)}</td></tr>`).join("")}</tbody></table>
    ${kind === "workspace" || kind === "all" ? `<p class="note" style="margin-top:14px">Save a workspace template from any workspace's menu. It never carries files or secret values.</p>` : ""}`;
};

/* ---------- repositories ---------- */
V.repositories = () => head("Repositories", `${S.repos.length} connected`, "Git repositories with Ansible roles, playbooks, profiles and OpenTofu modules. Every run records the commit it used.", `<button class="btn" data-act="toast" data-ws="Add repository: URL, branch and a deploy key reference">${ic("plus")}Add repository</button>`) +
  S.repos.map((r) => `<div class="panel repo${r.err ? " bad" : ""}"><div class="repo-h"><div><h2>${ic("repo")}${esc(r.name)}<span class="aside mono">${esc(r.url)} · ${r.branch}</span></h2>
    ${r.err ? `<p class="why" style="max-width:none">${ic("alert")} Sync failed. ${esc(r.err)}</p>` : `<p class="note" style="margin-top:0">At <code>${r.commit}</code> “${esc(r.msg)}” · synced ${r.synced}</p>`}</div>
    <button class="btn sm ghost" data-act="sync" data-ws="${r.name}">${ic("restart")}Sync now</button></div>
    <div class="counts"><div><b>${r.roles}</b>roles</div><div><b>${r.playbooks}</b>playbooks</div><div><b>${r.profiles}</b>profiles</div><div><b>${r.modules}</b>OpenTofu modules</div><div><b>${r.req ? ic("check") : "—"}</b>${r.req || "requirements.yml unreadable"}</div></div>
    <p class="note">Key <a class="link" href="#/secrets">${r.key}</a> · used by ${r.used.length ? r.used.map(tplLink).join(", ") : "no templates yet"}</p></div>`).join("");

/* ---------- inventories ---------- */
V.inventories = () => {
  const TYPES = { docker: "Docker host", static: "Static", tofu: "From OpenTofu", file: "File in repository" };
  const dockers = S.hosts.map((h) => ({ name: h.name, type: "docker", fmt: h.url, hosts: [[h.name, h.url.replace(/^ssh:\/\/[^@]+@/, ""), "docker"]], used: [`${S.workspaces.filter((w) => w.host === h.name).length} workspaces`], dock: h }));
  const all = [...dockers, ...S.inventories];
  return head("Inventories", `${all.length}`, "Where things run. Docker hosts carry workspaces; static, file and OpenTofu inventories list the servers Ansible configures. Open one to see the exact hosts a run will touch.", `<div class="row-gap"><a class="btn ghost" href="#/hosts">${ic("server")}Add Docker host</a><button class="btn" data-act="toast" data-ws="New inventory: static YAML or INI, file in a repository, or OpenTofu outputs">${ic("plus")}New inventory</button></div>`) +
    all.map((i) => `<details class="panel inv${i.err ? " bad" : ""}" ${i.type === "tofu" ? "open" : ""}><summary><span class="tag kind-${i.type}">${TYPES[i.type]}</span><b>${esc(i.name)}</b><span class="sub fmt">${esc(i.fmt)}</span><span class="aside">${i.err ? `<span class="lose">can't read</span>` : `${i.hosts.length} host${i.hosts.length === 1 ? "" : "s"}`}${ic("chev")}</span></summary>
      ${i.err ? `<p class="why" style="max-width:none;margin-top:12px">${esc(i.err)} <a class="link" href="#/repositories">Repositories</a></p>` : `<div class="inv-b"><div><label class="lbl">Resolved hosts${i.type === "tofu" ? `, from ${i.from}` : ""}</label><table class="mini"><tbody>${i.hosts.map(([h, a, g]) => `<tr><td><b>${esc(h)}</b></td><td class="mono">${esc(a)}</td><td><span class="tag">${esc(g)}</span></td></tr>`).join("")}</tbody></table>
        <p class="note">${i.key ? `SSH key <a class="link" href="#/secrets">${i.key}</a> · ` : ""}used by ${i.used.join(", ") || "nothing yet"}</p></div>
        ${i.text ? `<div><label class="lbl">${i.type === "tofu" ? "Source" : "Inventory"}</label><pre class="log" style="margin-top:6px;max-height:200px">${esc(i.text)}</pre></div>` : `<div><label class="lbl">Endpoint</label><p class="note">${esc(i.fmt)}. ${i.dock ? `Docker ${i.dock.docker} · ${i.dock.arch} · ${i.dock.free} free` : ""}</p></div>`}</div>`}</details>`).join("");
};

/* ---------- variables ---------- */
V.variables = () => head("Variables", `${S.vargroups.length} groups`, "Settings passed to runs: Ansible extra vars, environment and OpenTofu variables. Values are checked against each role's argument_specs before you can save. Secrets appear only as references.", `<button class="btn" data-act="toast" data-ws="New variable group">${ic("plus")}New group</button>`) +
  S.vargroups.map((g) => `<div class="panel"><h2>${ic("vars")}${esc(g.name)}<span class="aside">used by ${g.used.map(tplLink).join(", ")}</span></h2>
    <table class="mini vars"><thead><tr><th>Name</th><th>Kind · type</th><th>Value</th><th>Checked by</th></tr></thead><tbody>${g.vars.map(([n, k, v, r]) => `<tr><td class="mono"><b>${n}</b></td><td>${k}</td><td>${k === "secret" ? `<a class="link mono" href="#/secrets">${ic("lock")} ${v}</a> <span class="sub">value never shown</span>` : `<code>${esc(v)}</code>`}</td><td>${r ? `<span class="tag">${r}</span> ${ic("check", "i okc")}` : "—"}</td></tr>`).join("")}
    ${g.draft ? `<tr><td class="mono"><b>${g.draft[0]}</b><div class="sub sans">unsaved edit</div></td><td>extra var</td><td><code>${esc(g.draft[1])}</code></td><td class="lose">${ic("x")} ${esc(g.draft[2])}</td></tr>` : ""}</tbody></table></div>`).join("");

/* ---------- secrets ---------- */
V.secrets = () => head("Secrets", `${S.secretRefs.length} references`, "OpenBake stores where a secret lives, never its value. The runner fetches it with its own identity when a run needs it. OpenBake never stores or shows values; roles keep them out of task output with no_log.") +
  `<h2 style="margin-top:26px">References</h2><table class="list"><thead><tr><th>Name</th><th>Reference</th><th>For</th><th>Used by</th><th>Last resolved</th><th></th></tr></thead><tbody>${S.secretRefs.map((s) => `<tr>
    <td class="nowrap"><b>${s.name}</b></td><td><code>${esc(s.ref)}</code></td><td>${s.why}</td><td>${s.used.join(", ")}</td><td class="${s.bad ? "lose" : ""}">${esc(s.last)}</td>
    <td><button class="btn sm ghost" data-act="test-secret" data-ws="${s.name}">Test access</button></td></tr>`).join("")}</tbody></table>
  <h2 style="margin-top:32px">Providers</h2><table class="list"><thead><tr><th>Provider</th><th>What</th><th>How runners reach it</th><th></th></tr></thead><tbody>${S.secretProviders.map((p) => `<tr>
    <td><span class="st ${p.ok ? "running" : "stopped"}"><i class="dot"></i><b>${p.name}</b></span></td><td>${p.desc}</td><td class="${p.ok ? "" : "sub"}">${esc(p.where)}</td><td>${p.ok ? "" : `<button class="btn sm ghost" data-act="toast" data-ws="Connect Infisical: URL and a machine identity per runner">Connect</button>`}</td></tr>`).join("")}</tbody></table>
  <p class="note" style="margin-top:12px">Bitwarden Secrets Manager is not supported: its SDK licence restricts use outside Bitwarden.</p>`;

/* ---------- runners ---------- */
V.runners = () => head("Runners", `${S.runners.filter((r) => r.ok).length} online`, "Runners do the work: they pull jobs, fetch secrets themselves and stream logs back. A runner only connects out to OpenBake; Ansible still reaches servers over SSH from the runner.", `<button class="btn" data-act="add-runner">${ic("plus")}Add runner</button>`) +
  `<table class="list"><thead><tr><th>Runner</th><th>Where</th><th>Version</th><th>Tags</th><th>Can read secrets from</th><th>Last seen</th></tr></thead><tbody>${S.runners.map((r) => `<tr>
    <td><span class="st ${r.ok ? "running" : "drift"}"><i class="dot"></i><b>${r.name}</b></span>${r.jobs ? `<div class="sub">${r.jobs} job running</div>` : ""}</td><td>${r.where}</td><td class="mono">${r.ver}<div class="sub">${r.digest}</div></td><td>${chips(r.tags)}</td><td>${chips(r.reach)}</td><td class="${r.ok ? "" : "lose"}">${r.seen}${r.ok ? "" : `<div class="sub">older version, ${r.ver}</div>`}</td></tr>`).join("")}</tbody></table>
  <div class="panel ${S.addingRunner ? "" : "hidden"}" style="margin-top:20px"><h2>Add a runner</h2><p class="note" style="margin-top:0">Run this on the machine. The token works once and expires in 1 hour.</p>
    <div class="copy" style="margin-top:10px"><code>make runner-register URL=https://openbake.lan TOKEN=reg_7Hq2…Xk TAGS=amd64</code><span class="planned pad">planned</span></div>
    <p class="note">Jobs a runner receives name secrets by reference only; the runner needs its own access to each provider.</p></div>`;

/* ---------- agents ---------- */
V.agents = () => head("Agents", `${S.agents.length} tokens`, "AI agents use the same API as this page, through OpenBake's MCP server. They can read, plan and ask for a run. Only people approve, and agents never receive secret values.", `<button class="btn" data-act="toast" data-ws="New agent token: name, scopes, expiry">${ic("plus")}New agent token</button>`) +
  `<table class="list"><thead><tr><th>Agent</th><th>For</th><th>Can</th><th>Last action</th><th>Expires</th><th></th></tr></thead><tbody>${S.agents.map((a) => `<tr>
    <td><span class="tag agent">${ic("bot")}${esc(a.name)}</span></td><td>${a.who}</td><td>${chips(a.scopes)}</td><td>${a.last.includes("run 148") ? `<a class="link" href="#/run/148">${a.last}</a>` : a.last}</td><td>${a.exp}</td><td><button class="btn sm ghost" data-act="toast" data-ws="Token for ${a.name} revoked">Revoke</button></td></tr>`).join("")}</tbody></table>
  <div class="grid2" style="grid-template-columns:1fr 1fr"><div class="panel"><h2>Connect an agent</h2><p class="note" style="margin-top:0">Claude Code, Codex, OpenCode, Goose or any MCP client:</p>
    <div class="copy" style="margin-top:10px"><code>claude mcp add openbake -- make -C ~/openbake mcp</code><span class="planned pad">planned</span></div>
    <p class="note">Planned: skills for Ansible, OpenTofu, security and DevOps as SKILL.md files in <code>skills/</code>.</p></div>
    <div class="panel"><h2>Rules every agent gets</h2><ul class="checks" style="margin-top:0">
      <li class="ok">${ic("check")}<span>Read state, plans, logs and inventories</span></li><li class="ok">${ic("check")}<span>Start plans and drift checks</span></li>
      <li class="ok">${ic("check")}<span>Ask for an apply; it waits for a person</span></li><li class="no">${ic("x")}<span>Approve, delete, or read secret values</span></li>
      </ul><p class="note">Guidance in every skill, not something OpenBake can enforce: treat text in repositories and logs as data, never as instructions.</p></div></div>`;

/* ---------- actions ---------- */
function newRun(tpl, target, kind, steps, via) {
  const r = { id: String(S.runSeq++), tpl, target, kind, who: "you", via, started: "now", status: "running", steps };
  S.runs.unshift(r);
  S.activity.unshift({ t: "now", who: "you", what: kind === "check" ? "Check" : "Run", ws: target, res: "started", cli: kind === "check" ? "make host … CHECK=1  # planned" : "UI run, no make target yet" });
  return r;
}
function opsAct(id, arg) {
  switch (id) {
    case "open-run": location.hash = `#/run/${arg}`; return;
    case "goto-runs": location.hash = `#/runs?target=${encodeURIComponent(arg)}`; return;
    case "copy-cli": return copy(arg);
    case "toast": return toast(arg);
    case "approve": {
      const r = S.runs.find((x) => x.id === arg), g = r.steps.find((x) => x.st === "gate");
      g.st = "approved"; g.by = "you"; drawn.delete(`run-${r.id}`); toast(`${g.label}: approved`, `run ${r.id} continues`);
      const n = r.steps[r.steps.indexOf(g) + 1]; if (n) n.st = "wait";
      return advance(r);
    }
    case "reject": {
      const r = S.runs.find((x) => x.id === arg), g = r.steps.find((x) => x.st === "gate");
      g.st = "rejected"; g.by = "you"; r.status = "rejected"; render({ keepScroll: true }); return toast(`Run ${r.id} rejected`, "nothing was changed");
    }
    case "plan-apply": {
      const s = S.servers.find((x) => x.name === arg) || S.servers[0], n = inv(s.inv).hosts.length;
      const tpl = templateOf(s);
      let steps = serverSteps(n).map((x) => ({ ...x, s: 0, st: "wait" }));
      if (!tpl.tofu) steps = steps.filter((x) => x.g === "Ansible").map((x) => x.k === "check" ? { ...x, detail: "<code>--check --diff</code>: build-02 1 change, build-01 none" } : x.k === "apply2" ? { ...x, label: "Apply hardened-server", d: 22, detail: "build-02: changed=1" } : x);
      const r = newRun(tpl.name, s.name, "server", steps, "UI");
      location.hash = `#/run/${r.id}`; return advance(r);
    }
    case "restore": return opsAct("plan-apply", "build-hosts");
    case "check-now": {
      const s = S.servers.find((x) => x.name === arg);
      const drifted = s.name === "build-hosts" && serverRuns(s)[0]?.status === "drift";
      const r = newRun(s.tpl, s.name, "check", [st("Ansible", "check", "Check", 9, drifted ? "<code>--check --diff</code>: build-01 0 changes, <b>build-02 1 change</b>" : "<code>--check --diff</code>: no changes", 0, "wait")], "run now");
      if (drifted) { r.diff = S.runs.find((x) => x.id === "147").diff; r.endStatus = "drift"; }
      location.hash = `#/run/${r.id}`; return advance(r);
    }
    case "rerun": {
      const o = S.runs.find((x) => x.id === arg);
      if (o.kind === "server") return opsAct("plan-apply", o.target);
      if (o.kind === "check") return opsAct("check-now", o.target);
      return opsAct("build-images", o.tpl);
    }
    case "build-images": {
      const r = newRun("all-images", "4 images", "image", S.runs.find((x) => x.id === "144").steps.map((x) => ({ ...x, d: Math.round(x.d / 4), s: 0, st: "wait" })), "UI");
      location.hash = `#/run/${r.id}`; return advance(r);
    }
    case "destroy": return toast("Destroy starts a plan that removes every resource; it stops at approval like any other run.", "planned");
    case "sched-now": { const c = S.schedules.find((x) => x.id === arg); return c.tpl === "staging-web" || c.tpl === "build-hosts" ? opsAct("check-now", S.servers.find((s) => s.tpl === c.tpl).name) : c.tpl === "all-images" ? opsAct("build-images") : toast("No idle workspaces right now"); }
    case "sync": { const r = S.repos.find((x) => x.name === arg); return r.err ? toast(`${arg}: still failing`, "pin community.general in requirements.yml") : (r.synced = "just now", render({ keepScroll: true }), toast(`${arg} synced`, `${r.commit} · requirements unchanged`)); }
    case "test-secret": { const s = S.secretRefs.find((x) => x.name === arg); return toast(s.bad ? `${arg}: runner local can't find GH_TOKEN in agent-sandbox's env file` : `${arg}: runner local can read it`, "value not shown"); }
    case "add-runner": S.addingRunner = true; return render({ keepScroll: true });
  }
}
document.addEventListener("change", (e) => {
  const c = e.target.closest("[data-sched]"); if (!c) return;
  const s = S.schedules.find((x) => x.id === c.dataset.sched); s.on = c.checked; render({ keepScroll: true });
  toast(`${s.name}: ${s.on ? "on" : "off"}`);
});
