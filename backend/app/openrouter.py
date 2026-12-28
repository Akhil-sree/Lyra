"""OpenRouter (OpenAI-compatible) provider client.

Single place that talks to the AI provider. Normalized ProviderError codes:
  AI_AUTH_FAILED | AI_RATE_LIMITED | AI_TIMEOUT |
  AI_BAD_REQUEST | AI_PROVIDER_UNAVAILABLE
Never logs keys or Authorization headers.
"""
import asyncio
import logging
import random

import httpx

log = logging.getLogger("lyra.provider")


class ProviderError(Exception):
    def __init__(self, code: str, message: str, http_status: int):
        super().__init__(message)
        self.code = code
        self.message = message
        self.http_status = http_status


def _parse_error(data: object) -> str:
    try:
        if isinstance(data, dict):
            err = data.get("error")
            if isinstance(err, dict) and err.get("message"):
                return str(err["message"])[:300]
            if isinstance(err, str):
                return err[:300]
    except Exception:
        pass
    return ""


def _classify(status: int, detail: str) -> ProviderError:
    if status in (401, 403):
        return ProviderError("AI_AUTH_FAILED",
                             "The API key was rejected by the provider.", 401)
    if status == 429:
        suffix = f" {detail}" if detail else ""
        return ProviderError("AI_RATE_LIMITED",
                             f"Provider rate limit hit.{suffix}".strip(), 429)
    if status == 400:
        return ProviderError("AI_BAD_REQUEST",
                             detail or "The provider rejected the request.", 400)
    suffix = f" {detail}" if detail else ""
    return ProviderError("AI_PROVIDER_UNAVAILABLE",
                         f"Provider error {status}.{suffix}".strip(), 502)


async def complete(
    *,
    messages: list[dict],
    model: str,
    api_key: str,
    url: str,
    timeout_s: float,
    temperature: float = 0.9,
    max_tokens: int = 256,
    transport: httpx.AsyncBaseTransport | None = None,  # test seam
    max_retries: int = 1,
    retry_base_s: float = 1.0,
    retry_max_s: float = 8.0,
    connect_timeout_s: float | None = None,
    read_timeout_s: float | None = None,
    write_timeout_s: float | None = None,
    pool_timeout_s: float | None = None,
) -> tuple[str, str]:
    """POST chat completion. Retries transient 429/5xx + transport errors.

    Backoff per retry: min(retry_base_s * 2**attempt, retry_max_s) + jitter.
    Never retries 400/401/403, timeouts, or malformed replies.
    Returns (reply, model)."""
    timeout = httpx.Timeout(
        timeout_s,
        connect=connect_timeout_s if connect_timeout_s is not None else timeout_s,
        read=read_timeout_s if read_timeout_s is not None else timeout_s,
        write=write_timeout_s if write_timeout_s is not None else timeout_s,
        pool=pool_timeout_s if pool_timeout_s is not None else timeout_s,
    )
    last: ProviderError | None = None
    attempts = 1 + max(0, max_retries)
    async with httpx.AsyncClient(transport=transport, timeout=timeout) as client:
        for attempt in range(attempts):
            try:
                res = await client.post(
                    url,
                    headers={"Content-Type": "application/json",
                             "Authorization": f"Bearer {api_key}"},
                    json={"model": model, "messages": messages,
                           "temperature": temperature, "max_tokens": max_tokens},
                )
            except httpx.TimeoutException:
                raise ProviderError("AI_TIMEOUT",
                                    "The provider request timed out.", 504)
            except httpx.HTTPError as e:
                log.warning("provider transport error attempt=%d err=%s",
                            attempt + 1, type(e).__name__)
                last = ProviderError("AI_PROVIDER_UNAVAILABLE",
                                     "Could not reach the AI provider.", 502)
                if attempt < attempts - 1:
                    await asyncio.sleep(_backoff(
                        attempt, retry_base_s, retry_max_s))
                    continue
                raise last

            if res.status_code == 429 or res.status_code >= 500:
                try:
                    detail = _parse_error(res.json())
                except Exception:
                    detail = ""
                last = _classify(res.status_code, detail)
                if attempt < attempts - 1:
                    await asyncio.sleep(_backoff(
                        attempt, retry_base_s, retry_max_s))
                    continue
                raise last
            if res.status_code >= 400:
                try:
                    detail = _parse_error(res.json())
                except Exception:
                    detail = ""
                raise _classify(res.status_code, detail)

            try:
                content = res.json()["choices"][0]["message"]["content"]
            except Exception:
                raise ProviderError("AI_PROVIDER_UNAVAILABLE",
                                    "Got a malformed response from the provider.", 502)
            if not content or not str(content).strip():
                return "Sorry, I didn't catch that. Could you say that again?", model
            return str(content).strip(), model
    raise last or ProviderError("AI_PROVIDER_UNAVAILABLE",
                                "Could not reach the AI provider.", 502)


def _backoff(attempt: int, base_s: float, max_s: float) -> float:
    """Exponential backoff with jitter: min(base * 2^attempt, max) + [0, 0.25s)."""
    return min(base_s * (2 ** attempt), max_s) + random.uniform(0, 0.25)
