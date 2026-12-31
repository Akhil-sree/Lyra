import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'safe_file.dart';

/// Persistent learner profile + long-term learning memory.
///
/// Covers: adaptive engine profile (CEFR estimate, goals, weaknesses),
/// learning memory (recurring mistakes, objectives, outcomes), daily habit
/// prefs, feedback style. Deterministic rules only — the LLM generates
/// conversational content, never scheduling or levelling decisions.
///
/// Storage: one JSON file under appDocuments/lyra_learning/profile.json
/// (non-secret; API keys stay in secure storage). Bounded: error counts and
/// history lists are capped so the file cannot grow without limit.
enum FeedbackStyle { gentle, balanced, detailed }

enum CefrLevel { a1, a2, b1, b2, c1, c2 }

String cefrLabel(CefrLevel l) => l.name.toUpperCase();

FeedbackStyle feedbackStyleFrom(String? s) => FeedbackStyle.values.firstWhere(
      (e) => e.name == (s ?? '').toLowerCase(),
      orElse: () => FeedbackStyle.balanced,
    );

CefrLevel cefrFrom(String? s) {
  final v = (s ?? '').toUpperCase();
  return CefrLevel.values.firstWhere(
    (e) => e.name.toUpperCase() == v,
    orElse: () => CefrLevel.a1,
  );
}

/// What one day of speaking looked like. Counts only, no text.
class PracticeSample {
  final String date; // yyyy-mm-dd
  final int turns, words, errors;
  const PracticeSample(this.date,
      {this.turns = 0, this.words = 0, this.errors = 0});

  PracticeSample operator +(PracticeSample o) => PracticeSample(date,
      turns: turns + o.turns,
      words: words + o.words,
      errors: errors + o.errors);

  Map<String, dynamic> toJson() =>
      {'date': date, 'turns': turns, 'words': words, 'errors': errors};

  factory PracticeSample.fromJson(Map j) => PracticeSample('${j['date']}',
      turns: (j['turns'] as num?)?.toInt() ?? 0,
      words: (j['words'] as num?)?.toInt() ?? 0,
      errors: (j['errors'] as num?)?.toInt() ?? 0);
}

class LearnerProfile {
  final CefrLevel estimatedLevel;
  final bool levelAssessed; // false = onboarding guess, needs assessment
  final List<String> goals;
  final Map<String, int> errorCounts; // category -> occurrences
  final Map<String, int> lessonOutcomes; // objective -> completions
  final FeedbackStyle feedbackStyle;
  final String difficulty; // easy|normal|hard, learner-chosen
  final int dailyGoalMinutes; // 5|10|15
  final int streakDays;
  final String? lastPracticeDate; // yyyy-mm-dd
  final List<String> recentObjectives;
  final List<String> skillsDue;

  /// One entry per practice day, newest last.
  final List<PracticeSample> samples;

  /// Speech since the level last changed: the evidence for the next change.
  final PracticeSample evidence;

  /// Completed lessons already used for a level change.
  final int lessonsCounted;

  /// A few things the learner told Lyra, so calls need not repeat them.
  final List<String> facts;

  const LearnerProfile({
    this.estimatedLevel = CefrLevel.a1,
    this.levelAssessed = false,
    this.goals = const [],
    this.errorCounts = const {},
    this.lessonOutcomes = const {},
    this.feedbackStyle = FeedbackStyle.balanced,
    this.difficulty = 'normal',
    this.dailyGoalMinutes = 10,
    this.streakDays = 0,
    this.lastPracticeDate,
    this.recentObjectives = const [],
    this.skillsDue = const [],
    this.samples = const [],
    this.evidence = const PracticeSample(''),
    this.lessonsCounted = 0,
    this.facts = const [],
  });

