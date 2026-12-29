"""Security checklist for one agent deployment (design section 5).

The checks read `docker inspect` output, so they work the same on a local daemon and over
ssh://. They never put a secret value in a finding: evidence names env keys, mounts and
settings, never env values.

    report = run_checklist(container_inspect, expect, network=network_inspect,
                           image=image_inspect, audit=agent_audit_json)
    report.ready  # False if any check failed
"""

from __future__ import annotations

import re
from collections.abc import Callable, Mapping
from dataclasses import dataclass, field
from typing import Any, Literal

Status = Literal["pass", "warn", "fail", "skip"]

DOCKER_SOCKETS = ("/var/run/docker.sock", "/run/docker.sock")
SECRETS_TARGET = "/run/secrets"

# Env names that hold secrets unless they point at a file (NAME_FILE=/run/secrets/...).
_SECRET_NAME = re.compile(r"(?i)(pass|secret|token|key|credential|auth)")
# Value shapes of common credentials. Matching values are reported by key only.
_SECRET_VALUE = re.compile(
    r"\d{6,12}:[A-Za-z0-9_-]{30,}"  # Telegram bot token
    r"|sk-[A-Za-z0-9_-]{20,}"  # OpenAI-style API key
    r"|(?:ghp|gho|ghs|github_pat)_[A-Za-z0-9_]{20,}"  # GitHub token
    r"|AKIA[0-9A-Z]{16}"  # AWS access key ID
    r"|xox[abposr]-[A-Za-z0-9-]{10,}"  # Slack token
    r"|-----BEGIN [A-Z ]*PRIVATE KEY-----"
)
_DIGEST = re.compile(r"@(sha256:[0-9a-f]{64})$")
_IMAGE_ID = re.compile(r"^sha256:[0-9a-f]{64}$")
_ANON_VOLUME = re.compile(r"^[0-9a-f]{64}$")
# Host paths a secrets directory must never be: a socket under them is reachable read-only.
_FORBIDDEN_SOURCES = (
    "/",
    "/run",
    "/var/run",
    "/var",
    "/proc",
    "/sys",
    "/dev",
    "/etc",
    "/home",
    "/Users",
    "/root",
    "/tmp",  # noqa: S108 - a path refused as a mount source, not used
    "/var/lib/docker",
)
_WEAK_SECURITY_OPTS = re.compile(r"(?i)(unconfined|label[=:]disable)")


@dataclass(frozen=True)
class Expectation:
    """What the deployment should look like, from the catalogue and the deployment record."""

    owner: str
    name: str
    state_id: str
    agent: str
    allowed_digests: frozenset[str]
    uid: int
    network: str
    data_volume: str
    secrets_source: str
    telegram_allowlist: tuple[int, ...] = ()
    allowed_caps: frozenset[str] = frozenset()
    allow_local_ports: bool = False
    has_audit: bool = False


@dataclass(frozen=True)
class Finding:
    id: str
    title: str
    status: Status
    evidence: str


@dataclass(frozen=True)
class Report:
    findings: tuple[Finding, ...] = field(default_factory=tuple)

    @property
    def ready(self) -> bool:
        return not any(f.status == "fail" for f in self.findings)

    def to_dict(self) -> dict[str, Any]:
        return {
            "ready": self.ready,
            "findings": [
                {"id": f.id, "title": f.title, "status": f.status, "evidence": f.evidence}
                for f in self.findings
            ],
        }


def _host(c: Mapping[str, Any]) -> Mapping[str, Any]:
    return c.get("HostConfig") or {}


def _config(c: Mapping[str, Any]) -> Mapping[str, Any]:
    return c.get("Config") or {}


