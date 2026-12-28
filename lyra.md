# Lyra — AI Voice English Tutor

A Flutter voice-call app for English practice. You talk to Lyra; it listens,
replies with an LLM answer, and speaks it back in a natural voice. The app is
a **standalone internet client**: the phone calls OpenRouter (LLM) and Fish
Speech (TTS) directly over HTTPS — no Lyra server, no PC, no LAN, no `10.0.2.2`,
no VPN. A FastAPI service in `backend/` is kept for optional server-side
deployments; nothing in `lib/` uses it.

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

Package id: `com.example.lyra` | Flutter 3.38.3 / Dart 3.10.1 (stable) |
pubspec version `1.1.1+3` | sdk `>=3.2.0 <4.0.0`

---

## 2. What we built — current state

### 2.1 Product position

**Target user:** an English learner who wants a phone-call-style voice friend
and tutor. Tap **start call**, talk by voice, hear Lyra reply by voice with an
on-screen transcript, loop until **end call**. The conversation is saved to
history; finished calls fold corrections and vocabulary into the learner
profile automatically.

**Form / behavior:** single-home-screen app with a chalk aesthetic (Caveat
font, dark gradient `#1F1F1F → #0D0D0D`), drawer navigation, settings screen,
and conversation history detail. Four call states: `idle → connecting →
listening → thinking → speaking → (back to listening or idle)`.

**Persona (single source of truth, `lib/services/lyra_prompt.dart`):** warm,
intelligent, natural friend = English coach + technical expert + personal
tutor + casual partner. Never says it is AI. 1–3 short sentences per reply, no
markdown/bullets, reacts to emotion first, leads with lifestyle questions,
teaches one concept at a time, and appends a correction in the exact format
`"(By the way — we say '[correct]', not '[wrong]'.)"`. Technical range covers
Python, Java, JavaScript/TypeScript, C/C++, React, Node, Next, FastAPI, SQL,
PostgreSQL, Git, Linux, Docker, Kubernetes, AWS, AI/ML, DL, NLP, CV, LLMs,
security, DevOps, mobile and web.

### 2.2 Component map (`lib/`)

| Concern | File |
| --- | --- |
| Entry / app shell | `lib/main.dart` |
| Theme (chalk palette, light/dark, ChangeNotifier) | `lib/theme.dart` |
| Build-time endpoints & default model (`--dart-define`) | `lib/config.dart` |
| Call state machine, turn ids, cancellation, barge-in | `lib/services/call_engine.dart` |
| OpenRouter client: retry/backoff, cancel token, direct-from-phone | `lib/services/openrouter_service.dart` |
| TTS abstraction: Fish (primary) / Android (fallback), JustAudioSink | `lib/services/tts_service.dart` |
| STT seam (speech_to_text wrapper, testable) | `lib/services/speech_port.dart` |
| Text sanitizing for speech (markdown/emoji stripped) | `lib/services/tts_sanitize.dart` |
| Error categories + cooperative cancellation (CancelToken) | `lib/services/lyra_error.dart` |
| Tutor system prompt (client source of truth) | `lib/services/lyra_prompt.dart` |
| Connectivity label (Internet / OpenRouter) | `lib/services/network_status_service.dart` |
| API key / model / Fish / voice / rate settings (secure storage) | `lib/services/settings_store.dart` |
| Local chat history (atomic writes) | `lib/services/chat_history_store.dart` |
| Learner profile, CEFR, deterministic planner | `lib/services/learning_profile.dart` |
| Correction parsing, feedback styles, offline rewrite rules | `lib/services/grammar_correction.dart` |
| Vocab memory + SM-2-lite scheduling | `lib/services/vocabulary_store.dart` |
| Measured-only fluency metrics (null, never faked) | `lib/services/fluency_analytics.dart` |
| Limited pronunciation drills (honestly labelled) | `lib/services/pronunciation_practice.dart` |
| Roleplay, interview, stories, missions, offline lessons | `lib/services/practice_library.dart` |
| Learning hub screen (mission/review/practice/privacy) | `lib/screens/learning_screen.dart` |
| Home / call screen (ring, transcript, start/end, timer) | `lib/screens/call_screen.dart` |
| Settings (OpenRouter + Fish config) | `lib/screens/settings_screen.dart` |
| Conversation history list | `lib/screens/chat_history_screen.dart` |
| Transcript detail view | `lib/screens/chat_detail_screen.dart` |
| Widgets | `lib/widgets/chalk_text.dart`, `glass.dart`, `sketch_painter.dart` |