  LearnerProfile copyWith({
    CefrLevel? estimatedLevel,
    bool? levelAssessed,
    List<String>? goals,
    Map<String, int>? errorCounts,
    Map<String, int>? lessonOutcomes,
    FeedbackStyle? feedbackStyle,
    String? difficulty,
    int? dailyGoalMinutes,
    int? streakDays,
    String? lastPracticeDate,
    List<String>? recentObjectives,
    List<String>? skillsDue,
    List<PracticeSample>? samples,
    PracticeSample? evidence,
    int? lessonsCounted,
    List<String>? facts,
  }) =>
      LearnerProfile(
        estimatedLevel: estimatedLevel ?? this.estimatedLevel,
        levelAssessed: levelAssessed ?? this.levelAssessed,
        goals: goals ?? this.goals,
        errorCounts: errorCounts ?? this.errorCounts,
        lessonOutcomes: lessonOutcomes ?? this.lessonOutcomes,
        feedbackStyle: feedbackStyle ?? this.feedbackStyle,
        difficulty: difficulty ?? this.difficulty,
        dailyGoalMinutes: dailyGoalMinutes ?? this.dailyGoalMinutes,
        streakDays: streakDays ?? this.streakDays,
        lastPracticeDate: lastPracticeDate ?? this.lastPracticeDate,
        recentObjectives: recentObjectives ?? this.recentObjectives,
        skillsDue: skillsDue ?? this.skillsDue,
        samples: samples ?? this.samples,
        evidence: evidence ?? this.evidence,
        lessonsCounted: lessonsCounted ?? this.lessonsCounted,
        facts: facts ?? this.facts,
      );

  /// Version 1 had no version field and no speaking evidence.
  static const version = 2;

  Map<String, dynamic> toJson() => {
        'version': version,
        'estimatedLevel': estimatedLevel.name,
        'levelAssessed': levelAssessed,
        'goals': goals,
        'errorCounts': errorCounts,
        'lessonOutcomes': lessonOutcomes,
        'feedbackStyle': feedbackStyle.name,
        'difficulty': difficulty,
        'dailyGoalMinutes': dailyGoalMinutes,
        'streakDays': streakDays,
        'lastPracticeDate': lastPracticeDate,
        'recentObjectives': recentObjectives,
        'skillsDue': skillsDue,
        'samples': [for (final s in samples) s.toJson()],
        'evidence': evidence.toJson(),
        'lessonsCounted': lessonsCounted,
        'facts': facts,
      };

  factory LearnerProfile.fromJson(Map<String, dynamic> j) => LearnerProfile(
        estimatedLevel: cefrFrom(j['estimatedLevel'] as String?),
        levelAssessed: j['levelAssessed'] as bool? ?? false,
        goals: (j['goals'] as List? ?? []).whereType<String>().toList(),
        errorCounts: Map<String, int>.from((j['errorCounts'] as Map? ?? {})
            .map((k, v) => MapEntry('$k', (v as num).toInt()))),
        lessonOutcomes: Map<String, int>.from(
            (j['lessonOutcomes'] as Map? ?? {})
                .map((k, v) => MapEntry('$k', (v as num).toInt()))),
        feedbackStyle: feedbackStyleFrom(j['feedbackStyle'] as String?),
        difficulty: (j['difficulty'] as String? ?? 'normal'),
        dailyGoalMinutes: (j['dailyGoalMinutes'] as num?)?.toInt() ?? 10,
        streakDays: (j['streakDays'] as num?)?.toInt() ?? 0,
        lastPracticeDate: j['lastPracticeDate'] as String?,
        recentObjectives:
            (j['recentObjectives'] as List? ?? []).whereType<String>().toList(),
        skillsDue: (j['skillsDue'] as List? ?? []).whereType<String>().toList(),
        samples: (j['samples'] as List? ?? [])
            .whereType<Map>()
            .map(PracticeSample.fromJson)
            .toList(),
        evidence: PracticeSample.fromJson(j['evidence'] as Map? ?? const {}),
        lessonsCounted: (j['lessonsCounted'] as num?)?.toInt() ?? 0,
        facts: (j['facts'] as List? ?? []).whereType<String>().toList(),
      );
}

