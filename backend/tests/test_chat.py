"""Chat endpoint with mocked provider transport. No real key/network."""
import httpx

import app.routes as routes
from app import openrouter as provider


def _transport(handler):
    return httpx.MockTransport(handler)


def _via(mock_transport):
    """Wrap the real provider.complete with a mock transport."""
    async def fake(*, messages, model, api_key, url, timeout_s, transport=None, **kwargs):
        return await provider.complete(
            messages=messages, model=model, api_key=api_key,
            url=url, timeout_s=timeout_s, transport=mock_transport, **kwargs)
    return fake


def _ok_reply(content="Hello there!"):
    def h(request: httpx.Request) -> httpx.Response:
        assert request.url.path.endswith("/chat/completions")
        auth = request.headers["Authorization"]
        assert auth.startswith("Bearer ") and len(auth) > 10
        return httpx.Response(200, json={
            "choices": [{"message": {"role": "assistant", "content": content}}]})
    return _transport(h)


def test_chat_server_key_system_prompt_and_truncation(monkeypatch, client):
    seen = {}

    async def fake(*, messages, model, api_key, url, timeout_s, transport=None, **kwargs):
        seen["messages"] = messages
        seen["api_key"] = api_key
        seen["model"] = model
        return "hi", model

    monkeypatch.setattr(routes, "complete", fake)
    turns = []
    for i in range(8):
        turns.append({"role": "user", "content": f"q{i}"})
        turns.append({"role": "assistant", "content": f"a{i}"})
    r = client.post("/api/v1/chat/completions", json={"messages": turns})
    assert r.status_code == 200, r.text
    assert r.json()["reply"] == "hi"
    assert r.json()["model"] == "test-model"
    assert r.json()["request_id"]
    # server prompt first, only last 10 turns forwarded, server key used
    assert seen["messages"][0]["role"] == "system"
    assert len(seen["messages"][0]["content"]) > 1000
    assert len(seen["messages"]) == 11
    assert seen["messages"][-1] == {"role": "assistant", "content": "a7"}
    assert seen["api_key"] == "test-server-key"


def test_chat_end_to_end_mocked_provider(monkeypatch, client):
    monkeypatch.setattr(routes, "complete", _via(_ok_reply("Hey!")))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 200
    assert r.json()["reply"] == "Hey!"


def test_chat_byok_key_wins_over_server_key(monkeypatch, client):
    seen = {}

    async def fake(*, messages, model, api_key, url, timeout_s, transport=None, **kwargs):
        seen["key"] = api_key
        return "ok", model

    monkeypatch.setattr(routes, "complete", fake)
    r = client.post("/api/v1/chat/completions", json={
        "messages": [{"role": "user", "content": "hi"}],
        "user_api_key": "sk-user-123"})
    assert r.status_code == 200
    assert seen["key"] == "sk-user-123"


def test_chat_no_key_anywhere_is_401(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "openrouter_api_key", "")
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 401
    assert r.json()["error"]["code"] == "AI_AUTH_FAILED"


def test_chat_no_model_anywhere_is_400(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "openrouter_model", "")
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "AI_BAD_REQUEST"


def test_provider_401_normalized(monkeypatch, client):
    def h(request):
        return httpx.Response(401, json={"error": {"message": "bad key"}})
    monkeypatch.setattr(routes, "complete", _via(_transport(h)))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 401
    assert r.json()["error"]["code"] == "AI_AUTH_FAILED"


def test_provider_429_retried_then_normalized(monkeypatch, client):
    calls = {"n": 0}

    def h(request):
        calls["n"] += 1
        return httpx.Response(429, json={"error": {"message": "slow down"}})
    monkeypatch.setattr(routes, "complete", _via(_transport(h)))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "AI_RATE_LIMITED"
    assert calls["n"] == 3  # initial + 2 retries (OPENROUTER_MAX_RETRIES default)


def test_provider_503_recovers_on_retry(monkeypatch, client):
    calls = {"n": 0}

    def h(request):
        calls["n"] += 1
        if calls["n"] < 3:
            return httpx.Response(503, json={"error": {"message": "busy"}})
        return httpx.Response(200, json={
            "choices": [{"message": {"role": "assistant", "content": "recovered"}}]})
    monkeypatch.setattr(routes, "complete", _via(_transport(h)))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 200
    assert r.json()["reply"] == "recovered"
    assert calls["n"] == 3


def test_provider_400_never_retried(monkeypatch, client):
    calls = {"n": 0}

    def h(request):
        calls["n"] += 1
        return httpx.Response(400, json={"error": {"message": "bad input"}})
    monkeypatch.setattr(routes, "complete", _via(_transport(h)))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "AI_BAD_REQUEST"
    assert calls["n"] == 1


def test_provider_timeout_is_504(monkeypatch, client):
    def h(request):
        raise httpx.ConnectTimeout("slow")
    monkeypatch.setattr(routes, "complete", _via(_transport(h)))
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "user", "content": "hi"}]})
    assert r.status_code == 504
    assert r.json()["error"]["code"] == "AI_TIMEOUT"


def test_validation_rejects_bad_roles_and_empty(client):
    r = client.post("/api/v1/chat/completions",
                    json={"messages": [{"role": "robot", "content": "hi"}]})
    assert r.status_code == 422
    r = client.post("/api/v1/chat/completions", json={"messages": []})
    assert r.status_code == 422


def test_backend_rate_limit(monkeypatch, client):
    import app.config as cfg
    import app.rate_limit as rl
    monkeypatch.setattr(cfg.settings, "chat_per_min_per_ip", 1)
    monkeypatch.setattr(rl, "_buckets", {})

    async def fake(**kwargs):
        return "hi", "m"

    monkeypatch.setattr(routes, "complete", fake)
    msg = {"messages": [{"role": "user", "content": "hi"}]}
    assert client.post("/api/v1/chat/completions", json=msg).status_code == 200
    r = client.post("/api/v1/chat/completions", json=msg)
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "RATE_LIMITED"
