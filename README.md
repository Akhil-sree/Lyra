# Lyra — AI voice language tutor

[![CI](https://github.com/Akhil-sree/Lyra/actions/workflows/ci.yml/badge.svg)](https://github.com/Akhil-sree/Lyra/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-black.svg)](LICENSE)

Practise a language by talking, on what looks like an ordinary phone call. Lyra
listens, answers like a friend, and shows separately what you could have said
better. English and 75 other languages. Built with Flutter for Android.

## Download

**[Download the latest APK](https://github.com/Akhil-sree/Lyra/releases/latest)** (Android 7.0 or newer)

1. Open the APK on your phone. Android may ask you to allow installing apps from
   your browser.
2. Get your own API key at <https://openrouter.ai/keys>.
3. Open Lyra, choose your languages, paste the key and tap **Test key and start**.

**The app contains no API key.** Yours is kept in Android's secure storage, left
out of logs, saved chats and backups, and sent only to the AI provider you
choose. OpenRouter may charge you for what you use.

## Features

- **Conversation** — opens the call, follows up, adapts to your level and tone.
  Say or tap *repeat*, *slower*, *simpler*.
- **Looks like a phone call** — a contact name you choose (Settings → Name on
  the call screen), Mute, and the conversation hidden behind **Notes**, where a
  red dot marks a new correction.
- **Continue a chat** — from *Past calls*, with the languages, tone, corrections
  and practice saved with it. After 200 messages the call moves on to a linked
  chat, and Lyra keeps a short summary of the earlier one.
- **English meaning** — replies in another language show what they mean in
  English, under the reply and in past calls.
- **Better versions** — a correct sentence can still get a more professional
  version. If a reply arrives without a check of the sentence, one small extra
  request checks it while Lyra is speaking.
- **Corrections** — original, corrected, natural and professional versions with a
  short reason. Always / important only / after the call / off, and read aloud
  or not.
- **Lessons** — "Teach me machine learning" (or any topic): one concept, one
  question, and it moves on only after a good answer. The position is saved;
  say "continue my lesson" or tap *Resume*.
- **Words** — slang, idioms, phrasal verbs, everyday, professional and interview
  language with tone and usage, saved for spaced review.
- **Languages** — 76, listed in `lib/services/languages.dart`: every major South
  Indian language, most of South and East Asia and Europe, and more. Separate
  choices for native, target, conversation, explanations, corrections, listening
  and voice. Settings warns when the phone lacks one. Sanskrit, Tulu and Konkani
  use the microphone and voice of a related language, because Android has none.
- **Practice** — daily mission, roleplay, interviews, stories, pronunciation
  drills, fixing your own mistakes, and offline lessons.

Levels and scores are practice estimates, not certificates. Pronunciation
feedback compares recognised text only; it does not judge your sound.

## Build it yourself

You need Flutter 3.38.3 and a JDK (17 or 21).

```bash
git clone https://github.com/Akhil-sree/Lyra.git
cd Lyra
flutter pub get
flutter run                     # on a connected phone
flutter build apk --release     # build/app/outputs/flutter-apk/app-release.apk
```

Android Studio setup, JDK errors, signing and the real-phone checklist are in
[docs/ANDROID.md](docs/ANDROID.md).

## Tests

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
cd backend && python -m pytest tests -q   # optional backend
```

The tests use fake microphones, voices and servers, so they need no key. GitHub
runs all of them, and builds the APK, on every push.

## More

- [How it works](docs/ARCHITECTURE.md) — call flow, component map, errors, speed
  and the optional Fish Speech voice
- [Android guide](docs/ANDROID.md)
- [Optional backend](backend/README.md) — a FastAPI gateway the app does not need

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Lyra answers before you finish | Settings → **Lyra answers after** → a longer time. |
| "no … voice" / speech recognition missing | Install that language in Android's text-to-speech or voice typing settings. |
| Build stops with an invalid `JAVA_HOME` | See [docs/ANDROID.md](docs/ANDROID.md). |
| "Internet connection unavailable." | No working network route from the phone. |
| "OpenRouter API key is invalid." | Missing/blank key, or a revoked one — fix it in Settings. |
| "OpenRouter rate limit reached." | Provider quota; wait a moment and retry. |
| "Selected model is unavailable." | The Model field names a model your key cannot use. |
| "Fish voice unavailable. Using phone voice instead." | Fish unreachable/auth/timeout; the call continued on `flutter_tts`. |
| Voice is robotic / slow | That is `flutter_tts`, not Fish Speech — no Fish URL/key is set. |
| Fish server OOMs | S2 needs ~24 GB VRAM (`--bnb4` ~12 GB), or use the Fish cloud. |
| Nothing is spoken after a reply | Both Fish and `flutter_tts` failed; the error banner explains which. |

## License

[MIT](LICENSE)
