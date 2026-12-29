import pytest
from django.core.exceptions import ImproperlyConfigured

from openbake.server.secretfiles import read_secret


def test_reads_value_without_newline(tmp_path):
    f = tmp_path / "s"
    f.write_text("value\n")
    assert read_secret(str(f)) == "value"


def test_missing_file_fails_closed(tmp_path):
    with pytest.raises(ImproperlyConfigured, match="cannot read"):
        read_secret(str(tmp_path / "absent"))


def test_empty_file_fails_closed(tmp_path):
    f = tmp_path / "s"
    f.write_text("\n")
    with pytest.raises(ImproperlyConfigured, match="empty"):
        read_secret(str(f))
