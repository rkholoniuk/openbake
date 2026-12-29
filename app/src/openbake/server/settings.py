"""Django settings for every service that loads Django (web, migrate, tests, image build).

Configuration that is not secret comes from environment variables set by stack/compose.yaml.
Secrets are read from files whose paths those variables name (secretfiles.read_secret).
"""

import os
from pathlib import Path
from urllib.parse import urlsplit

from django.core.exceptions import ImproperlyConfigured
from django.utils.csp import CSP

from openbake.server.secretfiles import read_secret

# web | migrate | test | build. Each service gets only the settings it needs.
SERVICE = os.environ.get("OPENBAKE_SERVICE", "")
if SERVICE not in {"web", "migrate", "test", "build"}:
    raise ImproperlyConfigured("OPENBAKE_SERVICE must be web, migrate, test or build")

# One canonical origin per mode (ui-roadmap.md 4.3); Host checks and CSRF come from it.
ORIGIN = os.environ.get("OPENBAKE_ORIGIN", "http://openbake.localhost:7080")
_origin = urlsplit(ORIGIN)
try:
    _origin.port  # noqa: B018 raises ValueError on a malformed port
except ValueError:
    raise ImproperlyConfigured("OPENBAKE_ORIGIN has an invalid port") from None
if (
    _origin.scheme not in {"http", "https"}
    or not _origin.hostname
    or _origin.path not in {"", "/"}
    or _origin.query
    or _origin.fragment
    or _origin.username
    or _origin.password
):
    raise ImproperlyConfigured("OPENBAKE_ORIGIN must be scheme://host[:port]")
_default_port = {"http": 80, "https": 443}[_origin.scheme]
_host = _origin.hostname if _origin.port in (None, _default_port) else _origin.netloc
ORIGIN = f"{_origin.scheme}://{_host}"
# The Host header browsers send for ORIGIN (they omit the default port); ALLOWED_HOSTS ignores
# ports, CanonicalHostMiddleware does not.
CANONICAL_HOSTS = {_host} | (
    {f"{_origin.hostname}:{_default_port}"} if _host == _origin.hostname else set()
)
HTTPS = _origin.scheme == "https"

DEBUG = False
SECRET_KEY = read_secret(os.environ["OPENBAKE_SECRET_KEY_FILE"]) if SERVICE == "web" else ""
if SERVICE == "test":
    SECRET_KEY = "test-only-not-a-secret"  # noqa: S105
ALLOWED_HOSTS = [_origin.hostname]

INSTALLED_APPS = [
    "django.contrib.staticfiles",
    "openbake.setup",
    "openbake.web",
]

MIDDLEWARE = [
    "openbake.server.middleware.CanonicalHostMiddleware",
    "django.middleware.security.SecurityMiddleware",
    "whitenoise.middleware.WhiteNoiseMiddleware",
    "django.middleware.csp.ContentSecurityPolicyMiddleware",
    "django.middleware.common.CommonMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
    "django.middleware.clickjacking.XFrameOptionsMiddleware",
]

ROOT_URLCONF = "openbake.server.urls"
ASGI_APPLICATION = "openbake.server.asgi.application"

TEMPLATES = [
    {
        "BACKEND": "django.template.backends.django.DjangoTemplates",
        "APP_DIRS": True,
        "OPTIONS": {
            "context_processors": [
                "django.template.context_processors.request",
                "django.template.context_processors.csrf",
            ],
        },
    },
]


def _assume_role() -> dict:
    # migrate logs in as openbake_migrate and works as the non-login owner role, so objects
    # are owned by a role nobody can log in as (security-architecture.md 5).
    role = os.environ.get("OPENBAKE_DB_ASSUME_ROLE", "")
    return {"assume_role": role} if role else {}


