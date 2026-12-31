import 'dart:convert';

import 'grammar_correction.dart';
import 'languages.dart';
import 'tutor_prefs.dart';

/// Separates what Lyra says from the notes she attaches for the app.
const replyMarker = '[[LYRA]]';

/// A word or expression Lyra taught.
class VocabNote {
  final String term, meaning, pronunciation, example, tone, usage;
  const VocabNote({
    required this.term,
    this.meaning = '',
    this.pronunciation = '',
    this.example = '',
    this.tone = '',
    this.usage = '',
  });

  Map<String, dynamic> toJson() => {
        'term': term,
        'meaning': meaning,
        'pronunciation': pronunciation,
        'example': example,
        'tone': tone,
        'usage': usage,
      };

  static VocabNote? fromJson(Object? j) {
    if (j is! Map) return null;
    final term = _str(j['term'], 60);
    if (term.isEmpty) return null;
    return VocabNote(
      term: term,
      meaning: _str(j['meaning'], 300),
      pronunciation: _str(j['pronunciation'], 80),
      example: _str(j['example'], 300),
      tone: _str(j['tone'], 60),
      usage: _str(j['usage'], 300),
    );
  }
}

enum AnswerResult { correct, partial, wrong, other }

/// What the model reports about the lesson. The app, not the model, decides
/// which concept comes next.
class LessonSignal {
  final AnswerResult? result;
  final String question;
  final List<int> known; // 1-based concept numbers
  final List<String> plan;
  const LessonSignal(
      {this.result,
      this.question = '',
      this.known = const [],
      this.plan = const []});

  static LessonSignal? fromJson(Object? j) {
    if (j is! Map) return null;
    final r = '${j['result']}'.toLowerCase();
    return LessonSignal(
      result: AnswerResult.values.where((v) => v.name == r).firstOrNull,
      question: _str(j['question'], 300),
      known: _list(j['known'])
          .map((n) => n is num ? n.toInt() : int.tryParse('$n'))
          .whereType<int>()
          .toList(),
      plan: _list(j['plan'])
          .map((c) => _str(c, 80))
          .where((c) => c.isNotEmpty)
          .take(10)
          .toList(),
    );
  }
}

class TutorReply {
  /// The natural reply only: this is what is spoken and kept in context.
  final String text;
  final Correction? correction;
  final List<VocabNote> vocab;
  final LessonSignal? lesson;

  /// Lasting things the learner said about themselves.
  final List<String> facts;

  /// Whether the notes really contain a check of the learner's sentence, even
  /// one that found nothing wrong. Without it the sentence was never checked.
  final bool checked;

  /// What [text] means in English, when Lyra spoke another language.
  final String english;
  const TutorReply(this.text,
      {this.correction,
      this.vocab = const [],
      this.lesson,
      this.facts = const [],
      this.checked = false,
      this.english = ''});

  TutorReply withCorrection(Correction? c) => TutorReply(text,
      correction: c,
      vocab: vocab,
      lesson: lesson,
      facts: facts,
      checked: true,
      english: english);

  TutorReply withEnglish(String meaning) => TutorReply(text,
      correction: correction,
      vocab: vocab,
      lesson: lesson,
      facts: facts,
      checked: checked,
      english: meaning);
}

/// Splits a model reply into speech and notes. Models do not always follow the
/// format, so anything unreadable is dropped rather than read aloud, and the
/// older "(By the way — we say ...)" suffix still works.
TutorReply parseTutorReply(String raw, {String userText = ''}) {
  final cut = _notesStart(raw);
  var text = (cut < 0 ? raw : raw.substring(0, cut)).trim();
  final notes = cut < 0 ? null : _decode(raw.substring(cut));

  var correction = _correction(notes?['correction'], userText);
  final suffix = parseCorrectionSuffix(text);
  if (suffix != null) {
    correction ??= suffix;
    text = stripCorrectionSuffix(text);
  }
  final checked = correction != null;
  if (correction != null && !worthShowing(correction)) correction = null;
  return TutorReply(
    text,
    checked: checked,
    correction: correction,
    vocab: _list(notes?['vocab'])
        .map(VocabNote.fromJson)
        .whereType<VocabNote>()
        .take(3)
        .toList(),
    lesson: LessonSignal.fromJson(notes?['lesson']),
    facts: _facts(notes?['facts']),
    english: _english(notes, text),
  );
}

