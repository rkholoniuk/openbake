from django.db import DatabaseError, connection
from django.http import HttpRequest, HttpResponse, JsonResponse
from django.shortcuts import render
from django.views.decorators.http import require_GET


@require_GET
def healthz(request: HttpRequest) -> JsonResponse:
    """Liveness and schema version. No data, no detail on failure."""
    try:
        with connection.cursor() as cur:
            cur.execute("SELECT schema, installations FROM openbake_health()")
            schema, installations = cur.fetchone()
    except DatabaseError:
        return JsonResponse({"status": "unavailable"}, status=503)
    if schema is None or installations != 1:
        return JsonResponse({"status": "unavailable"}, status=503)
    return JsonResponse({"status": "ok", "schema": schema})


@require_GET
def home(request: HttpRequest) -> HttpResponse:
    return render(request, "web/home.html")
