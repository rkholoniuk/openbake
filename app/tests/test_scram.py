from openbake.setup import scram


def test_verifier_has_postgres_format_and_matches():
    v = scram.verifier("password-1")
    assert v.startswith("SCRAM-SHA-256$4096:")
    assert scram.is_verifier(v)
    assert scram.matches(v, "password-1")
    assert not scram.matches(v, "password-2")


def test_malformed_verifiers_are_rejected():
    v = scram.verifier("password-1")
    for bad in ("plain", "SCRAM-SHA-256$", v + "x", v.replace("$4096:", "$0:"), v[:-1]):
        assert not scram.is_verifier(bad), bad


def test_non_ascii_password_is_refused():
    import pytest

    with pytest.raises(ValueError):
        scram.verifier("pässword")