/// Repeating an English reply under itself would help nobody.
String _english(Map? notes, String text) {
  final meaning = _str(notes?['english'], 2000);
  return differs(meaning, text) ? meaning : '';
}

/// Whether two texts differ in more than punctuation and capitals.
bool differs(String a, String b) => _plain(a) != _plain(b);

/// Reads the answer to a separate request for the meaning of [text].
String parseEnglish(String raw, String text) => _english(_decode(raw), text);

/// The English meaning as soon as it has arrived, before the other notes.
String englishSoFar(String raw) {
  final m = RegExp(r'\{\s*"english"\s*:\s*("(?:[^"\\]|\\.)*")').firstMatch(raw);
  if (m == null) return '';
  try {
    return _str(jsonDecode(m.group(1)!), 2000);
  } catch (_) {
    return '';
  }
}

/// Reads the answer to a separate check of one sentence. Null when there is
/// nothing to show, or nothing readable.
Correction? parseCheck(String raw, String userText) {
  final j = _decode(raw);
  final c = _correction(j?['correction'] ?? j, userText);
  return c != null && worthShowing(c) ? c : null;
}

/// The part of a reply that is still arriving which can already be spoken.
/// [done] is true once the notes have begun, so no more speech will follow.
/// Always the start of the text [parseTutorReply] gives for the whole reply.
({String text, bool done}) spokenSoFar(String raw) {
  final s = raw.trimLeft();
  final notes = [
    for (final m in _notes.map((re) => re.firstMatch(s)))
      if (m != null) m.start
  ];
  if (notes.isNotEmpty) {
    final text = s.substring(0, notes.reduce((a, b) => a < b ? a : b)).trim();
    return (text: stripCorrectionSuffix(text), done: true);
  }
  // An older-style correction is read separately, never as part of the reply.
  final aside = s.indexOf(RegExp(r'\(\s*by the way', caseSensitive: false));
  final text = aside < 0 ? s : s.substring(0, aside);
  var end = 0;
  for (final m in _sentenceEnd.allMatches(text)) {
    final before = text.substring(0, m.end);
    if (_abbreviation.hasMatch(text.substring(0, m.start)) ||
        '**'.allMatches(before).length.isOdd ||
        '`'.allMatches(before).length.isOdd) {
      continue;
    }
    end = m.end;
  }
  // One tiny word followed by a pause sounds worse than a short wait.
  final first = text.substring(0, end);
  return (text: end < 15 && countWords(first) < 4 ? '' : first, done: false);
}

/// Chinese and Japanese put no space after a sentence.
final _sentenceEnd = RegExp(
    r'[.!?…।॥؟۔።။។]+["\u201d\u2019)*]*(?=\s)|[。！？]+["\u201d\u2019」』）)*]*');

final _abbreviation =
    RegExp(r'(?:^|\s)(?:Mr|Mrs|Ms|Dr|St|vs|e\.g|i\.e|[A-Z]|\d+)$');

final _notes = [
  RegExp(r'(?:```\w*\s*)?\[\[\s*LYRA', caseSensitive: false),
  RegExp(r'(?:```\w*\s*)?\{\s*"(?:english|correction|vocab|lesson|facts)"\s*:'),
];

int _notesStart(String raw) {
  for (final re in [
    ..._notes,
    // Cut off by the token limit in the middle of the marker.
    RegExp(r'\[\[?(?:L(?:Y(?:RA?)?)?)?$', caseSensitive: false),
  ]) {
    final m = re.firstMatch(raw);
    if (m != null) return m.start;
  }
  return -1;
}

Map? _decode(String tail) {
  final a = tail.indexOf('{'), b = tail.lastIndexOf('}');
  if (a < 0 || b < a) return null;
  try {
    final j = jsonDecode(tail.substring(a, b + 1));
    return j is Map ? j : null;
  } catch (_) {
    return null;
  }
}

