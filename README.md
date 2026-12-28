# Lyra — AI voice English tutor

A Flutter voice-call app for English practice. You talk to Lyra; it listens,
replies with an LLM answer, and speaks it back in a natural voice.

```text
USER SPEAKS
  ↓ speech_to_text (OS recognizer, en_US, partial results, 5s silence pause)
  ↓ CallEngine: exactly one LLM request per finalized turn
  ↓ HTTPS, straight from the phone
OPENROUTER → LLM
  ↓ choices[0].message.content
  ↓ HTTPS, straight from the phone
FISH SPEECH → wav bytes → speaker
  ↓ (user taps interrupt / speaks again)
playback stops, in-flight request cancelled, mic reopens, new turn
```

The app is a **standalone internet client**. It calls OpenRouter and Fish
Speech directly: no Lyra server, no PC, no LAN, no `10.0.2.2`, no VPN. The
FastAPI service in `backend/` is kept for optional server-side deployments, but
nothing in `lib/` uses it.

## Current status

| Area | State |
| --- | --- |
| Direct OpenRouter path from the phone | working; request contract verified against the live API |
| Voice loop (STT → LLM → TTS → auto-listen) | working |
| Barge-in, cancellation, stale-reply rejection | working, covered by tests |
| Fish Speech TTS | wired end-to-end; **needs a Fish endpoint + key** |
| Fallback TTS (`flutter_tts`) | working, automatic |
| `adb install -r` upgrade over 1.0.0 | verified (history + stored key preserved) |
| Voice E2E on a physical device | **not run** — needs a human with a microphone |

## Requirements

- Flutter 3.38.3 / Dart 3.10.1 (stable)
- Android device or emulator with a microphone and internet access
- Your own OpenRouter API key
- For high-quality voice: a Fish Speech endpoint (cloud key, or a GPU host)
- Python 3.11 — only if you want to run the optional `backend/`

## Setup — app

```bash
flutter pub get
flutter run                     # dev
flutter build apk --release     # output: build/app/outputs/flutter-apk/app-release.apk
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

In the app: **Settings → OpenRouter API Key** → paste your `sk-or-v1-…` key.
It is stored in Android secure storage and sent to OpenRouter, and only to
OpenRouter, per request. **Model** is optional — a fast default is used when it
is empty. Nothing else is required: no server URL, no LAN IP, no PC.

Learning: **Settings → Learning** sets correction style (gentle/balanced/
detailed), estimated CEFR level, goals and daily minutes. The
**Learn · Practice · Review** link under the status line opens the learning
hub: today's mission, due-word review with grading, 10 roleplay scenarios,
interview coach, story mode, pronunciation drills, offline lessons, measured
progress and learning-data deletion. Each finished call folds its corrections
and vocabulary into your profile automatically; raw audio is never stored.

Optional build-time overrides. No secrets here — keys are never compiled in:

```bash
flutter build apk --release \
  --dart-define=LYRA_OPENROUTER_BASE_URL=https://openrouter.ai/api/v1 \
  --dart-define=LYRA_MODEL=openai/gpt-4o-mini \
  --dart-define=LYRA_FISH_CLOUD_URL=https://api.fish.audio \
  --dart-define=LYRA_FISH_SERVER_URL=https://your-fish-host
```

`adb install -r` keeps history, settings and the stored OpenRouter key. The
package id is `com.example.lyra`; bumping `version:` in `pubspec.yaml` is all
an in-place update needs.

## Setup — Fish Speech (primary voice)

Fish Speech S2 needs roughly 12–24 GB VRAM (`--bnb4` ~12 GB), so it runs on a
GPU host, not on Android and not on a phone. The app calls a real
internet-reachable Fish Speech endpoint over HTTPS.

**Cloud** (no GPU, billed per call): set **Fish Speech API key** in Settings.
The base defaults to `https://api.fish.audio`.

**Self-hosted**: set **Fish Speech server URL** to its public `https://…`
address (plus a key if it needs one).

