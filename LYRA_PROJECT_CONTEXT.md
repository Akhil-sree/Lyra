# LYRA_PROJECT_CONTEXT.md
> **SUPERSEDED — HISTORICAL ONLY.** Sections 1–32 describe the pre-backend app
> (direct device→provider) and an on-device Kokoro TTS; both no longer exist.
> The current architecture is Flutter → FastAPI backend → OpenRouter + Fish
> Speech. Read `README.md` (canonical), then `LYRA_CURRENT_STATE.md`
> (what is verified). `CURRENT_ARCHITECTURE_AUDIT.md` and
> `LYRA_PRODUCTION_VERIFICATION.md` were removed as stale. §33–34 are kept
> below for history only; where they disagree with the README, the README wins.
>
> Documentation for another AI coding assistant. Source of truth = actual repo at `D:\lyra` as of 2026-09-15. Read-only audit; no code was modified to produce this doc. Covers Flutter app only — there is **no backend**.

---

## 1. What Lyra is (confirmed from code)

**Lyra — Standalone AI English conversation companion** (`pubspec.yaml:2` — `description: Standalone AI English conversation companion`).

- Target user: English learner (Indian college context implied by code comments about VPN/college Wi-Fi in task, but code itself is generic) who wants a phone-call-style voice friend + tutor.
- Primary use case: tap **start call** → talk by voice → Lyra replies by voice + on-screen transcript, looping until **end call**. Conversation is saved to history.
- Secondary use cases (all prompt-based, not dedicated UI): vocabulary/grammar teaching, professional communication coaching, general tech Q&A, casual chat (see `LyraPrompt.system` in `lib/services/conversation_api.dart:109-178`).
- Form factor: Flutter mobile app (Android configured; iOS scaffold exists). Single-home-screen app with drawer + settings + history detail. Chalkboard aesthetic (Caveat font, dark gradient `#1F1F1F → #0D0D0D`).

## 2. Important project structure (actual)

```
D:\lyra/
  lib/main.dart                      # entry: Provider(ThemeNotifier) -> LyraApp -> CallScreen
  lib/theme.dart                     # Palette, ThemeNotifier (ChangeNotifier), LyraTheme light/dark
  lib/screens/call_screen.dart       # HOME / main experience (609 lines). Chalk UI, timer, ring, msg overlay, start/end buttons, drawer
  lib/screens/settings_screen.dart   # multi-API-config editor (baseUrl/key/model), active-tab switching, long-press delete
  lib/screens/chat_history_screen.dart # drawer content: list of saved conversations, swipe-delete, relative dates
  lib/screens/chat_detail_screen.dart  # read-only transcript view (user right/teal, Lyra left/lilac)
  lib/services/call_engine.dart      # voice-call state machine + STT/TTS/LLM orchestration (ChangeNotifier)
  lib/services/conversation_api.dart # OpenAI-compatible POST client + LyraPrompt.system + ApiException
  lib/services/settings_store.dart   # ApiConfig model + flutter_secure_storage persistence (multi-config + legacy migration)
  lib/services/kokoro_tts_service.dart # on-device Kokoro-82M TTS via sherpa_onnx + just_audio, model download/extract
  lib/services/chat_history_store.dart # file-based history: <appDocs>/lyra_chats/<epochMs>.json
  lib/widgets/lyra_avatar.dart       # DEAD — animated avatar, never imported
  lib/widgets/glass.dart             # GlassBackground + GlassIconButton USED in settings; GlassPanel/GlassCircle effectively unused
  lib/widgets/sketch_painter.dart    # CrossHatchPainter, used by GlassCircle only
  call-screen.html                   # STANDALONE mock prototype (734 lines, pure HTML/CSS/JS). NOT used by Flutter. Simulated dialer/contacts/callLog in localStorage
  pubspec.yaml                       # deps: speech_to_text, flutter_tts, http, flutter_secure_storage, provider, sherpa_onnx, just_audio, path_provider, archive, google_fonts
  android/app/src/main/AndroidManifest.xml # INTERNET, RECORD_AUDIO, BLUETOOTH, BLUETOOTH_CONNECT + RecognitionService query
  test/widget_test.dart              # single trivial test: pumps LyraApp, expects findsOneWidget
  assets/icon.png + assets/fonts/    # launcher icon; fonts dir present
  README.md                          # default Flutter template, no Lyra docs — ignore
  build/, .dart_tool/, ios/, android/ # generated / platform scaffolds
```

No `backend/`, `server/`, `api/`, `Dockerfile`, `docker-compose*`, `*.env`, `lib/env*`, Firebase/Supabase configs exist. **Do not assume a backend.**

## 3. Actual architecture (real, not the prompt's guess)

