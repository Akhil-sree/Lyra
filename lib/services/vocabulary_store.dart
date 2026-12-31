import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'safe_file.dart';

/// Vocabulary memory with spaced repetition.
///
/// Only useful words are stored: callers (conversation observer, user save)
/// decide what enters; this store dedups, schedules, and drills. Scheduling
/// is deterministic SM-2-lite: grade 0-2 shortens, 3-5 lengthens. The LLM may
/// suggest meanings/examples, but intervals come only from recall grades.
class VocabEntry {
  final String term; // normalized lowercase key
  final String display;
  final String meaning;
  final String example;
  final String context;
  final List<String> synonyms;
  final String pronunciation; // a simple respelling
  final String tone;
  final String usage; // when to use or avoid it
  final String language;
  final int repetitions;
  final double ease; // >= 1.3
  final int intervalDays;
  final String? nextReview; // yyyy-mm-dd
  final String status; // learning|reviewing|mastered
  final int correct;
  final int attempts;

  const VocabEntry({
    required this.term,
    required this.display,
    this.meaning = '',
    this.example = '',
    this.context = '',
    this.synonyms = const [],
    this.pronunciation = '',
    this.tone = '',
    this.usage = '',
    this.language = 'en',
    this.repetitions = 0,
    this.ease = 2.5,
    this.intervalDays = 0,
    this.nextReview,
    this.status = 'learning',
    this.correct = 0,
    this.attempts = 0,
  });

  Map<String, dynamic> toJson() => {
        'term': term,
        'display': display,
        'meaning': meaning,
        'example': example,
        'context': context,
        'synonyms': synonyms,
        'pronunciation': pronunciation,
        'tone': tone,
        'usage': usage,
        'language': language,
        'repetitions': repetitions,
        'ease': ease,
        'intervalDays': intervalDays,
        'nextReview': nextReview,
        'status': status,
        'correct': correct,
        'attempts': attempts,
      };

  factory VocabEntry.fromJson(Map<String, dynamic> j) => VocabEntry(
        term: (j['term'] as String? ?? '').toLowerCase(),
        display: j['display'] as String? ?? '',
        meaning: j['meaning'] as String? ?? '',
        example: j['example'] as String? ?? '',
        context: j['context'] as String? ?? '',
        synonyms: (j['synonyms'] as List? ?? []).whereType<String>().toList(),
        pronunciation: j['pronunciation'] as String? ?? '',
        tone: j['tone'] as String? ?? '',
        usage: j['usage'] as String? ?? '',
        language: j['language'] as String? ?? 'en',
        repetitions: (j['repetitions'] as num?)?.toInt() ?? 0,
        ease: ((j['ease'] as num?)?.toDouble() ?? 2.5).clamp(1.3, 3.0),
        intervalDays: (j['intervalDays'] as num?)?.toInt() ?? 0,
        nextReview: j['nextReview'] as String?,
        status: j['status'] as String? ?? 'learning',
        correct: (j['correct'] as num?)?.toInt() ?? 0,
        attempts: (j['attempts'] as num?)?.toInt() ?? 0,
      );
}

String normalizeTerm(String s) =>
    s.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

/// Candidate filter: skip stopwords, names-ish short tokens, duplicates, and
/// anything already stored. Keeps the store to useful expressions.
bool isWorthSaving(String term, Set<String> existing) {
  final t = normalizeTerm(term);
  if (t.isEmpty || t.length > 60) return false;
  if (existing.contains(t)) return false;
  const stop = {
    'the',
    'a',
    'an',
    'it',
    'is',
    'are',
    'was',
    'were',
    'i',
    'you',
    'we',
    'they',
    'he',
    'she',
    'and',
    'or',
    'but',
    'so',
    'very',
    'really',
    'just',
    'like',
    'yeah',
    'ok',
    'okay',
    'hmm',
    'uh',
    'um'
  };
  if (stop.contains(t)) return false;
  if (RegExp(r'^[a-z]$').hasMatch(t)) return false;
  return true;
}

