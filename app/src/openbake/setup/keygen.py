"""Key inventory for the stack (ui-roadmap.md 4.4). Runs as the one-shot keygen service.

Layout of the keys volume, mounted read-only at /keys in every other service:

    /keys/inventory.json        installation, the bootstrap marker, and the name, version, reader
                                and status of each key
    /keys/<reader>/<key>        mode 0400, in a 0700 directory owned by the reader's UID

Each service runs as its own UID, so it can read only its own directory. Standard library only:
keygen loads no Django and opens no network connection.
"""

import json
import os
import re
import secrets
import stat
import sys
from dataclasses import dataclass
from pathlib import Path

from openbake.setup import scram

INVENTORY = "inventory.json"
FORMAT = 1

# Reader -> UID inside its container (ui-roadmap.md 4.2).
READER_UIDS = {"postgres": 999, "migrate": 10006, "web": 10001}


@dataclass(frozen=True)
class Key:
    name: str  # "<reader>/<file>"
    kind: str  # "password", "django-secret" or "scram:<name of the password key>"

    @property
    def reader(self) -> str:
        return self.name.split("/", 1)[0]


KEYS = (
    Key("postgres/superuser.pw", "password"),
    Key("migrate/db.pw", "password"),
    Key("postgres/migrate.scram", "scram:migrate/db.pw"),
    Key("web/db.pw", "password"),
    Key("migrate/web_app.scram", "scram:web/db.pw"),
    Key("web/secret_key", "django-secret"),
)


class KeygenError(Exception):
    """The stack must not start; the message says what to do."""


RESTORE_HINT = "run `make stack-restore FILE=...`; keys are never re-created over existing data"

# The database volume (mounted at /pgdata here, /var/lib/postgresql in postgres). keygen writes a
# one-time init permit next to the data directory; postgres initialises an empty data directory
# only while the permit is there and deletes it afterwards. An empty data directory without a
# permit means the database was lost, which needs a restore, not a silent new database.
PERMIT = "openbake-init-permit"
PG_VERSION = "18/docker/PG_VERSION"
POSTGRES_UID = READER_UIDS["postgres"]


# The one staging file keygen writes in each volume before renaming it into place. A crash can
# leave it behind. Only that exact name, in its own volume, as a regular file owned by keygen,
# is a leftover; any other file, including a look-alike backup, is data and stops the start.
INVENTORY_STAGING = ".inventory.json.staging"
PERMIT_STAGING = ".openbake-init-permit.staging"


def _is_leftover(p: Path, staging: str) -> bool:
    if p.name != staging:
        return False
    try:
        st = p.lstat()
    except FileNotFoundError:
        return False
    return stat.S_ISREG(st.st_mode) and st.st_uid == os.geteuid()


def _has_entries(path: Path, staging: str, ignore: tuple[str, ...] = ()) -> bool:
    return path.is_dir() and any(
        p.name not in ("lost+found", *ignore) and not _is_leftover(p, staging)
        for p in path.iterdir()
    )


def _remove_leftovers(keys_dir: Path, pgdata_dir: Path) -> None:
    for d, staging in ((keys_dir, INVENTORY_STAGING), (pgdata_dir, PERMIT_STAGING)):
        if _is_leftover(d / staging, staging):
            (d / staging).unlink()


def _key_staging(name: str) -> str:
    return f".{name}.staging"


def _check_resumable_keys(keys_dir: Path) -> None:
    """Before an incomplete bootstrap is repeated, the keys volume may hold only what keygen
    writes: the inventory, its staging file and each reader's directory with that reader's key
    files and their staging files. Anything else is someone's data; nothing is changed."""
    readers = {k.reader for k in KEYS}
    for p in keys_dir.iterdir():
        if p.name in ("lost+found", INVENTORY) or _is_leftover(p, INVENTORY_STAGING):
            continue
        if p.name not in readers or p.is_symlink() or not p.is_dir():
            raise KeygenError(
                f"bootstrap incomplete but keys/{p.name} is not keygen's: {RESTORE_HINT}"
            )
        allowed = set()
        for key in KEYS:
            if key.reader == p.name:
                file = key.name.split("/", 1)[1]
                allowed |= {file, _key_staging(file)}
        for f in p.iterdir():
            if f.name not in allowed or not stat.S_ISREG(f.lstat().st_mode):
                name = f"{p.name}/{f.name}"
                raise KeygenError(
                    f"bootstrap incomplete but keys/{name} is not keygen's: {RESTORE_HINT}"
                )