```
User voice
 ↓ (mic, OS speech recognizer)
speech_to_text plugin (partialResults, pauseFor 5s, en_US) — lib/services/call_engine.dart: _stt.listen / _onResult
 ↓ (finalResult string)
CallEngine._processTurn — appends {role:user} to in-memory history
 ↓
ConversationApi.send(config, history, fallbacks) — lib/services/conversation_api.dart:16
 ↓  POST {baseUrl}/chat/completions  {model, messages:[system+last10], temp 0.9, max_tokens 256}  Bearer <user key>, 15s timeout
User-configured OpenAI-compatible provider (default hint: https://opencode.ai/zen/v1, model e.g. big-pickle — lib/screens/settings_screen.dart:215,249)
 ↓  choices[0].message.content (non-streaming)
CallEngine._speak — lib/services/call_engine.dart:196
 ↓  if Kokoro ready → sherpa_onnx generate → temp .wav → just_audio play; else flutter_tts.speak
User hears Lyra + sees transcript overlay → loop back to _listen() until closing-phrase or end call
 ↓ (on end call) CallScreen._toggleCall copies history → ChatHistoryStore.save → lyra_chats/*.json
```

Key deviations from a typical voice-agent: **no backend, no streaming, no barge-in/interruption, no server VAD, no WebSocket**. Turn-based: listen → stop → think (HTTP) → speak (blocking) → listen.

State management: `provider` + `ChangeNotifier` only (`ThemeNotifier`, `CallEngine`). `CallScreen` subscribes via `_engine.addListener(() => setState(() {}))` (`call_screen.dart:29`) — full-screen rebuild on every STT partial result.

## 4. User flow (file/function-level)

1. App launch: `main.dart:6 main()` → `LyraApp` → `home: CallScreen`. `CallScreen.initState` creates `CallEngine`, `SettingsStore`, `ChatHistoryStore`; loads active `ApiConfig` → `_engine.loadConfig` (`call_screen.dart:30`, `call_engine.dart:57`).
2. Idle UI: `CallState.idle` → "Ready", dim ring, `start call` enabled, `end call` disabled (`call_screen.dart:262-319`). Drawer (hamburger) → `ChatHistoryScreen`; gear → `SettingsScreen`.
3. `start call` tap → `_toggleCall` (`call_screen.dart:39`): reload config, `engine.start()` (`call_engine.dart:99`): if `!config.isConfigured` → error dialog "No API configured…"; else `initSpeech()` (`speech_to_text.initialize` with auto-relisten `onError`, `call_engine.dart:63`); `initTts()` (try Kokoro, else flutter_tts @ `call_engine.dart:87`); `_listen()`.
4. Listening: `CallState.listening` → "Listening…", `_stt.listen(partialResults:true, pauseFor:5s, en_US)`. Every partial updates `userMessage` + rebuild. On `finalResult` → `_processTurn`.
5. Thinking: `CallState.thinking` → "Thinking…", `_stt.stop()`, `ConversationApi.send` (primary + fallbacks). `ApiException` → `error` + back to idle.
6. Speaking: `CallState.speaking` → "Lyra is speaking…", `lyraMessage` shown, TTS plays to completion (`awaitSpeakCompletion(true)` / just_audio completer). Then either `endAfter:true` → idle (if closing phrase matched) or `_listen()` again.
7. Manual end: `end call` tap → copy `engine.history` → `engine.endCall()` (stops STT/TTS, clears history/memory, idle) → `chatStore.save(msgs)` if non-empty (`call_screen.dart:68-73`). Saved file title = first user msg truncated to 40 chars.
8. History: drawer list (`chat_history_screen.dart`), tap → `ChatDetailScreen` transcript; swipe-to-delete with confirm dialog.
9. Settings: edit baseUrl/key/model → Save → `flutter_secure_storage` (`settings_store.dart:70`). Multi-tab: tap switch, long-press delete, `+` add. Note `_addNew` inserts an empty placeholder row immediately (`settings_screen.dart:88`).

States that actually exist: `idle | listening | thinking | speaking` (`call_engine.dart:9`). No `calling/connecting/dialing/buffering` in Flutter (those exist only in `call-screen.html` mock).

## 5. AI / LLM architecture

- Provider: **generic OpenAI-compatible `POST {baseUrl}/chat/completions`** (`settings_store.dart:18-23` appends `/chat/completions` if missing; `conversation_api.dart:80-97`). NOT hardcoded to OpenRouter/OpenAI/DeepSeek/Ollama. Compatible with any OpenAI-style endpoint (OpenRouter, OpenCode Zen, LiteLLM, Ollama+proxy, etc.).
- Models: **zero hardcoded model names** in Dart. Model is a free-text field the user types (`settings_screen.dart:249` hint `e.g. big-pickle`). Active model = `SettingsStore.load()` active index; fallbacks = all other stored configs (`conversation_api.dart:23,159-160,179`).
- Request: `{model, messages:[system + last-10 turns], temperature:0.9, max_tokens:256}` (`conversation_api.dart:87-95`). History truncation: `messages.length>10 ? sublist(len-10)` (`:40-41`). System prompt always prepended; no per-turn dynamic construction beyond that.
- Response: non-streaming JSON `choices[0].message.content`; empty → fallback string "Sorry, I didn't catch that…" (`:66-70`). UTF-8 body decode.
- Error/retry/timeout: 15s `.timeout` → "The request timed out."; `ClientException` → "Couldn't reach the API."; `FormatException` → "Got a malformed response…"; 401/403 → "Your API key was rejected…"; 429 → one retry after 1s, else "Rate limit…"; other ≥400 → "API error {code}: {parsed error.message}". Fallback chain: try primary, on `ApiException` try each fallback in order; throw last error if all fail (`:26-35`). No exponential backoff, no cancellation token, `http.Client` never closed (minor leak).
- Prompt (`LyraPrompt.system`, `conversation_api.dart:110-178`): persona = "warm, intelligent, natural friend… combination of English coach, technical expert, personal tutor, casual partner. Never say you are AI." Voice rules: 1–3 short sentences, no markdown/bullets, react to emotion first, lead with lifestyle questions, goodbye → warm goodbye only. English teaching: one concept at a time + **mandatory correction suffix** `(By the way — we say '[correct]', not '[wrong]'.)`. Teaching-mode template (what/why/how/example/task/check). Tech: Python/JS/TS/C/C++/React/Node/Next/FastAPI/SQL/Postgres/Git/Linux/Docker/K8s/AWS/AI-ML/DL/NLP/CV/LLMs/security/DevOps/mobile/web. Personality: patient/encouraging/human-like, remember context, admit uncertainty. All behavior is **prompt-based**, not hard-coded logic — except closing-phrase detection (below) and correction is only as reliable as model compliance.