```bash
git clone https://github.com/fishaudio/fish-speech && cd fish-speech
pip install -e .
hf download fishaudio/s2-pro --local-dir checkpoints/s2-pro

python tools/api_server.py \
  --llama-checkpoint-path checkpoints/s2-pro \
  --decoder-checkpoint-path checkpoints/s2-pro/codec.pth \
  --listen 0.0.0.0:8080
```

The app calls `POST {base}/v1/tts` with `{text, format: "wav", reference_id?}`
and `Authorization: Bearer <fish key>` when a key is set; audio comes back as
wav bytes, is played, and the temp file is deleted. Verify a host directly with:

```bash
curl http://<fish-host>:8080/v1/health          # {"status":"ok"}
```

Code Apache-2.0; model weights CC-BY-NC-SA-4.0 — check that licence before
commercial use.

### Voice priority

```text
PRIMARY_TTS  = fish_speech   (remote Fish Speech API, high quality)
FALLBACK_TTS = flutter_tts   (on-device OS engine)
```

Without Fish configured, or when Fish fails, the app falls back to
`flutter_tts` inside the same turn and says *"Fish voice unavailable. Using
phone voice instead."* The call never breaks.

## Architecture

```text
USER SPEAKS
  ↓ speech_to_text (OS recognizer, en_US, partial results, 5s silence pause)
  ↓ CallEngine: exactly one LLM request per finalized turn
  ↓ POST https://openrouter.ai/api/v1/chat/completions
    Authorization: Bearer <user key from secure storage>
    {model, messages: [Lyra SYSTEM_PROMPT, ...last 10 turns], temperature, max_tokens}
OPENROUTER → LLM
  ↓ choices[0].message.content
  ↓ append to conversation state
  ↓ POST https://api.fish.audio/v1/tts   (or a self-hosted https://host/v1/tts)
  ↓ wav bytes (never stored; deleted after playback)
FISH SPEECH
  ↓
USER HEARS RESPONSE
  ↓ (user taps interrupt / speaks again)
playback stops, in-flight request cancelled, mic reopens, new turn
```

### Component map

| Concern | File |
| --- | --- |
| Call state machine, turn ids, cancellation | `lib/services/call_engine.dart` |
| Learner profile, memory, deterministic planner | `lib/services/learning_profile.dart` |
| Correction parsing, feedback styles, rewriter | `lib/services/grammar_correction.dart` |
| Vocabulary memory + SM-2-lite scheduling | `lib/services/vocabulary_store.dart` |
| Measured-only fluency metrics | `lib/services/fluency_analytics.dart` |
| Limited pronunciation drills (honestly labelled) | `lib/services/pronunciation_practice.dart` |
| Roleplay, interview, stories, missions, offline | `lib/services/practice_library.dart` |
| Learning hub screen (mission/review/practice) | `lib/screens/learning_screen.dart` |
| OpenRouter client, retry/backoff, cancel token | `lib/services/openrouter_service.dart` |
| Error categories + cooperative cancellation | `lib/services/lyra_error.dart` |
| Tutor system prompt (client source of truth) | `lib/services/lyra_prompt.dart` |
| Connectivity label (Internet / OpenRouter) | `lib/services/network_status_service.dart` |
| TTS abstraction, Fish (primary) / Android (fallback) | `lib/services/tts_service.dart` |
| Speech-to-text seam | `lib/services/speech_port.dart` |
| Text sanitizing for speech | `lib/services/tts_sanitize.dart` |
| Local chat history (atomic writes) | `lib/services/chat_history_store.dart` |
| API key / model / Fish / voice / rate settings | `lib/services/settings_store.dart` |
| Build-time endpoints and default model | `lib/config.dart` |
| Optional server gateway (not used by the app) | `backend/app/routes.py` |

### Retries and errors

Only transient failures are retried — 408, 429, 5xx and transport errors —
with bounded exponential backoff plus jitter (2 retries, 1s base, 8s cap).
400/401/403/404/422 are terminal and shown immediately.

