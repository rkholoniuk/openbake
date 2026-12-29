/* OpenBake UI prototype. Static, synthetic data, no network. */
"use strict";

/* ---------- icons (authored, one stroke) ---------- */
const P = {
  plus: "M12 5v14M5 12h14",
  chev: "M6 9l6 6 6-6",
  back: "M15 18l-6-6 6-6",
  arrow: "M5 12h14M13 6l6 6-6 6",
  ide: "M4 5h16v11H4zM8 20h8M12 16v4",
  term: "M4 17l6-5-6-5M12 19h8",
  key: "M15 7a4 4 0 1 1-3.9 4.9L4 19v-3l1-1h2v-2h2l1.1-1.1A4 4 0 0 1 15 7zM16 9.5h.01",
  play: "M7 5l12 7-12 7z",
  stop: "M7 7h10v10H7z",
  restart: "M4 12a8 8 0 1 0 2.3-5.6M4 4v4h4",
  clone: "M9 9h11v11H9zM5 15H4V4h11v1",
  tpl: "M6 4h12v16l-6-4-6 4z",
  log: "M5 6h14M5 12h14M5 18h9",
  trash: "M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13",
  check: "M5 12l5 5L20 7",
  x: "M6 6l12 12M18 6L6 18",
  alert: "M12 3l10 18H2zM12 10v4M12 17.5h.01",
  copy: "M9 9h11v11H9zM5 15H4V4h11v1",
  eye: "M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z",
  eyeoff: "M3 3l18 18M10.6 5.1A10 10 0 0 1 12 5c6.4 0 10 7 10 7a17 17 0 0 1-3 3.8M6.6 6.6C3.8 8.4 2 12 2 12s3.6 7 10 7a9.6 9.6 0 0 0 4.2-1",
  repo: "M6 3v12M18 9a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM6 21a3 3 0 1 0 0-6 3 3 0 0 0 0 6zM18 9a9 9 0 0 1-9 9",
  box: "M12 3l8 4.5v9L12 21l-8-4.5v-9zM4 7.5l8 4.5 8-4.5M12 12v9",
  server: "M4 4h16v6H4zM4 14h16v6H4zM8 7h.01M8 17h.01",
  layers: "M12 3l9 5-9 5-9-5zM3 13l9 5 9-5",
  activity: "M3 12h4l3-8 4 16 3-8h4",
  wrench: "M14.7 6.3a4 4 0 0 0 5 5L22 14l-8 8-2.3-2.3a4 4 0 0 0-5-5L3 12l2-2 2 2 3-3-2-2 2-2 2.3 2.3",
  ext: "M14 4h6v6M20 4l-9 9M18 14v6H4V6h6",
  dash: "M4 4h7v7H4zM13 4h7v4h-7zM13 10h7v10h-7zM4 13h7v7H4z",
  circle: "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16z",
};
const ic = (n, cls = "i") => `<svg class="${cls}" viewBox="0 0 24 24" aria-hidden="true"><path d="${P[n]}"/></svg>`;
const mid = (s, n) => s.length <= n ? s : s.slice(0, Math.ceil(n / 2) - 1) + "…" + s.slice(-Math.floor(n / 2));
const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

/* ---------- data ---------- */
const PROFILES = {
  minimal: { desc: "Shell and git. Smallest image.", roles: ["base", "git", "cli_tools"], ide: null, ports: [], size: "0.6 GB", digest: "sha256:c07d4e1a…1e", built: "Dec 11", scan: "0 critical · 2 low" },
  devbox: { desc: "Everyday dev box with code-server in the browser.", roles: ["base", "git", "cli_tools", "runtimes", "neovim", "code_server"], ide: { label: "code-server", port: 13337 }, ports: [13337], size: "1.9 GB", digest: "sha256:3f1c88b2…a9", built: "Dec 11", scan: "0 critical · 4 low" },
  data: { desc: "Runtimes, Postgres and a sample data project (Dagster, Streamlit).", roles: ["base", "git", "cli_tools", "runtimes", "postgres", "data_sample"], ide: { label: "Dagster", port: 3000 }, ports: [3000, 8501], size: "3.4 GB", digest: "sha256:5e22a0f9…b4", built: "Dec 10", scan: "0 critical · 7 low" },
  agent: { desc: "Runtimes plus coding-agent CLIs from a pinned lockfile.", roles: ["base", "git", "cli_tools", "runtimes", "agents"], ide: null, ports: [], size: "1.2 GB", digest: "sha256:91be3c40…07", built: "Dec 11", scan: "0 critical · 1 low" },
};

const STEP_DEFS = [
  { k: "image", label: "Check image", detail: (w) => `<code>ws-${w.profile}@${PROFILES[w.profile].digest}</code> present (signature check planned, T10)` },
  { k: "plan", label: "Plan", detail: () => "OpenTofu plan: 2 to add, 0 to change, 0 to destroy" },
  { k: "apply", label: "Create container and home volume", detail: (w) => `<code>ws-${esc(w.name)}</code> and <code>ws-${esc(w.name)}-home</code>` },
  { k: "clone", label: "Clone repository", detail: (w) => w.repo ? `<code>${esc(w.repo)}</code> into <code>~/workspace/${esc(w.dir)}</code>` : "No repository" },
  { k: "ready", label: "Wait until ready", detail: (w) => PROFILES[w.profile].ide ? `${PROFILES[w.profile].ide.label} answers on <code>127.0.0.1:${w.port}</code>` : "The shell answers" },
];

const done = (secs, failAt) => STEP_DEFS.map((d, i) => ({ k: d.k, s: secs[i], st: failAt === i ? "err" : failAt != null && i > failAt ? "wait" : "done" }));

const S = {
  host: "local",
  empty: false,
  seq: 7,
  workspaces: [
    { id: "01A", name: "api-server", owner: "you", host: "local", profile: "devbox", repo: "github.com/acme/api-server", dir: "api-server", branch: "feat/rate-limit", state: "running", since: "2d", port: 13337, bind: "127.0.0.1", size: 1.4, envKeys: ["LOG_LEVEL=debug"], steps: done([4, 2, 3, 11, 3]), unpushed: "2 commits on feat/rate-limit not pushed · 3 files changed", created: "Dec 11, 10:12" },
    { id: "02A", name: "agent-sandbox", owner: "you", host: "local", profile: "agent", repo: "github.com/acme/agents", dir: "agents", branch: "", state: "failed", since: "11:58", port: null, bind: "127.0.0.1", size: 0.1, envKeys: [], steps: done([3, 2, 3, 4, 0], 3), why: "The repository is private and no token is set.", created: "Dec 13, 11:57" },
    { id: "03A", name: "docs-site", owner: "you", host: "local", profile: "minimal", repo: "github.com/acme/docs", dir: "docs", branch: "main", state: "creating", since: "now", port: null, bind: "127.0.0.1", size: 0, envKeys: [], steps: null, created: "Dec 13, 12:03" },
    { id: "04A", name: "data-lab", owner: "you", host: "local", profile: "data", repo: "", dir: "workspace", branch: "", state: "stopped", since: "5d", port: 3000, bind: "127.0.0.1", size: 3.2, envKeys: ["DUCKDB_THREADS=4"], steps: done([5, 2, 4, 0, 6]), created: "Dec 8, 09:40" },
    { id: "05A", name: "legacy-api", owner: "you", host: "local", profile: "devbox", repo: "github.com/acme/legacy-api", dir: "legacy-api", branch: "main", state: "drift", since: "1h", port: 13340, bind: "127.0.0.1", size: 2.1, envKeys: [], steps: done([4, 2, 3, 14, 3]), why: "Container ws-legacy-api is gone. Its home volume (2.1 GB) is still there.", created: "Nov 30, 16:20" },
    { id: "06B", name: "ml-notebook", owner: "mira", host: "local", profile: "data", repo: "github.com/acme/forecast", dir: "forecast", state: "running", since: "6h", port: 3001, bind: "127.0.0.1", size: 5.8, steps: done([5, 2, 4, 21, 6]) },
    { id: "07B", name: "checkout-web", owner: "jonas", host: "local", profile: "devbox", repo: "github.com/acme/checkout", dir: "checkout", state: "running", since: "1d", port: 13338, bind: "127.0.0.1", size: 2.4, steps: done([4, 2, 3, 17, 3]) },
    { id: "08B", name: "infra-agent", owner: "jonas", host: "local", profile: "agent", repo: "github.com/acme/infra", dir: "infra", state: "stopped", since: "3d", port: null, bind: "127.0.0.1", size: 0.4, steps: done([3, 2, 3, 6, 2]) },
    { id: "01C", name: "gpu-train", owner: "you", host: "build-01", profile: "data", repo: "github.com/acme/forecast", dir: "forecast", state: "running", since: "9h", port: 3000, bind: "127.0.0.1", size: 12.6, envKeys: [], steps: done([18, 3, 5, 24, 7]), created: "Dec 13, 03:10" },
  ],
  templates: [
    { name: "acme-api", desc: "Backend services: devbox + api-server repo, debug logging.", profile: "devbox", pin: "sha256:3f1c88b2…a9", repo: "github.com/acme/api-server", dir: "api-server", envKeys: ["LOG_LEVEL=debug"], by: "you", uses: 6 },
    { name: "forecast-notebook", desc: "Data team notebook with the forecast repo.", profile: "data", pin: "latest build", repo: "github.com/acme/forecast", dir: "forecast", envKeys: ["DUCKDB_THREADS=4"], by: "mira", uses: 3 },
  ],
  hosts: [
    { name: "local", url: "unix:///var/run/docker.sock", arch: "arm64", docker: "27.3", disk: 61, free: "142 GB", ok: true },
    { name: "build-01", url: "ssh://dev@build-01.lan", arch: "amd64", docker: "27.1", disk: 34, free: "610 GB", ok: true },
  ],
  activity: [
    { t: "12:03", who: "you", what: "Create", ws: "docs-site", res: "running", cli: "make up PROFILE=minimal NAME=docs-site REPO=https://github.com/acme/docs" },
    { t: "11:58", who: "you", what: "Create", ws: "agent-sandbox", res: "failed: clone needs a token", cli: "make up PROFILE=agent NAME=agent-sandbox REPO=https://github.com/acme/agents" },
    { t: "11:02", who: "system", what: "Check", ws: "legacy-api", res: "container missing", cli: "make ls" },
    { t: "06:11", who: "mira", what: "Start", ws: "ml-notebook", res: "ok", cli: "make up NAME=ml-notebook" },
    { t: "Dec 12", who: "jonas", what: "Stop", ws: "infra-agent", res: "ok", cli: "make stop NAME=infra-agent" },
  ],
  pwShown: {},
};
S.workspaces[2].steps = STEP_DEFS.map((d, i) => ({ k: d.k, s: [4, 2, 3, 0, 0][i], st: i < 3 ? "done" : i === 3 ? "run" : "wait" }));