## 6. Voice pipeline (critical detail)

**STT** — `speech_to_text: ^7.4.0` (OS recognizer, not cloud SDK in code). Capture in `CallEngine._listen` (`call_engine.dart:115`); `localeId:'en_US'`, `partialResults:true`, `cancelOnError:false`, `pauseFor:5s`. Batch-turn, not streaming to LLM. Auto-relisten on `onError` after 600ms if still `listening` (`:66-84`). Manual finalize path `stopAndProcess()` exists but **never wired to any button** (`:216`, confirmed unused by grep).

**LLM handoff** — final transcript → `history.add(user)` → `_api.send` (see §5).

**TTS** — dual engine, decided once per call in `initTts()`:
  - Preferred: `KokoroTTSService` (`kokoro_tts_service.dart`): on-device Kokoro-82M (`kokoro-en-v0_19` from `https://github.com/k2-fsa/sherpa-onnx/releases/.../kokoro-en-v0_19.tar.bz2`), files under `<appDocs>/kokoro-en-v0_19/` (`model.onnx`, `voices.bin`, `tokens.txt`, `espeak-ng-data/`), `sid:0`, `speed:1.0`, `lang:en-us`, `numThreads:2`. `generate()` → write temp wav `kokoro_<epoch>.wav` → `just_audio.AudioPlayer.setFilePath` → await `ProcessingState.completed` → delete temp file. `stop()` cancels player; `dispose()` frees native.
  - Fallback: `flutter_tts: ^4.2.0` (`en-US`, rate `0.48`, pitch `1.15`, volume `1.0`, `awaitSpeakCompletion(true)`).
  - `_useKokoro` flag (`call_engine.dart:16,88`); `_speak` branches on it (`:201-205`).
  - `_stripEmoji` (`:38-55`) is **defined but never called** — emoji/raw markdown goes straight to TTS.

**Playback** — blocking: `_speak` awaits completion before `_listen()` again. No buffering, no sentence-chunk streaming, no ducking, no barge-in (mic is stopped during think/speak; user cannot interrupt Lyra — must wait). Manual `stopAndProcess`/`clearMessages` exist but have no UI trigger.

Text diagram:
```
mic → [speech_to_text: partial + 5s-pause final] → CallEngine.history
 → HTTP POST (non-stream) → reply text
 → {Kokoro sherpa_onnx → wav → just_audio | flutter_tts} (blocking)
 → speaker → auto _listen() loop
```

## 7. OpenRouter / API-key implementation

- No `openrouter.ai` URL in code (grep negative). "OpenRouter" appears only in this task description, not the repo.
- Endpoint = user-typed `baseUrl` normalized to `…/chat/completions`. Placeholder hint `https://opencode.ai/zen/v1` suggests OpenCode Zen (OpenAI-compatible) as the dev's current provider, but any compatible URL works.
- Auth: `Authorization: Bearer <apiKey>` (`conversation_api.dart:85`).
- Key ownership: **user's key (BYOK)**. No dev key, no proxy. App ships with empty config; user must paste key in Settings.
- Storage: `flutter_secure_storage` keys `lyra_configs` (JSON list of `{baseUrl,apiKey,model}`) + `lyra_active_index` (`settings_store.dart:39-40`); legacy migration from `lyra_base_url`/`lyra_api_key`/`lyra_model` (`:88-95`). "Stored on-device only" claim in UI (`settings_screen.dart:292`) is accurate — key never goes to a first-party backend because there isn't one; it goes directly to the user-configured LLM endpoint per call.
- Env vars: **none**. No `.env`, no `--dart-define`, no `String.fromEnvironment`. Report "N/A — no environment variables used" to future AI.
- Secrets in repo: none found (grep for `sk-or`, `secret`, `password` only hits build artifacts + field labels).

## 8. Frontend

