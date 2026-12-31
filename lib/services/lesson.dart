import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'safe_file.dart';
import 'tutor_reply.dart';

/// assess: finding out what the learner knows. learning: one concept at a
/// time. done: every concept covered.
enum LessonPhase { assess, learning, done }

enum ConceptStatus { pending, known, learned, review }

class Concept {
  final String title;
  final ConceptStatus status;
  const Concept(this.title, [this.status = ConceptStatus.pending]);

  Map<String, dynamic> toJson() => {'title': title, 'status': status.name};
}

/// Where a lesson stands. Every step is decided here, from the model's report
/// on the last answer, so a lesson can stop anywhere and carry on later.
class LessonState {
  final String id;
  final String topic;
  final List<Concept> concepts;
  final int index;
  final LessonPhase phase;

  /// Wrong or partial answers so far on the current concept.
  final int attempts;

  /// The question the learner still has to answer.
  final String question;
  final DateTime updatedAt;

  const LessonState({
    required this.id,
    required this.topic,
    required this.concepts,
    this.index = 0,
    this.phase = LessonPhase.assess,
    this.attempts = 0,
    this.question = '',
    required this.updatedAt,
  });

  /// After this many misses Lyra gives the answer and moves on, marking the
  /// concept for review, so nobody gets stuck.
  static const maxAttempts = 3;

  static int _lastId = 0;

  factory LessonState.start(String topic) {
    final now = DateTime.now();
    // The clock can return the same value twice in a row.
    final micros = now.microsecondsSinceEpoch;
    _lastId = micros > _lastId ? micros : _lastId + 1;
    return LessonState(
      id: '$_lastId',
      topic: topic,
      concepts: [for (final c in builtInPlan(topic) ?? const []) Concept(c)],
      updatedAt: now,
    );
  }

  bool get isDone => phase == LessonPhase.done;
  bool get needsPlan => concepts.isEmpty;
  Concept? get current =>
      isDone || index >= concepts.length ? null : concepts[index];

  /// The concept after the current one that still needs teaching.
  Concept? get next {
    final i = _pendingFrom(concepts, index + 1);
    return i < 0 ? null : concepts[i];
  }

  int get covered =>
      concepts.where((c) => c.status != ConceptStatus.pending).length;

  String get progressLabel => isDone
      ? 'Completed'
      : needsPlan
          ? 'Just started'
          : phase == LessonPhase.assess
              ? '${concepts.length} concepts planned'
              : 'Concept ${index + 1} of ${concepts.length}: ${current?.title}';

  /// Applies one exchange. [answered] is false when Lyra spoke first, so
  /// greeting a returning learner can never count as an answer.
  LessonState apply(LessonSignal? signal, String reply,
      {required bool answered}) {
    if (isDone) return this;
    var s = this;
    if (s.needsPlan) {
      final plan = signal?.plan ?? const [];
      s = s._with(concepts: [
        for (final c in plan.length >= 2 ? plan : genericPlan(topic)) Concept(c)
      ]);
    }
    final asked = signal != null && signal.question.isNotEmpty
        ? signal.question
        : lastQuestion(reply);
    if (answered && s.question.isNotEmpty) {
      if (s.phase == LessonPhase.assess) {
        s = s._skipKnown(signal?.known ?? const []);
      } else {
        s = switch (signal?.result) {
          AnswerResult.correct => s._finishConcept(ConceptStatus.learned),
          AnswerResult.partial ||
          AnswerResult.wrong =>
            s.attempts + 1 >= maxAttempts
                ? s._finishConcept(ConceptStatus.review)
                : s._with(attempts: s.attempts + 1),
          // Off topic, or no report: stay, never skip something untaught.
          _ => s,
        };
      }
    }
    if (s.isDone) return s;
    return asked.isEmpty ? s._with() : s._with(question: asked);
  }

  /// "Next": the learner chose to move on.
  LessonState skip() {
    if (isDone || needsPlan) return this;
    return phase == LessonPhase.assess
        ? _skipKnown(const [])
        : _finishConcept(ConceptStatus.review);
  }

  LessonState _skipKnown(List<int> known) {
    final marked = [
      for (final (i, c) in concepts.indexed)
        known.contains(i + 1) ? Concept(c.title, ConceptStatus.known) : c
    ];
    final first = _pendingFrom(marked, 0);
    return _with(
        concepts: marked,
        index: first < 0 ? concepts.length : first,
        attempts: 0,
        question: '',
        phase: first < 0 ? LessonPhase.done : LessonPhase.learning);
  }

  LessonState _finishConcept(ConceptStatus status) {
    final marked = List.of(concepts);
    if (index < marked.length) {
      marked[index] = Concept(marked[index].title, status);
    }
    final i = _pendingFrom(marked, index + 1);
    return _with(
        concepts: marked,
        index: i < 0 ? marked.length : i,
        attempts: 0,
        question: '',
        phase: i < 0 ? LessonPhase.done : LessonPhase.learning);
  }

  static int _pendingFrom(List<Concept> concepts, int start) {
    for (var i = start; i < concepts.length; i++) {
      if (concepts[i].status == ConceptStatus.pending) return i;
    }
    return -1;
  }