Optional server gateway (not used by the app): `backend/app/` (FastAPI).

### 2.3 Voice pipeline (STT → LLM → TTS)

**STT** — `speech_to_text` OS recognizer, `en_US`, `partialResults: true`,
`pauseFor: 5s`, `cancelOnError: false`. Batch-turn (not streamed to the LLM).
On OS-recognizer dropout, auto-relisten after 600ms — but only while the
engine is actually listening, never on top of a spoken reply.

**LLM** — `OpenRouterDirectService` calls OpenRouter straight from the phone:
`POST {LYRA_OPENROUTER_BASE_URL}/chat/completions`,
`Authorization: Bearer <user key from secure storage>`,
`{model, messages: [systemPrompt, ...last 10 turns], temperature: 0.9,
max_tokens: 256}`. Client-side `system` messages are dropped; `systemPrompt`
is the only system Lyra sends. Non-streaming. Exactly one request per
finalized turn (monotonic turn id + `CancelToken` guard reject stale/repeat
sends). Retries only transient failures (408/429/5xx + transport) with bounded
exponential backoff + jitter (2 retries, 1s base, 8s cap). 400/401/403/404/422
are terminal and shown immediately. 45s request timeout, 10s connect timeout.
Each production request owns its `http.Client` so `cancel()` can drop the
socket mid-flight.

**TTS** — primary `Fish Speech` (`POST {base}/v1/tts` `{text, format: "wav",
reference_id?}`, `Authorization: Bearer <fish key>` when set), wav bytes played
via `just_audio`, temp file deleted after playback. Fallback `flutter_tts`
(on-device OS engine, `en-US`, rate 0.48, pitch 1.15, volume 1.0). A failed
primary falls back within the same turn so the user always hears the reply; an
*interrupted* primary does not fall back (the user just cut it off).

**Playback / interruption** — blocking: `_speak` awaits completion before
relistening. Barge-in is supported: `stopAndProcess()` / `interrupt()` stop
playback, cancel the in-flight request (`CancelToken` closes the socket),
bump the turn id so stale replies are dropped, and reopen the mic for a new
turn.

### 2.4 Voice priority (single source of truth, surfaced in Settings)

```text
PRIMARY_TTS   = fish_speech   (remote Fish Speech API, high quality)
FALLBACK_TTS  = flutter_tts   (on-device OS engine)
```

Without Fish configured, or when Fish fails, the app falls back to `flutter_tts`
inside the same turn and says *"Fish voice unavailable. Using phone voice
instead."* The call never breaks.

### 2.5 LLM client details (`openrouter_service.dart`)

- Base URL: `LYRA_OPENROUTER_BASE_URL` (default `https://openrouter.ai/api/v1`),
  overridable at build time via `--dart-define`.
- Model: user-typed in Settings; empty = `LYRA_MODEL` default
  (`openai/gpt-4o-mini`). No hardcoded provider names in Dart beyond the
  OpenRouter base default.
- Auth: `Authorization: Bearer ${config.apiKey.trim()}`; header `X-Title: Lyra`.
- Body: `{model, messages: [{role:system, content: systemPrompt}, ...turns],
  temperature: 0.9, max_tokens: 256}`.
- Fallback chain: after the active config, tries every other stored,
  configured profile with a different key; throws the last error if all fail.
- Cancel: `CancelToken` attaches to the per-request `http.Client`; `cancel()`
  closes the socket so no stale reply can be appended or spoken.
- Logs (`name=lyra.ai`): provider, model, HTTP status, duration, retry count,
  fallback reason — never the API key, Authorization header, or reply text.

### 2.6 TTS service details (`tts_service.dart`)

`FishSpeechTtsService` (primary):
- `prepare(config)`: returns false unless `config.fishEnabled` (a Fish URL,
  key, or build-time `LYRA_FISH_SERVER_URL` is set). Self-hosted servers get
  one `GET {base}/v1/health` readiness call; keyed cloud setups are deemed
  ready by key presence (a wrong key shows as a real synthesis failure).
