"""bao-setup: initialise, unseal and configure the bundled OpenBao. It runs on every start.

    python -m openbake.setup.bao

Files in OPENBAKE_BAO_KEYS_DIR (default /bao-keys, a volume only this job and the deploy
driver mount):

    unseal        the single unseal key (0400). The stack unseals itself on start; see
                  docs/security/compliance.md for what that does and does not protect.
    admin-token   periodic orphan token with ADMIN_POLICY (0400): manages agent AppRoles
                  and secrets; cannot write policies or read values directly, but can issue
                  a login for any deployment (openbake.secrets.openbao).
    root.pending  the root token, only between init and its revocation (crash recovery).

The first run initialises (one key share), enables KV v2 at kv/ and AppRole at approle/, writes
the agent-reader and admin policies, creates the admin token and revokes the root token. Later
runs unseal, renew the admin token and resume a setup that stopped half-way. Nothing secret is
printed. OpenBao restarted on its own (a daemon or host reboot) stays sealed until the next
`make start`.
"""

from __future__ import annotations

import os
import sys
import time
from pathlib import Path

from openbake.secrets.openbao import (
    ADMIN_POLICY,
    ADMIN_POLICY_HCL,
    READER_POLICY,
    BaoError,
    Client,
    reader_policy_hcl,
)

ADMIN_PERIOD = "8760h"


def _write(path: Path, value: str) -> None:
    tmp = path.with_name(f".{path.name}.tmp")
    tmp.unlink(missing_ok=True)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o400)
    with os.fdopen(fd, "w") as f:
        f.write(value)
        f.flush()
        os.fsync(f.fileno())
    tmp.replace(path)
    dfd = os.open(path.parent, os.O_RDONLY)
    try:
        os.fsync(dfd)
    finally:
        os.close(dfd)


def _read(path: Path) -> str:
    value = path.read_text().strip()
    if not value:
        raise SystemExit(f"bao-setup: {path} is empty")
    return value


def _wait(client: Client, attempts: int = 60) -> None:
    for _ in range(attempts):
        try:
            client.call("GET", "sys/seal-status")
            return
        except BaoError as exc:
            if exc.status != 0:
                raise
        time.sleep(1)
    raise SystemExit("bao-setup: OpenBao did not answer within 60 s")


def _wait_active(client: Client, attempts: int = 60) -> None:
    """Integrated storage elects its one node leader a moment after unseal."""
    for _ in range(attempts):
        try:
            client.call("GET", "sys/health")
            return
        except BaoError as exc:
            if exc.status not in (0, 429, 500, 503):
                raise
        time.sleep(1)
    raise SystemExit("bao-setup: OpenBao did not become active within 60 s")


def _configure(address: str, root: str, keys: Path) -> None:
    c = Client(address, root)
    if not c.token_valid():
        # A crash after the revocation but before root.pending was removed: setup is complete.
        (keys / "root.pending").unlink()
        return
    c.ensure_kv()
    c.ensure_approle()
    c.put_policy(READER_POLICY, reader_policy_hcl(c.approle_accessor()))
    c.put_policy(ADMIN_POLICY, ADMIN_POLICY_HCL)
    if not (keys / "admin-token").exists():
        token = c.create_orphan_token([ADMIN_POLICY], ADMIN_PERIOD, "openbake-agents-admin")
        _write(keys / "admin-token", token)
    c.revoke_self()
    (keys / "root.pending").unlink()


def setup(address: str, keys: Path) -> str:
    c = Client(address)
    _wait(c)
    unseal, pending = keys / "unseal", keys / "root.pending"
    if not c.initialized():
        if unseal.exists():
            raise SystemExit(
                "bao-setup: OpenBao is not initialised but an unseal key exists: its data volume "
                "was lost or replaced. Restore it, or remove the bao keys volume to start empty."
            )
        key, root = c.init()
        _write(unseal, key)
        _write(pending, root)
        status = "initialised"
    else:
        if not unseal.exists():
            if not pending.exists() and not (keys / "admin-token").exists():
                raise SystemExit(
                    "bao-setup: OpenBao is initialised but no key was ever saved (a crash right "
                    "after init, or the bao keys volume was replaced). If the keys volume was "
                    "replaced, restore it; otherwise the data cannot be unsealed: remove the "
                    "baodata volume and start again."
                )
            raise SystemExit(
                "bao-setup: OpenBao is initialised but the unseal key file is missing; restore it."
            )
        status = "unsealed"
    if c.sealed() and not c.unseal(_read(unseal)):
        raise SystemExit("bao-setup: the unseal key did not unseal OpenBao")
    _wait_active(c)
    if pending.exists():
        _configure(address, _read(pending), keys)
        status = "configured" if status == "initialised" else "setup resumed"
    admin = keys / "admin-token"
    if not admin.exists():
        raise SystemExit(
            "bao-setup: the admin token is missing; create one with `bao operator generate-root`."
        )
    a = Client(address, _read(admin))
    if not a.token_valid():
        raise SystemExit("bao-setup: the admin token is no longer valid; issue a new one.")
    a.call("POST", "auth/token/renew-self", {})
    return status


def main(argv: list[str] | None = None) -> int:
    address = os.environ.get("OPENBAKE_BAO_ADDR", "http://openbao:8200")
    keys = Path(os.environ.get("OPENBAKE_BAO_KEYS_DIR", "/bao-keys"))
    try:
        status = setup(address, keys)
    except BaoError as exc:
        print(f"bao-setup: {exc}", file=sys.stderr)
        return 1
    print(f"bao-setup: OpenBao {status}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