- Framework: Flutter (Material3, `sdk >=3.2.0 <4.0.0`), `google_fonts` Caveat throughout call/history UI.
- Screens: `CallScreen` (home, chalk call UI), `SettingsScreen` (GlassBackground + form), `ChatHistoryScreen` (drawer list), `ChatDetailScreen` (transcript). No named routes — direct `Navigator.push(PageRouteBuilder(FadeTransition))`.
- Navigation: home ↔ settings (fade 300ms), drawer ↔ detail (fade 250ms), back via `Navigator.pop` / custom glass back button.
- Widgets/painters: `_ChalkRing/_ChalkRingPainter/_ChalkCircleButton/_ChalkCirclePainter/_UnderlinePainter/_TimerText/_StateText` all private in `call_screen.dart`; `CrossHatchPainter` (`sketch_painter.dart`); `Glass*` (`glass.dart`); `LyraAvatar` (dead).
- Main experience: big "Lyra" title + chalk underline + pulsing ring + state text ("Ready/Listening…/Thinking…/Lyra is speaking…") + bounded scrollable message card (maxHeight 280, `call_screen.dart:193`) + bottom `end call | start call` chalk buttons. Timer `MM:SS` shown whenever non-idle (`_TimerText`, per-call `Timer.periodic`, resets per insertion).
- Animations: ring wobble via `Random`-seeded `CustomPainter` (repaints only on active-flag change), `_StateText` opacity pulse (`AnimationController 2500ms repeat`), avatar pulse (dead code).

## 9. Backend — DOES NOT EXIST

No server code, no `lib/server`, no Cloud Functions, no routes/controllers/middleware/CORS/Redis/WebSocket/Docker/deploy configs. All "backend processing" is on-device (STT/TTS/history) + direct device→LLM-provider HTTPS. Future AI must not look for or invent backend endpoints. Endpoint table: single logical endpoint is the **user-configured external** `POST {baseUrl}/chat/completions` (see §5), not a Lyra backend.

## 10. Database / memory / storage

| Store | Tech | What | Persists restart? |
|---|---|---|---|
| API configs + active index | `flutter_secure_storage` (`lyra_configs`, `lyra_active_index`, legacy `lyra_base_url/_api_key/_model`) | baseUrl, apiKey, model per slot | Yes (encrypted platform store) |
| Conversations | files `<appDocs>/lyra_chats/<epochMs>.json` via `path_provider` + `dart:convert` | id, title (first-user-msg ≤40ch), createdAt/updatedAt, full `messages[]` | Yes |
| In-call history | `CallEngine.history` in-memory `List<Map<role,content>>` | current turn context (last 10 sent per request) | No — cleared on `endCall`; lost if app killed before end call (no autosave) |
| Kokoro model | `<appDocs>/kokoro-en-v0_19/` (downloaded tar.bz2 extracted via `archive`) | model.onnx, voices.bin, tokens.txt, espeak-ng-data | Yes (downloaded once) |
| Temp TTS wav | `<temp>/kokoro_<epoch>.wav`, deleted after play | one utterance audio | No |
| Theme mode | `ThemeNotifier._mode` in-memory (default dark) | light/dark toggle (toggle exists, but no UI button wires to it — effectively always dark) | No |

No PostgreSQL/SQLite/Firebase/vector DB/RAG/auth tables. No learning-progress, scores, lessons, or user-profile stores.

## 11. Persona / behavior

All in `LyraPrompt.system` (prompt-based) + two hard-coded mechanics:
- Hard-coded: closing-phrase list (`call_engine.dart:31-35`: bye/goodbye/good night/see you/talk later/stop conversation/end call…) → still calls LLM once more, then speaks reply with `endAfter:true` and clears UI. History truncation (last 10). TTS voice params (rate/pitch/sid/speed). Correction **format** is specified in prompt but enforcement is model-dependent.
- Prompt-based: friend + English coach + tech expert + tutor + casual partner; 1–3 sentences; emotion-first; lifestyle questions; one-concept teaching; professional-vs-casual distinctions; humor/energy matching.
- Configurable: everything the user can change = baseUrl/key/model only. No persona picker, difficulty setting, voice picker (Kokoro `sid` fixed 0), rate/pitch sliders, or tutoring toggles.
- Model-generated: actual corrections, explanations, questions, code examples.

## 12. English-learning system (honest status)

- Implemented (via prompt, works if model complies): conversation practice, grammar/word-choice correction suffix, vocabulary teaching (word/pronunciation/meaning/example/synonyms/practice prompt), professional-communication coaching, step-by-step "teach me X" lessons, topic mixing.
- NOT implemented as product features: pronunciation scoring/audio analysis, fluency scores, vocabulary lists, quizzes/MCQs, lessons curriculum, difficulty levels, progress tracking, personalization/memory across calls (each call starts with empty history; saved files are never re-loaded as context), SRS, notifications, streaks. Do not describe these as present.

## 13. Network / connectivity

