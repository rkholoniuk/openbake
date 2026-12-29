"""The migrate service: service roles, migrations, grants, installation row.

Logs in as openbake_migrate and works as the non-login owner role openbake_owner (settings
OPENBAKE_DB_ASSUME_ROLE). It sets each service role's password from a SCRAM verifier made by
keygen, so it never holds another service's password.
"""

import os
import secrets
import sys
from pathlib import Path

from openbake.setup import scram

SERVICE_ROLES = {"web_app": "web_app.scram"}
SQL_DIR = Path(__file__).resolve().parent / "sql"


class MigrateError(Exception):
    pass


def ensure_roles(connection, keys_dir: Path) -> None:
    with connection.cursor() as cur:
        for role, verifier_file in SERVICE_ROLES.items():
            verifier = (keys_dir / verifier_file).read_text(encoding="ascii").strip()
            if not scram.is_verifier(verifier):
                raise MigrateError(f"{verifier_file} is not a SCRAM verifier")
            name = connection.ops.quote_name(role)
            cur.execute("SELECT 1 FROM pg_roles WHERE rolname = %s", [role])
            if cur.fetchone() is None:
                cur.execute(f"CREATE ROLE {name} LOGIN NOINHERIT PASSWORD %s", [verifier])
            else:
                cur.execute(f"ALTER ROLE {name} LOGIN NOINHERIT PASSWORD %s", [verifier])
            database = connection.ops.quote_name(connection.settings_dict["NAME"])
            cur.execute(f"GRANT CONNECT ON DATABASE {database} TO {name}")


def apply_grants(connection) -> None:
    with connection.cursor() as cur:
        cur.execute((SQL_DIR / "grants.sql").read_text(encoding="utf-8"))


def _valid_id(installation_id: str) -> None:
    if len(installation_id) != 32 or not all(c in "0123456789abcdef" for c in installation_id):
        raise MigrateError("OPENBAKE_INSTALLATION must be 32 lowercase hex characters")


def check_identity(connection, installation_id: str) -> str:
    """Before any write: "new" for a database that Postgres' bootstrap created for this
    installation and that has not been migrated yet (its `openbake_bootstrap` record is still
    there), "match" when the installation row is this installation. A missing installation
    table without that record means the schema was lost, which needs a restore."""
    _valid_id(installation_id)
    with connection.cursor() as cur:
        cur.execute("SELECT to_regclass('public.installation') IS NOT NULL")
        if not cur.fetchone()[0]:
            cur.execute("SELECT to_regclass('public.openbake_bootstrap') IS NOT NULL")
            if cur.fetchone()[0]:
                cur.execute("SELECT installation FROM public.openbake_bootstrap")
                if [r[0] for r in cur.fetchall()] == [installation_id]:
                    return "new"
            raise MigrateError(
                "the database has no installation and no bootstrap record for this one; "
                "restore it from a backup"
            )
        cur.execute("SELECT id FROM public.installation")
        rows = [r[0] for r in cur.fetchall()]
    if rows == [installation_id]:
        return "match"
    if not rows:
        raise MigrateError("the installation row is missing; restore the database from a backup")
    raise MigrateError(
        "this database belongs to another installation; check .state/stack/installation"
    )


def ensure_installation(installation_id: str) -> str:
    from openbake.setup.models import Installation

    _valid_id(installation_id)
    existing = list(Installation.objects.all())
    if not existing:
        Installation.objects.create(id=installation_id, epoch=secrets.token_hex(16))
        return "created"
    if len(existing) != 1 or existing[0].id != installation_id:
        raise MigrateError(
            "this database belongs to another installation; check .state/stack/installation"
        )
    return "unchanged"


def main() -> int:
    os.environ.setdefault("DJANGO_SETTINGS_MODULE", "openbake.server.settings")
    import django
    from django.core.management import call_command
    from django.db import connection, transaction

    django.setup()
    keys_dir = Path(os.environ.get("OPENBAKE_KEYS_DIR", "/keys/migrate"))
    installation_id = os.environ.get("OPENBAKE_INSTALLATION", "")
    try:
        # One transaction (Postgres DDL is transactional): roles, schema, grants and the
        # installation row commit together, so a crash leaves either the old state or all of it,
        # never a schema without its identity.
        with transaction.atomic():
            identity = check_identity(connection, installation_id)
            ensure_roles(connection, keys_dir)
            call_command("migrate", interactive=False, verbosity=1)
            apply_grants(connection)
            state = ensure_installation(installation_id)
            if identity == "new":
                # The first migration consumes the bootstrap record in the same transaction.
                with connection.cursor() as cur:
                    cur.execute("DROP TABLE public.openbake_bootstrap")
            if identity == "match" and state != "unchanged":
                raise MigrateError("installation row changed during migrate")
    except (MigrateError, OSError) as exc:
        print(f"migrate: {exc}", file=sys.stderr)
        return 1
    print(f"migrate: done, installation {state}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
