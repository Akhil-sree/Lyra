# Lyra Backend — AI gateway (FastAPI)

Flutter talks here. This service talks to OpenRouter. Flutter never does.

```
Flutter --HTTPS--> Lyra Backend --HTTPS--> OpenRouter --> LLM
```

## Quick start (local dev)

```bash
cd backend
python -m venv .venv && .venv\Scripts\activate   # or: source .venv/bin/activate
pip install -r requirements.txt
copy .env.example .env                            # then edit: set OPENROUTER_MODEL (+ key for MODE B)
uvicorn app.main:app --reload --port 8000
```

Health: `GET http://localhost:8000/api/v1/health`
Docs (dev only): `http://localhost:8000/docs`

Point the app at it: Settings → Lyra Backend URL →
`http://10.0.2.2:8000` (Android emulator) or `http://<your-pc-lan-ip>:8000`
(physical device; same Wi-Fi; firewall must allow it).

## API

| Method | Route | Purpose |
|---|---|---|
| `GET` | `/health` | Root liveness for load balancers. Never calls providers. |
| `GET` | `/api/v1/health` | Liveness. Never calls the provider. |
| `GET` | `/api/v1/ready` | Config readiness (`has_server_key`, `has_default_model`). No network calls. |
| `GET` | `/api/v1/tts/status` | Whether Fish Speech is available. No inference. |
| `POST` | `/api/v1/chat/completions` | Chat. Validates → prepends server system prompt → provider → normalized reply. |
| `POST` | `/api/v1/tts` | Synthesize speech. Returns raw audio bytes, never stored. |
| `POST` | `/api/v1/learning/correction/parse` | Parse a tutor reply's correction suffix (`{reply}` → `{found, original, corrected, category, explanation, confidence}`). No LLM, no storage. |
| `POST` | `/api/v1/learning/vocab/review` | One deterministic SM-2-lite step (`{ease, repetitions, interval_days, grade 0-5}` → next schedule + status). No storage. |
| `POST` | `/api/v1/learning/analytics/summary` | Aggregate measured session stats (`{sessions: [{user_words, corrections, utterances}]}` → totals + `errors_per_100`, null when no words). |

Chat request:

```json
{
  "messages": [{"role": "user", "content": "Hello Lyra"}],
  "model": "optional-override (else server OPENROUTER_MODEL)",
  "user_api_key": "optional BYOK (else server OPENROUTER_API_KEY)",
  "temperature": 0.9,
  "max_tokens": 256
}
```

Success: `{reply, model, request_id}`. Errors: `{error: {code, message}, request_id}`
with codes `AI_AUTH_FAILED | AI_RATE_LIMITED | AI_TIMEOUT | AI_BAD_REQUEST |
AI_PROVIDER_UNAVAILABLE | RATE_LIMITED | BACKEND_UNAVAILABLE`.

Learning endpoints (`app/learning.py`, mirrored in the Flutter services
`grammar_correction.dart`, `vocabulary_store.dart`, `fluency_analytics.dart`)
are pure deterministic functions — parsing, SM-2-lite scheduling and metric
aggregation — shared by both clients so the rules match. No LLM calls, no
storage, no audio retention; rate-limited per IP like chat. Tested in
`tests/test_learning.py` with no key or network.

TTS request:

```json
{"text": "Hello from Lyra", "voice": "", "language": "en", "response_format": "wav"}
```

Success: audio bytes (`audio/wav|audio/mpeg|audio/ogg|audio/flac`).
Errors: `TTS_UNAVAILABLE` (503/502 — not configured or unreachable),
`TTS_BAD_REQUEST` (400 — bad format or text too long), `TTS_TIMEOUT` (504),
`RATE_LIMITED` (429).

## Fish Speech (primary TTS)

The backend is the only Fish Speech client (`app/fish.py`). The phone never
speaks to it directly.

```text
FISH_MODE=disabled | server | cloud
```

- `disabled` (default): `/tts/status` reports `available:false`; the app uses
  its `flutter_tts` fallback. Chat is unaffected.
