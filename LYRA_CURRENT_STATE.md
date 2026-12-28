# Lyra — current state

Written after the Fish Speech + resilience work. The repo root `README.md` is
the canonical setup guide; this file records what is actually verified and
what still needs a human.

## Verified in this session

| Check | Command | Result |
| --- | --- | --- |
| Static analysis | `flutter analyze` | No issues |
| App tests | `flutter test` | 41 passed |
| Backend tests | `python -m pytest tests -q` | 23 passed |
| Release APK | `flutter build apk --release --dart-define=LYRA_BACKEND_URL=...` | Built, 48.3MB |
| Docker image | `docker build -t lyra-backend ./backend` | Built |
| Container start | `docker run` | Healthy |
| `GET /health`, `/api/v1/health`, `/api/v1/ready` | container | 200 |
| `GET /api/v1/tts/status` (FISH_MODE=server) | container | `available:true` |
| `POST /api/v1/tts` | container → speech service | 200 `audio/wav`, valid RIFF |
| `POST /api/v1/tts` with speech service down | container | 502 `TTS_UNAVAILABLE` |
| `POST /api/v1/chat/completions` reaching OpenRouter | container | Real HTTPS request observed in logs, 401 from provider (placeholder key) |

The last row matters: it proves the backend performs the outbound provider
request and normalizes the provider's rejection. A 200 needs a real key.

## Not verified (needs hardware or credentials)

- Real LLM reply end-to-end (needs a valid `OPENROUTER_API_KEY`).
- Fish Speech on real weights (needs a GPU host, ~12–24GB VRAM). The gateway,
  error handling, rate limiting and audio transport were verified against a
  local stand-in speech service, not fish-speech itself.
- Voice on a physical Android device: STT, playback, barge-in, history.
- VPN matrix A–F on a college network.
- Streaming. Intentionally not implemented; measure turn latency first.

## Architecture rules to preserve

1. `lib/` contains no provider URL, no Bearer token, no provider SDK. The phone
   only ever calls the Lyra backend. Verify with:
   `grep -rE "openrouter\.ai|Bearer |Authorization" lib/` → no matches.
2. The system prompt lives only in `backend/app/prompt.py`. Client-sent
   `system` messages are dropped server-side.
3. `FISH_MODE=disabled` must always keep chat working — the app falls back to
   `flutter_tts`. If a change breaks that path, it's a regression.
4. Env vars are the whole deploy interface. No secrets in code, images, or logs.

## Known limitations

- Rate limiting is per-instance and in-memory (fine for one replica).
- No user auth. The hook is in `backend/app/main.py`.
- Cross-call memory is not implemented; each call starts fresh.
- `temperature`/`max_tokens` are fixed at 0.9/256 on the client.
- TTS is non-streaming: the whole reply is synthesized before playback.
