"""Lyra backend settings. Plain os.environ — no extra deps on purpose."""
import os


def _get(name: str, default: str = "") -> str:
    return os.environ.get(name, default).strip()


def _get_int(name: str, default: int) -> int:
    try:
        return int(os.environ.get(name, str(default)).strip())
    except ValueError:
        return default


def _get_float(name: str, default: float) -> float:
    try:
        return float(os.environ.get(name, str(default)).strip())
    except ValueError:
        return default


class Settings:
    # openrouter.ai compatible; override for other OpenAI-style providers
    openrouter_base_url: str = _get(
        "OPENROUTER_BASE_URL", "https://openrouter.ai/api/v1"
    ).rstrip("/")
    # MODE B: server-managed key. Empty = BYOK-only server (MODE A).
    openrouter_api_key: str = _get("OPENROUTER_API_KEY")
    # Default model when Flutter doesn't send one.
    openrouter_model: str = _get("OPENROUTER_MODEL")
    openrouter_timeout_s: float = _get_float("OPENROUTER_TIMEOUT_S", 25.0)
    # Granular httpx timeouts (seconds). Each defaults to the single-shot
    # OPENROUTER_TIMEOUT_S above so existing deploys behave identically.
    openrouter_connect_timeout_s: float = _get_float(
        "OPENROUTER_CONNECT_TIMEOUT_S", 10.0)
    openrouter_read_timeout_s: float = _get_float(
        "OPENROUTER_READ_TIMEOUT_S", _get_float("OPENROUTER_TIMEOUT_S", 25.0))
    openrouter_write_timeout_s: float = _get_float(
        "OPENROUTER_WRITE_TIMEOUT_S", 10.0)
    openrouter_pool_timeout_s: float = _get_float(
        "OPENROUTER_POOL_TIMEOUT_S", 10.0)
    # Retry: transient failures only (429/5xx + transport errors).
    # Total attempts = 1 + retries. Backoff: base * 2^attempt + jitter.
    openrouter_max_retries: int = _get_int("OPENROUTER_MAX_RETRIES", 2)
    openrouter_retry_base_s: float = _get_float("OPENROUTER_RETRY_BASE_S", 1.0)
    openrouter_retry_max_s: float = _get_float("OPENROUTER_RETRY_MAX_S", 8.0)

    # Conversation window: last N turns forwarded per request.
    chat_max_turns: int = _get_int("CHAT_MAX_TURNS", 10)

    @property
    def openrouter_url(self) -> str:
        return f"{self.openrouter_base_url}/chat/completions"

    # Server behaviour
    env: str = _get("ENV", "development")
    log_level: str = _get("LOG_LEVEL", "info").upper()
    chat_per_min_per_ip: int = _get_int("RATE_LIMIT_CHAT_PER_MIN", 30)
    # True only behind your own proxy/LB: it makes rate limits use the address
    # that proxy appended to X-Forwarded-For. Otherwise the header is ignored,
    # because any client can send a fake one.
    trust_proxy: bool = _get("TRUST_PROXY", "false").lower() in (
        "1", "true", "yes")
    max_request_chars: int = _get_int("MAX_REQUEST_CHARS", 12000)

    # Comma-separated origins, e.g. "https://app.example.com".
    # "*" allowed for local dev only; refused in production (see main.py).
    cors_origins: str = _get("CORS_ORIGINS", "*")

    # Fish Speech TTS (backend-mediated; Flutter never runs Fish locally).
    # mode: disabled | server (self-hosted fish-speech api_server.py)
    #     | cloud (Fish Audio cloud API, needs FISH_API_KEY).
    fish_mode: str = _get("FISH_MODE", "disabled").lower()
    fish_server_url: str = _get(
        "FISH_SERVER_URL", "http://127.0.0.1:8080").rstrip("/")
    fish_api_key: str = _get("FISH_API_KEY")
    # Cloud endpoint (OpenAI-compatible speech also accepted via server mode
    # at {FISH_SERVER_URL}/v1/audio/speech). Overridable for self-host compat.
    fish_cloud_url: str = _get(
        "FISH_CLOUD_URL", "https://api.fish.audio/v1/tts").rstrip("/")
    fish_reference_id: str = _get("FISH_REFERENCE_ID")
    fish_timeout_s: float = _get_float("FISH_TIMEOUT_S", 30.0)
    fish_max_chars: int = _get_int("FISH_MAX_CHARS", 2000)
    tts_per_min_per_ip: int = _get_int("RATE_LIMIT_TTS_PER_MIN", 20)


settings = Settings()