- HTTP: `package:http` `Client.post` JSON, 15s timeout, one 1s retry on 429 only. No Dio/interceptors, no proxy config, no cert pinning, no DNS override, no offline queue.
- No WebSocket/SSE/streaming. Kokoro model download: raw `http.Request GET` streaming to file + `BZip2Decoder` + `TarDecoder` with no timeout/progress/resume/checksum (`kokoro_tts_service.dart:134-168`).
- Likely failure points: VPN ON (egress to `github.com` for Kokoro or custom LLM host blocked → Kokoro `init` returns false silently → falls back to flutter_tts; LLM → "Couldn't reach the API."); VPN OFF on restricted college Wi-Fi (same, plus STT needs OS speech service network); slow Wi-Fi (15s LLM timeout trips; Kokoro multi-hundred-MB download stalls with no feedback — `start()` awaits it); provider 401/429/5xx (mapped to friendly strings, fallback chain covers multi-key only); OS speech service unavailable/permission denied (error + idle). No backend to be unavailable.

## 14. Performance

Confirmed (code-evident, no profiling run):
- First-call Kokoro download+extract (large tar.bz2, `archive` decode on main isolate) blocks `start()` with no progress UI — worst cold-start bottleneck.
- Turn latency is additive: STT 5s `pauseFor` silence window + non-stream LLM round-trip + full-reply TTS synthesis + blocking playback. No streaming anywhere.
- Full-screen `setState` on every STT partial (`call_screen.dart:29` + `_onResult notifyListeners`) rebuilds chalk painters each syllable.
Potential (not measured): `just_audio` new `playerStateStream.listen` per utterance without cancel (`kokoro_tts_service.dart:85-94`) leaks subscriptions; `ChatHistoryStore.loadAll` sync `listSync` + sequential reads blocks drawer open with many chats; `Random()` in painters allocates per paint (minor); `http.Client` per `ConversationApi` instance never closed; temp wav I/O per turn.

## 15. Security (read-only)

