"""Fish Speech TTS gateway client.

Lyra never bundles Fish Speech weights/torch: Fish runs externally either as
a self-hosted `fish-speech` API server (fishaudio/fish-speech S2,
`tools/api_server.py --listen 0.0.0.0:8080`) or as the Fish Audio cloud API.
This module is the single place that talks to it.

Pinned reference: fishaudio/fish-speech, S2-Pro generation
(server endpoints `POST /v1/tts`, `POST /v1/audio/speech` (OpenAI-compat),
`GET /v1/health` -> {"status": "ok"}; audio bytes out as wav/mp3/opus/flac).
Code Apache-2.0; model weights CC-BY-NC-SA-4.0 (see backend/README Fish section).

Normalized error codes: TTS_UNAVAILABLE | TTS_BAD_REQUEST | TTS_TIMEOUT.
Never logs keys or text content beyond length.
"""
import logging

import httpx

log = logging.getLogger("lyra.tts")


class FishError(Exception):
    def __init__(self, code: str, message: str, http_status: int):
        super().__init__(message)
        self.code = code
        self.message = message
        self.http_status = http_status


# Conservative allowlist; the Fish server accepts wav/flac/mp3/opus.
_FORMATS = {"wav": "audio/wav", "mp3": "audio/mpeg",
            "opus": "audio/ogg", "flac": "audio/flac"}


async def synthesize(
    *,
    text: str,
    mode: str,
    server_url: str,
    cloud_url: str,
    api_key: str,
    reference_id: str,
    voice: str,
    response_format: str,
    timeout_s: float,
    transport: httpx.AsyncBaseTransport | None = None,  # test seam
) -> tuple[bytes, str]:
    """Synthesize text. Returns (audio_bytes, content_type).

    Raises FishError. Mode 'disabled'/unknown -> TTS_UNAVAILABLE (503).
    """
    fmt = (response_format or "wav").lower()
    if fmt not in _FORMATS:
        raise FishError("TTS_BAD_REQUEST",
                        f"Unsupported format '{response_format}'. Use wav/mp3/opus/flac.", 400)
    clean = text.strip()
    if not clean:
        raise FishError("TTS_BAD_REQUEST", "Text is required.", 400)

    if mode == "server":
        url = f"{server_url}/v1/tts"
        payload: dict = {"text": clean, "format": fmt}
        ref = (voice or reference_id).strip()
        if ref:
            payload["reference_id"] = ref
        headers = {"Content-Type": "application/json"}
    elif mode == "cloud":
        if not api_key:
            raise FishError("TTS_UNAVAILABLE",
                            "Fish Speech cloud key is not configured.", 503)
        url = cloud_url
        payload = {"text": clean, "format": fmt}
        ref = (voice or reference_id).strip()
        if ref:
            payload["reference_id"] = ref
        headers = {"Content-Type": "application/json",
                   "Authorization": f"Bearer {api_key}"}
    else:
        raise FishError("TTS_UNAVAILABLE",
                        "Fish Speech is not enabled on this server.", 503)

    try:
        async with httpx.AsyncClient(timeout=timeout_s,
                                     transport=transport) as client:
            res = await client.post(url, headers=headers, json=payload)
    except httpx.TimeoutException:
        raise FishError("TTS_TIMEOUT",
                        "Fish Speech request timed out.", 504)
    except httpx.HTTPError as e:
        log.warning("fish transport error err=%s", type(e).__name__)
        raise FishError("TTS_UNAVAILABLE",
                        "Could not reach the speech service.", 502)
    if res.status_code >= 400:
        if res.status_code == 400:
            raise FishError("TTS_BAD_REQUEST",
                            "The speech service rejected the request.", 400)
        if res.status_code in (401, 403):
            raise FishError("TTS_UNAVAILABLE",
                            "Speech service authentication failed.", 502)
        raise FishError("TTS_UNAVAILABLE",
                        f"Speech service error {res.status_code}.", 502)
    data = res.content
    if not data:
        raise FishError("TTS_UNAVAILABLE",
                        "Speech service returned no audio.", 502)
    ctype = res.headers.get("content-type", "") or _FORMATS[fmt]
    # ponytail: trust explicit audio content-type, else map from requested format
    if "audio" not in ctype and "octet-stream" not in ctype:
        ctype = _FORMATS[fmt]
    return bytes(data), ctype