- `speak(text, config)`: `POST {base}/v1/tts` `{text, format: "wav",
  reference_id?}` + optional `Authorization: Bearer <fish key>`. Validates
  content-type (rejects text/json/html masquerading as audio with HTTP 200),
  writes to a temp `.wav`, plays via `JustAudioSink`, deletes the file in a
  `finally`. Generation counter invalidates in-flight fetches on
  `stop()`/`dispose()`.
- Errors: 401/403 → `fishAuth`; non-2xx → `fishUnavailable`; timeout →
  `fishTimeout`; bad audio → `fishBadAudio`. All mapped to the user-friendly
  fallback message.

`AndroidTtsService` (fallback): `FlutterTts`, `setLanguage`,
`setSpeechRate`, `setPitch(1.15)`, `setVolume(1.0)`, `awaitSpeakCompletion(true)`.
`stop()` is called before dropping the reference in `dispose()` so a still-
speaking engine doesn't talk over the next turn.

`JustAudioSink`: one subscription per utterance, cancelled in `stop()` so an
interrupted playback resolves instead of hanging.

### 2.7 Learning system

All learning is **deterministic rules only** — the LLM generates conversational
content, never scheduling or levelling decisions.

**LearnerProfile** (`learning_profile.dart`): CEFR level (a1–c2, estimated vs
assessed), goals, `errorCounts` (category → occurrences), `lessonOutcomes`
(objective → completions), `feedbackStyle` (gentle/balanced/detailed),
`difficulty` (easy/normal/hard, learner-chosen), `dailyGoalMinutes` (5/10/15),
`streakDays`, `lastPracticeDate`, `recentObjectives`, `skillsDue`. Capped maps
and bounded lists so the profile file cannot grow without limit.

**LearningPlanner** (deterministic):
- `nextObjective`: most frequent error category with ≥ 2 occurrences → else
  least-completed goal → else first skill due → else `conversation:<level>`.
- `difficultyFor`: steps up to the next difficulty after 3 completions of an
  objective; steps down on first attempt; otherwise unchanged.
- `recordError`: caps at 20 tracked categories, evicts the lowest-count one,
  adds the category to `skillsDue` (capped at 10 recent).
- `recordLesson`: increments outcome on completion, rotates `recentObjectives`,
  removes from `skillsDue`.
- `recordPracticeDay`: same-day keeps streak, next-day increments, gap resets
  (today injectable for tests).
- `maybePromote`: 5+ completed lessons moves the CEFR estimate up one step and
  marks it assessed; never jumps, never based on a single LLM guess.
- `contextBlurb`: smallest context the AI needs — level, style, top weakness,
  recent goals (never the whole history).

**LearnerProfileStore**: atomic JSON at `appDocuments/lyra_learning/profile.json`
(tmp write → delete target → rename). `clear()` deletes the profile; callers
can also wipe conversation files via `ChatHistoryStore`.

**Corrections** (`grammar_correction.dart`):
- `parseCorrectionSuffix`: extracts the canonical suffix
  `(By the way — we say '[correct]', not '[wrong]'.)` from a tutor reply;
  returns null when there is no correction (never invents one).
- `classifyError`: rule-based classifier (past-tense, preposition, article,
  tense, agreement, word-choice, grammar); order matters, specific patterns
  first.
- `localCorrect`: fully offline fallback for the "didn't + past verb" rule
  (irregulars + e-stem fixups, returns null when unsure) and
  "interested to → interested in". Never guesses.
- `shouldSurface`: feedback-style gate — gentle surfaces only major/recurring
  errors (≥ 3 occurrences), balanced adds recurring ones (≥ 2), detailed
  surfaces all.
- `Rewrites` + `rewritePrompt`/`advancedPrompt`: three-way (correct/natural/
  advanced) rewrite helpers; callers validate non-empty replies before showing.

**Vocabulary** (`vocabulary_store.dart`): `VocabEntry` with SM-2-lite
scheduling (grade 0–5; < 3 resets reps/interval to 0/1; ≥ 3 increments reps,
interval 1 → 6 → `round(interval * ease)` clamped 1–365, ease ≥ 1.3 clamped
to 3.0). `isWorthSaving` skips stopwords, single letters, > 60 chars, and
duplicates. Store bound at 500 entries (oldest learning first out). `dueEntries`
returns entries whose `nextReview` ≤ today. `drillPrompt` generates meaning /
sentence / cloze / choose / recall prompts deterministically.