Correction? _correction(Object? j, String userText) {
  if (j is! Map) return null;
  var corrected = _str(j['corrected'], 600);
  if (corrected.isEmpty &&
      _str(j['professional'], 600).isEmpty &&
      _str(j['natural'], 600).isEmpty) {
    return null;
  }
  // Quote the learner, not the model's memory of the learner.
  final claimed = _str(j['original'], 600);
  final original = userText.trim().isEmpty ||
          (claimed.isNotEmpty && _plain(userText).contains(_plain(claimed)))
      ? claimed
      : userText.trim();
  if (original.isEmpty) return null;
  if (corrected.isEmpty) corrected = original;
  final mistake = _plain(original) != _plain(corrected);
  final category = _str(j['category'], 40).toLowerCase();
  String? optional(String key) {
    final v = _str(j[key], 600);
    return v.isEmpty || _plain(v) == _plain(corrected) ? null : v;
  }

  return Correction(
    original: original,
    corrected: corrected,
    category: !mistake
        ? 'suggestion'
        : category.isEmpty || category == 'none'
            ? classifyError(original, corrected)
            : category,
    explanation: _str(j['explanation'], 500),
    naturalAlternative: optional('natural'),
    advancedAlternative: optional('advanced'),
    professionalAlternative: optional('professional'),
    interrupt: mistake && j['important'] == true,
    confidence: 0.7,
  );
}

/// Speech recognition adds no punctuation, so differences in punctuation or
/// capitals are not the learner's mistakes.
bool changesWording(Correction c) => _plain(c.original) != _plain(c.corrected);

/// A mistake, or a better way to say something that was already correct.
bool worthShowing(Correction c) =>
    changesWording(c) || betterVersion(c) != null;

/// The version to suggest when the sentence had no mistake.
String? betterVersion(Correction c) =>
    c.professionalAlternative ?? c.naturalAlternative;

String _plain(String s) => s
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// The correction to keep under [mode], or null. [seen] is how often this kind
/// of mistake has happened before.
Correction? correctionFor(CorrectionMode mode, Correction? c, {int seen = 0}) =>
    switch (mode) {
      CorrectionMode.off => null,
      CorrectionMode.important =>
        c != null && (c.interrupt || seen >= 3) ? c : null,
      _ => c,
    };

/// A history message. Extra details travel as one JSON string, so messages
/// stay `Map<String, String>` and older saved chats load unchanged.
Map<String, String> assistantMessage(TutorReply reply) {
  final data = {
    if (reply.correction != null) 'correction': reply.correction!.toJson(),
    if (reply.vocab.isNotEmpty)
      'vocab': [for (final v in reply.vocab) v.toJson()],
    if (reply.facts.isNotEmpty) 'facts': reply.facts,
    if (reply.english.isNotEmpty) 'english': reply.english,
  };
  return {
    'role': 'assistant',
    'content': reply.text,
    if (data.isNotEmpty) 'data': jsonEncode(data),
  };
}

Map _data(Map<String, String> message) {
  try {
    final j = jsonDecode(message['data'] ?? '{}');
    return j is Map ? j : const {};
  } catch (_) {
    return const {};
  }
}

/// The correction stored with a message, in the current or the older format.
Correction? correctionOf(Map<String, String> message) {
  final j = _data(message)['correction'];
  if (j is Map) return Correction.fromJson(j);
  return parseCorrectionSuffix(message['content'] ?? '');
}

List<VocabNote> vocabOf(Map<String, String> message) =>
    _list(_data(message)['vocab'])
        .map(VocabNote.fromJson)
        .whereType<VocabNote>()
        .toList();

/// The English meaning stored with a message, or an empty string.
String englishOf(Map<String, String> message) =>
    _str(_data(message)['english'], 2000);

List<String> factsOf(Map<String, String> message) =>
    _facts(_data(message)['facts']);

List<String> _facts(Object? v) => _list(v)
    .map((f) => _str(f, 80))
    .where((f) => f.isNotEmpty)
    .take(2)
    .toList();

/// Adds [more] to [facts] without repeats. The oldest make room.
List<String> mergeFacts(List<String> facts, Iterable<String> more) {
  final all = [...facts];
  for (final f in more) {
    all
      ..removeWhere((x) => _plain(x) == _plain(f))
      ..add(f);
  }
  return all.length > maxFacts ? all.sublist(all.length - maxFacts) : all;
}

const maxFacts = 8;

String _str(Object? v, int max) {
  if (v is! String) return '';
  final s = v.trim();
  return s.length > max ? s.substring(0, max) : s;
}

List _list(Object? v) => v is List ? v : const [];
