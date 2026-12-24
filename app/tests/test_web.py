import re

import pytest

HOST = "openbake.localhost"


@pytest.fixture
def client(client):
    client.defaults["HTTP_HOST"] = f"{HOST}:7080"
    return client


def test_healthz_reports_schema(client, installation):
    response = client.get("/healthz")
    assert response.status_code == 200
    assert response.json() == {"status": "ok", "schema": "0002_health_function"}


def test_healthz_unavailable_without_installation(client, db):
    response = client.get("/healthz")
    assert response.status_code == 503
    assert response.json() == {"status": "unavailable"}


def test_other_host_is_refused(client, installation):
    assert client.get("/healthz", HTTP_HOST="127.0.0.1:7080").status_code == 400
    assert client.get("/healthz", HTTP_HOST="evil.example").status_code == 400
    assert client.get("/healthz", HTTP_HOST=f"{HOST}:7081").status_code == 400
    assert client.get("/healthz", HTTP_HOST=HOST).status_code == 400
    assert client.get("/static/prototype/app.css", HTTP_HOST="evil.example").status_code == 400


def test_healthz_is_get_only(client, installation):
    assert client.post("/healthz").status_code in {403, 405}


def test_pages_send_an_enforced_csp_without_inline(client, installation):
    response = client.get("/")
    assert response.status_code == 200
    csp = response["Content-Security-Policy"]
    assert "default-src 'self'" in csp
    assert "frame-ancestors 'none'" in csp
    assert "unsafe-inline" not in csp
    assert response["X-Frame-Options"] == "DENY"
    assert response["X-Content-Type-Options"] == "nosniff"
    html = response.content.decode()
    assert not re.search(r"<script(?![^>]*\bsrc=)", html)
    assert "<style" not in html
    assert "style=" not in html
