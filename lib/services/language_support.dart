import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'languages.dart';

/// Whether this phone can hear and speak a language. null = could not tell.
class LanguageSupport {
  final bool? hears;
  final bool? speaks;
  const LanguageSupport({this.hears, this.speaks});

  /// A warning to show, or null when nothing is known to be missing.
  String? warning(String language) => switch ((hears, speaks)) {
        (false, false) =>
          'This phone does not list $language for speech recognition and has no $language voice. Recognition may still work online. Replies will be shown as text unless Fish Speech is set up.',
        (false, _) =>
          'This phone does not list $language for speech recognition. It may still work online.',
        (_, false) =>
          'This phone has no $language voice, so replies will be shown as text unless Fish Speech is set up. You can add a voice in Android Settings, under Text-to-speech.',
        _ => null,
      };
}

/// Explains languages that Android can neither recognise nor speak.
String? borrowNote(Set<String> codes) {
  final notes = [
    for (final l in codes.map(languageOf))
      if (l.borrows != null)
        'Phones cannot hear or speak ${l.name} yet, so Lyra uses ${l.borrows} for the microphone and voice. Expect some words to be misheard or pronounced wrongly.'
  ];
  return notes.isEmpty ? null : notes.join('\n\n');
}

typedef LanguageCheck = Future<LanguageSupport> Function(
    String speechLocale, String voiceLocale);

/// Asks Android. Recognition can only be listed after the microphone
/// permission was granted, so it is reported as unknown before that instead
/// of prompting from the settings screen.
Future<LanguageSupport> checkDeviceLanguage(
    String speechLocale, String voiceLocale) async {
  bool? hears, speaks;
  try {
    final stt = SpeechToText();
    if (await stt.hasPermission) {
      final list = await stt.locales().timeout(const Duration(seconds: 4));
      if (list.isNotEmpty) {
        hears = list
            .any((l) => languageBase(l.localeId) == languageBase(speechLocale));
      }
    }
  } catch (_) {}
  try {
    final r = await FlutterTts()
        .isLanguageAvailable(voiceLocale.replaceAll('_', '-'))
        .timeout(const Duration(seconds: 4));
    if (r is bool) speaks = r;
  } catch (_) {}
  return LanguageSupport(hears: hears, speaks: speaks);
}
