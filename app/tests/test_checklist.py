"""Security checklist (openbake.deploy.checklist) on docker-inspect-shaped fixtures."""

import copy

import pytest

from openbake.deploy.checklist import Expectation, run_checklist

DIGEST = "sha256:" + "a" * 64
STATE = "0b5c3f2e-6f5a-4c43-9d0a-3c1e2f4a5b6c"
SECRETS = "/home/me/.local/state/openbake/agents/alice-hermes/secrets"
TG_TOKEN = "123456789:" + "A" * 35  # shape of a Telegram bot token, not a real one

EXPECT = Expectation(
    owner="alice",
    name="alice-hermes",
    state_id=STATE,
    agent="hermes",
    allowed_digests=frozenset({DIGEST}),
    uid=10000,
    network="agent-alice-hermes-net",
    data_volume="agent-alice-hermes-data",
    secrets_source=SECRETS,
    telegram_allowlist=(111,),
)

GOOD = {
    "Id": "c1",
    "Config": {
        "Image": f"nousresearch/hermes-agent:v1@{DIGEST}",
        "User": "10000:10000",
        "Env": ["HOME=/data", "TELEGRAM_BOT_TOKEN_FILE=/run/secrets/telegram_bot_token"],
        "Labels": {
            "ob.managed": "true",
            "ob.kind": "agent",
            "ob.agent": "hermes",
            "ob.name": "alice-hermes",
            "ob.owner": "alice",
            "ob.state-id": STATE,
        },
    },
    "HostConfig": {
        "ReadonlyRootfs": True,
        "CapDrop": ["ALL"],
        "CapAdd": None,
        "SecurityOpt": ["no-new-privileges:true"],
        "Privileged": False,
        "PidMode": "",
        "IpcMode": "private",
        "UTSMode": "",
        "UsernsMode": "",
        "NetworkMode": "agent-alice-hermes-net",
        "PortBindings": {},
        "Memory": 1 << 30,
        "PidsLimit": 256,
        "NanoCpus": 1_000_000_000,
        "RestartPolicy": {"Name": "unless-stopped", "MaximumRetryCount": 0},
    },
    "Mounts": [
        {
            "Type": "volume",
            "Name": "agent-alice-hermes-data",
            "Source": "/var/lib/docker/volumes/agent-alice-hermes-data/_data",
            "Destination": "/data",
            "RW": True,
        },
        {"Type": "bind", "Source": SECRETS, "Destination": "/run/secrets", "RW": False},
    ],
    "NetworkSettings": {"Networks": {"agent-alice-hermes-net": {}}},
}
NETWORK = {"Name": "agent-alice-hermes-net", "Containers": {"c1": {}}}


def statuses(report):
    return {f.id: f.status for f in report.findings}


def test_hardened_deployment_is_ready():
    report = run_checklist(GOOD, EXPECT, network=NETWORK)
    assert report.ready
    assert statuses(report) == {f"C{i:02d}": "pass" for i in range(1, 17)} | {"C15": "skip"}


def test_report_serialises():
    d = run_checklist(GOOD, EXPECT, network=NETWORK).to_dict()
    assert d["ready"] is True
    assert {f["id"] for f in d["findings"]} == {f"C{i:02d}" for i in range(1, 17)}


def mutate(path, value):
    c = copy.deepcopy(GOOD)
    *parents, last = path
    node = c
    for p in parents:
        node = node[p]
    node[last] = value
    return c