| Internal code | Shown to the user |
| --- | --- |
| `NO_INTERNET` | Internet connection unavailable. Check Wi-Fi or mobile data. |
| `OPENROUTER_AUTH` | OpenRouter API key is invalid. Check it in Settings. |
| `OPENROUTER_RATE_LIMIT` | OpenRouter rate limit reached. Wait a moment and retry. |
| `OPENROUTER_TIMEOUT` | OpenRouter took too long to answer. Try again. |
| `OPENROUTER_UNAVAILABLE` | OpenRouter is temporarily unavailable. |
| `OPENROUTER_BAD_REQUEST` | Selected model is unavailable / request rejected. |
| `FISH_AUTH` / `FISH_TIMEOUT` / `FISH_UNAVAILABLE` / `FISH_BAD_AUDIO` | Fish voice unavailable. Using phone voice instead. |

Logs (`name=lyra.ai`, `name=lyra.tts`) record provider, model, HTTP status,
duration, retry count and fallback reason. They never contain the API key, the
Authorization header, or the Fish secret.

## Network architecture

```text
phone (any network)  --HTTPS--> OpenRouter        # chat completions
                     --HTTPS--> Fish Speech        # POST {base}/v1/tts
```

Nothing local is involved: no Lyra server, no PC, no LAN, no `10.0.2.2`, no
Tailscale, no VPN. The status line under the ring reports what the app can
actually observe:

| Label | Meaning |
| --- | --- |
| `Connected to OpenRouter` | The phone reached `openrouter.ai`. |
| `OpenRouter is busy — try again shortly` | Reachable, provider returned 5xx. |
| `Internet connection unavailable` | No DNS/TCP path from this device. |
| `Add your OpenRouter API key in Settings` | No key stored yet. |

Errors in a call use the same vocabulary — never "Lyra server unreachable".

## Optional backend

`backend/` is a FastAPI gateway with its own prompt copy, provider client and
Fish client. It is **not** used by the Android app and is not required for it.
It remains useful for a server-side deployment that proxies or caches provider
traffic.

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate
pip install -r requirements.txt
copy .env.example .env          # mac/Linux: cp .env.example .env
uvicorn app.main:app --port 8000
```

```bash
docker build -t lyra-backend ./backend
```

See `backend/README.md` for its env vars and API.

## Testing

```bash
flutter analyze          # expect: no issues
flutter test             # app-side tests
cd backend && python -m pytest tests -q   # optional backend
```

App tests cover the OpenRouter client (request shape, system prompt, turn
window, retry on 408/429/5xx, no retry on 400/401/404, timeout, malformed body,
transport failure, cancellation, profile fallback, no key in the body), the TTS
abstraction (Fish success/timeout/unavailable/401/bad-audio/interrupted,
temp-file cleanup, Android fallback contract), the call engine (one request per
turn, barge-in, stale-reply rejection, voice fallback, recognizer dropout, end
call), history (load, save, malformed-file quarantine, atomic write, limit)
and the learning layer (`test/learning_test.dart`: correction parsing /
classification / style gating / offline rules, planner priority / streak /
promotion bounds, SRS grading / due dates / dedup, measured-only analytics
with null-not-fabricated missing data, pronunciation estimates labelling,
mission budgets, deterministic stories, repeat-without-request /
simpler-with-clean-history / session-prompt voice commands).

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| "Internet connection unavailable." | No working network route from the phone. |
| "OpenRouter API key is invalid." | Missing/blank key, or a revoked one — fix it in Settings. |
| "OpenRouter rate limit reached." | Provider quota; wait a moment and retry. |
| "Selected model is unavailable." | The Model field names a model your key cannot use. |
| "Fish voice unavailable. Using phone voice instead." | Fish unreachable/auth/timeout; the call continued on `flutter_tts`. |
| Voice is robotic / slow | That is `flutter_tts`, not Fish Speech — no Fish URL/key is set. |
| Fish server OOMs | S2 needs ~24 GB VRAM (`--bnb4` ~12 GB), or use the Fish cloud. |
| Nothing is spoken after a reply | Both Fish and `flutter_tts` failed; the error banner explains which. |

Permissions are declared in `android/app/src/main/AndroidManifest.xml`
(`INTERNET`, `RECORD_AUDIO`, `BLUETOOTH`, `BLUETOOTH_CONNECT`) and iOS usage
strings in `ios/Runner/Info.plist`.