from django.conf import settings
from django.http import HttpResponseBadRequest


class CanonicalHostMiddleware:
    """Refuse any request whose Host header is not exactly the canonical origin's host and port
    (ui-roadmap.md 4.3). Runs first, before static files, and logs nothing about the request."""

    def __init__(self, get_response):
        self.get_response = get_response
        self.hosts = {h.lower() for h in settings.CANONICAL_HOSTS}

    def __call__(self, request):
        if request.META.get("HTTP_HOST", "").lower() not in self.hosts:
            return HttpResponseBadRequest("bad request", content_type="text/plain")
        return self.get_response(request)
