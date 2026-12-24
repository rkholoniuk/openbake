import logging


class RedactRequestDetails(logging.Filter):
    """Replace a request log message with the logger name and status code, so text the client
    chose (path, query, Origin, Referer) never reaches the log."""

    def filter(self, record: logging.LogRecord) -> bool:
        status = getattr(record, "status_code", None)
        record.msg = f"{record.name}: request refused" + (f" ({status})" if status else "")
        record.args = ()
        if not (status and status >= 500):  # keep tracebacks of server errors
            record.exc_info = None
            record.exc_text = None
        return True