**Fluency analytics** (`fluency_analytics.dart`): measured-only metrics —
`speakingSeconds` (user-speech time only, excludes listening/TTS), `utterances`,
`userWords`, `corrections`, `speechRateWpm` (null when duration unknown),
`avgUtteranceWords`, `errorsPer100` (nullable), `vocabVariety` (nullable),
`recallRate` (from graded reviews only, nullable). `metricLimits` documents
each metric's limits; missing data yields `null`, never a fabricated score.
`weeklySummary` and `suggestedNextStep` (deterministic priority: due reviews >
high error rate > low recall > free conversation + roleplay).

**Pronunciation** (`pronunciation_practice.dart`): two modes — `limited`
(transcript-similarity drills, labelled "text-match estimates") and `provider`
(integration seam `AcousticAssessor` for a future acoustic provider; falls back
to limited and says so until configured). `contrastDrills`: very/wary, vine/
wine, ship/sheep, full/fool, photograph/photography, sentence-stress rhythm.
`textMatchScore` and `repeatSimilarity` (Levenshtein) return 0–100 labelled
estimates, **not** phoneme scores. `feedbackFor` gives qualitative guidance.

**Practice library** (`practice_library.dart`): static data + deterministic
builders; the AI improvises within a scenario (follow-ups reference the user's
last answer).
- 9 roleplay scenarios: job interview, HR round, college presentation & viva,
  group discussion, workplace meeting, travel & airport, restaurant &
  everyday, social conversation, IELTS-style speaking, workplace conversation.
  Each has id, title, objective, difficulty, aiRole, context, boundaries,
  criteria, completion condition, feedback template.
- `scenarioPrompt`: builds a level-aware roleplay instruction.
- `interviewPrompt`: adaptive mock interview from role + optional job
  description (clipped to 2,000 chars) + topic + notes.
- 3 deterministic branching stories (resumable `StoryState`): missed
  connection (airport), college fest volunteer, first work task. Learner picks
  choices or speaks freely; "Continue by voice →" starts a voice call in that
  mode.
- `dailyMission`: 5/10/15-minute sessions, reproducible for tests — revision
  of top weakness, vocab review, warm-up, targeted lesson, chat, feedback
  summary; trims chat minutes to fit the budget.
- `offlineBundle`: 5 cached lessons (present simple, didn't + base verb,
  interested in + -ing, 30-second self-introduction) usable with no network.
- `observeConversation`: folds one finished conversation into durable learning
  state — parses correction suffixes (≤ 5 per conversation), counts one error
  per assistant correction, extracts ≤ 3 vocab candidates, updates the streak,
  runs `maybePromote`. Returns the updated profile; vocab inserts happen via a
  caller-supplied `onVocab` callback.

**Learning hub** (`learning_screen.dart`): Today's mission, vocabulary review
(graded SRS with "Forgot / Knew it"), save a word, roleplay list, interview
coach (role + job description), interactive story mode, pronunciation box
(contrast drills), offline lessons, progress box (sessions, estimated speaking
minutes, grammar flags per 100 words, vocab recall %, streak, next step), and
privacy (delete learning data; conversations stay in history).

### 2.8 Settings & configuration (`settings_store.dart`, `config.dart`)

`ApiConfig` (a BYOK profile):
- `apiKey`: user's OpenRouter key. Required; `isConfigured` = non-empty.
- `model`: optional LLM override; empty = `LYRA_CONFIG.defaultModel`.
- `fishUrl`: Fish Speech base (e.g. `https://api.fish.audio` or a self-hosted
  `https://host`).
- `fishKey`: Fish Speech API key; empty = unauthenticated self-hosted server.
- `ttsVoice`: optional Fish Speech `reference_id`.
- `speechRate`: android-TTS fallback rate (0.1–1.0).
- `language`: STT locale, default `en_US`.
- `fishEnabled`: true when a URL, key, or build-time server URL is configured.
- `fishBaseUrl`: `fishUrl` > cloud (if a key is present) > baked server URL.