def _write_staged(target: Path, staging: str, value: str, mode: int) -> None:
    """Write value to the fixed staging name next to target, then rename it into place. The
    staging file must not exist (O_EXCL, no symlinks followed)."""
    tmp = target.parent / staging
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, mode)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(value)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp, mode)  # independent of the umask
    os.replace(tmp, target)


def _records() -> list[dict]:
    return [{"name": k.name, "version": 1, "reader": k.reader, "status": "active"} for k in KEYS]


def _check_mode(path: Path, kind: str, mode: int, uid: int | None) -> None:
    st = path.lstat()
    if kind == "dir" and not stat.S_ISDIR(st.st_mode):
        raise KeygenError(f"{path.name} is not a directory: {RESTORE_HINT}")
    if kind == "file" and not stat.S_ISREG(st.st_mode):
        raise KeygenError(f"{path.name} is not a regular file: {RESTORE_HINT}")
    if stat.S_IMODE(st.st_mode) != mode or (uid is not None and st.st_uid != uid):
        raise KeygenError(f"{path.name} has the wrong owner or mode: {RESTORE_HINT}")


def verify_keys(keys_dir: Path, data: dict, check_owner: bool) -> None:
    """A complete inventory must match KEYS exactly, with private regular files and verifiers
    that belong to their passwords."""
    if data.get("keys") != _records():
        raise KeygenError(f"key inventory does not match this version's keys: {RESTORE_HINT}")
    missing = [k.name for k in KEYS if not (keys_dir / k.name).exists()]
    if missing:
        raise KeygenError(
            f"bootstrap complete but keys are missing ({', '.join(missing)}): {RESTORE_HINT}"
        )
    values = {}
    for key in KEYS:
        uid = READER_UIDS[key.reader] if check_owner else None
        _check_mode(keys_dir / key.reader, "dir", 0o700, uid)
        _check_mode(keys_dir / key.name, "file", 0o400, uid)
        values[key.name] = (keys_dir / key.name).read_text(encoding="ascii").strip()
    for key in KEYS:
        if key.kind.startswith("scram:"):
            password = values[key.kind.removeprefix("scram:")]
            if not scram.matches(values[key.name], password):
                raise KeygenError(f"{key.name} does not match its password: {RESTORE_HINT}")


def assess(keys_dir: Path, pgdata_dir: Path, installation: str, check_owner: bool = False) -> str:
    """Return "fresh", "resume" or "complete", or raise KeygenError (ui-roadmap.md 4.4)."""
    for d, staging in ((keys_dir, INVENTORY_STAGING), (pgdata_dir, PERMIT_STAGING)):
        if os.path.lexists(d / staging) and not _is_leftover(d / staging, staging):
            raise KeygenError(f"{staging} is not a file keygen left behind: {RESTORE_HINT}")
    inventory = keys_dir / INVENTORY
    if not inventory.exists():
        if _has_entries(keys_dir, INVENTORY_STAGING) or _has_entries(pgdata_dir, PERMIT_STAGING):
            raise KeygenError(
                f"no key inventory, but the keys or database volume holds data: {RESTORE_HINT}"
            )
        return "fresh"
    try:
        data = json.loads(inventory.read_text(encoding="utf-8"))
        status = data["status"]
    except (OSError, ValueError, KeyError, TypeError):
        raise KeygenError(f"key inventory is unreadable: {RESTORE_HINT}") from None
    if data.get("format") != FORMAT:
        raise KeygenError(f"key inventory format {data.get('format')!r} is not supported")
    if data.get("installation") != installation:
        raise KeygenError("the keys volume belongs to another installation")
    if status == "incomplete":
        _check_resumable_keys(keys_dir)
        permit = pgdata_dir / PERMIT
        if os.path.lexists(permit):
            st = permit.lstat()
            if (
                not stat.S_ISREG(st.st_mode)
                or permit.read_text(encoding="ascii", errors="replace").strip() != installation
            ):
                raise KeygenError(
                    f"bootstrap incomplete but {PERMIT} is not this installation's: {RESTORE_HINT}"
                )
        if _has_entries(pgdata_dir, PERMIT_STAGING, ignore=(PERMIT,)):
            raise KeygenError(
                f"bootstrap incomplete but the database volume holds data: {RESTORE_HINT}"
            )
        return "resume"
    if status != "complete":
        raise KeygenError(f"unknown bootstrap marker {status!r}")
    verify_keys(keys_dir, data, check_owner)
    if not (pgdata_dir / PG_VERSION).exists() and not (pgdata_dir / PERMIT).exists():
        raise KeygenError(f"keys exist but the database volume is empty: {RESTORE_HINT}")
    return "complete"