/// Deterministic learning planner. Priority: most-frequent error category
/// with >= 2 occurrences, else least-completed objective from goals, else a
/// level-appropriate default. Difficulty steps up only after 3 completions.
class LearningPlanner {
  static const maxTrackedCategories = 20;
  static const maxRecent = 10;

  static String nextObjective(LearnerProfile p) {
    if (p.errorCounts.isNotEmpty) {
      final sorted = p.errorCounts.entries.toList()
        ..sort((a, b) => b.value.compareTo(a.value));
      if (sorted.first.value >= 2) return 'grammar:${sorted.first.key}';
    }
    for (final g in p.goals) {
      if ((p.lessonOutcomes[g] ?? 0) < 3) return g;
    }
    if (p.skillsDue.isNotEmpty) return 'review:${p.skillsDue.first}';
    return 'conversation:${p.estimatedLevel.name}';
  }

  static String difficultyFor(LearnerProfile p, String objective) {
    final done = p.lessonOutcomes[objective] ?? 0;
    if (done >= 3) return _stepUp(p.difficulty);
    if (done == 0) return _stepDown(p.difficulty);
    return p.difficulty;
  }

  static String _stepUp(String d) => d == 'easy'
      ? 'normal'
      : d == 'normal'
          ? 'hard'
          : 'hard';
  static String _stepDown(String d) => d == 'hard'
      ? 'normal'
      : d == 'normal'
          ? 'easy'
          : 'easy';

  /// Record one error occurrence. Returns updated profile (capped maps).
  static LearnerProfile recordError(LearnerProfile p, String category) {
    final cat = category.trim().toLowerCase();
    if (cat.isEmpty || cat.length > 64) return p;
    final counts = Map<String, int>.from(p.errorCounts);
    counts[cat] = (counts[cat] ?? 0) + 1;
    if (counts.length > maxTrackedCategories) {
      final sorted = counts.entries.toList()
        ..sort((a, b) => a.value.compareTo(b.value));
      counts.remove(sorted.first.key);
    }
    final due = List<String>.from(p.skillsDue);
    if (!due.contains(cat)) {
      due.add(cat);
      while (due.length > maxRecent) {
        due.removeAt(0);
      }
    }
    return p.copyWith(errorCounts: counts, skillsDue: due);
  }

  static LearnerProfile recordLesson(
      LearnerProfile p, String objective, bool completed) {
    final outcomes = Map<String, int>.from(p.lessonOutcomes);
    if (completed) outcomes[objective] = (outcomes[objective] ?? 0) + 1;
    final recent = List<String>.from(p.recentObjectives)..add(objective);
    while (recent.length > maxRecent) {
      recent.removeAt(0);
    }
    final due = List<String>.from(p.skillsDue)..remove(objective);
    return p.copyWith(
        lessonOutcomes: outcomes, recentObjectives: recent, skillsDue: due);
  }

  /// Streak: same-day practice keeps, next-day increments, gap resets.
  /// [today] is yyyy-mm-dd; injectable for tests.
  static LearnerProfile recordPracticeDay(LearnerProfile p, String today) {
    if (p.lastPracticeDate == today) return p;
    int streak = 1;
    if (p.lastPracticeDate != null) {
      try {
        final last = DateTime.parse(p.lastPracticeDate!);
        final now = DateTime.parse(today);
        if (now.difference(last).inDays == 1) {
          streak = p.streakDays + 1;
        }
      } catch (_) {}
    }
    return p.copyWith(streakDays: streak, lastPracticeDate: today);
  }