Storage (Android secure storage via `flutter_secure_storage`):
- `lyra_configs` — JSON list of `ApiConfig`.
- `lyra_active_index` — active profile index.
- Legacy keys `lyra_api_key` / `lyra_model` / `lyra_voice` are read and
  carried forward on first launch (migration), then collapsed into the new
  shape. Legacy `backendUrl`/`baseUrl` values are deliberately dropped so a
  retired `http://10.0.2.2:8000` FastAPI URL is never reused as a Fish target.

Build-time overrides (no secrets compiled in — keys are entered by the user in
Settings):

```bash
flutter build apk --release \
  --dart-define=LYRA_OPENROUTER_BASE_URL=https://openrouter.ai/api/v1 \
  --dart-define=LYRA_MODEL=openai/gpt-4o-mini \
  --dart-define=LYRA_FISH_CLOUD_URL=https://api.fish.audio \
  --dart-define=LYRA_FISH_SERVER_URL=https://your-fish-host
```

`adb install -r` keeps history, settings, and the stored OpenRouter key;
bumping `version:` in `pubspec.yaml` is all an in-place update needs.

### 2.9 Error handling & cancellation (`lyra_error.dart`)

`LyraErrorCode`: `noInternet`, `openRouterNotConfigured`,
`openRouterAuth`, `openRouterRateLimit`, `openRouterTimeout`,
`openRouterUnavailable`, `openRouterBadRequest`, `fishAuth`, `fishTimeout`,
`fishUnavailable`, `fishBadAudio`, `ttsFallback`, `cancelled`, `unknown`.

Only transient failures are retried (408/429/5xx + transport). 400/401/403/404/422
are terminal and shown immediately. `LyraException` carries `(code, message)`
and only `message` is ever shown to the user — keys, provider bodies, and
stack traces stay inside the app.

`CancelToken` is cooperative cancellation shared by STT/TTS/HTTP turns: it
aborts the in-flight socket so no stale reply can be appended or spoken after
the conversation state moved on.

User-facing vocabulary (from README):
| Code | Shown to the user |
| --- | --- |
| `NO_INTERNET` | Internet connection unavailable. Check Wi-Fi or mobile data. |
| `OPENROUTER_AUTH` | OpenRouter API key is invalid. Check it in Settings. |
| `OPENROUTER_RATE_LIMIT` | OpenRouter rate limit reached. Wait a moment and retry. |
| `OPENROUTER_TIMEOUT` | OpenRouter took too long to answer. Try again. |
| `OPENROUTER_UNAVAILABLE` | OpenRouter is temporarily unavailable. |
| `OPENROUTER_BAD_REQUEST` | Selected model is unavailable / request rejected. |
| `FISH_*` | Fish voice unavailable. Using phone voice instead. |

### 2.10 Network architecture & connectivity

```text
phone (any network)  --HTTPS--> OpenRouter        # POST /chat/completions
                      --HTTPS--> Fish Speech      # POST {base}/v1/tts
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

Permissions: `android/app/src/main/AndroidManifest.xml`
(`INTERNET`, `RECORD_AUDIO`, `BLUETOOTH`, `BLUETOOTH_CONNECT`) and iOS usage
strings in `ios/Runner/Info.plist`.

### 2.11 Optional backend (`backend/`) — server-side deployment, not used by the app

A FastAPI gateway that can sit between the phone and OpenRouter / Fish Speech.
Useful for proxying, caching, or server-side rate limiting. Not required;
nothing in `lib/` calls it.

| File | Responsibility |
| --- | --- |
| `app/main.py` | App factory, X-Request-ID middleware, access logs, CORS (refuses `*` in production), 256 KiB body cap, unhandled-error envelope `BACKEND_UNAVAILABLE`, auth hook marked |
| `app/routes.py` | `GET /api/v1/health`, `GET /api/v1/ready`, `POST /api/v1/chat/completions`, `POST /api/v1/tts`, `GET /api/v1/tts/status`, learning endpoints (`/learning/correction/parse`, `/learning/vocab/review`, `/learning/analytics/summary`) |
| `app/openrouter.py` | Sole provider client; normalized codes `AI_AUTH_FAILED\|AI_RATE_LIMITED\|AI_TIMEOUT\|AI_BAD_REQUEST\|AI_PROVIDER_UNAVAILABLE` |
| `app/prompt.py` | `SYSTEM_PROMPT`, `MAX_TURNS` (server source of truth) |
| `app/schemas.py` | Pydantic request/response validation |
| `app/config.py` | `os.environ` settings; `.env` gitignored |
| `app/fish.py` | `FishError`, `synthesize` (server / cloud / disabled modes) |
| `app/learning.py` | `parse_correction_suffix`, `sm2_review`, `summarize_sessions` |
| `app/rate_limit.py` | In-memory per-IP sliding window (per-instance; no Redis by design) |

Key modes: BYOK per-request `user_api_key` (memory-only, wins) / server
`OPENROUTER_API_KEY` / neither → `401 AI_AUTH_FAILED`. Client-sent `system`
messages are dropped; the server prompt is authoritative. Deferred by design:
DB (history stays on-device), auth (hook present), streaming (SSE shape
documented in `backend/README.md`), server sessions.

Dev URL: emulator `http://10.0.2.2:8000`; physical device = PC LAN IP. VPN
model: device VPN only needs to reach the backend; the provider path originates
at the backend host.

