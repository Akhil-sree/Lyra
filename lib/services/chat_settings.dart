import 'dart:convert';

import 'languages.dart';
import 'tutor_prefs.dart';

/// The choices that belong to one chat, saved with it. Everything else, such
/// as the waiting time or the name on the call screen, is the same for all.
Map<String, String> chatMeta(TutorPrefs p) => {
      'conversation': p.languages.conversation,
      'target': p.languages.target,
      'explanation': p.languages.explanation,
      'settings': jsonEncode({
        'languages': p.languages.toJson(),
        'tone': p.tone,
        'corrections': p.corrections.name,
      }),
    };

/// [now] with the choices saved in [meta]. Chats from before these were saved
/// have only their languages, or nothing, and use today's settings instead.
TutorPrefs withChatSettings(TutorPrefs now, Map<String, String> meta) {
  try {
    final j = jsonDecode(meta['settings'] ?? '') as Map;
    final saved = TutorPrefs.fromJson(j);
    return now.copyWith(
        languages: saved.languages,
        tone: saved.tone,
        corrections: saved.corrections);
  } catch (_) {
    String? code(String key) =>
        meta[key] == null ? null : languageOf(meta[key]).code;
    return now.copyWith(
        languages: now.languages.copyWith(
            conversation: code('conversation'),
            target: code('target'),
            explanation: code('explanation')));
  }
}