const PW = { "api-server": "mock-password-not-real-01", "data-lab": "mock-password-not-real-02", "gpu-train": "mock-password-not-real-03" };
const pw = (n) => PW[n] || (PW[n] = Array.from({ length: 24 }, () => "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789"[Math.floor(Math.random() * 54)]).join(""));
const ws = (n) => S.workspaces.find((w) => w.name === n);
const mine = () => S.workspaces.filter((w) => w.owner === "you" && w.host === S.host && !S.empty);
const team = () => S.workspaces.filter((w) => w.owner !== "you" && w.host === S.host);
const envPath = (w) => `~/.config/ws/${w.host === "local" ? "local-3af30791f274" : "ssh-8c41d02be9a7"}/${w.name}.env`;
const totalSecs = (w) => (w.steps || []).reduce((a, s) => a + s.s, 0);

/* ---------- labels ---------- */
const STATE = {
  running: "Running", stopped: "Stopped", creating: "Creating", failed: "Clone failed",
  drift: "Container missing", starting: "Starting", stopping: "Stopping", deleting: "Deleting",
};
const stateHtml = (w) => {
  const t = w.state === "creating" ? `Creating ${fmt(totalSecs(w))}` : `${STATE[w.state]}${["running", "stopped"].includes(w.state) ? ` · ${w.since}` : ""}`;
  return `<span class="st ${w.state}"><i class="dot"></i>${t}</span>`;
};
const fmt = (s) => `${Math.floor(s / 60)}:${String(Math.round(s % 60)).padStart(2, "0")}`;
const needsYou = (w) => w.state === "failed" || w.state === "drift";

/* primary action + menu per state */
function actions(w) {
  const p = PROFILES[w.profile];
  const open = p.ide ? { id: "open", label: p.ide.label === "dashboards" ? "Open dashboards" : "Open IDE", icon: p.ide.label === "dashboards" ? "dash" : "ide" } : { id: "term", label: "Copy shell command", icon: "term" };
  const prim = {
    running: open,
    stopped: { id: "start", label: "Start", icon: "play" },
    creating: { id: "view", label: "Follow progress", icon: "log" },
    failed: { id: "fix", label: "Fix & retry", icon: "wrench" },
    drift: { id: "repair", label: "Repair", icon: "wrench" },
    starting: { id: "view", label: "Starting…", icon: "log", disabled: true },
    stopping: { id: "view", label: "Stopping…", icon: "log", disabled: true },
  }[w.state] || { id: "view", label: "Details", icon: "log" };
  const run = w.state === "running", busy = ["creating", "starting", "stopping"].includes(w.state);
  const items = [
    p.ide && { id: "open", label: prim.id === "open" ? null : open.label, icon: open.icon, disabled: !run },
    { id: "term", label: "Copy shell command", icon: "term", hint: "make shell", disabled: !run },
    { id: "pw", label: "Copy password", icon: "key", disabled: !p.ide },
    "-",
    run ? { id: "stop", label: "Stop", icon: "stop", hint: "home kept" } : { id: "start", label: "Start", icon: "play", disabled: busy || w.state === "drift" },
    { id: "restart", label: "Restart", icon: "restart", disabled: !run },
    { id: "log", label: "View log", icon: "log" },
    "-",
    { id: "clone", label: "Clone settings", icon: "clone" },
    { id: "template", label: "Save as template", icon: "tpl" },
    "-",
    { id: "delete", label: "Delete…", icon: "trash", danger: true, disabled: busy },
  ].filter((x) => x && (x === "-" || x.label) && !(x.id === prim.id && x.id !== "start"));
  return { prim, items: items.filter((x, i, a) => !(x === "-" && (i === 0 || a[i - 1] === "-"))) };
}

function split(w, ghost) {
  const { prim, items } = actions(w);
  const mid = `m-${w.name}`;
  return `<div class="split${ghost ? " ghost" : ""}">
    <button class="btn sm" data-act="${prim.id}" data-ws="${esc(w.name)}" ${prim.disabled ? "disabled" : ""}>${ic(prim.icon)}${prim.label}</button>
    <button class="btn sm caret" aria-haspopup="menu" aria-expanded="false" aria-controls="${mid}" aria-label="More actions for ${esc(w.name)}" data-menu="${mid}">${ic("chev")}</button>
    <div class="menu" role="menu" id="${mid}">${items.map((x) => x === "-" ? `<div class="sep" role="separator"></div>` :
      `<button role="menuitem" class="${x.danger ? "danger" : ""}" data-act="${x.id}" data-ws="${esc(w.name)}" ${x.disabled ? "disabled" : ""}>${ic(x.icon)}${x.label}${x.hint ? `<span class="hint">${x.hint}</span>` : ""}</button>`).join("")}</div>
  </div>`;
}

/* timing bar: segment width = seconds, same scale on every row */
const SCALE = 150 / 60; // px per second, 60s fills the bar
function tbar(w) {
  if (!w.steps) return "";
  const segs = w.steps.filter((s) => s.s > 0).map((s) => `<i class="${s.st === "err" ? "fail" : s.st === "run" ? "live" : s.k === "clone" ? "clone" : ""}" style="width:${Math.max(2, s.s * SCALE)}px" title="${STEP_DEFS.find((d) => d.k === s.k).label}: ${s.s}s"></i>`).join("");
  return `<div class="tbar" role="img" aria-label="Last run took ${totalSecs(w)} seconds">${segs}</div><div class="tlabel">${w.state === "creating" ? "running" : "last run"} · ${totalSecs(w)}s</div>`;
}

/* ---------- views ---------- */
const V = {};