### 2.12 Storage & persistence

| Store | Tech | What | Survives restart? |
| --- | --- | --- | --- |
| API profiles | `flutter_secure_storage` (`lyra_configs`, `lyra_active_index`) | baseUrl, key, model, Fish URL/key/voice, rate, language | Yes (encrypted) |
| Conversations | `path_provider` JSON files, atomic writes | id, title (first user message ≤ 40 chars), timestamps, full `messages[]` | Yes |
| Learner profile | atomic JSON `appDocuments/lyra_learning/profile.json` | CEFR, goals, errors, outcomes, style, streak, due skills | Yes |
| Vocabulary | atomic JSON `appDocuments/lyra_learning/vocab.json` | entries + SM-2-lite schedule (bounded at 500) | Yes |
| In-call history | `CallEngine.history` (in-memory) | current turn context (last 10 sent per request) | No — cleared on `endCall`; lost if the app is killed before end call |
| Temp TTS audio | temp dir `.wav`, deleted after playback | one utterance | No |

Raw audio is never stored: Fish temp files are deleted after playback and
speech persists as text only. API keys stay in secure storage and go only to
their providers.

### 2.13 Testing & verification status

**App tests** (`flutter test`): 41 passed. Cover the OpenRouter client
(request shape, system prompt, 10-turn window, retry on 408/429/5xx, no retry
on 400/401/404, timeout, malformed body, transport failure, cancellation,
profile fallback, no key in the body), the TTS abstraction (Fish
success/timeout/unavailable/401/bad-audio/interrupted, temp-file cleanup,
Android fallback contract), the call engine (one request per turn, barge-in,
stale-reply rejection, voice fallback, recognizer dropout, end call), history
(load, save, malformed-file quarantine, atomic write, limit), and the learning
layer (`test/learning_test.dart`: correction parsing/classification/style
gating/offline rules, planner priority/streak/promotion bounds, SRS grading/
due dates/dedup, measured-only analytics with null-not-fabricated missing
data, pronunciation-estimate labelling, mission budgets, deterministic stories,
repeat-without-request / simpler-with-clean-history / session-prompt voice
commands).

**Backend tests** (`python -m pytest tests -q`): 23 passed, mocked transport,
no key/network.

**Verified in the last session** (`LYRA_CURRENT_STATE.md`):
- `flutter analyze`: no issues
- `flutter test`: 41 passed
- backend `pytest`: 23 passed
- Release APK built (48.3 MB) with `LYRA_BACKEND_URL` dart-define
- Docker image `lyra-backend` built; container start healthy
- `GET /health`, `/api/v1/health`, `/api/v1/ready`: 200
- `GET /api/v1/tts/status` (FISH_MODE=server): `available:true`
- `POST /api/v1/tts`: 200 `audio/wav`, valid RIFF; with the speech service
  down: 502 `TTS_UNAVAILABLE`
- `POST /api/v1/chat/completions` reaching OpenRouter: real HTTPS request
  observed in logs, 401 from provider (placeholder key)

**Not verified (needs hardware or credentials):**
- Real LLM reply end-to-end (needs a valid `OPENROUTER_API_KEY`)
- Fish Speech on real weights (needs a GPU host, ~12–24 GB VRAM)
- Voice on a physical Android device: STT, playback, barge-in, history
- VPN matrix on a college network
- Streaming: intentionally not implemented; measure turn latency first

