import json
import os
import stat

import pytest

from openbake.setup import keygen, scram

INSTALLATION = "a" * 32


def _dirs(tmp_path):
    keys, pgdata = tmp_path / "keys", tmp_path / "pgdata"
    keys.mkdir()
    pgdata.mkdir()
    return keys, pgdata


def _generate(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    assert keygen.assess(keys, pgdata, INSTALLATION) == "fresh"
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    return keys, pgdata


def _set_status(keys, status):
    data = json.loads((keys / "inventory.json").read_text())
    data["status"] = status
    (keys / "inventory.json").write_text(json.dumps(data))


def test_fresh_creates_every_key_private_and_a_permit(tmp_path):
    keys, pgdata = _generate(tmp_path)
    inventory = json.loads((keys / "inventory.json").read_text())
    assert inventory["status"] == "complete"
    assert inventory["installation"] == INSTALLATION
    assert {k["name"] for k in inventory["keys"]} == {k.name for k in keygen.KEYS}
    for key in keygen.KEYS:
        assert stat.S_IMODE((keys / key.name).stat().st_mode) == 0o400, key.name
        assert stat.S_IMODE((keys / key.reader).stat().st_mode) == 0o700
    assert (pgdata / keygen.PERMIT).read_text().strip() == INSTALLATION
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


def test_values_are_distinct_and_verifiers_match(tmp_path):
    keys, _ = _generate(tmp_path)
    values = {k.name: (keys / k.name).read_text().strip() for k in keygen.KEYS}
    assert len(set(values.values())) == len(values)
    for key in keygen.KEYS:
        if key.kind.startswith("scram:"):
            assert scram.matches(values[key.name], values[key.kind.removeprefix("scram:")])


def test_no_inventory_but_data_is_refused(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    (pgdata / "18").mkdir()
    with pytest.raises(keygen.KeygenError, match="stack-restore"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_lost_database_volume_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    (pgdata / keygen.PERMIT).unlink()  # postgres consumed it, then the volume was lost
    with pytest.raises(keygen.KeygenError, match="database volume is empty"):
        keygen.assess(keys, pgdata, INSTALLATION)
    (pgdata / "18/docker").mkdir(parents=True)
    (pgdata / keygen.PG_VERSION).write_text("18\n")
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


def test_keys_of_another_installation_are_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    with pytest.raises(keygen.KeygenError, match="another installation"):
        keygen.assess(keys, pgdata, "b" * 32)


def test_complete_with_a_missing_key_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    (keys / "web/secret_key").unlink()
    with pytest.raises(keygen.KeygenError, match="web/secret_key"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_complete_with_an_exposed_key_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    os.chmod(keys / "web/db.pw", 0o444)
    with pytest.raises(keygen.KeygenError, match="owner or mode"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_complete_with_a_symlinked_key_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    target = tmp_path / "elsewhere"
    target.write_text("x\n")
    (keys / "web/secret_key").unlink()
    (keys / "web/secret_key").symlink_to(target)
    with pytest.raises(keygen.KeygenError, match="regular file"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_verifier_that_does_not_match_its_password_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    f = keys / "migrate/web_app.scram"
    os.chmod(f, 0o600)
    f.write_text(scram.verifier("some-other-password") + "\n")
    os.chmod(f, 0o400)
    with pytest.raises(keygen.KeygenError, match="does not match"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_inventory_that_lists_other_keys_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    data = json.loads((keys / "inventory.json").read_text())
    data["keys"] = data["keys"][1:]
    (keys / "inventory.json").write_text(json.dumps(data))
    with pytest.raises(keygen.KeygenError, match="does not match"):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_incomplete_bootstrap_is_repeated(tmp_path):
    keys, pgdata = _generate(tmp_path)
    old = (keys / "web/db.pw").read_text()
    _set_status(keys, "incomplete")
    os.chmod(keys / "web", 0o755)  # noqa: S103 simulate a damaged mode
    assert keygen.assess(keys, pgdata, INSTALLATION) == "resume"
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    assert (keys / "web/db.pw").read_text() != old
    assert stat.S_IMODE((keys / "web").stat().st_mode) == 0o700
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


def test_incomplete_with_database_data_is_refused(tmp_path):
    keys, pgdata = _generate(tmp_path)
    _set_status(keys, "incomplete")
    (pgdata / "18").mkdir()
    with pytest.raises(keygen.KeygenError):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_main_never_prints_values(tmp_path, monkeypatch, capsys):
    keys, pgdata = _dirs(tmp_path)
    monkeypatch.setenv("OPENBAKE_KEYS_DIR", str(keys))
    monkeypatch.setenv("OPENBAKE_PGDATA_DIR", str(pgdata))
    monkeypatch.setenv("OPENBAKE_INSTALLATION", INSTALLATION)
    monkeypatch.setattr(keygen.os, "geteuid", lambda: 1000)
    assert keygen.main() == 0
    out = capsys.readouterr()
    for key in keygen.KEYS:
        value = (keys / key.name).read_text().strip()
        assert value not in out.out + out.err
    assert keygen.main() == 0
    assert "complete" in capsys.readouterr().out


def test_main_refuses_a_bad_installation_id(tmp_path, monkeypatch):
    keys, pgdata = _dirs(tmp_path)
    monkeypatch.setenv("OPENBAKE_KEYS_DIR", str(keys))
    monkeypatch.setenv("OPENBAKE_PGDATA_DIR", str(pgdata))
    monkeypatch.setenv("OPENBAKE_INSTALLATION", "nope")
    assert keygen.main() == 1
    assert not (keys / "inventory.json").exists()


def test_leftover_staging_files_do_not_block_a_fresh_start(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    (keys / keygen.INVENTORY_STAGING).write_text("{")  # crash before the first rename
    (pgdata / keygen.PERMIT_STAGING).write_text("x")  # crash before the permit rename
    assert keygen.assess(keys, pgdata, INSTALLATION) == "fresh"
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    assert not (keys / keygen.INVENTORY_STAGING).exists()
    assert not (pgdata / keygen.PERMIT_STAGING).exists()
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


def test_leftover_staging_file_on_an_incomplete_restart(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    keygen._write_inventory(keys, "incomplete", INSTALLATION)
    (pgdata / keygen.PERMIT_STAGING).write_text("x")
    assert keygen.assess(keys, pgdata, INSTALLATION) == "resume"
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    assert not (pgdata / keygen.PERMIT_STAGING).exists()
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


@pytest.mark.parametrize("name", ["inventory.json.bak", "inventory.json.abc123"])
def test_a_regular_look_alike_file_is_data_and_kept(tmp_path, name):
    keys, pgdata = _dirs(tmp_path)
    (keys / name).write_text("{}")
    with pytest.raises(keygen.KeygenError):
        keygen.assess(keys, pgdata, INSTALLATION)
    assert (keys / name).exists()


def test_a_staging_name_in_the_wrong_volume_is_data(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    (pgdata / keygen.INVENTORY_STAGING).write_text("{")
    with pytest.raises(keygen.KeygenError):
        keygen.assess(keys, pgdata, INSTALLATION)


def test_a_staging_name_that_is_not_a_regular_file_is_refused(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    (keys / keygen.INVENTORY_STAGING).mkdir()
    with pytest.raises(keygen.KeygenError, match="not a file keygen left behind"):
        keygen.assess(keys, pgdata, INSTALLATION)
    (keys / keygen.INVENTORY_STAGING).rmdir()
    (keys / keygen.INVENTORY_STAGING).symlink_to(tmp_path / "elsewhere")
    with pytest.raises(keygen.KeygenError, match="not a file keygen left behind"):
        keygen.assess(keys, pgdata, INSTALLATION)


@pytest.mark.parametrize(
    "extra", ["web/db.pw.bak", "web/.db.pw.staging/", "inventory.json.bak", "notes/", "migrate/x"]
)
def test_an_incomplete_restart_refuses_unknown_files_and_keeps_them(tmp_path, extra):
    keys, pgdata = _dirs(tmp_path)
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    keygen._write_inventory(keys, "incomplete", INSTALLATION)
    target = keys / extra.rstrip("/")
    if extra.endswith("/"):
        target.mkdir()
    else:
        target.write_text("keep me")
    with pytest.raises(keygen.KeygenError, match="not keygen's"):
        keygen.assess(keys, pgdata, INSTALLATION)
    assert target.exists()


def test_an_incomplete_restart_accepts_key_staging_leftovers(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    keygen._write_inventory(keys, "incomplete", INSTALLATION)
    (keys / "web/.secret_key.staging").write_text("partial")
    assert keygen.assess(keys, pgdata, INSTALLATION) == "resume"
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    assert not (keys / "web/.secret_key.staging").exists()
    assert keygen.assess(keys, pgdata, INSTALLATION) == "complete"


def test_an_incomplete_restart_refuses_a_symlinked_reader_directory(tmp_path):
    keys, pgdata = _dirs(tmp_path)
    keygen._write_inventory(keys, "incomplete", INSTALLATION)
    (tmp_path / "elsewhere").mkdir()
    (keys / "web").symlink_to(tmp_path / "elsewhere")
    with pytest.raises(keygen.KeygenError, match="not keygen's"):
        keygen.assess(keys, pgdata, INSTALLATION)


@pytest.mark.parametrize("kind", ["directory", "symlink", "other installation"])
def test_an_incomplete_restart_refuses_a_permit_that_is_not_ours(tmp_path, kind):
    keys, pgdata = _dirs(tmp_path)
    keygen.generate(keys, pgdata, INSTALLATION, chown=False)
    keygen._write_inventory(keys, "incomplete", INSTALLATION)
    permit = pgdata / keygen.PERMIT
    permit.unlink()
    if kind == "directory":
        permit.mkdir()
    elif kind == "symlink":
        (tmp_path / "target").write_text(INSTALLATION + "\n")
        permit.symlink_to(tmp_path / "target")
    else:
        permit.write_text("d" * 32 + "\n")

    def snapshot():
        files = {k.name: (keys / k.name).read_bytes() for k in keygen.KEYS}
        files["inventory"] = (keys / keygen.INVENTORY).read_bytes()
        if permit.is_symlink():
            files["permit"] = ("symlink", os.readlink(permit))
        elif permit.is_dir():
            files["permit"] = ("dir", sorted(p.name for p in permit.iterdir()))
        else:
            files["permit"] = ("file", permit.read_bytes())
        return files

    before = snapshot()
    with pytest.raises(keygen.KeygenError, match="not this installation's"):
        keygen.assess(keys, pgdata, INSTALLATION)
    assert snapshot() == before