  /// Conservative CEFR nudge: 5+ completed lessons at a level objective move
  /// the estimate up one step and mark it assessed. Never jumps, never based
  /// on a single LLM guess.
  static LearnerProfile maybePromote(LearnerProfile p) {
    // Finishing a lesson on another subject says nothing about language level.
    final total = p.lessonOutcomes.entries
        .where((e) =>
            !e.key.startsWith(topicPrefix) && !e.key.startsWith(fixPrefix))
        .fold(0, (a, e) => a + e.value);
    // Lessons count once; otherwise every later call would promote again.
    if (total - p.lessonsCounted >= 5) {
      p = p.copyWith(lessonsCounted: total);
      final idx = p.estimatedLevel.index;
      if (idx < CefrLevel.values.length - 1) {
        return p.copyWith(
            estimatedLevel: CefrLevel.values[idx + 1], levelAssessed: true);
      }
      return p.copyWith(levelAssessed: true);
    }
    return p;
  }

  static const topicPrefix = 'topic:';
  static const fixPrefix = 'fix:'; // one mistake practised
  static const maxSamples = 30;

  /// Adds measured speech. [judgeLevel] is false when mistakes were not
  /// tracked or the learner was not speaking the language they are learning.
  static LearnerProfile recordSpeech(LearnerProfile p, PracticeSample s,
      {required bool judgeLevel}) {
    if (s.turns == 0) return p;
    final samples = List.of(p.samples);
    if (samples.isNotEmpty && samples.last.date == s.date) {
      samples.last = samples.last + s;
    } else {
      samples.add(s);
    }
    while (samples.length > maxSamples) {
      samples.removeAt(0);
    }
    p = p.copyWith(samples: samples);
    return judgeLevel ? _adjustLevel(p.copyWith(evidence: p.evidence + s)) : p;
  }

  /// One careful step after at least 30 answers and 400 words: up when answers
  /// are long and nearly free of mistakes, down when mistakes are frequent.
  static LearnerProfile _adjustLevel(LearnerProfile p) {
    final e = p.evidence;
    if (e.turns < 30 || e.words < 400) return p;
    final per100 = e.errors / e.words * 100;
    final step = per100 < 2 && e.words / e.turns >= 8
        ? 1
        : per100 > 15
            ? -1
            : 0;
    final i =
        (p.estimatedLevel.index + step).clamp(0, CefrLevel.values.length - 1);
    return p.copyWith(
        estimatedLevel: CefrLevel.values[i],
        levelAssessed: true,
        evidence: const PracticeSample(''));
  }

  /// Smallest context the AI needs: level, style, top weakness, recent goals.
  /// Never the whole history.
  static String contextBlurb(LearnerProfile p) {
    final top = p.errorCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final weak = top.isEmpty ? 'none yet' : top.first.key;
    final goals =
        p.goals.isEmpty ? 'general fluency' : p.goals.take(3).join(', ');
    return 'Level ${cefrLabel(p.estimatedLevel)}${p.levelAssessed ? '' : ' (estimate)'}. '
        'Style ${p.feedbackStyle.name}. Weakness: $weak. Goals: $goals.';
  }
}

/// File persistence for the profile. [root] overrides the directory in tests.
class LearnerProfileStore {
  final Directory? _root;
  String? _dirPath;
  LearnerProfileStore({Directory? root}) : _root = root;

  Future<String> get _dir async {
    if (_dirPath != null) return _dirPath!;
    final base = _root?.path ??
        '${(await getApplicationDocumentsDirectory()).path}/lyra_learning';
    final d = Directory(base);
    if (!await d.exists()) await d.create(recursive: true);
    _dirPath = base;
    return base;
  }

  Future<LearnerProfile> load() async {
    try {
      return await readJsonFile(
              '${await _dir}/profile.json',
              (j) => LearnerProfile.fromJson(
                  Map<String, dynamic>.from(j as Map))) ??
          const LearnerProfile();
    } catch (_) {
      return const LearnerProfile();
    }
  }

  Future<void> save(LearnerProfile p) async {
    await writeFileAtomically(
        '${await _dir}/profile.json', jsonEncode(p.toJson()));
  }

  /// Delete all durable learning data (profile). Conversation files are owned
  /// by ChatHistoryStore — pass [deleteConversations] to wipe those too.
  Future<void> clear() async {
    try {
      await deleteFileAndCopies('${await _dir}/profile.json');
    } catch (_) {}
  }
}