---

## 3. What we're planning to do

### 3.1 Near term — verify and harden

1. **Real end-to-end voice test on a physical device** with a valid OpenRouter
   key: STT → LLM → TTS → auto-listen loop, barge-in, history save. This is
   the one item explicitly marked "not run — needs a human with a microphone."
2. **Fish Speech on real weights**: stand up a GPU host (~12–24 GB VRAM,
   `--bnb4` ~12 GB) or use the Fish Audio cloud, configure a Fish key/URL in
   Settings, and confirm high-quality synthesis replaces the `flutter_tts`
   fallback.
3. **VPN matrix on college network** (scenarios A–F): confirm the direct-
   from-phone path works when the device VPN is on/off and on restricted
   college Wi-Fi, since STT and provider egress can be blocked differently.
4. **Measure turn latency** (STT 5s pause + non-stream LLM + full TTS
   synthesis + blocking playback) before deciding whether to add streaming.
5. **iOS permissions check**: verify `NSMicrophoneUsageDescription` and
   `NSSpeechRecognitionUsageDescription` in `ios/Runner/Info.plist` before any
   iOS release.
6. **Docker image build-test**: the image was built but the daemon was down at
   verification time, so a full `docker build` + deploy test remains.

### 3.2 Medium term

1. **Streaming (deferred by design)**: once latency is measured, consider
   streaming LLM tokens and/or TTS chunking so the user hears the start of a
   reply sooner. This touches `openrouter_service.dart` (non-streaming today)
   and `tts_service.dart` (blocking playback today).
2. **Server-side deployment**: ship the optional FastAPI backend behind a real
   host with explicit `CORS_ORIGINS`, server `OPENROUTER_API_KEY`, and auth
   middleware (hook already present in `backend/app/main.py`). Add Redis-backed
   rate limiting if multiple replicas are needed (currently per-instance,
   in-memory).
3. **Cross-call memory / server sessions**: today each call starts with empty
   history (saved files are never re-loaded as context). The learning profile
   persists across calls, but the conversation memory doesn't. Decide whether
   to load recent history as context at call start.
4. **Acoustic pronunciation provider**: implement `AcousticAssessor` against a
   cloud speech-assessment API so pronunciation drills produce real phoneme
   scores instead of text-match estimates.
5. **Polish the rough edges found in review**: wire the dead `_stripEmoji`
   (now `tts_sanitize.dart` is applied in `call_engine.dart` — confirm it's
   actually used on every TTS input), ensure Kokoro/Fish speak-failure falls
   back cleanly at speak time, and await settings persistence on delete.

### 3.3 Deferred by design (not planned for v1)

- User auth / accounts (auth hook exists but is not wired)
- Server-side database (history and learning stay on-device)
- Real IELTS band scores (practice estimates only, explicitly labelled)
- Notifications, streaks UI beyond the counter, i18n
- A first-party Lyra server as the default path (the app ships direct-to-
  provider; the backend remains optional)

---

## 4. Architecture rules to preserve

1. **No provider URL, Bearer token, or provider SDK in `lib/` beyond the
   configured OpenRouter base.** The phone calls OpenRouter and Fish Speech
   directly (or via the optional backend if deployed). Keys live in secure
   storage and are sent only to their providers per request.
2. **The system prompt is a single source of truth.** `lib/services/lyra_prompt.dart`
   holds `systemPrompt` on the client; `backend/app/prompt.py` holds
   `SYSTEM_PROMPT` for the optional backend. Edit both together if the
   personality changes.
3. **`FISH_MODE=disabled` must always keep chat working.** The app falls back
   to `flutter_tts`. Any change that breaks the fallback path is a regression.
4. **Env vars are the whole deploy interface.** No secrets in code, images, or
   logs.
5. **No streaming today.** Turn latency must be measured before streaming is
   added.
6. **Cancellation spans STT + HTTP + TTS together.** Adding barge-in/interrupt
   requires the turn-id guard + `CancelToken` to stay consistent across all
   three.
