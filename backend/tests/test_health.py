"""Health/readiness: no provider calls, no key needed."""


def test_health(client):
    r = client.get("/api/v1/health")
    assert r.status_code == 200
    body = r.json()
    assert body["status"] == "ok"
    assert body["service"] == "lyra-backend"
    assert r.headers["x-request-id"] == body["request_id"]


def test_ready_reports_config_without_network(client):
    r = client.get("/api/v1/ready")
    assert r.status_code == 200
    body = r.json()
    assert body["has_server_key"] is True
    assert body["has_default_model"] is True
    assert "openrouter" in body["provider_url"]