def _mounts(c: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    return list(c.get("Mounts") or [])


def check_image(c, e: Expectation, image: Mapping[str, Any] | None) -> tuple[Status, str]:
    """Config.Image is either <ref>@<digest> or, when run by ID, the image ID: then the image's
    RepoDigests must hold a catalogue digest."""
    ref = str(_config(c).get("Image") or "")
    m = _DIGEST.search(ref)
    if m:
        digests = {m.group(1)}
    elif _IMAGE_ID.match(ref):
        if image is None or str(image.get("Id") or "") != ref:
            return "fail", "runs an image ID, and the image's digests were not checked"
        digests = {d.rsplit("@", 1)[1] for d in image.get("RepoDigests") or [] if "@" in d}
    else:
        return "fail", f"image {ref!r} is not pinned by digest"
    good = sorted(digests & e.allowed_digests)
    if not good:
        return "fail", "no catalogue digest among " + (", ".join(sorted(digests)) or "none")
    return "pass", f"pinned {good[0]}"


def check_user(c, e: Expectation) -> tuple[Status, str]:
    user = str(_config(c).get("User") or "")
    uid, _, gid = user.partition(":")
    if not uid:
        return "fail", "no user set: the image default may be root"
    if not uid.isdigit():
        return "fail", f"user {user!r} is a name; set a numeric UID so it can be checked"
    if int(uid) == 0:
        return "fail", "runs as UID 0"
    if gid and (not gid.isdigit() or int(gid) == 0):
        return "fail", f"group {gid!r} is root or not numeric"
    if int(uid) != e.uid:
        return "warn", f"runs as UID {uid}, the catalogue expects {e.uid}"
    return "pass", f"UID {uid}"


def check_readonly(c, e: Expectation) -> tuple[Status, str]:
    if _host(c).get("ReadonlyRootfs") is True:
        return "pass", "root filesystem is read-only"
    return "fail", "root filesystem is writable"


def check_caps(c, e: Expectation) -> tuple[Status, str]:
    h = _host(c)
    drop = {str(x).upper() for x in h.get("CapDrop") or []}
    add = {str(x).upper().removeprefix("CAP_") for x in h.get("CapAdd") or []}
    if "ALL" not in drop:
        return "fail", f"CapDrop is {sorted(drop)}, not ALL"
    extra = add - {x.upper().removeprefix("CAP_") for x in e.allowed_caps}
    if extra:
        return "fail", f"capabilities added back: {sorted(extra)}"
    return "pass", "all capabilities dropped" + (f"; allowed: {sorted(add)}" if add else "")


def check_no_new_privs(c, e: Expectation) -> tuple[Status, str]:
    opts = [str(x) for x in _host(c).get("SecurityOpt") or []]
    weak = [o for o in opts if _WEAK_SECURITY_OPTS.search(o)]
    if weak:
        return "fail", "confinement turned off: " + ", ".join(weak)
    if any(
        o in ("no-new-privileges", "no-new-privileges:true", "no-new-privileges=true") for o in opts
    ):
        return "pass", "no-new-privileges is set"
    return "fail", "no-new-privileges is not set"


def check_namespaces(c, e: Expectation) -> tuple[Status, str]:
    h = _host(c)
    bad = []
    if h.get("Privileged"):
        bad.append("privileged")
    # CgroupnsMode is not checked: "host" is the default on cgroup v1 hosts.
    for key in ("PidMode", "IpcMode", "UTSMode", "UsernsMode"):
        mode = str(h.get(key) or "")
        if mode == "host" or (key in ("PidMode", "IpcMode") and mode.startswith("container:")):
            bad.append(f"{key}={mode}")
    if h.get("Devices") or h.get("DeviceRequests") or h.get("DeviceCgroupRules"):
        bad.append("host devices")
    if bad:
        return "fail", "shares the host: " + ", ".join(bad)
    return "pass", "not privileged; own PID, IPC, UTS and user namespaces"


def check_network(c, e: Expectation, network: Mapping[str, Any] | None) -> tuple[Status, str]:
    mode = str(_host(c).get("NetworkMode") or "")
    if mode == "host" or mode.startswith("container:"):
        return "fail", f"network mode {mode}"
    nets = set((c.get("NetworkSettings") or {}).get("Networks") or {})
    if nets != {e.network}:
        return "fail", f"networks {sorted(nets)}, expected only {e.network}"
    if network is None:
        return "warn", f"on {e.network}; its members were not checked"
    me = str(c.get("Id") or "")
    others = [k for k in (network.get("Containers") or {}) if k != me]
    if others:
        return "fail", f"{len(others)} other container(s) on {e.network}"
    return "pass", f"alone on its own network {e.network}"


def check_mounts(c, e: Expectation) -> tuple[Status, str]:
    bad = []
    for m in _mounts(c):
        src, dst, typ = str(m.get("Source") or ""), str(m.get("Destination") or ""), m.get("Type")
        under = any(sock.startswith(src.rstrip("/") + "/") for sock in DOCKER_SOCKETS)
        if src in DOCKER_SOCKETS or dst in DOCKER_SOCKETS or dst.endswith("/docker.sock"):
            bad.append(f"Docker socket at {dst}")
        elif typ == "bind" and (src.rstrip("/") in _FORBIDDEN_SOURCES or under):
            bad.append(f"host directory {src or '/'} at {dst}")
        elif typ == "bind" and not (src == e.secrets_source and dst == SECRETS_TARGET):
            bad.append(f"bind {src} -> {dst} is not allowed")
        elif typ == "volume" and _ANON_VOLUME.match(str(m.get("Name") or "")):
            continue  # an image VOLUME the deployment does not use: empty, not shared
        elif typ == "volume" and str(m.get("Name") or "") != e.data_volume:
            bad.append(f"volume {m.get('Name')} -> {dst} is not this deployment's")
        elif typ not in ("bind", "volume", "tmpfs"):
            bad.append(f"{typ} mount at {dst}")
    if bad:
        return "fail", "; ".join(bad)
    return "pass", "only the data volume and the secrets directory"


def check_secrets_mount(c, e: Expectation) -> tuple[Status, str]:
    for m in _mounts(c):
        if str(m.get("Destination") or "") == SECRETS_TARGET:
            if m.get("Type") != "bind" or str(m.get("Source") or "") != e.secrets_source:
                return "fail", f"{SECRETS_TARGET} is not the deployment's secrets directory"
            if m.get("RW"):
                return "fail", f"{SECRETS_TARGET} is writable"
            return "pass", f"{SECRETS_TARGET} is read-only"
    return "fail", f"no secrets mount at {SECRETS_TARGET}"


def check_ports(c, e: Expectation) -> tuple[Status, str]:
    if _host(c).get("PublishAllPorts"):
        return "fail", "publishes every exposed port on all interfaces"
    bindings = dict(_host(c).get("PortBindings") or {})
    for port, bs in ((c.get("NetworkSettings") or {}).get("Ports") or {}).items():
        bindings.setdefault(port, bs)
    published = [
        (port, str(b.get("HostIp") or ""), str(b.get("HostPort") or ""))
        for port, bs in bindings.items()
        for b in bs or []
    ]
    if not published:
        return "pass", "no published ports"
    exposed = [p for p in published if p[1] not in ("127.0.0.1", "::1")]
    if exposed:
        return "fail", "published beyond loopback: " + ", ".join(
            f"{ip or 'all interfaces'}:{hp}->{port}" for port, ip, hp in exposed
        )
    if not e.allow_local_ports:
        return "fail", "publishes ports, and this kind declares none"
    return "pass", "loopback only: " + ", ".join(f"{ip}:{hp}" for _, ip, hp in published)


def check_env(c, e: Expectation) -> tuple[Status, str]:
    named, shaped = [], []
    for item in _config(c).get("Env") or []:
        key, _, value = str(item).partition("=")
        if key.endswith("_FILE") and value.startswith(SECRETS_TARGET + "/"):
            continue
        if _SECRET_VALUE.search(value):
            shaped.append(key)
        elif _SECRET_NAME.search(key) and value:
            named.append(key)
    if shaped:
        return "fail", "env values look like credentials: " + ", ".join(sorted(shaped))
    if named:
        return "warn", "env names look like secrets (values not shown): " + ", ".join(sorted(named))
    return "pass", "no secrets in env"


def check_limits(c, e: Expectation) -> tuple[Status, str]:
    h = _host(c)
    missing = []
    if not (h.get("Memory") or 0) > 0:
        missing.append("memory")
    if not (h.get("PidsLimit") or 0) > 0:
        missing.append("pids")
    if not ((h.get("NanoCpus") or 0) > 0 or (h.get("CpuQuota") or 0) > 0):
        missing.append("cpu")
    if missing:
        return "fail", "no limit for " + ", ".join(missing)
    return "pass", "memory, PID and CPU limits set"


def check_restart(c, e: Expectation) -> tuple[Status, str]:
    rp = _host(c).get("RestartPolicy") or {}
    name = str(rp.get("Name") or "no")
    if name == "on-failure" and int(rp.get("MaximumRetryCount") or 0) == 0:
        return "warn", "on-failure without a retry limit"
    if name == "always":
        return "warn", "always restarts, even after a manual stop"
    return "pass", f"restart policy {name}"


def check_labels(c, e: Expectation) -> tuple[Status, str]:
    labels = _config(c).get("Labels") or {}
    want = {
        "ob.managed": "true",
        "ob.kind": "agent",
        "ob.agent": e.agent,
        "ob.name": e.name,
        "ob.owner": e.owner,
        "ob.state-id": e.state_id,
    }
    wrong = sorted(k for k, v in want.items() if labels.get(k) != v)
    if wrong:
        return "fail", "labels do not match the deployment: " + ", ".join(wrong)
    return "pass", f"owner {e.owner}, state {e.state_id}"


def check_audit(audit: Mapping[str, Any] | None, e: Expectation) -> tuple[Status, str]:
    """The agent's own audit; the shape is OpenClaw's `security audit --json`."""
    if not e.has_audit:
        return "skip", "this agent kind has no config audit"
    if audit is None:
        return "fail", "the agent's audit did not run"
    findings = list(audit.get("findings") or [])
    summary = audit.get("summary") or {}
    critical = [f for f in findings if f.get("severity") == "critical"]
    warn = [f for f in findings if f.get("severity") == "warn"]
    if critical or int(summary.get("critical") or 0) > 0:
        ids = ", ".join(str(f.get("checkId") or "?") for f in critical)
        return "fail", "the agent's audit reports critical findings" + (f": {ids}" if ids else "")
    if warn or int(summary.get("warn") or 0) > 0:
        ids = ", ".join(str(f.get("checkId") or "?") for f in warn)
        return "warn", "the agent's audit reports warnings" + (f": {ids}" if ids else "")
    return "pass", "the agent's audit reports no critical findings or warnings"


def check_allowlist(c, e: Expectation) -> tuple[Status, str]:
    if not e.telegram_allowlist:
        return "fail", "the Telegram allowlist is empty: anyone who finds the bot can use it"
    # The deploy driver renders the agent's config from this record (D4).
    return "pass", f"{len(e.telegram_allowlist)} Telegram user ID(s) allowed"


_Check = Callable[..., tuple[Status, str]]
CHECKS: tuple[tuple[str, str, _Check], ...] = (
    ("C01", "Image pinned by a catalogue digest", check_image),
    ("C02", "Runs as a non-root UID", check_user),
    ("C03", "Read-only root filesystem", check_readonly),
    ("C04", "All capabilities dropped", check_caps),
    ("C05", "no-new-privileges, confinement on", check_no_new_privs),
    ("C06", "Not privileged, no host namespaces", check_namespaces),
    ("C07", "Own network, nobody else on it", check_network),
    ("C08", "No Docker socket or unexpected mounts", check_mounts),
    ("C09", "Secrets mounted read-only", check_secrets_mount),
    ("C10", "No ports beyond loopback", check_ports),
    ("C11", "No secrets in env", check_env),
    ("C12", "Resource limits", check_limits),
    ("C13", "Restart policy respects a manual stop", check_restart),
    ("C14", "Labels match the deployment", check_labels),
    ("C15", "Agent's own security audit", check_audit),
    ("C16", "Telegram allowlist in the deployment record", check_allowlist),
)


def run_checklist(
    container: Mapping[str, Any],
    expect: Expectation,
    *,
    network: Mapping[str, Any] | None = None,
    audit: Mapping[str, Any] | None = None,
    image: Mapping[str, Any] | None = None,
) -> Report:
    """Run every check. A check that raises is recorded as a failure, never skipped."""
    findings = []
    for cid, title, fn in CHECKS:
        try:
            if fn is check_image:
                status, evidence = fn(container, expect, image)
            elif fn is check_network:
                status, evidence = fn(container, expect, network)
            elif fn is check_audit:
                status, evidence = fn(audit, expect)
            else:
                status, evidence = fn(container, expect)
        except Exception as exc:  # noqa: BLE001 - an unexpected shape must fail closed
            status, evidence = "fail", f"check could not run: {type(exc).__name__}"
        findings.append(Finding(cid, title, status, evidence))
    return Report(tuple(findings))


def main(argv: list[str] | None = None) -> int:
    """python -m openbake.deploy.checklist EXPECT CONTAINER [--network N] [--image I] [--audit A]
    [--format json|summary]

    Each argument is a JSON file: the expectation (Expectation's fields), and `docker inspect`
    output (a one-element list or an object). Prints the report as JSON; exit 0 when ready, 1
    when a check failed, 2 on bad input.
    """
    import argparse
    import json
    import sys

    p = argparse.ArgumentParser(prog="openbake.deploy.checklist")
    p.add_argument("expect")
    p.add_argument("container")
    p.add_argument("--network")
    p.add_argument("--image")
    p.add_argument("--audit")
    p.add_argument("--format", choices=("json", "summary"), default="json")
    a = p.parse_args(argv)

    def load(path: str | None) -> Any:
        if path is None:
            return None
        with open(path) as f:
            v = json.load(f)
        return v[0] if isinstance(v, list) and len(v) == 1 else v

    try:
        raw = load(a.expect)
        expect = Expectation(
            **{
                **raw,
                "allowed_digests": frozenset(raw["allowed_digests"]),
                "allowed_caps": frozenset(raw.get("allowed_caps", ())),
                "telegram_allowlist": tuple(raw.get("telegram_allowlist", ())),
            }
        )
        container = load(a.container)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        print(f"checklist: bad input: {type(exc).__name__}: {exc}", file=sys.stderr)
        return 2
    report = run_checklist(
        container,
        expect,
        network=load(a.network),
        image=load(a.image),
        audit=load(a.audit),
    )
    if a.format == "summary":  # one "<id> <status>" line per check, then "ready <bool>"
        for f in report.findings:
            print(f"{f.id} {f.status} {f.evidence}")
        print(f"ready {str(report.ready).lower()}")
    else:
        print(json.dumps(report.to_dict(), indent=2))
    return 0 if report.ready else 1


if __name__ == "__main__":
    raise SystemExit(main())