7. **Secure-storage key names are migration boundaries.** `lyra_configs`,
   `lyra_active_index` (legacy `lyra_api_key`/`lyra_model`/`lyra_voice`) —
   changing them breaks stored keys for existing users.
8. **Chat file schema (`ChatConversation` JSON) and the learning profile
   JSON are durable user data.** Changing them requires a migration path.

---

## 5. Known limitations & risks

- Turn latency is additive: STT 5s silence window + non-streaming LLM round-
  trip + full-reply TTS synthesis + blocking playback. No streaming anywhere.
- Fish Speech S2 needs ~12–24 GB VRAM (`--bnb4` ~12 GB), so it runs on a GPU
  host or the Fish cloud, never on the phone.
- Backend rate limiting is per-instance and in-memory (fine for one replica).
- No user auth; each call starts with empty conversation history (the learning
  profile persists, but cross-call conversation memory does not).
- `temperature`/`max_tokens` are fixed at 0.9 / 256 on the client.
- TTS is non-streaming: the whole reply is synthesized before playback.
- iOS mic/speech permissions not yet verified for release.
- Docs in the repo contain a historical pre-backend description
  (`LYRA_PROJECT_CONTEXT.md §1–32`, marked SUPERSEDED) and an intermediate
  backend-only description (`LYRA_CURRENT_STATE.md` rule #1). Where they
  disagree with `README.md` and the actual `lib/` code, `README.md` + code
  win: the shipped client calls providers directly, and `backend/` is optional.

---

## 6. How to build & run

### App

```bash
flutter pub get
flutter run                     # dev (Android device/emulator with a mic)
flutter build apk --release     # output: build/app/outputs/flutter-apk/app-release.apk
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

In the app: **Settings → OpenRouter API Key** → paste your `sk-or-v1-…` key.
Stored in Android secure storage and sent only to OpenRouter per request.
**Model** is optional — a fast default is used when empty. Nothing else is
required: no server URL, no LAN IP, no PC.

Learning: **Settings → Learning** sets correction style (gentle/balanced/
detailed), estimated CEFR level, goals and daily minutes. The **Learn · Practice
· Review** link under the status line opens the learning hub: today's mission,
due-word review with grading, 10 roleplay scenarios, interview coach, story
mode, pronunciation drills, offline lessons, measured progress, and learning-
data deletion. Each finished call folds its corrections and vocabulary into
your profile automatically; raw audio is never stored.

### Optional backend

```bash
cd backend
python -m venv .venv
.venv\Scripts\activate          # mac/Linux: source .venv/bin/activate
pip install -r requirements.txt
copy .env.example .env          # mac/Linux: cp .env.example .env
uvicorn app.main:app --port 8000
docker build -t lyra-backend ./backend
```

See `backend/README.md` for its env vars and API.

### Testing

```bash
flutter analyze          # expect: no issues
flutter test             # app-side tests (41 passed)
cd backend && python -m pytest tests -q   # optional backend (23 passed)
```

---

## 7. Stack summary

**Client:** Flutter / Material 3, Dart 3.10.1; `provider` + `ChangeNotifier`;
`speech_to_text` (STT), `flutter_tts` (fallback TTS), `just_audio` (playback),
`http` (OpenRouter/Fish clients), `flutter_secure_storage` (keys),
`path_provider` (files), `google_fonts` (Caveat).

**Voice:** OS STT (`en_US`, partials, 5s pause) → OpenRouter (non-stream,
last-10 turns, temp 0.9, max 256) → Fish Speech TTS (primary, remote HTTPS)
/ `flutter_tts` (fallback) → speaker; barge-in + stale-turn rejection via
`CancelToken` + monotonic turn id.

**Learning:** deterministic planner (CEFR, goals, error counts, streak),
correction-suffix parsing + rule-based offline fallback, vocab SM-2-lite SRS,
measured-only fluency analytics, limited pronunciation drills, 10 roleplay
scenarios, mock interview, 3 branching stories, daily missions, offline
lessons; all persisted in atomic JSON under `appDocuments/lyra_learning/`.

**Backend (optional):** Python + FastAPI, Pydantic, Dockerized; OpenRouter
provider client, Fish TTS gateway, per-IP rate limiting, BYOK or server key,
auth hook present but unwired.

**Tests:** 41 Flutter tests pass; 23 backend tests pass; `flutter analyze`
clean.