V.workspaces = (q) => {
  const tab = q.get("tab") || "yours";
  const list = tab === "team" ? team() : mine().filter((w) => tab !== "stopped" || w.state === "stopped");
  const host = S.hosts.find((h) => h.name === S.host);
  const head = `<div class="top"><div><h1>Workspaces<span class="meta">${mine().length + team().length} on ${host.name}</span></h1>
      <p class="lede">Each workspace is a container plus a home volume. Stopping keeps everything in the home; only Delete removes it.</p></div>
    <div class="row-gap"><a class="btn ghost" href="#/templates">${ic("tpl")}From template</a><a class="btn" href="#/new">${ic("plus")}New workspace</a></div></div>`;
  const tabs = `<div class="tabs" role="tablist">${[["yours", "Yours", mine().length], ["team", "Team", team().length], ["stopped", "Stopped", mine().filter((w) => w.state === "stopped").length]].map(([k, l, n]) =>
    `<button role="tab" aria-selected="${tab === k}" data-tab="${k}">${l}<span class="n">${String(n).padStart(2, "0")}</span></button>`).join("")}</div>`;
  if (S.empty && tab === "yours") return head + tabs + emptyState();
  if (!list.length) return head + tabs + `<p class="lede" style="margin-top:28px">Nothing here. ${tab === "stopped" ? "All your workspaces are running or busy." : ""}</p>`;
  const rows = list.map((w) => {
    const isTeam = w.owner !== "you";
    return `<tr class="row${isTeam ? " team" : ""}${needsYou(w) ? " attn" : ""}" data-row="${esc(w.name)}">
      <td class="fr c-frame">${w.id}</td>
      <td><span class="fr-inline">${w.id}</span><a class="nm" href="#/w/${esc(w.name)}">${esc(w.name)}</a><div class="sub">${isTeam ? `<span class="owner"><span class="avatar">${w.owner[0].toUpperCase()}</span>${w.owner}</span>${w.port ? ` · port <code>${w.port}</code>` : ""}` : w.state === "creating" ? `step ${w.steps.findIndex((s) => s.st === "run") + 1} of 5 · ${STEP_DEFS[w.steps.findIndex((s) => s.st === "run")]?.label.toLowerCase() || "finishing"}` : w.repo ? `<code>~/workspace/${esc(w.dir)}</code>${w.branch ? ` · <code>${esc(w.branch)}</code>` : ""}` : `Home kept, <code>${w.size} GB</code>`}</div></td>
      <td class="c-profile">${w.profile}<div class="sub"><code>${PROFILES[w.profile].digest.replace(/^sha256:(\w{4})\w*/, "$1")}</code></div></td>
      <td>${stateHtml(w)}${needsYou(w) && !isTeam ? `<div class="why">${w.state === "failed" ? "Private repo: needs a token." : "Container gone, home kept."}</div>` : ""}</td>
      <td class="c-timing">${tbar(w)}</td>
      <td>${isTeam ? `<a class="btn sm ghost" href="#/w/${esc(w.name)}">View</a>` : split(w, w.state !== "running")}</td></tr>`;
  }).join("");
  return head + tabs + `<div class="sheet-wrap" style="position:relative"><table class="frames"><thead><tr><th class="c-frame">Frame</th><th>Workspace</th><th class="c-profile">Profile</th><th>State</th><th class="c-timing">Step timing</th><th><span class="hidden">Actions</span></th></tr></thead><tbody>${rows}</tbody></table><div id="rings"></div></div>`;
};

function emptyState() {
  return `<div class="empty"><div><h2>Your first workspace takes about a minute.</h2>
    <p>Pick where the code comes from. OpenBake builds the container from a tested profile, clones the repo into <code>~/workspace</code> and opens it in your browser.</p>
    <p>Prefer the terminal? Everything here is <code>make up</code> underneath.</p></div>
    <div class="starts">
      <a class="start" href="#/new?src=repo">${ic("repo")}<div><b>From a Git repository</b><span>Paste a URL; private repos use a token from your env file.</span></div>${ic("arrow", "i arrow")}</a>
      <a class="start" href="#/templates">${ic("tpl")}<div><b>From a team template</b><span>2 templates saved by your team.</span></div>${ic("arrow", "i arrow")}</a>
      <a class="start" href="#/new?src=blank">${ic("box")}<div><b>Empty workspace</b><span>Just a profile: minimal, devbox, data or agent.</span></div>${ic("arrow", "i arrow")}</a>
    </div></div>`;
}

