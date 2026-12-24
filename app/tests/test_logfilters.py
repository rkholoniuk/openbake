import logging

from openbake.server.logfilters import RedactRequestDetails


def _record(msg, args, status=None):
    record = logging.LogRecord("django.security.csrf", logging.WARNING, "x", 1, msg, args, None)
    if status:
        record.status_code = status
    return record


def test_client_text_is_removed():
    record = _record("Forbidden (%s): %s", ("Origin checking failed - evil.example", "/x?s"), 403)
    assert RedactRequestDetails().filter(record)
    assert record.getMessage() == "django.security.csrf: request refused (403)"


def test_message_without_status():
    record = _record("Bad Request: %s", ("/sentinel",))
    RedactRequestDetails().filter(record)
    assert "sentinel" not in record.getMessage()


def test_configured_logging_redacts_child_loggers():
    """Records from django.security.csrf propagate to the django.security handler and must
    be redacted there; a logger-level filter would miss them."""
    import io

    (handler,) = [
        h
        for h in logging.getLogger("django.security").handlers
        if any(isinstance(f, RedactRequestDetails) for f in h.filters)
    ]
    stream = io.StringIO()
    old = handler.setStream(stream)
    try:
        logging.getLogger("django.security.csrf").warning(
            "Forbidden (%s): %s", "Origin checking failed - sentinel.example", "/?sentinel"
        )
    finally:
        handler.setStream(old)
    assert "sentinel" not in stream.getvalue()
    assert "django.security.csrf: request refused" in stream.getvalue()