def _database() -> dict:
    if SERVICE == "build":
        return {"ENGINE": "django.db.backends.dummy"}
    return {
        "ENGINE": "django.db.backends.postgresql",
        "NAME": os.environ.get("OPENBAKE_DB_NAME", "openbake"),
        "HOST": os.environ.get("OPENBAKE_DB_HOST", "postgres"),
        "PORT": os.environ.get("OPENBAKE_DB_PORT", "5432"),
        "USER": os.environ["OPENBAKE_DB_USER"],
        "PASSWORD": read_secret(os.environ["OPENBAKE_DB_PASSWORD_FILE"]),
        "CONN_MAX_AGE": 0,
        "OPTIONS": {"connect_timeout": 5, **_assume_role()},
    }


DATABASES = {"default": _database()}
DEFAULT_AUTO_FIELD = "django.db.models.BigAutoField"

USE_TZ = True
TIME_ZONE = "UTC"
LANGUAGE_CODE = "en"
USE_I18N = False

# Static files are collected at image build and served by WhiteNoise. The prototype's CSS and
# fonts are the starting point of each UX milestone (ui-roadmap.md 10).
STATIC_URL = "/static/"
STATIC_ROOT = os.environ.get("OPENBAKE_STATIC_ROOT", "/opt/openbake/static")
STATICFILES_DIRS = [
    ("prototype", os.environ.get("OPENBAKE_PROTOTYPE_DIR", "/opt/openbake/prototype"))
]
STORAGES = {
    "staticfiles": {"BACKEND": "whitenoise.storage.CompressedManifestStaticFilesStorage"},
}
if SERVICE == "test":
    STORAGES = {"staticfiles": {"BACKEND": "django.contrib.staticfiles.storage.StaticFilesStorage"}}

# Browser hardening (ui-roadmap.md 7.1, 7.3). No inline scripts or styles.
SECURE_CSP = {
    "default-src": [CSP.SELF],
    "script-src": [CSP.SELF],
    "style-src": [CSP.SELF],
    "img-src": [CSP.SELF],
    "font-src": [CSP.SELF],
    "connect-src": [CSP.SELF],
    "object-src": [CSP.NONE],
    "base-uri": [CSP.NONE],
    "frame-ancestors": [CSP.NONE],
    "form-action": [CSP.SELF],
}
SECURE_CONTENT_TYPE_NOSNIFF = True
SECURE_REFERRER_POLICY = "same-origin"
SECURE_CROSS_ORIGIN_OPENER_POLICY = "same-origin"
X_FRAME_OPTIONS = "DENY"
CSRF_TRUSTED_ORIGINS = [ORIGIN]
CSRF_COOKIE_HTTPONLY = True
CSRF_COOKIE_SAMESITE = "Strict"
SESSION_COOKIE_SAMESITE = "Strict"
SESSION_COOKIE_SECURE = HTTPS
CSRF_COOKIE_SECURE = HTTPS
USE_X_FORWARDED_HOST = False

LOGGING = {
    "version": 1,
    "disable_existing_loggers": False,
    "filters": {"redact": {"()": "openbake.server.logfilters.RedactRequestDetails"}},
    "handlers": {
        "console": {"class": "logging.StreamHandler"},
        # The filter sits on the handler, not the logger: logger filters skip records that
        # propagate from child loggers such as django.security.csrf.
        "redacted": {"class": "logging.StreamHandler", "filters": ["redact"]},
        "null": {"class": "logging.NullHandler"},
    },
    "root": {"handlers": ["console"], "level": "WARNING"},
    # A wrong Host header is refused with 400; logging it would let any client fill the log
    # with text it chose.
    "loggers": {
        "django.security.DisallowedHost": {"handlers": ["null"], "propagate": False},
        # Request and CSRF messages quote the client-chosen path, Origin or Referer; they are
        # logged with the logger name and status only.
        "django.request": {"handlers": ["redacted"], "propagate": False},
        "django.security": {"handlers": ["redacted"], "propagate": False},
    },
}

BASE_DIR = Path(__file__).resolve().parent.parent