/* ---------- workspace detail ---------- */
V.ws = (q, name) => {
  const w = ws(name);
  if (!w) return `<a class="crumb" href="#/workspaces">${ic("back")}Workspaces</a><h1>Not found</h1><p class="lede">No workspace called ${esc(name)} on ${S.host}. It may have been deleted.</p>`;
  const p = PROFILES[w.profile], isTeam = w.owner !== "you";
  const run = w.state === "running";
  let attn = "";
  if (w.state === "failed") attn = `<div class="alert attn pencil-host">${ic("alert")}<div class="body"><h3>Clone failed: the repository is private and no token is set.</h3>
      <p>Add a token to this workspace's env file, then retry. OpenBake never sees or stores the token; git reads it only when it needs it.</p>
      <div class="copy" style="margin-top:12px"><code>echo 'GH_TOKEN=github_pat_…' >> ${envPath(w)}</code><button data-copy="${envPath(w)}">${ic("copy")}Copy path</button></div>
      <p class="note">Fine-grained token with <b>Contents: read</b> on acme/agents is enough.</p>
      <div class="row-gap" style="margin-top:14px"><button class="btn" data-act="retry" data-ws="${esc(w.name)}">${ic("restart")}I added it, retry clone</button><button class="btn ghost" data-act="log" data-ws="${esc(w.name)}">${ic("log")}View log</button></div></div>${ring()}</div>`;
  if (w.state === "drift") attn = `<div class="alert attn pencil-host">${ic("alert")}<div class="body"><h3>Container ws-${esc(w.name)} is missing.</h3>
      <p>It was removed outside OpenBake (for example with <code>docker rm</code>). The home volume with your files is still there, 2.1 GB.</p>
      <div class="row-gap" style="margin-top:14px"><button class="btn" data-act="repair" data-ws="${esc(w.name)}">${ic("wrench")}Repair: recreate container, keep home</button><button class="btn ghost" data-act="forget" data-ws="${esc(w.name)}">Forget workspace, keep volume</button></div></div>${ring()}</div>`;

  const big = !isTeam && p.ide ? `<div class="big">${ic(p.ide.label === "dashboards" ? "dash" : "ide")}<div><div class="t">${p.ide.label === "dashboards" ? "Dashboards" : "code-server"} in your browser</div><div class="u">http://127.0.0.1:${w.port} · opens ~/workspace/${esc(w.dir)}</div></div><button class="btn" data-act="${run ? "open" : "start"}" data-ws="${esc(w.name)}">${run ? `${ic("ext")}Open` : `${ic("play")}Start and open`}</button></div>` : "";
  const connect = isTeam ? `<div class="panel"><h2>Owned by ${w.owner}</h2><p class="lede">You can see this workspace because it shares the host. Only ${w.owner} can open or change it. It uses ${w.port ? `port ${w.port}` : "no ports"} and ${w.size} GB.</p></div>` :
    `<div class="panel"><h2>Connect<span class="aside">${run ? "Ready" : needsYou(w) ? "Fix the workspace first" : "Start the workspace to connect"}</span></h2>
    <div class="connect">
      <div><label>Terminal</label><div class="copy"><code>make shell NAME=${esc(w.name)}</code><button data-copy="make shell NAME=${esc(w.name)}">${ic("copy")}Copy</button></div>
        <p class="note">Or without make: <code>docker exec -it -u user ws-${esc(w.name)} ws-init bash -l</code></p></div>
      ${p.ide ? `<div><label>Password</label><div class="copy"><code class="pw">${S.pwShown[w.name] ? pw(w.name) : "••••••••••••••••••••••••"}</code><button data-act="reveal" data-ws="${esc(w.name)}">${ic(S.pwShown[w.name] ? "eyeoff" : "eye")}${S.pwShown[w.name] ? "Hide" : "Show"}</button><button data-copy="${pw(w.name)}">${ic("copy")}Copy</button></div>
        <p class="note">Generated once, kept in the env file. <code>make password NAME=${esc(w.name)}</code></p></div>` : `<div><label>Browser IDE</label><p class="note" style="margin-top:0">The ${w.profile} profile has no browser IDE. Use the terminal, or create a devbox workspace.</p></div>`}
    </div></div>`;

  const steps = `<div class="panel"><h2>${w.state === "creating" ? "Creating" : "Last run"}<span class="aside">${totalSecs(w)}s total</span></h2><ol class="steps">${(w.steps || []).map((s, i) => {
      const d = STEP_DEFS[i];
      return `<li class="${s.st}"><span class="ic">${s.st === "done" ? ic("check") : s.st === "err" ? ic("x") : ""}</span><div class="what">${d.label}<small>${d.detail(w)}</small></div><div class="dur"><span class="seg" style="width:${Math.max(2, s.s * 4)}px"></span>${s.st === "wait" ? "—" : `${s.s}s`}</div></li>`; }).join("")}</ol>
    <details class="raw" ${w.state === "creating" || w.state === "failed" ? "open" : ""}><summary>${ic("chev")}Raw log</summary><div class="log">${logFor(w)}</div></details></div>`;

  const survive = isTeam ? "" : `<div class="panel"><h2>What survives</h2><div class="survive">
      <div><b>Stop</b><span class="keep">Home kept</span><span>Container removed, ports freed</span></div>
      <div><b>Image upgrade or repair</b><span class="keep">Home kept</span><span>Container recreated</span></div>
      <div><b>Delete</b><span class="lose">Home deleted</span><span>Container, volume and settings</span></div></div>
      <p class="note">Your checkout lives in the home volume: branches, untracked files and edits survive everything except Delete.</p></div>`;

  const details = `<div class="panel"><h2>Details</h2><dl class="kv">
      <dt>Frame</dt><dd class="tok">${w.id}</dd><dt>Owner</dt><dd>${w.owner}</dd><dt>Host</dt><dd>${w.host}</dd>
      <dt>Profile</dt><dd>${w.profile} <a class="link" href="#/profiles">roles</a></dd><dt>Image</dt><dd class="tok" title="ws-${w.profile}@${p.digest}">ws-${w.profile}@${p.digest}</dd>
      <dt>Repository</dt><dd>${w.repo ? esc(w.repo) : "—"}</dd><dt>Folder</dt><dd class="tok">~/workspace/${esc(w.dir)}</dd>
      <dt>Ports</dt><dd class="tok">${w.port ? `${w.bind}:${w.port}` : "none"}</dd><dt>Home volume</dt><dd><span class="mono">ws-${esc(w.name)}-home</span> · ${w.size} GB</dd>
      ${isTeam ? "" : `<dt>Env file</dt><dd class="tok whole" title="${envPath(w)}">${mid(envPath(w), 30)}</dd><dt>Settings</dt><dd class="tok">${esc((w.envKeys || []).join(", ")) || "—"}</dd>`}
      <dt>Created</dt><dd>${w.created || "—"}</dd></dl></div>`;

  const danger = isTeam ? "" : `<div class="panel danger-zone" id="delete"><h2>${ic("trash")}Delete workspace</h2>
      <p>Removes container <code>ws-${esc(w.name)}</code>, the home volume <code>ws-${esc(w.name)}-home</code> (${w.size} GB) and its settings. This cannot be undone.</p>
      ${w.unpushed ? `<div class="warnline">${ic("alert")}<div><b>Unsaved work in the checkout</b>${esc(w.unpushed)}. Push it first, or it is gone with the volume.</div></div>` : ""}
      <p class="note">Want the setup without the files? <button class="link" data-act="template" data-ws="${esc(w.name)}">Save as template</button> first.</p>
      <div class="confirm-row"><input class="in" id="del-name" placeholder="Type ${esc(w.name)} to confirm" aria-label="Type the workspace name to confirm" autocomplete="off"><button class="btn danger" id="del-go" data-act="delete-now" data-ws="${esc(w.name)}" disabled>Delete</button></div></div>`;

  return `<a class="crumb" href="#/workspaces${isTeam ? "?tab=team" : ""}">${ic("back")}Workspaces</a>
    <div class="top"><div><h1>${esc(w.name)}<span class="edge">${w.id}</span><span class="meta">${w.profile} on ${w.host}</span></h1><div style="margin-top:10px">${stateHtml(w)}</div></div>
    ${isTeam ? "" : `<div class="row-gap">${split(w)}</div>`}</div>
    ${attn ? `<div style="margin-top:24px">${attn}</div>` : ""}
    <div class="grid2"><div>${big}${connect}${steps}${survive}</div><div>${details}${danger}</div></div>`;
};

