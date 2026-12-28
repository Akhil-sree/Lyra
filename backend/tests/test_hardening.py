import app.rate_limit as rl
import app.routes as routes

BODY = {"reply": "hello"}
URL = "/api/v1/learning/correction/parse"


def _statuses(client, monkeypatch, trust, header):
    monkeypatch.setattr(rl, "_buckets", {})
    monkeypatch.setattr(routes.settings, "chat_per_min_per_ip", 2)
    monkeypatch.setattr(routes.settings, "trust_proxy", trust)
    return [client.post(URL, json=BODY,
                        headers={"X-Forwarded-For": header(i)}).status_code
            for i in range(3)]


def test_fake_forwarded_header_cannot_bypass_rate_limit(client, monkeypatch):
    assert _statuses(client, monkeypatch, False,
                     lambda i: f"10.0.0.{i}") == [200, 200, 429]


def test_trusted_proxy_uses_the_address_the_proxy_appended(client, monkeypatch):
    assert _statuses(client, monkeypatch, True,
                     lambda i: f"10.0.0.{i}, 5.5.5.5") == [200, 200, 429]
    assert _statuses(client, monkeypatch, True,
                     lambda i: f"1.1.1.1, 5.5.5.{i}") == [200, 200, 200]


def test_full_limiter_keeps_active_limits_and_drops_idle(monkeypatch):
    monkeypatch.setattr(rl, "_buckets", {})
    monkeypatch.setattr(rl, "_MAX_BUCKETS", 2)
    assert rl.allowed("a", 1)
    assert rl.allowed("b", 1)
    assert not rl.allowed("c", 1)
    assert not rl.allowed("a", 1)
    rl._buckets["b"][0] -= 120
    assert rl.allowed("c", 1)


def test_body_without_declared_length_is_refused(client):
    r = client.post(URL, content=iter([b'{"reply": "hi"}']),
                    headers={"Content-Type": "application/json"})
    assert r.status_code == 411


def test_unsafe_request_id_is_replaced(client):
    assert client.get("/health", headers={"X-Request-ID": "ok-1"}
                      ).headers["X-Request-ID"] == "ok-1"
    assert client.get("/health", headers={"X-Request-ID": "x" * 500}
                      ).headers["X-Request-ID"] != "x" * 500