- No hardcoded keys/secrets in `lib/` (verified by grep). No `.env` to leak.
- Keys in `flutter_secure_storage` (correct); transmitted only as Bearer to user-configured endpoint. Inherent BYOK-on-device tradeoff: key is on-device and leaves device per call by design — expected, not a bug. No backend proxy to hide it (document, don't "fix" without product decision).
- No auth/authz (none needed — local app, no backend, no multi-user).
- Logs: no logging of key/content observed (no `print`/`log` of secrets in `lib/`). Error parser only surfaces `error.message`.
- CORS: N/A (no browser backend calls except the static mock HTML).
- Risks: settings text fields keep key in memory controllers; `http` without pinning trusts system CAs (standard); downloaded Kokoro tarball over HTTPS but no hash check; `call-screen.html` contacts use fake numbers — harmless.
- Report env vars: none exist (names: N/A).

## 16. Code quality (observed, not fixed)

- Dead code: `CallEngine._stripEmoji` never called; `stopAndProcess()` + `clearMessages()` no UI callers; `LyraAvatar` widget never imported; `GlassPanel` (+ effectively `GlassCircle` except via `GlassIconButton`) unused; `allConfigs` loaded but only used as fallbacks (fine, but naming suggests broader use).
- `call-screen.html` is an unreferenced prototype (dialer/contacts/call-log localStorage sim) — keep or delete is a product call; it is NOT the app.
- Inconsistency: `LyraAvatar` color language (coral/amber/lilac/teal per state) vs call screen's monochrome chalk ring — two design systems coexist.
- Error handling gaps: Kokoro `init`/`speak` swallow all exceptions to `false`, but `_speak` ignores the `bool` return so a mid-call Kokoro failure = silence (no flutter_tts fallback at speak time); `_post` retry only for 429; `SettingsScreen._delete` doesn't await `saveAll`; `_addNew` inserts invalid empty config immediately.
- Concurrency: STT `onError` auto-relisten can race `_processTurn`'s `_stt.stop()`; `_finalizing` guard covers most but not all interleavings; `_TimerText` is wall-clock from widget insert, not from actual mic-start.
- No `print` spam, imports all used per-file (no unused imports spotted), no TODOs in `lib/` (only Android template TODOs in `build.gradle.kts`).

## 17. Bugs / risks

1. **Kokoro speak failure = silent turn.** `kokoro_tts_service.dart:70 speak()` returns false on any failure; `call_engine.dart:201-202` ignores return → no fallback to `flutter_tts` at speak time. Severity: High. Evidence: cited lines. Direction: check return, fallback to `_tts.speak` when false.
2. **Emoji/markdown spoken literally.** `_stripEmoji` dead; prompt forbids markdown but model may still emit bullets/emoji; TTS speaks them. Severity: Medium. Direction: wire `_stripEmoji` (and markdown strip) into `_speak` input.
3. **No barge-in; `stopAndProcess` unwired.** Users can't interrupt long replies. Severity: Medium (product decision). Direction: add mic/interrupt button wired to `stopAndProcess` + TTS stop + `_listen`.
4. **Conversation lost if app killed before end call.** Autosave only in `_toggleCall` end branch (`call_screen.dart:68-73`). Severity: Medium. Direction: periodic save or save on `AppLifecycleState.paused`.
5. **Temp player subscription leak.** New `playerStateStream.listen` per `speak()` never cancelled (`kokoro_tts_service.dart:85`). Severity: Low-Medium. Direction: single subscription or `await playerStateStream.firstWhere(completed)`.
6. **`http.Client` never closed; no request cancellation.** End call mid-`send` leaves in-flight POST; response still appends? Actually `_processTurn` already returned on endCall clearing history — late reply appends to cleared list then `_speak` (guarded by `_disposed` only, not call-active flag) could speak after end. Severity: Low. Direction: call-scoped cancellation flag/isolate `client.close()`.
7. **Settings empty-placeholder + unawaited delete.** `_addNew` adds invalid row; `_delete` fire-and-forget `saveAll`. Severity: Low. Direction: only add on save; await persistence.
8. **iOS mic/speech permissions unverified here** (Info.plist not inspected in this pass — `ios/Runner` exists but plist content not confirmed). Severity: Medium if missing (iOS STT will fail). Direction: verify `NSMicrophoneUsageDescription` + `NSSpeechRecognitionUsageDescription` before iOS release.
9. **Trivial test only.** `test/widget_test.dart` doesn't cover engine/api/stores. Severity: Low (expected at this stage). Direction: add unit tests for `ApiConfig.endpoint`, `_parseError`, fallback chain (with mock client), title derivation.

## 18. Implemented vs planned vs missing

IMPLEMENTED (works in current code):
- Voice call loop (STT → LLM → TTS → loop) with 4 states, start/end, timer, transcript overlay.
- BYOK multi-API config with fallback chain, secure on-device storage, legacy key migration.
- On-device Kokoro TTS with system-TTS fallback; OS STT (en_US).
- Closing-phrase auto-goodbye; in-memory turn history (last-10 context window).
- File-based chat history (save/list/view/delete), drawer navigation, settings screen, dark chalk UI.

PARTIALLY IMPLEMENTED / UNRELIABLE:
- English tutoring & corrections (prompt-only; no scoring, no persistence, model-dependent).
- Offline TTS (works after large download; no progress/error UI; silent-failure path).
- Error handling (friendly messages yes; retry/cancel/resume no).

PLANNED / REFERENCED (mentioned, not built):
- `LyraAvatar`, `GlassPanel`, `stopAndProcess` (interrupt), `clearMessages`, `call-screen.html` dialer/contacts/call-log vision — code/Mock references without wiring.

MISSING (expected from voice-tutor vision, absent):
- Auth/profiles, streaming (LLM+TTS), barge-in, pronunciation/fluency scoring, lessons/quizzes/MCQs, progress/personalization/cross-call memory, RAG/vector DB, notifications, backend/analytics, i18n, accessibility labels beyond basic buttons.

## 19. Actual architecture diagram (text)

```
User (voice + touch)
 ↓
Flutter UI — CallScreen (home) + Settings + HistoryDrawer + Detail
 ↓  Provider/ChangeNotifier (ThemeNotifier, CallEngine listener→setState)
CallEngine (idle→listening→thinking→speaking) — lib/services/call_engine.dart
 ├→ speech_to_text (OS, en_US, partial+5s-pause) — mic in
 ├→ ConversationApi POST {userBaseUrl}/chat/completions (Bearer userKey, non-stream, 15s, 1×429-retry, fallback chain) — lib/services/conversation_api.dart
 │    └→ system=LyraPrompt.system + last10 turns; temp 0.9, max_tokens 256
 └→ Kokoro sherpa_onnx (on-device wav→just_audio) ELSE flutter_tts — audio out
 ↓
ChatHistoryStore files lyra_chats/*.json ← save on end-call; SettingsStore secure-storage ← configs
External deps per call: user LLM endpoint (+ github.com once for Kokoro model; OS speech service per turn)
NO backend, NO DB server, NO auth, NO streaming, NO RAG
```

## 20. Feature matrix

| Feature | Status | Technology | Main files | Notes |
|---|---|---|---|---|
| Voice conversation loop | Implemented | speech_to_text + http + TTS, ChangeNotifier | `call_engine.dart`, `call_screen.dart` | Turn-based, blocking, no interrupt |
| STT | Implemented | `speech_to_text` en_US partial, pauseFor 5s | `call_engine.dart:63-148` | OS-level; auto-relisten onError |
| LLM chat | Implemented (non-stream) | OpenAI-compatible POST, temp .9, max 256, last-10 | `conversation_api.dart` | User BYOK; fallback chain; 15s timeout |
| TTS primary | Implemented | Kokoro-82M `kokoro-en-v0_19` via `sherpa_onnx` + `just_audio` | `kokoro_tts_service.dart` | Downloaded to appDocs; sid 0 |
| TTS fallback | Implemented | `flutter_tts` en-US .48/1.15/1.0 | `call_engine.dart:87-97` | Used if Kokoro init fails |
| English tutoring/correction | Prompt-only, partial | `LyraPrompt.system` | `conversation_api.dart:109-178` | Correction suffix format; no scoring |
| API key system (multi) | Implemented | `flutter_secure_storage` | `settings_store.dart`, `settings_screen.dart` | Active tab + fallbacks; on-device only |
| Conversation history | Implemented | JSON files via `path_provider` | `chat_history_store.dart`, `chat_history/detail_screen.dart` | Save on end call; title ≤40ch |
| Closing-phrase goodbye | Implemented | keyword list | `call_engine.dart:31-35,155-171` | Still does one LLM call then idles |
| Emoji strip for TTS | Dead | — | `call_engine.dart:38-55` | Defined, never called |
| Barge-in / interrupt | Missing (stub exists) | `stopAndProcess` unwired | `call_engine.dart:216` | No UI trigger |
| Streaming LLM/TTS | Missing | — | — | All non-stream/blocking |
| Auth/profiles/RAG/memory/progress/lessons/quiz/notifications | Missing | — | — | No code |
| Backend/DB server/Docker | Missing (by design) | — | — | Frontend-only |
| Tests | Minimal | `flutter_test` | `test/widget_test.dart` | Render-only |
| Mock dialer/contacts/call-log | Prototype only | static HTML/JS localStorage | `call-screen.html` | Not wired to app |

## 21. Final technical profile (for another AI)

**What it is:** frontend-only Flutter voice-tutor: push-to-call voice chat with a persona LLM + local TTS, history saved as local JSON.
**Target users:** English learners wanting casual voice practice + light grammar coaching.
**Current features:** start/end call, live transcript overlay, 4-state machine, BYOK multi-provider chat with fallbacks, Kokoro on-device TTS w/ system fallback, closing-phrase goodbye, local chat history CRUD, settings, dark chalk UI.
**Stack:** Flutter/Material3, provider, speech_to_text, flutter_tts, sherpa_onnx, just_audio, http, flutter_secure_storage, path_provider, archive, google_fonts/Caveat.
**Frontend:** `CallScreen` home; drawer `ChatHistoryScreen`; `ChatDetailScreen`; `SettingsScreen`; painters in-file; `Glass*` + `CrossHatchPainter`; dead `LyraAvatar`.
**Backend:** none. Device → user LLM endpoint directly.
**AI:** OpenAI-compatible `POST {baseUrl}/chat/completions`, user model string, system `LyraPrompt.system`, last-10 turns, non-stream, 15s timeout, single 429 retry, sequential fallbacks.
**Voice:** STT OS en_US partial/5s-pause; TTS Kokoro-en-v0_19 (sid 0) else flutter_tts; blocking playback; no barge-in; emoji-strip dead.
**Database:** secure-storage (configs) + appDocs JSON files (chats) + appDocs model dir; no server DB.
**Auth:** none.
**API architecture:** no first-party API; one external call per turn to user-configured provider.
**Limitations:** cold-start model download; additive turn latency; no streaming/interrupt; no cross-call memory; no learning metrics; prompt-only tutoring; iOS permissions unverified; single trivial test.
**Known bugs:** §17 items 1–9 (esp. silent Kokoro-speak failure, dead emoji strip, lost-on-kill history, sub leak, unwired interrupt).
**Planned (do not treat as done):** avatar, interrupt button, dialer/contacts vision in HTML mock.
**Important files:** `lib/services/call_engine.dart`, `lib/services/conversation_api.dart` (prompt!), `lib/services/kokoro_tts_service.dart`, `lib/services/settings_store.dart`, `lib/services/chat_history_store.dart`, `lib/screens/call_screen.dart`, `lib/screens/settings_screen.dart`, `pubspec.yaml`, `android/app/src/main/AndroidManifest.xml`.
**How to run:** `flutter pub get` → `flutter run` (Android emulator/device with mic) → open Settings → enter Base URL + Key + Model (e.g. OpenAI-compatible endpoint) → Save → start call. First Kokoro init needs network + disk for model download.
**Environment variables:** none used. Secure-storage keys only: `lyra_configs`, `lyra_active_index` (legacy: `lyra_base_url`, `lyra_api_key`, `lyra_model`). No values disclosed.

## 22. What future development should NOT change casually

- `LyraPrompt.system` wording (tutoring/correction behavior lives here; small edits change product personality).
- `ApiConfig.endpoint` normalization + fallback-chain order in `ConversationApi.send`.
- `CallEngine` state transitions (`_listen/_processTurn/_speak/endCall`) — no interrupt today; adding one needs cancellation across STT+HTTP+TTS together.
- Secure-storage key names (migration risk for existing users).
- Chat file schema (`ChatConversation` JSON) — history readability depends on it.
- Kokoro model version/URL + appDocs paths (re-download cost).
- Android permissions (mic/speech) — removing breaks core loop.

---
*Generated read-only from repo. No secrets included. `call-screen.html` is a mock; `LyraAvatar`/`_stripEmoji`/`stopAndProcess` are dead/unwired — confirm before building on them.*

## 33. Backend migration (2026-09-16) — CURRENT for AI/networking

Architecture is now `Flutter → Lyra Backend (FastAPI) → OpenRouter`.
Flutter holds **zero** direct provider calls (verified by grep: no
`Bearer`, `openrouter`, `LyraPrompt` in `lib/`; only the backend route
`/api/v1/chat/completions`).

Backend (`backend/`, Python + FastAPI, env-configured, Dockerized):
- `app/main.py` — app factory, X-Request-ID middleware, access logs
  (rid/method/path/status/latency), CORS (refuses `*` in production),
  unhandled-error envelope `BACKEND_UNAVAILABLE`. Auth hook marked.
- `app/routes.py` — `GET /api/v1/health` (liveness, no provider call),
  `GET /api/v1/ready` (config echo, no network),
  `POST /api/v1/chat/completions` (validate → drop client `system` msgs →
  last-10 turns → model/key resolve → provider → `{reply, model, request_id}`).
- `app/openrouter.py` — sole provider client. 25s timeout, one retry on
  429/5xx, normalized codes `AI_AUTH_FAILED|AI_RATE_LIMITED|AI_TIMEOUT|
  AI_BAD_REQUEST|AI_PROVIDER_UNAVAILABLE`. Never logs keys.
- `app/prompt.py` — `SYSTEM_PROMPT`, moved **verbatim** from
  `LyraPrompt.system`; single source of truth (deleted from Flutter).
- `app/schemas.py` — pydantic validation (roles, lengths, ≤50 msgs,
  total chars ≤ `MAX_REQUEST_CHARS`).
- `app/rate_limit.py` — in-memory per-IP sliding window
  (`RATE_LIMIT_CHAT_PER_MIN`, per-instance; no Redis by design).
- `app/config.py` — plain `os.environ` (no extra deps). See
  `backend/.env.example`. Secrets: `.env` gitignored (root `.gitignore`).
- Key modes: BYOK per-request `user_api_key` (memory-only, wins) / server
  `OPENROUTER_API_KEY` / neither → `401 AI_AUTH_FAILED`.
- Deferred by design: DB (history still on-device), auth (middleware hook),
  streaming (SSE endpoint shape documented in `backend/README.md`),
  sessions endpoints (not needed — no server sessions in v1).
- Tests: `backend/tests/` — 12 tests, mocked transport, no key/network.
- Docker: `backend/Dockerfile` (+`.dockerignore`). Daemon was down at
  migration time → image **not** build-tested; syntax + live-uvicorn smoke
  test passed (health/ready/401-envelope). Build before deploying.

Flutter changes (all else untouched — STT, Kokoro, flutter_tts, history,
UI, CallEngine states, closing phrases):
- `lib/services/conversation_api.dart` — rewritten as backend client
  (`{messages, model?, user_api_key?, temp .9, max 256}` → `{reply}`),
  same `send(config, history, {fallbacks})` signature so `CallEngine`
  is **unmodified**; 40s timeout; backend error codes → friendly strings;
  injectable `http.Client` for tests. `LyraPrompt` removed (lives server-side).
- `lib/services/settings_store.dart` — `ApiConfig` now
  `{backendUrl (required), apiKey (optional BYOK), model (optional)}`;
  storage keys unchanged; `fromJson` reads new `backendUrl` with `baseUrl`
  fallback; `toJson` writes both (downgrade-readable). Pre-backend users
  must re-point the URL at the backend (old value was a provider URL).
- `lib/screens/settings_screen.dart` — relabeled to backend semantics,
  backend-URL format validation, key/model optional, `_delete` now awaited.
- `lib/services/call_engine.dart` — one string: "No backend configured…".
- `test/backend_client_test.dart` — 5 MockClient tests (contract, null
  passthrough, code mapping, unconfigured, fallback). Pre-existing
  `widget_test.dart` harness fixed (was pumping `LyraApp` without its
  `ThemeNotifier` provider — failed before migration too).
- Dev URL: emulator `http://10.0.2.2:8000`; physical device = PC LAN IP.
- VPN model: device VPN only needs to reach the backend; provider path
  originates at the backend host. Localhost backend proves NOTHING about
  OpenRouter reachability — verify from the deployed host. Not yet deployed.

Do-not-touch additions: `SYSTEM_PROMPT` text (now `backend/app/prompt.py`),
`ApiConfig.endpoint` shape, `send()` signature, secure-storage key names,
error-code contract (`backend/README.md` table), `CORS_ORIGINS` prod rule.
Unrelated pre-existing issues (§17) intentionally left as-is except the
awaited `_delete`.

## 34. Production verification (2026-09-16) — code verified, production unproven

Local verification passed: backend tests 12/12, Flutter tests 6/6, `flutter
analyze` clean except the known `_stripEmoji` info warning, live uvicorn smoke
(`health`/`ready`) passed, Flutter→provider isolation re-verified by grep (see
`CURRENT_ARCHITECTURE_AUDIT.md`). Fixes: temperature/max_tokens passthrough
(were silently dropped), Dockerfile non-root user + HEALTHCHECK, dead import
removed. Docker image NOT built (daemon down); no remote deployment exists, so
Backend→OpenRouter proof, VPN matrix, voice end-to-end, and latency are
NOT TESTED. Do not claim the VPN issue solved until the VPN-ON + college-Wi-Fi
+ production-backend voice test passes. Full status:
`LYRA_PRODUCTION_VERIFICATION.md`.