@pytest.mark.parametrize(
    ("check", "container"),
    [
        ("C01", mutate(["Config", "Image"], "nousresearch/hermes-agent:latest")),
        ("C01", mutate(["Config", "Image"], "x@sha256:" + "b" * 64)),
        ("C02", mutate(["Config", "User"], "")),
        ("C02", mutate(["Config", "User"], "0:0")),
        ("C02", mutate(["Config", "User"], "root")),
        ("C02", mutate(["Config", "User"], "10000:0")),
        (
            "C05",
            mutate(["HostConfig", "SecurityOpt"], ["no-new-privileges:true", "seccomp=unconfined"]),
        ),
        (
            "C05",
            mutate(
                ["HostConfig", "SecurityOpt"], ["no-new-privileges:true", "apparmor=unconfined"]
            ),
        ),
        ("C05", mutate(["HostConfig", "SecurityOpt"], ["no-new-privileges:true", "label=disable"])),
        ("C06", mutate(["HostConfig", "DeviceRequests"], [{"Driver": "nvidia"}])),
        ("C10", mutate(["HostConfig", "PublishAllPorts"], True)),
        (
            "C10",
            mutate(
                ["NetworkSettings", "Ports"],
                {"8642/tcp": [{"HostIp": "0.0.0.0", "HostPort": "8642"}]},  # noqa: S104 - fixture
            ),
        ),
        ("C14", mutate(["Config", "Labels"], {**GOOD["Config"]["Labels"], "ob.agent": "openclaw"})),
        (
            "C08",
            mutate(
                ["Mounts"],
                [GOOD["Mounts"][0], {**GOOD["Mounts"][1], "Source": "/var/run"}],
            ),
        ),
        ("C03", mutate(["HostConfig", "ReadonlyRootfs"], False)),
        ("C04", mutate(["HostConfig", "CapDrop"], ["NET_RAW"])),
        ("C04", mutate(["HostConfig", "CapAdd"], ["SYS_ADMIN"])),
        ("C05", mutate(["HostConfig", "SecurityOpt"], [])),
        ("C06", mutate(["HostConfig", "Privileged"], True)),
        ("C06", mutate(["HostConfig", "PidMode"], "host")),
        ("C06", mutate(["HostConfig", "UsernsMode"], "host")),
        ("C07", mutate(["HostConfig", "NetworkMode"], "host")),
        ("C07", mutate(["NetworkSettings", "Networks"], {"bridge": {}})),
        (
            "C08",
            mutate(
                ["Mounts"],
                [
                    *GOOD["Mounts"],
                    {
                        "Type": "bind",
                        "Source": "/var/run/docker.sock",
                        "Destination": "/var/run/docker.sock",
                        "RW": True,
                    },
                ],
            ),
        ),
        (
            "C08",
            mutate(
                ["Mounts"],
                [*GOOD["Mounts"], {"Type": "bind", "Source": "/", "Destination": "/host"}],
            ),
        ),
        (
            "C08",
            mutate(
                ["Mounts"],
                [
                    *GOOD["Mounts"],
                    {"Type": "volume", "Name": "agent-bob-data", "Destination": "/b"},
                ],
            ),
        ),
        ("C09", mutate(["Mounts"], [GOOD["Mounts"][0]])),
        (
            "C09",
            mutate(
                ["Mounts"],
                [GOOD["Mounts"][0], {**GOOD["Mounts"][1], "RW": True}],
            ),
        ),
        (
            "C10",
            mutate(
                ["HostConfig", "PortBindings"], {"8642/tcp": [{"HostIp": "", "HostPort": "8642"}]}
            ),
        ),
        (
            "C10",
            mutate(
                ["HostConfig", "PortBindings"],
                {"8642/tcp": [{"HostIp": "127.0.0.1", "HostPort": "8642"}]},
            ),
        ),
        ("C11", mutate(["Config", "Env"], [f"TELEGRAM_BOT_TOKEN={TG_TOKEN}"])),
        ("C11", mutate(["Config", "Env"], ["NOTE=sk-" + "x" * 30])),
        ("C12", mutate(["HostConfig", "Memory"], 0)),
        ("C12", mutate(["HostConfig", "PidsLimit"], -1)),
        ("C12", mutate(["HostConfig", "NanoCpus"], 0)),
        ("C14", mutate(["Config", "Labels"], {**GOOD["Config"]["Labels"], "ob.owner": "bob"})),
        ("C14", mutate(["Config", "Labels"], {})),
    ],
)
def test_each_weakening_fails_its_check(check, container):
    report = run_checklist(container, EXPECT, network=NETWORK)
    assert statuses(report)[check] == "fail"
    assert not report.ready


def test_another_container_on_the_network_fails():
    net = {"Containers": {"c1": {}, "c2": {}}}
    assert statuses(run_checklist(GOOD, EXPECT, network=net))["C07"] == "fail"


def test_unchecked_network_members_warn():
    report = run_checklist(GOOD, EXPECT)
    assert statuses(report)["C07"] == "warn"
    assert report.ready


def test_secret_values_never_appear_in_evidence():
    c = mutate(["Config", "Env"], [f"TELEGRAM_BOT_TOKEN={TG_TOKEN}", "OPENAI_API_KEY=plain"])
    report = run_checklist(c, EXPECT, network=NETWORK)
    text = repr(report.to_dict())
    assert TG_TOKEN not in text
    assert "plain" not in text
    assert "TELEGRAM_BOT_TOKEN" in text


