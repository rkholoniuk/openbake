"""openbake.secrets.openbao without a server: names, paths and the policies' text."""

import pytest

from openbake.secrets.openbao import (
    ADMIN_POLICY_HCL,
    READER_POLICY,
    Client,
    Deployment,
    reader_policy_hcl,
)

SID = "11111111-1111-4111-8111-111111111111"


def test_deployment_paths_are_named_by_state_id():
    d = Deployment("alice", "hermes", SID)
    assert d.role == f"agent-{SID}"
    assert d.path == f"agents/agent-{SID}"


@pytest.mark.parametrize(
    ("owner", "name", "sid"),
    [
        ("Alice", "h", SID),
        ("a/b", "h", SID),
        ("a", "..", SID),
        ("a", "h", "not-a-uuid"),
        ("", "h", SID),
    ],
)
def test_deployment_rejects_bad_names(owner, name, sid):
    with pytest.raises(ValueError):
        Deployment(owner, name, sid)


def test_reader_policy_names_only_the_logins_own_role():
    hcl = reader_policy_hcl("auth_approle_abc")
    assert "{{identity.entity.aliases.auth_approle_abc.metadata.role_name}}" in hcl
    assert 'capabilities = ["read"]' in hcl
    assert "*" not in hcl.replace('/*"', "")  # no wildcard besides the sub-path one


def test_admin_policy_cannot_write_policies_or_read_values():
    assert "sys/policies" not in ADMIN_POLICY_HCL
    assert "auth/token/create" not in ADMIN_POLICY_HCL
    assert f'[["{READER_POLICY}"]]' in ADMIN_POLICY_HCL
    data_line = next(line for line in ADMIN_POLICY_HCL.splitlines() if "/data/agents/*" in line)
    assert '"read"' not in data_line


def test_client_refuses_non_http_addresses():
    with pytest.raises(ValueError):
        Client("file:///etc/passwd")


def test_secret_names_are_validated():
    c = Client("http://127.0.0.1:1")
    with pytest.raises(ValueError):
        c.write_secrets(Deployment("a", "h", SID), {"bad name": "x"})