function logFor(w) {
  const L = [`<span class="a">$ make up PROFILE=${w.profile} NAME=${esc(w.name)}${w.repo ? ` REPO=https://${esc(w.repo)}` : ""}</span>`];
  (w.steps || []).forEach((s, i) => {
    if (s.st === "wait") return;
    const lines = {
      image: [`image ws-${w.profile} ${PROFILES[w.profile].digest} present (signature check planned, T10)`],
      plan: ["tofu plan: docker_volume.home, docker_container.ws (2 to add)"],
      apply: [`docker_volume.home: creation complete [id=ws-${esc(w.name)}-home]`, `docker_container.ws: creation complete [id=ws-${esc(w.name)}]`],
      clone: s.st === "err" ? [`ws-repo: cloning https://${esc(w.repo)} into ~/workspace/${esc(w.dir)}`, `<span class="e">fatal: could not read Username for 'https://github.com': terminal prompts disabled</span>`, `<span class="e">ws-repo: clone failed (exit 5). Private repository? Add GH_TOKEN to ${envPath(w)}</span>`] :
        w.repo ? [`ws-repo: cloning https://${esc(w.repo)} into ~/workspace/${esc(w.dir)}`, s.st === "run" ? "Receiving objects:  63% (812/1288)" : `ws-repo: status=cloned dir=${esc(w.dir)}`] : ["no REPO, skipping"],
      ready: [PROFILES[w.profile].ide ? `<span class="g">ready: http://127.0.0.1:${w.port}</span>` : `<span class="g">ready: make shell NAME=${esc(w.name)}</span>`],
    }[s.k];
    L.push(...lines.map((l) => `${s.st === "run" ? "…" : ""}${l}`));
  });
  return L.join("\n");
}

function ring() {
  return `<svg class="pencil draw" viewBox="0 0 1000 100" preserveAspectRatio="none" aria-hidden="true"><path d="M60 7 C330 1 690 3 972 11 C996 16 997 84 970 92 C700 100 300 98 30 92 C5 87 3 16 34 9 C58 4 96 4 140 6"/></svg>`;
}

/* ---------- new workspace ---------- */
const draft = {};
V.new = (q) => {
  const from = q.get("from") && ws(q.get("from"));
  const tpl = q.get("tpl") && S.templates.find((t) => t.name === q.get("tpl"));
  if (!draft.init || draft.key !== q.toString()) {
    Object.assign(draft, { init: true, key: q.toString(), src: q.get("src") === "blank" ? "blank" : "repo", profile: "devbox", repo: "", name: "", dir: "", host: S.host, port: "", bind: "127.0.0.1", env: "", nameTouched: false });
    const base = from || tpl;
    if (base) Object.assign(draft, { src: base.repo ? "repo" : "blank", profile: base.profile, repo: base.repo ? `https://${base.repo}` : "", dir: base.dir, env: (base.envKeys || []).join("\n"), name: from ? nextName(from.name) : "" , nameTouched: !!from });
  }
  const banner = from ? `<div class="alert info" style="margin-top:20px">${ic("clone")}<div class="body"><h3>Cloning settings from ${esc(from.name)}</h3><p>Profile, repository, folder and settings are copied. Files in its home are not: the new workspace clones the repo fresh. Secrets stay in ${esc(from.name)}'s env file; add them to the new one if needed.</p></div></div>` :
    tpl ? `<div class="alert info" style="margin-top:20px">${ic("tpl")}<div class="body"><h3>From template ${esc(tpl.name)}</h3><p>${esc(tpl.desc)} Image: ${esc(tpl.pin)}.</p></div></div>` : "";
  return `<a class="crumb" href="#/workspaces">${ic("back")}Workspaces</a>
    <div class="top"><div><h1>New workspace</h1><p class="lede">Three choices; the rest has safe defaults. Nothing is created until you press Create.</p></div></div>${banner}
    <div class="grid2"><form class="form" id="new-form" novalidate>
      <section class="fset"><header><h2>Source</h2><p>Where the code comes from.</p></header><div>
        <div class="seg-ctl" role="group" aria-label="Source"><button type="button" data-src="repo" aria-pressed="${draft.src === "repo"}">${ic("repo")}Git repository</button><button type="button" data-src="blank" aria-pressed="${draft.src === "blank"}">${ic("box")}Empty</button><a class="btn sm ghost" style="border:0" href="#/templates">${ic("tpl")}Template…</a></div>
        <div class="field ${draft.src === "repo" ? "" : "hidden"}" style="margin-top:16px"><label for="f-repo">Repository URL</label><input class="in" id="f-repo" name="repo" value="${esc(draft.repo)}" placeholder="https://github.com/acme/payments" spellcheck="false" autocomplete="off"><span class="help">HTTPS or SSH. Never put a token in the URL; private repos read it from the env file.</span></div>
      </div></section>
      <section class="fset"><header><h2>Profile</h2><p>The image, built from Ansible roles and scanned.</p></header><div class="profiles">${Object.entries(PROFILES).map(([k, p]) =>
        `<button type="button" class="pcard" data-profile="${k}" aria-pressed="${draft.profile === k}"><b>${k}</b><span>${p.desc}</span><span class="meta"><code>${p.size}</code> · ${p.ide ? `${p.ide.label} on <code>:${p.ide.port}</code>` : "Terminal only"}</span></button>`).join("")}</div></section>
      <section class="fset"><header><h2>Name</h2><p>Also the container name: <code>ws-&lt;name&gt;</code>.</p></header><div>
        <div class="field"><label for="f-name">Workspace name</label><input class="in" id="f-name" name="name" value="${esc(draft.name)}" placeholder="payments" spellcheck="false" autocomplete="off"><span class="help" id="name-help">Lowercase letters, digits and dashes.</span></div>
        <details class="adv"><summary>${ic("chev")}Advanced: host, folder, ports, settings</summary>
          <div class="inline"><div class="field"><label for="f-host">Docker host</label><select class="in" id="f-host" name="host">${S.hosts.map((h) => `<option ${h.name === draft.host ? "selected" : ""}>${esc(h.name)}</option>`).join("")}</select></div>
          <div class="field"><label for="f-dir">Folder in ~/workspace</label><input class="in" id="f-dir" name="dir" value="${esc(draft.dir)}" placeholder="from the repo name" spellcheck="false"></div>
          <div class="field"><label for="f-port">Host port</label><input class="in" id="f-port" name="port" value="${esc(draft.port)}" placeholder="auto" inputmode="numeric"></div>
          <div class="field"><label for="f-bind">Listen on</label><select class="in" id="f-bind" name="bind"><option value="127.0.0.1" ${draft.bind === "127.0.0.1" ? "selected" : ""}>127.0.0.1 (this machine only)</option><option value="0.0.0.0" ${draft.bind === "0.0.0.0" ? "selected" : ""}>0.0.0.0 (whole network)</option></select></div></div>
          <div class="field"><label for="f-env">Settings (not secrets)</label><textarea class="in" id="f-env" name="env" rows="3" placeholder="LOG_LEVEL=debug" spellcheck="false">${esc(draft.env)}</textarea><span class="help">Plain settings only. Keys that look like secrets (TOKEN, KEY, PASSWORD, SECRET) are refused; put those in the env file.</span></div>
        </details></div></section>
    </form>
    <aside class="plan" id="plan"></aside></div>`;
};
const nextName = (n) => { let i = 2; while (ws(`${n}-${i}`)) i++; return `${n}-${i}`; };
const repoName = (u) => (u.replace(/\.git$/, "").split(/[/:]/).filter(Boolean).pop() || "").toLowerCase().replace(/[^a-z0-9-]/g, "-");

function planHtml() {
  const p = PROFILES[draft.profile];
  const name = draft.name || "", dir = draft.dir || (draft.src === "repo" && repoName(draft.repo)) || "workspace";
  const used = S.workspaces.filter((w) => w.host === draft.host && w.port && ["running", "starting", "creating"].includes(w.state)).map((w) => w.port);
  let port = draft.port ? +draft.port : null;
  let autoPort = null;
  if (p.ide && !port) { autoPort = p.ide.port; while (used.includes(autoPort)) autoPort++; }
  const effPort = port || autoPort;
  const checks = [];
  const nameOk = /^[a-z][a-z0-9-]{0,30}$/.test(name);
  checks.push(!name ? ["pending", "Name: waiting"] : !nameOk ? ["bad", "Name: lowercase letters, digits and dashes, starting with a letter"] : ws(name) ? ["bad", `Name: ${name} already exists on ${draft.host}`] : ["ok", `Name ${name} is free`]);
  if (draft.src === "repo") {
    const r = draft.repo.trim();
    checks.push(!r ? ["pending", "Repository: waiting"] : /\/\/[^/]*@/.test(r) && !/^ssh:/.test(r) ? ["bad", "Repository URL contains credentials. Remove them; use the env file."] :
      !/^(https:\/\/|ssh:\/\/|git@)/.test(r) ? ["bad", "Repository: use an https:// or ssh URL"] :
      /acme\/(agents|payments|infra)/.test(r) ? ["warn", `Private repository: add GH_TOKEN to the env file before or after creating. <button type="button" class="link" data-copy="~/.config/ws/local-3af30791f274/${esc(name) || "&lt;name&gt;"}.env">Copy path</button>`] : ["ok", "Repository is reachable"]);
  }
  if (p.ide) checks.push(port && used.includes(port) ? ["bad", `Port ${port} is used by ${S.workspaces.find((w) => w.port === port && w.host === draft.host).name}`] : ["ok", `Port ${effPort} is free${autoPort && autoPort !== p.ide.port ? ` (${p.ide.port} is taken, picked the next one)` : ""}`]);
  const envBad = draft.env.split("\n").map((l) => l.trim()).filter(Boolean).filter((l) => /(pass|secret|token|key)/i.test(l.split("=")[0]));
  if (envBad.length) checks.push(["bad", `${esc(envBad.map((l) => l.split("=")[0]).join(", "))} looks like a secret. Put it in the env file instead.`]);
  if (draft.bind === "0.0.0.0") checks.push(["warn", "Listening on the whole network: anyone who can reach this host can try the password."]);
  const blocked = checks.some((c) => c[0] === "bad" || c[0] === "pending");
  const cli = `make up PROFILE=${draft.profile} NAME=${name || "<name>"}${draft.src === "repo" && draft.repo ? ` REPO=${draft.repo}` : ""}${draft.dir ? ` DIR=${draft.dir}` : ""}${draft.bind !== "127.0.0.1" ? ` BIND=${draft.bind}` : ""}${draft.host !== "local" ? ` DOCKER_HOST=${S.hosts.find((h) => h.name === draft.host).url}` : ""}`;
  return `<div class="panel"><h2>What will happen</h2><ol>
      <li><span>Use image <code>ws-${draft.profile}@${p.digest}</code>, already on ${draft.host}</span></li>
      <li><span>Create home volume <code>ws-${esc(name) || "&lt;name&gt;"}-home</code>; it outlives stop and upgrades</span></li>
      <li><span>Create container <code>ws-${esc(name) || "&lt;name&gt;"}</code>${effPort ? `, ${p.ide.label} on <code>${draft.bind}:${effPort}</code>` : ""}</span></li>
      ${draft.src === "repo" ? `<li><span>Clone into <code>~/workspace/${esc(dir)}</code></span></li>` : ""}
      <li><span>Open ${p.ide ? p.ide.label : "a shell"} in that folder</span></li></ol>
    <ul class="checks">${checks.map(([k, t]) => `<li class="${k === "warn" ? "" : k}">${ic(k === "ok" ? "check" : k === "bad" ? "x" : k === "warn" ? "alert" : "circle")}<span>${t}</span></li>`).join("")}</ul>
    <button class="btn" style="width:100%;justify-content:center;margin-top:18px" id="create" ${blocked ? "disabled" : ""}>${ic("plus")}Create workspace</button>
    <div class="cli"><p class="note">Same thing from a terminal:</p><div class="copy"><code>${esc(cli)}</code><button data-copy="${esc(cli)}">${ic("copy")}</button></div></div></div>`;
}

/* ---------- save as template ---------- */
V.template = (q, name) => {
  const w = ws(name);
  if (!w) return V.ws(q, name);
  return `<a class="crumb" href="#/w/${esc(w.name)}">${ic("back")}${esc(w.name)}</a>
    <div class="top"><div><h1>Save as template</h1><p class="lede">A template is a recipe: the settings to make this workspace again. It never contains files from the home or anything from the env file.</p></div></div>
    <div class="grid2"><form class="form" id="tpl-form">
      <section class="fset"><header><h2>Name</h2><p>Teammates see this in Templates.</p></header><div>
        <div class="field"><label for="t-name">Template name</label><input class="in" id="t-name" value="${esc(w.name)}" spellcheck="false"></div>
        <div class="field"><label for="t-desc">Description</label><input class="in" id="t-desc" value="${esc(w.profile)} with ${esc(w.repo || "no repository")}"></div></div></section>
      <section class="fset"><header><h2>Include</h2><p>Untick what each person should choose themselves.</p></header><div class="checks" style="margin-top:0">
        <label class="start" style="cursor:default"><input type="checkbox" checked disabled> <div><b>Profile ${w.profile}</b><span>Always included.</span></div></label>
        <label class="start"><input type="checkbox" checked id="t-repo"> <div><b>Repository and folder</b><span>${esc(w.repo || "none")} → ~/workspace/${esc(w.dir)}</span></div></label>
        <label class="start"><input type="checkbox" checked> <div><b>Settings</b><span class="mono">${esc((w.envKeys || []).join(", ")) || "none"}</span></div></label>
        <label class="start"><input type="checkbox"> <div><b>Listen address and port</b><span>${w.bind}${w.port ? `:${w.port}` : ""}; usually better left on auto</span></div></label></div></section>
      <section class="fset"><header><h2>Image</h2><p>Pin for reproducibility, or follow rebuilds.</p></header><div>
        <div class="seg-ctl" role="group" aria-label="Image"><button type="button" data-pin="pin" aria-pressed="true">Pin ${PROFILES[w.profile].digest}</button><button type="button" data-pin="latest" aria-pressed="false">Latest build of ${w.profile}</button></div>
        <p class="note">Pinned templates keep working after an image rebuild; latest picks up security fixes automatically.</p></div></section>
    </form>
    <aside class="plan"><div class="panel"><h2>Never included</h2><ul class="checks">
      <li class="no">${ic("x")}<span>Files in the home volume (${w.size} GB), including uncommitted work</span></li>
      <li class="no">${ic("x")}<span>Env file: tokens, API keys and the password</span></li>
      <li class="no">${ic("x")}<span>Owner and host</span></li></ul>
      <button class="btn" style="width:100%;justify-content:center;margin-top:18px" data-act="save-tpl" data-ws="${esc(w.name)}">${ic("tpl")}Save template</button></div></aside></div>`;
};

/* ---------- templates / profiles / hosts / activity ---------- */
V.templates = () => `<div class="top"><div><h1>Templates<span class="meta">${S.templates.length} saved</span></h1><p class="lede">Recipes for new workspaces. Save one from any workspace's menu; it never carries files or secrets.</p></div></div>
  <table class="list"><thead><tr><th>Template</th><th>Profile · image</th><th>Repository</th><th>By</th><th>Used</th><th></th></tr></thead><tbody>
  ${S.templates.map((t) => `<tr><td><b>${esc(t.name)}</b><div class="sub" style="font-family:var(--sans);font-size:13px">${esc(t.desc)}</div></td><td>${t.profile}<div class="sub">${esc(t.pin)}</div></td><td class="mono">${esc(t.repo || "—")}</td><td>${t.by}</td><td class="mono">${t.uses}×</td>
    <td><div class="split ghost"><a class="btn sm" href="#/new?tpl=${encodeURIComponent(t.name)}">Use</a><button class="btn sm caret" aria-haspopup="menu" aria-expanded="false" data-menu="tm-${esc(t.name)}" aria-label="More actions for ${esc(t.name)}">${ic("chev")}</button>
    <div class="menu" role="menu" id="tm-${esc(t.name)}"><button role="menuitem" data-copy="make up PROFILE=${t.profile} NAME=<name>${t.repo ? ` REPO=https://${esc(t.repo)}` : ""}">${ic("term")}Copy make command</button><button role="menuitem" ${t.by !== "you" ? "disabled" : ""} data-act="del-tpl" data-ws="${esc(t.name)}" class="danger">${ic("trash")}Delete template</button></div></div></td></tr>`).join("")}
  </tbody></table>
  <h2 style="margin-top:36px">Start from a profile</h2><p class="lede">No template needed: every profile works on its own.</p>
  <table class="list"><tbody>${Object.entries(PROFILES).map(([k, p]) => `<tr><td><b>${k}</b><div class="sub" style="font-family:var(--sans);font-size:13px">${p.desc}</div></td><td class="mono">${p.digest}</td><td><a class="btn sm ghost" href="#/new?src=blank&profile=${k}">Use</a></td></tr>`).join("")}</tbody></table>`;

V.profiles = () => `<div class="top"><div><h1>Profiles<span class="meta">4 images</span></h1><p class="lede">Each profile is an image built from Ansible roles, pinned, scanned and tested before you can use it. Changing roles is a pull request, not a click.</p></div></div>
  <table class="list"><thead><tr><th>Profile</th><th>Ansible roles</th><th>Image</th><th>Size</th><th>Scan</th><th></th></tr></thead><tbody>
  ${Object.entries(PROFILES).map(([k, p]) => `<tr><td><b>${k}</b><div class="sub" style="font-family:var(--sans);font-size:13px">${p.desc}</div></td><td>${p.roles.map((r) => `<span class="tag builtin">${r}</span>`).join(" ")}</td><td class="mono">${p.digest}<div class="sub">built ${p.built}</div></td><td class="mono">${p.size}</td><td>${p.scan}</td>
  <td><button class="btn sm ghost" data-copy="make image PROFILE=${k}">${ic("term")}Copy rebuild command</button></td></tr>`).join("")}</tbody></table>`;

V.hosts = () => `<div class="top"><div><h1>Hosts<span class="meta">${S.hosts.length} Docker hosts</span></h1><p class="lede">Where workspaces run: this machine, or any server with Docker that you reach over SSH.</p></div><button class="btn" data-act="add-host">${ic("plus")}Add host</button></div>
  <table class="list"><thead><tr><th>Host</th><th>Endpoint</th><th>Arch · Docker</th><th>Disk</th><th>Workspaces</th><th></th></tr></thead><tbody>
  ${S.hosts.map((h) => `<tr><td><span class="st running"><i class="dot"></i><b>${esc(h.name)}</b></span></td><td class="mono">${esc(h.url)}</td><td>${h.arch} · ${h.docker}</td><td><div class="tbar" style="width:120px"><i style="width:${h.disk}%"></i></div><div class="tlabel">${h.disk}% used · ${h.free} free</div></td><td class="mono">${S.workspaces.filter((w) => w.host === h.name).length}</td>
  <td><button class="btn sm ghost" data-act="use-host" data-ws="${esc(h.name)}" ${h.name === S.host ? "disabled" : ""}>${h.name === S.host ? "Current" : "Switch to"}</button></td></tr>`).join("")}</tbody></table>
  <div class="panel ${S.addingHost ? "" : "hidden"}" id="add-host" style="margin-top:20px"><h2>Add an SSH host</h2>
    <div class="inline"><div class="field"><label for="h-name">Name</label><input class="in" id="h-name" value="build-02"></div><div class="field"><label for="h-url">SSH address</label><input class="in" id="h-url" value="ssh://dev@build-02.lan"></div></div>
    <p class="note">Uses your SSH agent and known_hosts. The user must be in the docker group on that server.</p>
    <ul class="checks" id="host-checks"></ul><div class="row-gap" style="margin-top:14px"><button class="btn" data-act="check-host">Check connection</button></div></div>`;

V.activity = () => `<div class="top"><div><h1>Activity</h1><p class="lede">Everything done on ${S.host}, from this UI or the terminal. Each line has its command.</p></div></div>
  <table class="list"><thead><tr><th>When</th><th>Who</th><th>Action</th><th>Workspace</th><th>Result</th><th>Command</th></tr></thead><tbody>
  ${S.activity.map((a) => `<tr><td class="mono">${a.t}</td><td>${a.who}</td><td>${a.what}</td><td>${ws(a.ws) ? `<a class="link" href="#/w/${esc(a.ws)}">${esc(a.ws)}</a>` : esc(a.ws)}</td><td class="${/fail|missing/.test(a.res) ? "lose" : ""}">${esc(a.res)}</td><td><code>${esc(a.cli)}</code></td></tr>`).join("")}</tbody></table>`;

/* ---------- chrome ---------- */
function chrome(route) {
  const yours = S.workspaces.filter((w) => w.owner === "you").length;
  document.getElementById("rail-sub").textContent = `${S.host} · ${S.empty ? 0 : mine().length} of ${S.empty ? team().length : mine().length + team().length} yours`;
  const cur = { ws: "workspaces", new: "workspaces", template: "workspaces", server: "servers", run: "runs", hosts: "inventories" }[route] || route;
  const total = S.empty ? team().length : mine().length + team().length;
  const groups = typeof navGroups === "function" ? navGroups(total) : [["", [["workspaces", "Workspaces", total, "box"]]]];
  document.getElementById("nav").innerHTML = groups.map(([g, items]) => `${g ? `<span class="nav-g">${g}</span>` : ""}${items.map(([k, l, n, icon, attn]) =>
    `<a href="#/${k}" ${cur === k ? 'aria-current="page"' : ""}>${ic(icon)}${l}<span class="n${attn ? " attn" : ""}">${attn ? `${attn} need you` : String(n).padStart(2, "0")}</span></a>`).join("")}`).join("");
  if (innerWidth < 780) document.querySelector(".nav [aria-current]")?.scrollIntoView({ block: "nearest", inline: "center" });
  const h = S.hosts.find((x) => x.name === S.host);
  document.getElementById("rail-foot").innerHTML = `<button class="host-pick" data-act="cycle-host" title="Switch host">${ic("server")}${esc(h.name)}<span style="margin-left:auto">${ic("chev")}</span></button>
    <span class="ok"><i class="dot"></i>Docker ${h.docker} ok</span> · ${h.arch}<br>Disk ${h.disk}% · ${h.free} free<br><button data-act="toggle-empty">${S.empty ? "Back to demo data" : "Show first-run state"}</button><br>Prototype, synthetic data`;
  void yours;
}

/* ---------- router ---------- */
function parse() {
  const [path, qs] = (location.hash.slice(1) || "/workspaces").split("?");
  const parts = path.split("/").filter(Boolean);
  const q = new URLSearchParams(qs || "");
  if (parts[0] === "w" && parts[2] === "template") return { r: "template", q, a: decodeURIComponent(parts[1]) };
  if (parts[0] === "w") return { r: "ws", q, a: decodeURIComponent(parts[1]) };
  return { r: Object.hasOwn(V, parts[0] || "") ? parts[0] : "workspaces", q, a: parts[1] && decodeURIComponent(parts[1]) };
}
let lastRoute = "";
function render(opts = {}) {
  const { r, q, a } = parse();
  if (r === "new" && q.get("profile") && !draft.init) draft.profile = q.get("profile");
  chrome(r);
  const view = document.getElementById("view");
  const y = window.scrollY;
  view.innerHTML = V[r](q, a);
  if (r === "new") { if (Object.hasOwn(PROFILES, q.get("profile") || "")) draft.profile = q.get("profile"), (view.querySelector(`[data-profile="${draft.profile}"]`) || {}).ariaPressed = "true"; refreshPlan(); }
  const key = location.hash;
  if (key !== lastRoute && !opts.keepScroll) { window.scrollTo(0, 0); view.focus({ preventScroll: true }); } else window.scrollTo(0, y);
  lastRoute = key;
  drawRings(!opts.keepScroll);
}
function refreshPlan() {
  document.querySelectorAll("[data-profile]").forEach((b) => b.setAttribute("aria-pressed", b.dataset.profile === draft.profile));
  const plan = document.getElementById("plan");
  if (plan) plan.innerHTML = planHtml();
}

/* rings around rows that need you */
const drawn = new Set();
function drawRings(animate) {
  const host = document.getElementById("rings");
  if (!host) return;
  const wrap = host.parentElement, wb = wrap.getBoundingClientRect();
  host.innerHTML = "";
  wrap.querySelectorAll("tr.attn").forEach((tr) => {
    const b = tr.getBoundingClientRect();
    const d = document.createElement("div");
    const inset = innerWidth < 780 ? 6 : 12;
    d.style.cssText = `position:absolute;left:-${inset}px;right:-${inset}px;top:${b.top - wb.top - 4}px;height:${b.height + 8}px;pointer-events:none`;
    d.innerHTML = ring();
    const fresh = !drawn.has(tr.dataset.row);
    if (!(animate && fresh)) d.querySelector("svg").classList.remove("draw");
    drawn.add(tr.dataset.row);
    host.appendChild(d);
  });
}
addEventListener("resize", () => drawRings(false));

/* ---------- simulation ---------- */
const TICK = 250, SPEED = 2.2; // simulated seconds per real second
function runSteps(w, durations, from = 0, failAt = null) {
  w.steps = STEP_DEFS.map((d, i) => ({ k: d.k, s: i < from ? (w.steps?.[i]?.s ?? 0) : 0, st: i < from ? "done" : i === from ? "run" : "wait" }));
  w.state = "creating";
  let i = from, el = 0;
  const t = setInterval(() => {
    el += (TICK / 1000) * SPEED;
    w.steps[i].s = Math.round(el);
    if (el >= durations[i] && i === failAt) {
      clearInterval(t); w.steps[i].s = durations[i]; w.steps[i].st = "err"; w.state = "failed"; w.since = "now";
      w.why = "The repository is private and no token is set.";
      S.activity[0].res = "failed: clone needs a token";
      softRender(); return toast(`${w.name}: clone needs a token`, envPath(w));
    }
    if (el >= durations[i]) {
      w.steps[i].s = durations[i]; w.steps[i].st = "done"; i++; el = 0;
      if (i >= STEP_DEFS.length) { clearInterval(t); w.state = "running"; w.since = "now"; w.why = ""; toast(`${w.name} is ready`, PROFILES[w.profile].ide ? `http://127.0.0.1:${w.port}` : `make shell NAME=${w.name}`); }
      else w.steps[i].st = "run";
    }
    softRender();
  }, TICK);
}
function softRender() {
  const { r, a } = parse();
  if (["workspaces", "ws", "runs", "run", "servers", "server"].includes(r)) {
    if (document.querySelector(".menu.open") || document.activeElement?.id === "del-name") return;
    render({ keepScroll: true });
  }
}
function setState(w, mid, end, ms, msg) {
  w.state = mid; softRender();
  setTimeout(() => { w.state = end; w.since = "now"; softRender(); msg && toast(...msg); }, ms);
}
function toast(text, cmd) {
  const t = document.createElement("div");
  t.className = "toast";
  t.innerHTML = `${ic("check")}<span>${esc(text)}${cmd ? ` <code>${esc(cmd)}</code>` : ""}</span>`;
  document.getElementById("toasts").appendChild(t);
  setTimeout(() => t.remove(), 4200);
}
function copy(text) { navigator.clipboard?.writeText(text).catch(() => {}); toast("Copied", text.length > 60 ? text.slice(0, 57) + "…" : text); }

/* ---------- actions ---------- */
function act(id, name, el) {
  const w = ws(name);
  switch (id) {
    case "open": return toast(`Opening ${PROFILES[w.profile].ide.label}`, `http://127.0.0.1:${w.port}`);
    case "term": return copy(`make shell NAME=${name}`);
    case "pw": return copy(pw(name));
    case "reveal": S.pwShown[name] = !S.pwShown[name]; return render({ keepScroll: true });
    case "start": if (w.state === "running") return; setState(w, "starting", "running", 1800, [`${name} started`, `make up NAME=${name}`]); if (parse().r === "workspaces") return; return;
    case "stop": return setState(w, "stopping", "stopped", 1500, [`${name} stopped · home kept (${w.size} GB)`, `make stop NAME=${name}`]);
    case "restart": return setState(w, "starting", "running", 2200, [`${name} restarted`, `make stop NAME=${name} && make up NAME=${name}`]);
    case "view": case "log": location.hash = `#/w/${encodeURIComponent(name)}`; setTimeout(() => { const d = document.querySelector("details.raw"); if (d) { d.open = true; d.scrollIntoView({ behavior: "smooth", block: "center" }); } }, 30); return;
    case "fix": location.hash = `#/w/${encodeURIComponent(name)}`; return;
    case "retry": drawn.delete(name); return runSteps(w, [w.steps[0].s, w.steps[1].s, w.steps[2].s, 7, 2], 3);
    case "repair": drawn.delete(name); location.hash = `#/w/${encodeURIComponent(name)}`; return runSteps(w, [3, 2, 3, 1, 3], 0);
    case "forget": S.workspaces = S.workspaces.filter((x) => x !== w); location.hash = "#/workspaces"; return toast(`${name} forgotten · volume ws-${name}-home kept`, `docker volume rm ws-${name}-home  # to free 2.1 GB later`);
    case "clone": draft.init = false; location.hash = `#/new?from=${encodeURIComponent(name)}`; return;
    case "template": location.hash = `#/w/${encodeURIComponent(name)}/template`; return;
    case "delete": location.hash = `#/w/${encodeURIComponent(name)}`; setTimeout(() => { const z = document.getElementById("delete"); z?.scrollIntoView({ behavior: "smooth", block: "center" }); document.getElementById("del-name")?.focus({ preventScroll: true }); }, 60); return;
    case "delete-now": w.state = "deleting"; location.hash = "#/workspaces"; setTimeout(() => { S.workspaces = S.workspaces.filter((x) => x !== w); S.activity.unshift({ t: "now", who: "you", what: "Delete", ws: name, res: "ok", cli: `make down NAME=${name} CONFIRM=yes` }); render({ keepScroll: true }); toast(`${name} deleted`, `make down NAME=${name} CONFIRM=yes`); }, 1200); return;
    case "save-tpl": {
      const tn = document.getElementById("t-name").value.trim() || name;
      const pinLatest = document.querySelector('[data-pin="latest"]').getAttribute("aria-pressed") === "true";
      S.templates.unshift({ name: tn, desc: document.getElementById("t-desc").value, profile: w.profile, pin: pinLatest ? "latest build" : PROFILES[w.profile].digest, repo: document.getElementById("t-repo").checked ? w.repo : "", dir: w.dir, envKeys: w.envKeys || [], by: "you", uses: 0 });
      location.hash = "#/templates"; return toast(`Template ${tn} saved`, "no files, no secrets");
    }
    case "del-tpl": S.templates = S.templates.filter((t) => t.name !== name); render({ keepScroll: true }); return toast(`Template ${name} deleted`);
    case "use-host": S.host = name; location.hash = "#/workspaces"; return render();
    case "cycle-host": S.host = S.hosts[(S.hosts.findIndex((h) => h.name === S.host) + 1) % S.hosts.length].name; render(); return toast(`Switched to ${S.host}`, S.hosts.find((h) => h.name === S.host).url);
    case "toggle-empty": S.empty = !S.empty; location.hash = "#/workspaces"; return render();
    case "add-host": S.addingHost = true; render({ keepScroll: true }); document.getElementById("h-name").focus(); return;
    case "check-host": {
      const list = ["SSH connects with your agent", "Host key is in known_hosts", "Docker answers (27.3, amd64)", "Free disk 410 GB", "No port conflicts with existing workspaces"];
      const ul = document.getElementById("host-checks"); ul.innerHTML = "";
      list.forEach((t, i) => setTimeout(() => { ul.insertAdjacentHTML("beforeend", `<li class="ok">${ic("check")}<span>${t}</span></li>`); if (i === list.length - 1) { S.hosts.push({ name: document.getElementById("h-name").value, url: document.getElementById("h-url").value, arch: "amd64", docker: "27.3", disk: 12, free: "410 GB", ok: true }); S.addingHost = false; setTimeout(() => { render({ keepScroll: true }); toast("Host added", "DOCKER_HOST=" + S.hosts.at(-1).url + " make ls"); }, 600); } }, 350 * (i + 1)));
      return;
    }
  }
  if (typeof opsAct === "function") return opsAct(id, name, el);
}

function create() {
  const p = PROFILES[draft.profile];
  const used = S.workspaces.filter((w) => w.host === draft.host && w.port).map((w) => w.port);
  let port = draft.port ? +draft.port : null;
  if (p.ide && !port) { port = p.ide.port; while (used.includes(port)) port++; }
  const dir = draft.dir || (draft.src === "repo" && repoName(draft.repo)) || "workspace";
  const repo = draft.src === "repo" ? draft.repo.replace(/^https:\/\//, "").replace(/\.git$/, "") : "";
  const n = S.workspaces.filter((w) => w.owner === "you").length + 1;
  const w = { id: `${String(n).padStart(2, "0")}A`, name: draft.name, owner: "you", host: draft.host, profile: draft.profile, repo, dir, branch: "main", state: "creating", since: "now", port: p.ide ? port : null, bind: draft.bind, size: 0.1, envKeys: draft.env.split("\n").map((l) => l.trim()).filter(Boolean), steps: null, created: "Dec 13, now" };
  S.workspaces.unshift(w);
  const priv = /acme\/(agents|payments|infra)/.test(repo);
  S.activity.unshift({ t: "now", who: "you", what: "Create", ws: w.name, res: "running", cli: `make up PROFILE=${w.profile} NAME=${w.name}${repo ? ` REPO=https://${repo}` : ""}` });
  draft.init = false;
  location.hash = `#/w/${encodeURIComponent(w.name)}`;
  runSteps(w, [2, 2, 3, repo ? (priv ? 3 : 8) : 0.5, 2], 0, priv ? 3 : null);
}

/* ---------- events ---------- */
document.addEventListener("click", (e) => {
  const m = e.target.closest("[data-menu]");
  document.querySelectorAll(".menu.open").forEach((x) => { if (!m || x.id !== m.dataset.menu) { x.classList.remove("open"); x.previousElementSibling?.setAttribute("aria-expanded", "false"); } });
  if (m) { const menu = document.getElementById(m.dataset.menu); const open = menu.classList.toggle("open"); m.setAttribute("aria-expanded", open); if (open) menu.querySelector("button:not([disabled])")?.focus(); return; }
  const c = e.target.closest("[data-copy]"); if (c) { e.preventDefault(); return copy(c.dataset.copy); }
  const a = e.target.closest("[data-act]"); if (a && !a.disabled) { e.preventDefault(); return act(a.dataset.act, a.dataset.ws, a); }
  const t = e.target.closest("[data-tab]"); if (t) { location.hash = `#/workspaces?tab=${t.dataset.tab}`; return; }
  const s = e.target.closest("[data-src]"); if (s) { draft.src = s.dataset.src; render({ keepScroll: true }); return; }
  const pf = e.target.closest("[data-profile]"); if (pf) { draft.profile = pf.dataset.profile; return refreshPlan(); }
  const pin = e.target.closest("[data-pin]"); if (pin) { document.querySelectorAll("[data-pin]").forEach((b) => b.setAttribute("aria-pressed", b === pin)); return; }
  if (e.target.closest("#create")) { e.preventDefault(); return create(); }
});
document.addEventListener("keydown", (e) => {
  const menu = e.target.closest(".menu");
  if (e.key === "Escape") { const open = document.querySelector(".menu.open"); if (open) { open.classList.remove("open"); open.previousElementSibling.setAttribute("aria-expanded", "false"); open.previousElementSibling.focus(); } }
  if (menu && (e.key === "ArrowDown" || e.key === "ArrowUp")) {
    e.preventDefault(); const items = [...menu.querySelectorAll("button:not([disabled])")]; const i = items.indexOf(document.activeElement);
    items[(i + (e.key === "ArrowDown" ? 1 : -1) + items.length) % items.length].focus();
  }
});
document.addEventListener("input", (e) => {
  const f = e.target;
  if (f.id === "del-name") { document.getElementById("del-go").disabled = f.value !== f.placeholder.replace(/^Type | to confirm$/g, ""); return; }
  if (!f.closest("#new-form")) return;
  draft[f.name] = f.value;
  if (f.name === "name") draft.nameTouched = true;
  if (f.name === "repo" && !draft.nameTouched) { draft.name = repoName(f.value); const n = document.getElementById("f-name"); if (n) n.value = draft.name; }
  refreshPlan();
});
document.addEventListener("change", (e) => { if (e.target.closest("#new-form")) { draft[e.target.name] = e.target.value; refreshPlan(); } });
document.addEventListener("submit", (e) => e.preventDefault());
addEventListener("hashchange", () => render());

/* the docs-site workspace is mid-create when the prototype opens */
addEventListener("DOMContentLoaded", () => {
  render();
  runSteps(ws("docs-site"), [4, 2, 3, 9, 2], 3);
});
