"""Versioned API routes. Only what v1 needs: health, readiness, chat."""
import logging
import time

from fastapi import APIRouter, Request
from fastapi.responses import JSONResponse

from .config import settings
from .fish import FishError, synthesize as fish_synthesize
from .learning import (parse_correction_suffix, sm2_review,
                       summarize_sessions)
from .openrouter import ProviderError, complete
from .prompt import MAX_TURNS, SYSTEM_PROMPT
from .rate_limit import allowed
from .schemas import (AnalyticsRequest, AnalyticsResponse, ChatRequest,
                      ChatResponse, CorrectionParseRequest,
                      CorrectionParseResponse, ErrorDetail, ErrorResponse,
                      TtsRequest, TtsStatusResponse, VocabReviewRequest,
                      VocabReviewResponse)

log = logging.getLogger("lyra.api")
router = APIRouter(prefix="/api/v1")


def _err(request_id: str, code: str, message: str, status: int) -> JSONResponse:
    return JSONResponse(
        status_code=status,
        content=ErrorResponse(
            error=ErrorDetail(code=code, message=message),
            request_id=request_id,
        ).model_dump(),
    )


def _client_ip(request: Request) -> str:
    # The last entry is the one our own proxy added; earlier ones are whatever
    # the client claimed.
    if settings.trust_proxy:
        fwd = request.headers.get("x-forwarded-for", "")
        last = fwd.split(",")[-1].strip()
        if last:
            return last
    return request.client.host if request.client else "unknown"


@router.get("/health")
async def health(request: Request) -> dict:
    """Liveness only — never calls the provider."""
    return {"status": "ok", "service": "lyra-backend",
            "request_id": request.state.request_id}


@router.get("/ready")
async def ready(request: Request) -> JSONResponse:
    """Config readiness without network calls."""
    body = {"status": "ok", "service": "lyra-backend",
            "has_server_key": bool(settings.openrouter_api_key),
            "has_default_model": bool(settings.openrouter_model),
            "provider_url": settings.openrouter_base_url,
            "request_id": request.state.request_id}
    return JSONResponse(status_code=200, content=body)


@router.post("/chat/completions", response_model=ChatResponse)
async def chat_completions(body: ChatRequest, request: Request):
    rid: str = request.state.request_id
    started = time.perf_counter()

    if not allowed(f"chat:{_client_ip(request)}",
                   settings.chat_per_min_per_ip):
        log.info("rid=%s rate_limited", rid)
        return _err(rid, "RATE_LIMITED",
                    "Too many requests. Please wait a moment and try again.", 429)

    total_chars = sum(len(m.content) for m in body.messages)
    if total_chars > settings.max_request_chars:
        return _err(rid, "AI_BAD_REQUEST",
                    "Conversation context is too large. Start a new call.", 400)

    # Drop client-sent system messages (untrusted); server prompt is authoritative.
    turns = [{"role": m.role, "content": m.content}
             for m in body.messages if m.role in ("user", "assistant")]
    if not any(m["role"] == "user" for m in turns):
        return _err(rid, "AI_BAD_REQUEST",
                    "At least one user message is required.", 400)
    turns = turns[-settings.chat_max_turns:] if settings.chat_max_turns > 0 else turns[-MAX_TURNS:]

    model = (body.model or "").strip() or settings.openrouter_model
    if not model:
        return _err(rid, "AI_BAD_REQUEST",
                    "No model configured. Set one in the app or on the server.", 400)

    # MODE A (BYOK per-request key) wins; MODE B falls back to server key.
    # The key lives in this local only — never logged, never stored.
    api_key = (body.user_api_key or "").strip() or settings.openrouter_api_key
    if not api_key:
        return _err(rid, "AI_AUTH_FAILED",
                    "No API key available. Add your key in the app or configure the server.", 401)

    messages = [{"role": "system", "content": SYSTEM_PROMPT}, *turns]
    try:
        reply, used_model = await complete(
            messages=messages, model=model, api_key=api_key,
            url=settings.openrouter_url, timeout_s=settings.openrouter_timeout_s,
            temperature=body.temperature, max_tokens=body.max_tokens,
            max_retries=settings.openrouter_max_retries,
            retry_base_s=settings.openrouter_retry_base_s,
            retry_max_s=settings.openrouter_retry_max_s,
            connect_timeout_s=settings.openrouter_connect_timeout_s,
            read_timeout_s=settings.openrouter_read_timeout_s,
            write_timeout_s=settings.openrouter_write_timeout_s,
            pool_timeout_s=settings.openrouter_pool_timeout_s)
    except ProviderError as e:
        log.info("rid=%s provider_error code=%s status=%d",
                 rid, e.code, e.http_status)
        return _err(rid, e.code, e.message, e.http_status)

    ms = int((time.perf_counter() - started) * 1000)
    log.info("rid=%s chat ok model=%s latency_ms=%d turns=%d",
             rid, used_model, ms, len(turns))
    return ChatResponse(reply=reply, model=used_model, request_id=rid)


