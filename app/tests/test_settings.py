import os
import subprocess
import sys


def _import_settings(**env):
    base = {k: v for k, v in os.environ.items() if not k.startswith("OPENBAKE_")}
    base["PYTHONPATH"] = os.environ.get("PYTHONPATH", "")
    return subprocess.run(
        [sys.executable, "-c", "import openbake.server.settings"],
        env={**base, **env},
        capture_output=True,
        text=True,
        check=False,
    )


def test_unknown_service_is_refused():
    result = _import_settings(OPENBAKE_SERVICE="other")
    assert result.returncode != 0
    assert "OPENBAKE_SERVICE" in result.stderr


def test_web_needs_its_secret_key_file(tmp_path):
    pw = tmp_path / "pw"
    pw.write_text("x\n")
    result = _import_settings(
        OPENBAKE_SERVICE="web",
        OPENBAKE_SECRET_KEY_FILE=str(tmp_path / "absent"),
        OPENBAKE_DB_USER="web_app",
        OPENBAKE_DB_PASSWORD_FILE=str(pw),
    )
    assert result.returncode != 0
    assert "cannot read secret file" in result.stderr


def test_origin_must_be_scheme_and_host():
    result = _import_settings(OPENBAKE_SERVICE="build", OPENBAKE_ORIGIN="http://x.localhost/path")
    assert result.returncode != 0
    assert "OPENBAKE_ORIGIN" in result.stderr


def test_build_needs_no_secrets():
    assert _import_settings(OPENBAKE_SERVICE="build").returncode == 0


def test_default_port_matches_what_browsers_send():
    result = subprocess.run(
        [
            sys.executable,
            "-c",
            "from openbake.server import settings as s; print(s.ORIGIN, sorted(s.CANONICAL_HOSTS))",
        ],
        env={
            "PYTHONPATH": os.environ.get("PYTHONPATH", ""),
            "OPENBAKE_SERVICE": "build",
            "OPENBAKE_ORIGIN": "http://openbake.localhost:80",
        },
        capture_output=True,
        text=True,
        check=True,
    )
    assert result.stdout.strip() == (
        "http://openbake.localhost ['openbake.localhost', 'openbake.localhost:80']"
    )
