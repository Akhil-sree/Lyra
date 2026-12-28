"""TTS gateway + root health. Fish service is mocked; no network needed."""
import httpx

import app.routes as routes
from app import fish as fish_mod


def _audio_transport(body: bytes = b"RIFFfakeaudio",
                     ctype: str = "audio/wav", status: int = 200):
    def h(request: httpx.Request) -> httpx.Response:
        assert request.url.path in ("/v1/tts",)
        return httpx.Response(status, content=body,
                              headers={"content-type": ctype})
    return httpx.MockTransport(h)


def _via(transport):
    async def fake(**kwargs):
        kwargs["transport"] = transport
        return await fish_mod.synthesize(**kwargs)
    return fake


def test_root_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.json()["status"] == "ok"


def test_tts_status_disabled_by_default(client):
    r = client.get("/api/v1/tts/status")
    assert r.status_code == 200
    body = r.json()
    assert body["mode"] == "disabled"
    assert body["available"] is False
    assert "wav" in body["formats"]


def test_tts_disabled_is_503(monkeypatch, client):
    r = client.post("/api/v1/tts", json={"text": "hello"})
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "TTS_UNAVAILABLE"


def test_tts_server_mode_returns_audio(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "fish_mode", "server")
    monkeypatch.setattr(cfg.settings, "fish_server_url", "http://fish:8080")
    monkeypatch.setattr(routes, "fish_synthesize", _via(_audio_transport()))
    r = client.post("/api/v1/tts", json={"text": "Hello there"})
    assert r.status_code == 200
    assert r.content == b"RIFFfakeaudio"
    assert "audio" in r.headers["content-type"]
    assert r.headers["x-request-id"]


def test_tts_cloud_without_key_is_503(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "fish_mode", "cloud")
    monkeypatch.setattr(cfg.settings, "fish_api_key", "")
    r = client.post("/api/v1/tts", json={"text": "hello"})
    assert r.status_code == 503
    assert r.json()["error"]["code"] == "TTS_UNAVAILABLE"


def test_tts_text_too_long_is_400(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "fish_mode", "server")
    monkeypatch.setattr(cfg.settings, "fish_max_chars", 5)
    r = client.post("/api/v1/tts", json={"text": "way too long"})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "TTS_BAD_REQUEST"


def test_tts_rejects_empty_and_bad_format(client):
    r = client.post("/api/v1/tts", json={"text": ""})
    assert r.status_code == 422
    r = client.post("/api/v1/tts", json={})
    assert r.status_code == 422


def test_tts_rate_limit(monkeypatch, client):
    import app.config as cfg
    import app.rate_limit as rl
    monkeypatch.setattr(cfg.settings, "fish_mode", "server")
    monkeypatch.setattr(cfg.settings, "tts_per_min_per_ip", 1)
    monkeypatch.setattr(rl, "_buckets", {})
    monkeypatch.setattr(routes, "fish_synthesize", _via(_audio_transport()))
    assert client.post("/api/v1/tts",
                       json={"text": "hi"}).status_code == 200
    r = client.post("/api/v1/tts", json={"text": "hi"})
    assert r.status_code == 429
    assert r.json()["error"]["code"] == "RATE_LIMITED"


def test_tts_bad_format_rejected(monkeypatch, client):
    import app.config as cfg
    monkeypatch.setattr(cfg.settings, "fish_mode", "server")
    r = client.post("/api/v1/tts",
                    json={"text": "hi", "response_format": "exe"})
    assert r.status_code == 400
    assert r.json()["error"]["code"] == "TTS_BAD_REQUEST"
