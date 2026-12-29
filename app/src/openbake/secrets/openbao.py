"""A small OpenBao / Vault HTTP client: only the calls agent deployments need.

Standard library only (no new dependency). Secret values are never logged or put in an
exception message: errors carry the method, the path and the server's error strings.

Layout (design section 4, security-architecture.md I5):

    kv/agents/agent-<state-id>          one deployment's secrets (KV v2, mounted by setup)
    auth/approle/role/agent-<state-id>  one AppRole per deployment
    sys/policies/acl/agent-reader       one templated policy, written by setup: a login reads
                                        only kv/agents/<its own role name>

The deployment's job logs in with its AppRole and reads its own path. The control plane (web)
never reads secrets. The admin token cannot write policies, read values, set role or secret IDs
or attach any policy but agent-reader; it can issue a login for any deployment, so whoever holds
it can read every agent's secrets that way, and nothing else in OpenBao.
"""

from __future__ import annotations

import json
import re
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from typing import Any

KV_MOUNT = "kv"
APPROLE_MOUNT = "approle"
ADMIN_POLICY = "openbake-agents-admin"

_NAME = re.compile(r"^[a-z0-9][a-z0-9_.-]{0,62}$")
_UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
_KEY = re.compile(r"^[A-Za-z0-9_.-]{1,128}$")

READER_POLICY = "agent-reader"


def reader_policy_hcl(approle_accessor: str) -> str:
    """One policy for every deployment: the path is the AppRole's own role name."""
    me = f"{{{{identity.entity.aliases.{approle_accessor}.metadata.role_name}}}}"
    return (
        f'path "{KV_MOUNT}/data/agents/{me}" {{ capabilities = ["read"] }}\n'
        f'path "{KV_MOUNT}/data/agents/{me}/*" {{ capabilities = ["read"] }}\n'
    )


# The deploy driver's admin token. Checked against OpenBao 2.7.4: it cannot write policies,
# read values, create tokens, set a role ID or custom secret ID, unbind or widen a role, or
# attach any policy but agent-reader ([["agent-reader"]]: the list value must match exactly).
# Every role setting is required and pinned, so it cannot leave a login that never expires
# (durations are compared in seconds: 600 is "10m").
ADMIN_POLICY_HCL = f"""
path "{KV_MOUNT}/data/agents/*"     {{ capabilities = ["create", "update", "delete"] }}
path "{KV_MOUNT}/metadata/agents/*" {{ capabilities = ["list", "read", "delete"] }}
path "auth/{APPROLE_MOUNT}/role/+" {{
  capabilities = ["create", "read", "update", "delete"]
  required_parameters = [
    "token_policies", "token_ttl", "token_max_ttl", "secret_id_ttl", "secret_id_num_uses",
    "token_num_uses",
  ]
  allowed_parameters = {{
    "token_policies"     = [["{READER_POLICY}"]]
    "token_ttl"          = [600]
    "token_max_ttl"      = [1800]
    "secret_id_ttl"      = [600]
    "secret_id_num_uses" = [1]
    "token_num_uses"     = [0]
  }}
}}
path "auth/{APPROLE_MOUNT}/role/+/role-id"   {{ capabilities = ["read"] }}
path "auth/{APPROLE_MOUNT}/role/+/secret-id" {{
  capabilities       = ["update"]
  allowed_parameters = {{ "metadata" = [] }}
}}
path "auth/token/lookup-self" {{ capabilities = ["read"] }}
path "auth/token/renew-self"  {{ capabilities = ["update"] }}
"""


class BaoError(Exception):
    """A failed call. `status` is the HTTP status, 0 when the server could not be reached."""

    def __init__(self, method: str, path: str, status: int, errors: list[str]):
        self.status = status
        self.errors = errors
        super().__init__(f"{method} /v1/{path}: {status} {'; '.join(errors) or 'no detail'}")


@dataclass(frozen=True)
class Deployment:
    """Where one deployment's secrets live, and the names of its policy and AppRole."""

    owner: str
    name: str
    state_id: str

    def __post_init__(self) -> None:
        if not _NAME.match(self.owner) or not _NAME.match(self.name):
            raise ValueError("owner and name must match [a-z0-9][a-z0-9_.-]{0,62}")
        if not _UUID.match(self.state_id):
            raise ValueError("state_id must be a lower-case UUID")

    @property
    def role(self) -> str:
        return f"agent-{self.state_id}"

    @property
    def path(self) -> str:
        # Named by the state ID, not owner/name: unambiguous, and the reader policy's template
        # can only name the login's own role. The owner and name live in the deployment record.
        return f"agents/{self.role}"


