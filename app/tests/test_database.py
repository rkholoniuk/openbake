"""Service roles against a real Postgres: SCRAM verifiers, grants, installation identity."""

import psycopg
import pytest
from django.db import connection

from openbake.setup import migrate, scram
from openbake.setup.models import Installation

pytestmark = pytest.mark.django_db(transaction=True)


def _connect_as(role: str, password: str) -> psycopg.Connection:
    s = connection.settings_dict
    return psycopg.connect(
        host=s["HOST"],
        port=s["PORT"],
        dbname=s["NAME"],
        user=role,
        password=password,
        connect_timeout=5,
    )


@pytest.fixture
def web_app(tmp_path):
    password = "web-app-test-password"  # noqa: S105 test cluster only
    (tmp_path / "web_app.scram").write_text(scram.verifier(password) + "\n")
    migrate.ensure_roles(connection, tmp_path)
    migrate.apply_grants(connection)
    Installation.objects.create(id="a" * 32, epoch="b" * 32)
    return password


def test_role_logs_in_with_the_password_behind_the_verifier(web_app):
    with _connect_as("web_app", web_app) as conn:
        assert conn.execute("SELECT current_user").fetchone()[0] == "web_app"


def test_wrong_password_is_refused(web_app):
    with pytest.raises(psycopg.OperationalError):
        _connect_as("web_app", "wrong")


def test_web_app_calls_the_health_function_only(web_app):
    with _connect_as("web_app", web_app) as conn:
        schema, installations = conn.execute(
            "SELECT schema, installations FROM openbake_health()"
        ).fetchone()
        assert schema == "0002_health_function"
        assert installations == 1
    for statement in (
        "SELECT * FROM installation",
        "SELECT * FROM django_migrations",
        "UPDATE installation SET epoch = 'x'",
        "DELETE FROM installation",
        "CREATE TABLE t (i int)",
    ):
        denied = pytest.raises(psycopg.errors.InsufficientPrivilege)
        with _connect_as("web_app", web_app) as conn, denied:
            conn.execute(statement)


def test_ensure_roles_is_idempotent(web_app, tmp_path):
    migrate.ensure_roles(connection, tmp_path)
    with _connect_as("web_app", web_app):
        pass


def test_a_file_that_is_not_a_verifier_is_refused(tmp_path):
    (tmp_path / "web_app.scram").write_text("plain-password\n")
    with pytest.raises(migrate.MigrateError):
        migrate.ensure_roles(connection, tmp_path)


def test_installation_is_created_once_and_checked():
    assert migrate.ensure_installation("c" * 32) == "created"
    assert migrate.ensure_installation("c" * 32) == "unchanged"
    with pytest.raises(migrate.MigrateError, match="another installation"):
        migrate.ensure_installation("d" * 32)
    with pytest.raises(migrate.MigrateError, match="hex"):
        migrate.ensure_installation("not-hex")


def test_identity_is_checked_before_writes():
    Installation.objects.all().delete()
    with pytest.raises(migrate.MigrateError, match="row is missing"):
        migrate.check_identity(connection, "c" * 32)
    Installation.objects.create(id="c" * 32, epoch="e" * 32)
    assert migrate.check_identity(connection, "c" * 32) == "match"
    with pytest.raises(migrate.MigrateError, match="another installation"):
        migrate.check_identity(connection, "d" * 32)


@pytest.mark.parametrize(
    ("bootstrap", "expected"),
    [
        (["c" * 32], "new"),  # the record Postgres' bootstrap wrote for this installation
        (["d" * 32], None),  # another installation's record
        ([], None),  # an empty record table
        (None, None),  # no record: the schema was lost
    ],
)
def test_a_missing_installation_table_needs_a_matching_bootstrap_record(bootstrap, expected):
    from django.db import transaction

    with transaction.atomic():  # rolled back below, so no other test sees the change
        with connection.cursor() as cur:
            cur.execute("ALTER TABLE public.installation RENAME TO installation_hidden")
            if bootstrap is not None:
                cur.execute("CREATE TABLE public.openbake_bootstrap (installation text)")
                for value in bootstrap:
                    cur.execute("INSERT INTO public.openbake_bootstrap VALUES (%s)", [value])
        if expected:
            assert migrate.check_identity(connection, "c" * 32) == expected
        else:
            with pytest.raises(migrate.MigrateError, match="no bootstrap record"):
                migrate.check_identity(connection, "c" * 32)
        transaction.set_rollback(True)
