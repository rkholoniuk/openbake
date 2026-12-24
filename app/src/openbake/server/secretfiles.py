"""Read secrets from files. Secrets never come from environment values (AGENTS.md)."""

from pathlib import Path

from django.core.exceptions import ImproperlyConfigured


def read_secret(path: str) -> str:
    """Return the file's content without the trailing newline; fail closed if it is missing or
    empty."""
    try:
        value = Path(path).read_text(encoding="utf-8").rstrip("\n")
    except OSError as exc:
        raise ImproperlyConfigured(f"cannot read secret file {path}: {exc.strerror}") from None
    if not value:
        raise ImproperlyConfigured(f"secret file {path} is empty")
    return value