class Client:
    def __init__(self, address: str, token: str | None = None, timeout: float = 10.0):
        if not address.startswith(("http://", "https://")):
            raise ValueError("address must be an http:// or https:// URL")
        self.address = address.rstrip("/")
        self.token = token
        self.timeout = timeout

    def call(self, method: str, path: str, body: dict | None = None, ok404: bool = False) -> Any:
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(  # noqa: S310 - the scheme is checked in __init__
            f"{self.address}/v1/{path}", data=data, method=method
        )
        req.add_header("Content-Type", "application/json")
        if self.token:
            req.add_header("X-Vault-Token", self.token)
        try:
            with urllib.request.urlopen(req, timeout=self.timeout) as resp:  # noqa: S310
                raw = resp.read()
        except urllib.error.HTTPError as exc:
            if ok404 and exc.code == 404:
                return None
            try:
                errors = [str(e) for e in json.loads(exc.read() or b"{}").get("errors") or []]
            except ValueError:
                errors = []
            raise BaoError(method, path, exc.code, errors) from None
        except (urllib.error.URLError, TimeoutError, ConnectionError) as exc:
            raise BaoError(method, path, 0, [type(exc).__name__]) from None
        return json.loads(raw) if raw else None

    # --- setup (sys/) -------------------------------------------------------------------------

    def initialized(self) -> bool:
        return bool(self.call("GET", "sys/init")["initialized"])

    def init(self) -> tuple[str, str]:
        """One key share: the stack unseals itself from the key file (compliance.md)."""
        r = self.call("PUT", "sys/init", {"secret_shares": 1, "secret_threshold": 1})
        return r["keys_base64"][0], r["root_token"]

    def sealed(self) -> bool:
        return bool(self.call("GET", "sys/seal-status")["sealed"])

    def unseal(self, key: str) -> bool:
        return not self.call("PUT", "sys/unseal", {"key": key})["sealed"]

    def ensure_kv(self) -> None:
        mounts = self.call("GET", "sys/mounts")
        mounts = mounts.get("data", mounts)
        if f"{KV_MOUNT}/" not in mounts:
            self.call("POST", f"sys/mounts/{KV_MOUNT}", {"type": "kv", "options": {"version": "2"}})

    def ensure_approle(self) -> None:
        auths = self.call("GET", "sys/auth")
        auths = auths.get("data", auths)
        if f"{APPROLE_MOUNT}/" not in auths:
            self.call("POST", f"sys/auth/{APPROLE_MOUNT}", {"type": "approle"})

    def put_policy(self, name: str, hcl: str) -> None:
        self.call("PUT", f"sys/policies/acl/{name}", {"policy": hcl})

    def create_orphan_token(self, policies: list[str], period: str, display_name: str) -> str:
        r = self.call(
            "POST",
            "auth/token/create-orphan",
            {"policies": policies, "period": period, "display_name": display_name},
        )
        return r["auth"]["client_token"]

    def token_valid(self) -> bool:
        try:
            self.call("GET", "auth/token/lookup-self")
        except BaoError as exc:
            if exc.status == 403:
                return False
            raise
        return True

    def revoke_self(self) -> None:
        self.call("POST", "auth/token/revoke-self")

    # --- deployments (admin token) ------------------------------------------------------------

    def approle_accessor(self) -> str:
        auths = self.call("GET", "sys/auth")
        auths = auths.get("data", auths)
        return str(auths[f"{APPROLE_MOUNT}/"]["accessor"])

    def ensure_deployment(self, d: Deployment) -> None:
        self.call(
            "POST",
            f"auth/{APPROLE_MOUNT}/role/{d.role}",
            {
                "token_policies": [READER_POLICY],
                "token_ttl": "10m",
                "token_max_ttl": "30m",
                "secret_id_ttl": "10m",
                "secret_id_num_uses": 1,
                "token_num_uses": 0,
            },
        )

    def _secret_paths(self, path: str) -> list[str]:
        """path and every secret below it (KV v2 metadata list)."""
        found = [path]
        listed = self.call("GET", f"{KV_MOUNT}/metadata/{path}?list=true", ok404=True)
        for key in (listed or {}).get("data", {}).get("keys", []):
            found += self._secret_paths(f"{path}/{urllib.parse.quote(key.rstrip('/'), safe='')}")
        return found

    def delete_deployment(self, d: Deployment) -> None:
        """The role first (no new logins), then the secret and everything below it."""
        self.call("DELETE", f"auth/{APPROLE_MOUNT}/role/{d.role}")
        for path in reversed(self._secret_paths(d.path)):
            self.call("DELETE", f"{KV_MOUNT}/metadata/{path}", ok404=True)

    def write_secrets(self, d: Deployment, values: dict[str, str]) -> None:
        bad = [k for k in values if not _KEY.match(k)]
        if bad:
            raise ValueError(f"secret names must match {_KEY.pattern}: {sorted(bad)}")
        self.call("POST", f"{KV_MOUNT}/data/{d.path}", {"data": values})

    def issue_login(self, d: Deployment) -> tuple[str, str]:
        """A role ID and a single-use, 10-minute secret ID for the deployment's job."""
        role_id = self.call("GET", f"auth/{APPROLE_MOUNT}/role/{d.role}/role-id")["data"]["role_id"]
        secret_id = self.call("POST", f"auth/{APPROLE_MOUNT}/role/{d.role}/secret-id")["data"][
            "secret_id"
        ]
        return role_id, secret_id

    # --- the deployment's job (AppRole token) -------------------------------------------------

    def login(self, role_id: str, secret_id: str) -> Client:
        r = self.call(
            "POST", f"auth/{APPROLE_MOUNT}/login", {"role_id": role_id, "secret_id": secret_id}
        )
        return Client(self.address, r["auth"]["client_token"], self.timeout)

    def read_secrets(self, d: Deployment) -> dict[str, str]:
        r = self.call("GET", f"{KV_MOUNT}/data/{d.path}")
        return dict(r["data"]["data"])