def test_secret_named_env_without_known_shape_warns():
    c = mutate(["Config", "Env"], ["OPENAI_API_KEY=plain"])
    assert statuses(run_checklist(c, EXPECT, network=NETWORK))["C11"] == "warn"


def test_local_ports_allowed_when_kind_declares_them():
    c = mutate(
        ["HostConfig", "PortBindings"], {"9119/tcp": [{"HostIp": "127.0.0.1", "HostPort": "9119"}]}
    )
    expect = Expectation(**{**EXPECT.__dict__, "allow_local_ports": True})
    assert statuses(run_checklist(c, expect, network=NETWORK))["C10"] == "pass"


def test_empty_allowlist_fails():
    expect = Expectation(**{**EXPECT.__dict__, "telegram_allowlist": ()})
    assert statuses(run_checklist(GOOD, expect, network=NETWORK))["C16"] == "fail"


def test_audit_required_when_kind_has_one():
    expect = Expectation(**{**EXPECT.__dict__, "has_audit": True})
    assert statuses(run_checklist(GOOD, expect, network=NETWORK))["C15"] == "fail"

    def audit(*severities):
        return {
            "summary": {s: severities.count(s) for s in ("critical", "warn", "info")},
            "findings": [{"checkId": f"x.{s}", "severity": s} for s in severities],
        }

    def c15(a):
        return statuses(run_checklist(GOOD, expect, network=NETWORK, audit=a))["C15"]

    assert c15(audit()) == "pass"
    assert c15(audit("info")) == "pass"
    assert c15(audit("warn")) == "warn"
    assert c15(audit("critical", "warn")) == "fail"
    assert c15({"summary": {"critical": 1}, "findings": []}) == "fail"


def test_unexpected_shape_fails_closed():
    report = run_checklist({"HostConfig": "nonsense", "Config": {}}, EXPECT)
    assert not report.ready
    host_checks = {"C03", "C04", "C05", "C06", "C07", "C10", "C12", "C13"}
    assert {k for k, v in statuses(report).items() if v == "fail"} >= host_checks
    assert all(
        "could not run" in f.evidence for f in report.findings if f.id in host_checks - {"C07"}
    )


def test_secrets_dir_on_a_socket_parent_fails_even_when_expected():
    expect = Expectation(**{**EXPECT.__dict__, "secrets_source": "/var/run"})
    c = mutate(["Mounts"], [GOOD["Mounts"][0], {**GOOD["Mounts"][1], "Source": "/var/run"}])
    assert statuses(run_checklist(c, expect, network=NETWORK))["C08"] == "fail"


def test_image_id_needs_the_image_digests():
    image_id = "sha256:" + "c" * 64
    c = mutate(["Config", "Image"], image_id)
    assert statuses(run_checklist(c, EXPECT, network=NETWORK))["C01"] == "fail"
    good = {"Id": image_id, "RepoDigests": [f"docker.io/nousresearch/hermes-agent@{DIGEST}"]}
    assert statuses(run_checklist(c, EXPECT, network=NETWORK, image=good))["C01"] == "pass"
    other = {"Id": image_id, "RepoDigests": ["x@sha256:" + "d" * 64]}
    assert statuses(run_checklist(c, EXPECT, network=NETWORK, image=other))["C01"] == "fail"
    wrong_id = {"Id": "sha256:" + "e" * 64, "RepoDigests": good["RepoDigests"]}
    assert statuses(run_checklist(c, EXPECT, network=NETWORK, image=wrong_id))["C01"] == "fail"


def test_anonymous_image_volume_is_allowed():
    anon = {"Type": "volume", "Name": "f" * 64, "Destination": "/var/cache", "RW": True}
    c = mutate(["Mounts"], [*GOOD["Mounts"], anon])
    assert statuses(run_checklist(c, EXPECT, network=NETWORK))["C08"] == "pass"


def test_secrets_mount_must_be_the_deployments_directory():
    other = {**GOOD["Mounts"][1], "Source": "/srv/other/secrets"}
    c = mutate(["Mounts"], [GOOD["Mounts"][0], other])
    assert statuses(run_checklist(c, EXPECT, network=NETWORK))["C09"] == "fail"