@router.get("/tts/status", response_model=TtsStatusResponse)
async def tts_status(request: Request):
    """TTS engine status. No inference, no network calls."""
    mode = settings.fish_mode
    available = mode in ("server", "cloud")
    if mode == "cloud" and not settings.fish_api_key:
        available = False
    return TtsStatusResponse(mode=mode if mode else "disabled",
                             available=available,
                             formats=["wav", "mp3", "opus", "flac"],
                             request_id=request.state.request_id)


@router.post("/tts")
async def tts(body: TtsRequest, request: Request):
    """Synthesize text via Fish Speech. Returns raw audio bytes.

    Rate-limited per IP; text capped by FISH_MAX_CHARS. No audio is stored.
    """
    from fastapi.responses import Response

    rid: str = request.state.request_id
    started = time.perf_counter()

    if not allowed(f"tts:{_client_ip(request)}",
                   settings.tts_per_min_per_ip):
        log.info("rid=%s tts rate_limited", rid)
        return _err(rid, "RATE_LIMITED",
                    "Too many speech requests. Wait a moment and try again.", 429)
    if len(body.text.strip()) > settings.fish_max_chars:
        return _err(rid, "TTS_BAD_REQUEST",
                    f"Text too long (max {settings.fish_max_chars} chars).", 400)

    try:
        audio, content_type = await fish_synthesize(
            text=body.text, mode=settings.fish_mode,
            server_url=settings.fish_server_url,
            cloud_url=settings.fish_cloud_url,
            api_key=settings.fish_api_key,
            reference_id=settings.fish_reference_id,
            voice=(body.voice or "").strip(),
            response_format=(body.response_format or "wav").strip(),
            timeout_s=settings.fish_timeout_s)
    except FishError as e:
        status = e.http_status if e.code != "TTS_TIMEOUT" else 504
        log.info("rid=%s tts_error code=%s status=%d", rid, e.code, status)
        return _err(rid, e.code, e.message, status)

    ms = int((time.perf_counter() - started) * 1000)
    log.info("rid=%s tts ok bytes=%d latency_ms=%d", rid, len(audio), ms)
    return Response(content=audio, media_type=content_type,
                    headers={"X-Request-ID": rid})


def _learning_allowed(request: Request) -> bool:
    return allowed(f"learning:{_client_ip(request)}",
                   settings.chat_per_min_per_ip)


@router.post("/learning/correction/parse",
             response_model=CorrectionParseResponse)
async def learning_parse_correction(body: CorrectionParseRequest,
                                    request: Request):
    """Validate + parse a tutor reply's correction suffix. No LLM, no storage."""
    if not _learning_allowed(request):
        return _err(request.state.request_id, "RATE_LIMITED",
                    "Too many requests. Please wait a moment and try again.", 429)
    found = parse_correction_suffix(body.reply)
    if not found:
        return CorrectionParseResponse(found=False)
    return CorrectionParseResponse(found=True, **found)


@router.post("/learning/vocab/review", response_model=VocabReviewResponse)
async def learning_vocab_review(body: VocabReviewRequest, request: Request):
    """One deterministic SM-2-lite scheduling step. No storage server-side."""
    if not _learning_allowed(request):
        return _err(request.state.request_id, "RATE_LIMITED",
                    "Too many requests. Please wait a moment and try again.", 429)
    return VocabReviewResponse(**sm2_review(
        body.ease, body.repetitions, body.interval_days, body.grade))


@router.post("/learning/analytics/summary", response_model=AnalyticsResponse)
async def learning_analytics(body: AnalyticsRequest, request: Request):
    """Aggregate measured session stats. Missing data -> null, never faked."""
    if not _learning_allowed(request):
        return _err(request.state.request_id, "RATE_LIMITED",
                    "Too many requests. Please wait a moment and try again.", 429)
    return AnalyticsResponse(**summarize_sessions(
        [s.model_dump() for s in body.sessions]))
