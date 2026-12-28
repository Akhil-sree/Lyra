"""Lyra backend — FastAPI AI gateway. App factory + middleware + CORS."""
import logging
import time
import uuid

from fastapi import FastAPI, Request
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from .config import settings
from .routes import router

log = logging.getLogger("lyra")


def _cors_origins() -> list[str]:
    raw = [o.strip() for o in settings.cors_origins.split(",") if o.strip()]
    if settings.env == "production" and raw == ["*"]:
        raise RuntimeError(
            "CORS_ORIGINS='*' is refused in production. "
            "Set explicit origins, e.g. CORS_ORIGINS=https://app.example.com")
    return raw


def create_app() -> FastAPI:
    logging.basicConfig(level=settings.log_level,
                        format="%(asctime)s %(name)s %(levelname)s %(message)s")
    app = FastAPI(title="lyra-backend", version="1.0.0",
                  docs_url="/docs" if settings.env != "production" else None,
                  redoc_url=None)

    app.add_middleware(
        CORSMiddleware,
        allow_origins=_cors_origins(),
        allow_methods=["GET", "POST"],
        allow_headers=["Content-Type", "X-Request-ID"],
        max_age=600,
    )

    @app.middleware("http")
    async def request_id_middleware(request: Request, call_next):
        rid = request.headers.get("x-request-id") or uuid.uuid4().hex[:12]
        request.state.request_id = rid
        # 256 KiB cap: chat/tts payloads are small by schema; reject junk early.
        if request.method == "POST":
            length = request.headers.get("content-length")
            try:
                if length is not None and int(length) > 256 * 1024:
                    return JSONResponse(status_code=413, content={
                        "error": {"code": "AI_BAD_REQUEST",
                                  "message": "Request body too large."},
                        "request_id": rid})
            except ValueError:
                pass
        started = time.perf_counter()
        try:
            response = await call_next(request)
        except Exception:
            log.exception("rid=%s unhandled error %s %s",
                          rid, request.method, request.url.path)
            return JSONResponse(status_code=500, content={
                "error": {"code": "BACKEND_UNAVAILABLE",
                          "message": "Something went wrong. Please try again."},
                "request_id": rid})
        ms = int((time.perf_counter() - started) * 1000)
        response.headers["X-Request-ID"] = rid
        log.info("rid=%s %s %s -> %d latency_ms=%d",
                 rid, request.method, request.url.path,
                 response.status_code, ms)
        return response

    # Auth hook point: add JWT/session middleware here (see README §Auth).
    # app.middleware("http")(auth_middleware)

    @app.get("/health")
    async def root_health(request: Request) -> dict:
        """Root liveness for load balancers/probes. Never calls providers."""
        rid = getattr(request.state, "request_id", None) or "none"
        return {"status": "ok", "service": "lyra-backend", "request_id": rid}

    app.include_router(router)
    return app


app = create_app()