  LessonState _with({
    List<Concept>? concepts,
    int? index,
    LessonPhase? phase,
    int? attempts,
    String? question,
  }) =>
      LessonState(
        id: id,
        topic: topic,
        concepts: concepts ?? this.concepts,
        index: index ?? this.index,
        phase: phase ?? this.phase,
        attempts: attempts ?? this.attempts,
        question: question ?? this.question,
        updatedAt: DateTime.now(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'topic': topic,
        'concepts': [for (final c in concepts) c.toJson()],
        'index': index,
        'phase': phase.name,
        'attempts': attempts,
        'question': question,
        'updatedAt': updatedAt.toIso8601String(),
      };

  static LessonState? fromJson(Object? j) {
    if (j is! Map || j['id'] is! String || j['topic'] is! String) return null;
    final concepts = [
      for (final c in j['concepts'] is List ? j['concepts'] as List : const [])
        if (c is Map && c['title'] is String)
          Concept(
              c['title'] as String,
              ConceptStatus.values.firstWhere((s) => s.name == c['status'],
                  orElse: () => ConceptStatus.pending))
    ];
    return LessonState(
      id: j['id'] as String,
      topic: j['topic'] as String,
      concepts: concepts,
      index: ((j['index'] as num?)?.toInt() ?? 0).clamp(0, concepts.length),
      phase: LessonPhase.values.firstWhere((p) => p.name == j['phase'],
          orElse: () => LessonPhase.assess),
      attempts: (j['attempts'] as num?)?.toInt() ?? 0,
      question: j['question'] is String ? j['question'] as String : '',
      updatedAt: DateTime.tryParse('${j['updatedAt']}') ??
          DateTime.fromMillisecondsSinceEpoch(0),
    );
  }
}

/// The last question in a reply, for models that do not report it.
String lastQuestion(String reply) =>
    RegExp(r'[^.!?।\n]*\?').allMatches(reply).lastOrNull?.group(0)?.trim() ??
    '';

String topicKey(String topic) =>
    topic.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

const _plans = {
  'machine learning': [
    'What is machine learning?',
    'What is data?',
    'What is a model?',
    'Supervised learning',
    'Unsupervised learning',
    'Reinforcement learning',
  ],
  'artificial intelligence': [
    'What is artificial intelligence?',
    'Rules versus learning from examples',
    'What is machine learning?',
    'What is a neural network?',
    'What is a language model?',
    'Limits and risks of AI',
  ],
  'python': [
    'What is a program?',
    'Variables',
    'Numbers and text',
    'Making decisions with if',
    'Repeating with loops',
    'Functions',
    'Lists',
  ],
  'english tenses': [
    'Present simple',
    'Present continuous',
    'Past simple',
    'Present perfect',
    'Talking about the future',
  ],
};

List<String>? builtInPlan(String topic) => switch (topicKey(topic)) {
      'ml' => _plans['machine learning'],
      'ai' => _plans['artificial intelligence'],
      'python programming' || 'python basics' => _plans['python'],
      final key => _plans[key],
    };

/// Used when the model does not send a usable plan.
List<String> genericPlan(String topic) => [
      'What is $topic?',
      'Why $topic matters',
      'The main parts of $topic',
      'How $topic works, step by step',
      'A real example of $topic',
      'Common mistakes with $topic',
    ];

/// Saved lessons, newest first, in one versioned file.
class LessonStore {
  static const maxLessons = 50;
  final Directory? _root;
  Future<void> _chain = Future.value();
  LessonStore({Directory? root}) : _root = root;

  Future<String> get _path async {
    final dir = Directory(_root?.path ??
        '${(await getApplicationDocumentsDirectory()).path}/lyra_learning');
    await dir.create(recursive: true);
    return '${dir.path}/lessons.json';
  }

  Future<List<LessonState>> loadAll() async {
    try {
      final list = await readJsonFile(
              await _path,
              (j) => ((j as Map)['lessons'] as List)
                  .map(LessonState.fromJson)
                  .whereType<LessonState>()
                  .toList()) ??
          [];
      return list..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    } catch (_) {
      return [];
    }
  }

  /// Continues an unfinished lesson on the same topic, or starts one.
  Future<LessonState> open(String topic) async =>
      (await loadAll())
          .where((l) => !l.isDone && topicKey(l.topic) == topicKey(topic))
          .firstOrNull ??
      LessonState.start(topic);

  Future<LessonState?> latestUnfinished() async =>
      (await loadAll()).where((l) => !l.isDone).firstOrNull;

  Future<void> save(LessonState lesson) => _edit((all) => [
        lesson,
        ...all.where((l) => l.id != lesson.id),
      ].take(maxLessons).toList());

  Future<void> remove(String id) =>
      _edit((all) => all.where((l) => l.id != id).toList());

  /// Chained, so two quick saves cannot overwrite each other.
  Future<void> _edit(List<LessonState> Function(List<LessonState>) change) {
    final done = _chain.then((_) async {
      final next = change(await loadAll());
      await writeFileAtomically(
          await _path,
          jsonEncode({
            'version': 1,
            'lessons': [for (final l in next) l.toJson()],
          }));
    });
    _chain = done.catchError((_) {});
    return done;
  }

  Future<void> clear() async {
    await _chain;
    await deleteFileAndCopies(await _path);
  }
}