def _write_inventory(keys_dir: Path, status: str, installation: str) -> None:
    data = {
        "format": FORMAT,
        "installation": installation,
        "status": status,
        "keys": _records(),
    }
    # names and status only, no values
    _write_staged(keys_dir / INVENTORY, INVENTORY_STAGING, json.dumps(data, indent=2) + "\n", 0o644)


def generate(keys_dir: Path, pgdata_dir: Path, installation: str, chown: bool = True) -> None:
    """Create every key and the database init permit. Values are never printed or logged."""
    if chown:
        os.chmod(pgdata_dir, 0o700)
        os.chown(pgdata_dir, 0, 0)
    _remove_leftovers(keys_dir, pgdata_dir)
    _write_inventory(keys_dir, "incomplete", installation)
    os.chmod(keys_dir, 0o711)  # noqa: S103 readers traverse to their own 0700 directory
    values: dict[str, str] = {}
    for reader in sorted({k.reader for k in KEYS}):
        d = keys_dir / reader
        if d.exists():  # a resumed bootstrap starts its keys again; assess() checked the files
            if chown:
                os.chown(d, 0, 0)
            for leftover in d.iterdir():
                leftover.unlink()
        d.mkdir(mode=0o700, exist_ok=True)
        os.chmod(d, 0o700)
    for key in KEYS:
        if key.kind == "password":
            value = secrets.token_urlsafe(32)
        elif key.kind == "django-secret":
            value = secrets.token_urlsafe(50)
        else:
            value = scram.verifier(values[key.kind.removeprefix("scram:")])
        values[key.name] = value
        path = keys_dir / key.name
        _write_staged(path, _key_staging(path.name), value + "\n", 0o400)
    permit = pgdata_dir / PERMIT
    # A resumed bootstrap may find the volume already handed to postgres (0700); assess() has
    # checked that it holds nothing but an old permit, and it was taken back above.
    if permit.exists():
        permit.unlink()
    _write_staged(permit, PERMIT_STAGING, installation + "\n", 0o400)
    if chown:
        for reader in {k.reader for k in KEYS}:
            uid = READER_UIDS[reader]
            d = keys_dir / reader
            for f in d.iterdir():
                os.chown(f, uid, uid)
            os.chown(d, uid, uid)
        os.chown(permit, POSTGRES_UID, POSTGRES_UID)
        os.chmod(pgdata_dir, 0o700)
        os.chown(pgdata_dir, POSTGRES_UID, POSTGRES_UID)
    _write_inventory(keys_dir, "complete", installation)


def main(argv: list[str] | None = None) -> int:
    keys_dir = Path(os.environ.get("OPENBAKE_KEYS_DIR", "/keys"))
    pgdata_dir = Path(os.environ.get("OPENBAKE_PGDATA_DIR", "/pgdata"))
    installation = os.environ.get("OPENBAKE_INSTALLATION", "")
    as_root = os.geteuid() == 0
    try:
        if not re.fullmatch(r"[0-9a-f]{32}", installation):
            raise KeygenError("OPENBAKE_INSTALLATION must be 32 lowercase hex characters")
        state = assess(keys_dir, pgdata_dir, installation, check_owner=as_root)
    except KeygenError as exc:
        print(f"keygen: {exc}", file=sys.stderr)
        return 1
    if state == "complete":
        print("keygen: key inventory complete")
        return 0
    generate(keys_dir, pgdata_dir, installation, chown=as_root)
    print(
        "keygen: keys created" if state == "fresh" else "keygen: bootstrap repeated, keys created"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
