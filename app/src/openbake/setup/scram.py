"""SCRAM-SHA-256 verifiers in Postgres' format (RFC 5802, RFC 7677).

keygen gives Postgres and migrate only the verifier of a service's password, so neither ever
holds another service's password (ui-roadmap.md 4.2: each service reads only its own keys).
"""

import base64
import hashlib
import hmac
import re
import secrets

ITERATIONS = 4096  # Postgres' default scram_iterations


def _b64(data: bytes) -> str:
    return base64.b64encode(data).decode("ascii")


def verifier(password: str, salt: bytes | None = None, iterations: int = ITERATIONS) -> str:
    if not password.isascii() or not password.isprintable():
        # Postgres applies SASLprep; generated passwords are printable ASCII, where it is a no-op.
        raise ValueError("password must be printable ASCII")
    salt = salt if salt is not None else secrets.token_bytes(16)
    salted = hashlib.pbkdf2_hmac("sha256", password.encode("ascii"), salt, iterations)
    client_key = hmac.digest(salted, b"Client Key", "sha256")
    stored_key = hashlib.sha256(client_key).digest()
    server_key = hmac.digest(salted, b"Server Key", "sha256")
    return f"SCRAM-SHA-256${iterations}:{_b64(salt)}${_b64(stored_key)}:{_b64(server_key)}"


# SCRAM-SHA-256$<iterations>:<salt>$<StoredKey>:<ServerKey>, as Postgres parses it.
FORMAT = re.compile(
    r"SCRAM-SHA-256\$(?P<iter>[1-9][0-9]{3,6}):(?P<salt>[A-Za-z0-9+/]+={0,2})"
    r"\$[A-Za-z0-9+/]{43}=:[A-Za-z0-9+/]{43}="
)


def is_verifier(value: str) -> bool:
    match = FORMAT.fullmatch(value)
    if not match:
        return False
    try:
        return len(base64.b64decode(match["salt"], validate=True)) >= 16
    except ValueError:
        return False


def matches(value: str, password: str) -> bool:
    """True if value is a well-formed verifier of password."""
    match = FORMAT.fullmatch(value)
    if not match or not is_verifier(value):
        return False
    salt = base64.b64decode(match["salt"])
    return hmac.compare_digest(verifier(password, salt=salt, iterations=int(match["iter"])), value)
