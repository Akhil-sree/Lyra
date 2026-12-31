# Building, installing and releasing Lyra on Android

## Open and run in Android Studio

1. Install Flutter 3.38.3 and the Android Studio plugins **Flutter** and **Dart**.
2. **File → Open** and choose the project root (the folder with `pubspec.yaml`),
   not the `android/` folder.
3. Open a terminal in Android Studio and run `flutter pub get`.
4. On the phone, turn on **Developer options → USB debugging**, connect it and
   accept the prompt.
5. Pick the phone in the device list and press **Run**.

Minimum Android version: 7.0 (API 24).

### "JAVA_HOME is set to an invalid directory"

Gradle needs a JDK (17 or 21) that really exists. Point Flutter at one:

```bash
flutter config --jdk-dir "<folder of an installed JDK>"
```

If the `JAVA_HOME` environment variable names a folder that no longer exists,
correct or remove it too. Restart Android Studio afterwards.

## Build the APKs

```bash
flutter build apk --debug      # build/app/outputs/flutter-apk/app-debug.apk
flutter build apk --release    # build/app/outputs/flutter-apk/app-release.apk
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

The first build downloads the Flutter engine for each processor type (hundreds
of MB). On a slow connection it can look stuck; it is not.

`kotlin.incremental=false` in `android/gradle.properties` is deliberate: Kotlin's
incremental compiler fails on Windows when the project and the Pub cache are on
different drives.

## Sign a release

Without a signing key, release builds are signed with this computer's **debug
key**. That is fine for your own phone but not for the Play Store.

1. Create a key once and back it up. A lost key means no more updates.

   ```bash
   keytool -genkey -v -keystore android/lyra-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias lyra
   ```

2. Copy `android/key.properties.example` to `android/key.properties` and fill in
   your values. Git ignores both files.
3. Build again. The release now uses your key.

Before publishing, also change the package id `com.example.lyra` (the Play Store
refuses `com.example`) and raise `version:` in `pubspec.yaml`. Android refuses to
update an app when its signature or package id changes: uninstall the old one
first, which deletes its history and keys.

## First launch: enter your own key

1. Create a key at <https://openrouter.ai/keys>.
2. Open Lyra, choose your languages, paste the key and tap **Test key and start**.
   Nothing is saved if the test fails, and what you typed stays in the field.
3. Later: **Settings** has *Test connection*, the model, a custom
   OpenAI-compatible endpoint (https only) and *Delete this profile*.

The key is kept in Android secure storage, sent only to the endpoint in that
profile, and left out of logs, saved chats and Android backups. The Fish Speech
key is separate and optional.

## Check on a real phone

Automated tests use fake microphones, voices and servers. These need a person:

- [ ] Microphone permission: allow, deny, then allow again from Android settings.
- [ ] Lyra greets you; a 10-minute conversation keeps working.
- [ ] Pause in the middle of a sentence: Lyra should not cut you off. If she
      does, choose a longer **Lyra answers after** time in Settings.
- [ ] Turn on **Settings → Advanced → Show reply timing** and note the wait, AI and voice
      times on Wi-Fi, mobile data and VPN. Switch network during a call.
- [ ] "What does no cap mean?" is answered at once.
- [ ] Long replies sound smooth where the first sentence ends.
- [ ] Interrupting Lyra, *Repeat*, *Slower* and *Simpler* by button and by voice.
- [ ] "Today I go college and meet my friends" shows a separate correction.
- [ ] Each language you plan to use is understood and spoken. Install missing
      voices in **Android settings → Text-to-speech**, and missing speech
      languages in the Google app's voice settings.
- [ ] "Teach me machine learning": answer, close the app, reopen, resume.
- [ ] With your VPN on: a call works. Turn the connection off in the middle:
      Lyra explains, and *Retry* and *Practise offline* work.
- [ ] Take a phone call, lock the screen, switch apps, then come back.
- [ ] Bluetooth and wired headsets.
- [ ] Install over the previous version: history, words and key are still there.
- [ ] Fish Speech voice, if you use it.