/// SM-2-lite grade step. [grade] 0..5 (>=3 = recalled). [today] yyyy-mm-dd.
VocabEntry gradeEntry(VocabEntry e, int grade, String today) {
  final g = grade.clamp(0, 5);
  double ease =
      (e.ease + (0.1 - (5 - g) * (0.08 + (5 - g) * 0.02))).clamp(1.3, 3.0);
  int reps = e.repetitions;
  int interval = e.intervalDays;
  if (g < 3) {
    reps = 0;
    interval = 1;
  } else {
    reps += 1;
    if (reps == 1) {
      interval = 1;
    } else if (reps == 2) {
      interval = 6;
    } else {
      interval = (interval * ease).round().clamp(1, 365);
    }
  }
  final attempts = e.attempts + 1;
  final correct = e.correct + (g >= 3 ? 1 : 0);
  final status = reps >= 4 && ease >= 2.2
      ? 'mastered'
      : reps >= 1
          ? 'reviewing'
          : 'learning';
  DateTime next;
  try {
    next = DateTime.parse(today).add(Duration(days: interval));
  } catch (_) {
    next = DateTime.now().add(Duration(days: interval));
  }
  final iso =
      '${next.year.toString().padLeft(4, '0')}-${next.month.toString().padLeft(2, '0')}-${next.day.toString().padLeft(2, '0')}';
  return VocabEntry(
    term: e.term,
    display: e.display,
    meaning: e.meaning,
    example: e.example,
    context: e.context,
    synonyms: e.synonyms,
    pronunciation: e.pronunciation,
    tone: e.tone,
    usage: e.usage,
    language: e.language,
    repetitions: reps,
    ease: ease,
    intervalDays: interval,
    nextReview: iso,
    status: status,
    correct: correct,
    attempts: attempts,
  );
}

List<VocabEntry> dueEntries(List<VocabEntry> all, String today) => all
    .where((e) => e.nextReview == null || e.nextReview!.compareTo(today) <= 0)
    .toList();

/// One drill prompt per exercise kind. Deterministic strings; the spoken
/// answer is graded by the tutor, the grade feeds [gradeEntry].
String drillPrompt(VocabEntry e, String kind) {
  switch (kind) {
    case 'meaning':
      return "Say the meaning of '${e.display}' aloud.";
    case 'sentence':
      return "Use '${e.display}' in a new sentence.";
    case 'cloze':
      final ex =
          e.example.isEmpty ? "I learned '${e.display}' today." : e.example;
      return 'Complete it: ${ex.replaceAll(RegExp(RegExp.escape(e.display), caseSensitive: false), '___')}';
    case 'choose':
      return "Which fits better — '${e.display}' or a simpler word? Say a sentence with it.";
    case 'recall':
      return "Recall '${e.display}' without looking — say its meaning and one sentence.";
    default:
      return "Say '${e.display}' in a new sentence.";
  }
}

class VocabularyStore {
  final Directory? _root;
  String? _dirPath;
  VocabularyStore({Directory? root}) : _root = root;

  Future<String> get _dir async {
    if (_dirPath != null) return _dirPath!;
    final base = _root?.path ??
        '${(await getApplicationDocumentsDirectory()).path}/lyra_learning';
    final d = Directory(base);
    if (!await d.exists()) await d.create(recursive: true);
    _dirPath = base;
    return base;
  }

  Future<List<VocabEntry>> load() async {
    try {
      return await readJsonFile(
              '${await _dir}/vocab.json',
              (j) => (j as List)
                  .map((e) =>
                      VocabEntry.fromJson(Map<String, dynamic>.from(e as Map)))
                  .toList()) ??
          [];
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveAll(List<VocabEntry> entries) async {
    await writeFileAtomically('${await _dir}/vocab.json',
        jsonEncode(entries.map((e) => e.toJson()).toList()));
  }

  /// Insert if new (case-insensitive). Returns true when actually added.
  Future<bool> add(VocabEntry e) async {
    final all = await load();
    final key = normalizeTerm(e.term);
    if (key.isEmpty || all.any((x) => x.term == key)) return false;
    if (all.length >= 500) return false; // bound: oldest learning first out
    all.add(VocabEntry(
      term: key,
      display: e.display.trim().isEmpty ? key : e.display,
      meaning: e.meaning,
      example: e.example,
      context: e.context,
      synonyms: e.synonyms,
      pronunciation: e.pronunciation,
      tone: e.tone,
      usage: e.usage,
      language: e.language,
    ));
    await _saveAll(all);
    return true;
  }

  Future<void> update(VocabEntry e) async {
    final all = await load();
    final key = normalizeTerm(e.term);
    final i = all.indexWhere((x) => x.term == key);
    if (i < 0) return;
    all[i] = e;
    await _saveAll(all);
  }

  Future<void> remove(String term) async {
    final all = await load();
    all.removeWhere((x) => x.term == normalizeTerm(term));
    await _saveAll(all);
  }

  Future<void> clear() async {
    try {
      await deleteFileAndCopies('${await _dir}/vocab.json');
    } catch (_) {}
  }
}