- `server`: self-hosted [`fishaudio/fish-speech`](https://github.com/fishaudio/fish-speech)
  (S2) via `POST {FISH_SERVER_URL}/v1/tts`. Needs ~12–24 GB VRAM
  (`--bnb4` ≈ 12 GB); CPU-only is impractical. `FISH_REFERENCE_ID` picks a voice.
- `cloud`: Fish Audio cloud API at `FISH_CLOUD_URL`, `Authorization: Bearer
  {FISH_API_KEY}`. No GPU needed; billed per call.

Audio is returned as bytes and never persisted on the server. The app writes a
temp file, plays it, and deletes it in a `finally`.

Licence: fish-speech code Apache-2.0, model weights CC-BY-NC-SA-4.0 — verify
before commercial use.

Only `user`/`assistant` roles are forwarded (last 10); any client-sent
`system` message is dropped — the server prompt (`app/prompt.py`, the single
source of truth moved verbatim from Flutter) is authoritative.

## API key modes

- **MODE A — BYOK:** app sends `user_api_key` per request. Used once for that
  call, never logged, never persisted. Server needs no key of its own.
- **MODE B — server key:** `OPENROUTER_API_KEY` in env. App sends no key.
- If both: per-request BYOK wins. If neither: `401 AI_AUTH_FAILED`.

Security: keys travel only in memory; logs contain `request_id`, model,
latency, error codes — never keys or `Authorization` headers. Never commit
`.env` (gitignored). `.env.example` carries no secrets.

## Network / VPN model (read carefully)

Local dev (`Flutter → localhost:8000 → OpenRouter`) does **not** prove the
VPN story. The deployment that matters is production:

```
college Wi-Fi + VPN ON
  Flutter --HTTPS--> deployed backend (public URL)
  deployed backend --HTTPS--> OpenRouter
```

The provider request originates from the **backend host**, so the device's
VPN only needs to reach your backend. Deploy the backend where outbound
HTTPS to OpenRouter is reliable (Railway/Render/Fly/VPS — provider-agnostic,
all config is env vars). A backend on your own PC behind the same
college network/VPN proves nothing about OpenRouter reachability —
verify from the deployed host (`/ready` + a real chat call).

## Configuration

See `.env.example`. Notable: `OPENROUTER_BASE_URL` (any OpenAI-compatible
base), `OPENROUTER_TIMEOUT_S` (default 25; app waits 40),
`RATE_LIMIT_CHAT_PER_MIN` (per-IP, in-memory, per-instance),
`MAX_REQUEST_CHARS` (12000), `CORS_ORIGINS` (`*` allowed in dev only —
production startup **refuses** `*`; set explicit origins),
`ENV=production` (hides `/docs`).

## Auth (future)

No user auth in v1 by design. Add it as middleware in `app/main.py` (hook
marked) validating JWT/session before the router, then add a user id to
rate-limit keys and logs. The `/api/v1` contract won't change.

## Persistence (intentionally deferred)

No database. Chat history stays on-device (`lyra_chats/*.json`); sessions
are not server-tracked. When cloud history lands, add
`SessionRepository / ChatRepository / UserRepository` behind the routes —
the route layer already isolates provider + prompt logic for that.

## Streaming (intentionally deferred, interface-ready)

v1 is non-streaming end-to-end (matches the current voice loop:
listen → think → speak). To add it later: expose
`POST /api/v1/chat/completions/stream` (SSE) proxying the provider's
`stream=true` chunks, and switch `ConversationApi` to an SSE consumer —
`CallEngine`'s `send()` boundary doesn't change shape (`history → reply`),
so the state machine survives. Don't add streaming until measured turn
latency justifies the complexity.

## Rate limiting

In-memory per-IP sliding window on chat (`RATE_LIMIT_CHAT_PER_MIN/60s`) and on
TTS (`RATE_LIMIT_TTS_PER_MIN/60s`), both HTTP 429 `RATE_LIMITED`. The TTS limit
protects Fish Speech GPU/CPU. No Redis — single-instance gateway. With multiple
replicas the limit is per-instance (documented limitation, fine for v1).
`X-Forwarded-For` is ignored unless `TRUST_PROXY=true`. Set that only behind
your own proxy/LB; the last address, the one your proxy appended, is used.
Without it, every client behind a proxy shares one limit.

## Provider retries

`app/openrouter.py` retries **transient** failures only: 429, 5xx, and
transport errors. Never retried: 400, 401, 403, timeouts, malformed replies.
Backoff per retry is `min(BASE * 2^attempt, MAX) + jitter(0–0.25s)`
(~1s, ~2s, ~4s), capped by `OPENROUTER_RETRY_MAX_S`, attempt count by
`OPENROUTER_MAX_RETRIES`. Per-phase timeouts (`CONNECT`/`READ`/`WRITE`/`POOL`)
are configurable so a stalled TLS handshake fails fast instead of eating the
whole turn budget.

## Observability

Structured log lines carry `request_id` (accepted via `X-Request-ID` or
generated, echoed back in header + body). Trace any app error to backend
logs by that id. Logged: method/path/status/latency/model/turns/error
code. Never logged: keys, auth headers, full message content.

## Tests

```bash
python -m pytest tests -q   # mocked provider transport; no key/network needed
```

Covers health/ready/root health, validation, BYOK-vs-server key, prompt prepend
+ truncation, 401/429/timeout/503 normalization, provider retry (recovers on
503, never retries 400), backend chat + TTS rate limits, and the whole `/tts`
surface (disabled mode, server mode audio, cloud without key, oversize text,
bad format) against a mocked speech service. No real key or network needed.

## Docker

```bash
docker build -t lyra-backend ./backend
docker run -p 8000:8000 -e OPENROUTER_MODEL=... -e OPENROUTER_API_KEY=... lyra-backend
```

Image contains no secrets; health endpoint for probes; uvicorn handles
SIGTERM graceful shutdown. Compose/example deploy manifests are
deliberately omitted — env vars are the whole interface.

## Production deploy checklist

1. `docker build -t lyra-backend ./backend` (image builds and runs clean here).
2. Create service on Railway/Render/Fly/VPS with port `8000` (or `$PORT`), health
   check `GET /health` or `GET /api/v1/health`.
3. Set env: `ENV=production`, `OPENROUTER_MODEL`, `OPENROUTER_API_KEY` (MODE B)
   or leave empty for BYOK-only, `CORS_ORIGINS` (explicit; `*` is refused in prod),
   `RATE_LIMIT_CHAT_PER_MIN`, `OPENROUTER_TIMEOUT_S`. Keep in mind the app waits
   75 s: the provider budget is `timeout × (1 + retries) + backoff`, so if you
   raise `OPENROUTER_MAX_RETRIES` above 2, raise `OPENROUTER_TIMEOUT_S` or the
   client will give up first.
4. For Fish Speech: deploy `fish-speech` (GPU host) or set `FISH_MODE=cloud`
   with `FISH_API_KEY`, and confirm outbound access from this host.
5. Deploy → `GET /health` → `GET /api/v1/ready` (`has_server_key`/`has_default_model` true).
6. From the host: one real chat call (BYOK or server key) → `200 {reply,...}`.
   Never print the key.
7. Confirm TTS: `GET /api/v1/tts/status` → `available:true`, then one
   `POST /api/v1/tts` returning audio bytes.
8. Point Flutter Settings at `https://<production-domain>` (or build with
   `--dart-define=LYRA_BACKEND_URL=https://<production-domain>`).
9. Test VPN OFF, then VPN ON on college Wi-Fi (key test), then mobile data,
   then a 5-turn voice call with an interrupt.
10. Rollback: redeploy the previous image/tag (keep last-known-good tagged);
    rollback is env-preserving — only the image changes. Redeploy = push/build,
    confirm `/health`, re-run step 6.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| App: "Lyra server cannot be reached. Check your connection or VPN." | Wrong URL (emulator needs `10.0.2.2`, not `localhost`), backend down, firewall/VPN blocking phone→backend |
| `401 AI_AUTH_FAILED` | No BYOK sent and no server key, or key rejected by provider |
| `429 AI_RATE_LIMITED` | Provider quota; `RATE_LIMITED` (no AI_) = own backend limiter |
| `504 AI_TIMEOUT` | Provider slow; raise `OPENROUTER_TIMEOUT_S` |
| `502 AI_PROVIDER_UNAVAILABLE` | Provider 5xx after all retries, transport failure, or unparsable reply |
| `503 TTS_UNAVAILABLE` from `/api/v1/tts` | `FISH_MODE=disabled`, `FISH_MODE=cloud` without `FISH_API_KEY`, or Fish server unreachable — check `FISH_SERVER_URL` |
| `400 TTS_BAD_REQUEST` | Unsupported `response_format` (use wav/mp3/opus/flac) or text over `FISH_MAX_CHARS` |
| `/health` OK but chat 401 | Backend is up but has no usable key/model — check `GET /api/v1/ready` |
