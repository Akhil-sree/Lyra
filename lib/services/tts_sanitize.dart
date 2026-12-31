/// TTS input sanitizer. LLM replies are conversational text, but models
/// still emit markdown/emoji/URLs — all of which sound broken when spoken.
/// Semantics are preserved; only formatting/noise tokens are removed.
/// Uses replaceAllMapped (Dart has no $1 backreferences in replaceAll).
String sanitizeForTts(String text) {
  var s = text;
  // Fenced code blocks -> keep a short placeholder, drop the code.
  s = s.replaceAll(RegExp(r'```[\s\S]*?```'), ' (code omitted) ');
  // Inline code, keeping the code text.
  s = _keep(s, RegExp(r'`([^`]*)`'), 1);
  // Images/links -> keep visible text.
  s = s.replaceAllMapped(
      RegExp(r'\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
  // Headings, bold/italic/strike, bullets, numbered lists, quotes, rules.
  s = s.replaceAll(RegExp(r'^#{1,6}\s*', multiLine: true), '');
  s = _keep(s, RegExp(r'(\*\*|__)(.*?)\1'), 2);
  s = _keep(s, RegExp(r'(^|[^*])\*([^*\n]+)\*'), 1, 2);
  s = _keep(s, RegExp(r'(^|[^_])_([^_\n]+)_'), 1, 2);
  s = _keep(s, RegExp(r'~~(.*?)~~'), 1);
  s = s.replaceAll(RegExp(r'^\s*[-*+]\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*\d+\.\s+', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*>\s?', multiLine: true), '');
  s = s.replaceAll(RegExp(r'^\s*([-*_])(\s*\1){2,}\s*$', multiLine: true), '');
  // URLs and emails.
  s = s.replaceAll(RegExp(r'https?://\S+'), '');
  s = s.replaceAll(RegExp(r'\b[\w.+-]+@[\w-]+\.[\w.]+\b'), '');
  // Emoji -> spoken words for common ones, space for the rest.
  const spoken = {
    '😊': 'smile',
    '😂': 'haha',
    '🤣': 'laughing',
    '❤️': 'heart',
    '💕': 'love',
    '👍': 'thumbs up',
    '😍': 'love',
    '🥺': 'please',
    '😢': 'sad',
    '😡': 'angry',
    '😅': 'hehe',
    '🙄': 'whatever',
    '🤝': 'deal',
    '🎉': 'yay',
    '💯': 'hundred',
    '🔥': 'fire',
    '✨': '',
    '🙏': 'please',
  };
  for (final e in spoken.entries) {
    s = s.replaceAll(e.key, e.value);
  }
  s = s.replaceAll(
      RegExp(r'[\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}\u{2B00}-\u{2BFF}\u{FE0F}]',
          unicode: true),
      ' ');
  // Collapse excessive punctuation runs.
  s = s.replaceAllMapped(
      RegExp(r'([!?.]){3,}'), (m) => '${m.group(1)}${m.group(1)}');
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  s = s.trim();
  return s.isEmpty ? text.trim() : s;
}

/// Replace each match with its content group(s) — Dart `replaceAll` has no
/// backreferences, so `$1` would be inserted literally.
/// Keep only the listed capture groups, dropping the delimiter groups.
String _keep(String input, RegExp re, int a, [int? b]) =>
    input.replaceAllMapped(
        re, (m) => '${m.group(a) ?? ''}${b == null ? '' : m.group(b) ?? ''}');

/// Split text into speakable sentences. Keeps delimiters; never returns
/// empty strings.
List<String> splitSentences(String text) {
  final parts = RegExp(r'[^.!?。！？\n]+[.!?。！？]+["\u201d)」]?|\n+|[^.!?。！？\n]+$')
      .allMatches(text)
      .map((m) => m.group(0)!.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  return parts.isEmpty && text.trim().isNotEmpty ? [text.trim()] : parts;
}
