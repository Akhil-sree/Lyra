import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/fluency_analytics.dart';
import 'package:lyra/services/grammar_correction.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/practice_library.dart';
import 'package:lyra/services/pronunciation_practice.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/speech_port.dart';
import 'package:lyra/services/tts_service.dart';
import 'package:lyra/services/vocabulary_store.dart';

void main() {
  group('Grammar correction', () {
    test('parses the canonical suffix', () {
      final c = parseCorrectionSuffix(
          "Great! (By the way — we say 'I didn't go', not 'I didn't went'.)");
      expect(c, isNotNull);
      expect(c!.corrected, "I didn't go");
      expect(c.original, "I didn't went");
      expect(c.category, 'past-tense');
      expect(c.explanation, contains("didn't"));
    });

    test('returns null when no correction present, never invents one', () {
      expect(parseCorrectionSuffix('Tell me about your weekend!'), isNull);
      expect(parseCorrectionSuffix(''), isNull);
    });

    test('classifies common slips', () {
      expect(classifyError("I didn't went", "I didn't go"), 'past-tense');
      expect(
          classifyError('interested to learn AI', 'interested in learning AI'),
          'preposition');
    });

    test('feedback style gates interruptions', () {
      const c = Correction(
          original: 'a',
          corrected: 'b',
          category: 'past-tense',
          explanation: 'e');
      expect(shouldSurface(c, FeedbackStyle.gentle, 3), isTrue);
      expect(shouldSurface(c, FeedbackStyle.gentle, 1), isFalse);
      expect(shouldSurface(c, FeedbackStyle.balanced, 1), isTrue);
      const minor = Correction(
          original: 'a',
          corrected: 'b',
          category: 'word-choice',
          explanation: 'e');
      expect(shouldSurface(minor, FeedbackStyle.gentle, 5), isFalse);
      expect(shouldSurface(minor, FeedbackStyle.detailed, 0), isTrue);
    });

    test('local rules fix known slips offline, null otherwise', () {
      final c = localCorrect("I didn't went to college.");
      expect(c, isNotNull);
      expect(c!.corrected, contains("didn't go"));
      final c2 = localCorrect('I am interested to learn AI.');
      expect(c2, isNotNull);
      expect(c2!.corrected, contains('interested in learning'));
      expect(localCorrect('The weather is pleasant today.'), isNull);
    });

    test('rewrite falls back to input when no rule fires', () {
      final r = rewriteLocal('Hello there.');
      expect(r.correct, 'Hello there.');
      expect(rewritePrompt('Hi', 'advanced'), contains('advanced'));
    });
  });

  group('Learning profile + planner', () {
    test('planner prioritises frequent errors, then goals, then review', () {
      var p = const LearnerProfile();
      expect(LearningPlanner.nextObjective(p), contains('conversation'));
      p = LearningPlanner.recordError(p, 'tense');
      p = LearningPlanner.recordError(p, 'tense');
      expect(LearningPlanner.nextObjective(p), 'grammar:tense');
      p = const LearnerProfile(goals: ['interviews']);
      expect(LearningPlanner.nextObjective(p), 'interviews');
    });

    test('difficulty steps only after completions', () {
      const p = LearnerProfile(difficulty: 'normal');
      expect(LearningPlanner.difficultyFor(p, 'x'), 'easy');
      var q = LearningPlanner.recordLesson(p, 'x', true);
      q = LearningPlanner.recordLesson(q, 'x', true);
      q = LearningPlanner.recordLesson(q, 'x', true);
      expect(LearningPlanner.difficultyFor(q, 'x'), 'hard');
    });

    test('streak increments on consecutive days, resets on gaps', () {
      var p = const LearnerProfile();
      p = LearningPlanner.recordPracticeDay(p, '2026-10-09');
      expect(p.streakDays, 1);
      p = LearningPlanner.recordPracticeDay(p, '2026-10-09');
      expect(p.streakDays, 1);
      p = LearningPlanner.recordPracticeDay(p, '2026-10-10');
      expect(p.streakDays, 2);
      p = LearningPlanner.recordPracticeDay(p, '2026-10-20');
      expect(p.streakDays, 1);
    });

    test('promotion needs 5 lessons, moves one step', () {
      var p = const LearnerProfile();
      for (var i = 0; i < 5; i++) {
        p = LearningPlanner.recordLesson(p, 'g$i', true);
      }
      p = LearningPlanner.maybePromote(p);
      expect(p.estimatedLevel, CefrLevel.a2);
      expect(p.levelAssessed, isTrue);
    });

    test('context blurb is bounded, never the whole history', () {
      const p = LearnerProfile(
          estimatedLevel: CefrLevel.b1, goals: ['interviews', 'travel']);
      final b = LearningPlanner.contextBlurb(p);
      expect(b, contains('B1'));
      expect(b.length, lessThan(300));
    });

    test('profile round-trips through json and file store', () async {
      const p = LearnerProfile(
          estimatedLevel: CefrLevel.b2,
          goals: ['interviews'],
          feedbackStyle: FeedbackStyle.detailed,
          dailyGoalMinutes: 15);
      final back = LearnerProfile.fromJson(p.toJson());
      expect(back.estimatedLevel, CefrLevel.b2);
      expect(back.dailyGoalMinutes, 15);
      final dir = await Directory.systemTemp.createTemp('lyra_profile');
      final store = LearnerProfileStore(root: dir);
      await store.save(p);
      expect((await store.load()).goals, ['interviews']);
      await store.clear();
      expect((await store.load()).goals, isEmpty);
    });
  });

  group('Vocabulary SRS', () {
    test('worth-saving filter skips stopwords and duplicates', () {
      expect(isWorthSaving('accommodate', {}), isTrue);
      expect(isWorthSaving('the', {}), isFalse);
      expect(isWorthSaving('Accommodate', {'accommodate'}), isFalse);
      expect(isWorthSaving('', {}), isFalse);
    });

    test('grades lengthen on recall, reset on forgetting', () {
      const e = VocabEntry(term: 'accommodate', display: 'accommodate');
      final r1 = gradeEntry(e, 4, '2026-10-10');
      expect(r1.repetitions, 1);
      expect(r1.intervalDays, 1);
      expect(r1.nextReview, '2026-10-11');
      final r2 = gradeEntry(r1, 4, '2026-10-11');
      expect(r2.intervalDays, 6);
      final forgot = gradeEntry(r2, 1, '2026-10-17');
      expect(forgot.repetitions, 0);
      expect(forgot.intervalDays, 1);
      expect(forgot.status, 'learning');
    });

    test('due list honours the review date', () {
      const a = VocabEntry(term: 'a', display: 'a', nextReview: '2026-10-09');
      const b = VocabEntry(term: 'b', display: 'b', nextReview: '2026-10-20');
      expect(dueEntries([a, b], '2026-10-10').length, 1);
    });

    test('store dedups and removes', () async {
      final dir = await Directory.systemTemp.createTemp('lyra_vocab');
      final store = VocabularyStore(root: dir);
      expect(
          await store.add(
              const VocabEntry(term: 'accommodate', display: 'accommodate')),
          isTrue);
      expect(
          await store.add(
              const VocabEntry(term: 'Accommodate', display: 'Accommodate')),
          isFalse);
      await store.remove('ACCOMMODATE');
      expect(await store.load(), isEmpty);
    });
  });

  group('Fluency analytics', () {
    test('stats count words and parsed corrections, rate null without time',
        () {
      final s = statsForConversation([
        {'role': 'user', 'content': 'I went to college yesterday'},
        {
          'role': 'assistant',
          'content': "Nice! (By the way — we say 'I went', not 'I goed.')"
        },
      ]);
      expect(s.userWords, 5);
      expect(s.corrections, 1);
      expect(s.speechRateWpm, isNull);
      expect(errorsPer100(s), closeTo(20, 0.01));
    });

    test('speech rate uses speaking time only', () {
      final s = statsForConversation([
        {'role': 'user', 'content': 'one two three four five six'}
      ], speakingSeconds: 30);
      expect(s.speechRateWpm, closeTo(12, 0.01));
    });

    test('missing data yields null, never fabricated scores', () {
      expect(errorsPer100(const SessionStats()), isNull);
      expect(vocabVariety([]), isNull);
      expect(recallRate([]), isNull);
      expect(
          weeklySummary(
              sessions: 0,
              speakingMinutes: 0,
              errorsPer100: null,
              recall: null,
              dueReviews: 0,
              streakDays: 0),
          contains('no user words'));
    });

    test('next step follows measured gaps in priority order', () {
      expect(
          suggestedNextStep(
              errors: 8, recall: 0.9, dueReviews: 2, topWeakness: 'tense'),
          contains('Review'));
      expect(
          suggestedNextStep(
              errors: 8, recall: 0.9, dueReviews: 0, topWeakness: 'tense'),
          contains('grammar:tense'));
      expect(
          suggestedNextStep(
              errors: 1, recall: 0.5, dueReviews: 0, topWeakness: 'tense'),
          contains('Re-drill'));
    });

    test('reassessment fires only after the interval', () {
      const h = [Assessment(exerciseKind: 'x', date: '2026-09-01')];
      expect(reassessmentsDue(h, '2026-10-10', 30), isNotEmpty);
      expect(reassessmentsDue(h, '2026-09-10', 30), isEmpty);
    });
  });

  group('Pronunciation practice', () {
    test('identical repeat scores 100, empty scores 0', () {
      expect(textMatchScore('very well', 'very well'), 100);
      expect(textMatchScore('', 'hello'), 0);
      expect(repeatSimilarity('hello world', 'hello world'), 100);
      expect(repeatSimilarity('hello', ''), 0);
    });

    test('labels never claim acoustic scoring', () {
      expect(capabilityLabel(PronunciationMode.limited, false),
          contains('Limited'));
      expect(feedbackFor(90), contains('harder'));
      expect(
          difficultSounds([
            const PronunciationAttempt(
                expected: 'vine', heard: 'wine', matchScore: 40, date: 'd'),
            const PronunciationAttempt(
                expected: 'ship', heard: 'ship', matchScore: 100, date: 'd'),
          ]),
          ['vine']);
    });
  });

  group('Practice library', () {
    test('ten scenarios with boundaries and feedback templates', () {
      expect(roleplayScenarios.length, 10);
      for (final s in roleplayScenarios) {
        expect(s.boundaries, isNotEmpty);
        expect(s.feedbackTemplate, isNotEmpty);
        final prompt = scenarioPrompt(s, const LearnerProfile(), '');
        expect(prompt, contains(s.aiRole));
        expect(prompt, contains('follow-up'));
      }
      expect(
          roleplayScenarios
              .firstWhere((s) => s.id == 'ielts-speaking')
              .boundaries
              .join(),
          contains('never a real band score'));
    });

    test('interview prompt caps imported content', () {
      final jd = 'x' * 5000;
      final p = interviewPrompt(
          role: 'dev', jobDescription: jd, profile: const LearnerProfile());
      expect(p.length, lessThan(5000 + 800));
      expect(p, contains('follow up'));
    });

    test('story state advances deterministically and resumes', () {
      var st = const StoryState(storyId: 'airport', nodeId: 'gate');
      expect(st.isDone, isFalse);
      st = st.choose(0);
      expect(st.nodeId, 'desk');
      st = st.choose(1);
      expect(st.isDone, isTrue);
    });

    test('missions fit 5/10/15-minute budgets', () {
      for (final mins in [5, 10, 15]) {
        const p = LearnerProfile(dailyGoalMinutes: 10);
        final steps =
            dailyMission(profile: p.copyWith(dailyGoalMinutes: mins), due: []);
        final total = steps.fold(0, (a, s) => a + s.minutes);
        expect(total, lessThanOrEqualTo(mins));
        expect(steps.map((s) => s.kind), contains('feedback'));
      }
    });

    test('offline bundle resolves by id', () {
      expect(offlineLessonById('past-didnt'), isNotNull);
      expect(offlineLessonById('nope'), isNull);
    });

    test('observer counts corrections, caps vocab, updates streak', () {
      const msgs = [
        {'role': 'user', 'content': "I didn't went"},
        {
          'role': 'assistant',
          'content':
              "Got it! (By the way — we say 'I didn't go', not 'I didn't went.')"
        },
      ];
      final pending = <VocabEntry>[];
      final p = observeConversation(const LearnerProfile(), msgs,
          today: '2026-10-10', onVocab: pending.add);
      expect(p.errorCounts['past-tense'], 1);
      expect(p.streakDays, 1);
      expect(pending.length, lessThanOrEqualTo(3));
    });
  });

  group('CallEngine voice commands', () {
    test('command classifiers', () {
      expect(CallEngine.isRepeatRequest('Can you repeat that?'), isTrue);
      expect(CallEngine.isRepeatRequest('Tell me a story'), isFalse);
      expect(CallEngine.isSlowerRequest('Please speak slower'), isTrue);
      expect(CallEngine.isSlowerRequest('Hello'), isFalse);
      expect(CallEngine.isSimplerRequest('Use simple English please'), isTrue);
      expect(CallEngine.isSimplerRequest('Hello'), isFalse);
    });

    test('repeat replays without an AI request', () async {
      final r = _Rig();
      await r.engine.start();
      r.stt.emit('hello there friend', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, 1);
      final calls = r.ai.calls;
      r.stt.emit('please repeat that', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, calls); // no new request
      expect(r.android.spoken.length, 2);
      expect(r.engine.history.length, 2); // history untouched
    });

    test('simpler keeps history clean but instructs the AI', () async {
      final r = _Rig();
      await r.engine.start();
      r.stt.emit('use simpler words please', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, 1);
      expect(r.engine.history.where((m) => m['role'] == 'user').last['content'],
          'use simpler words please');
      expect(r.ai.seen.single.last['content'], contains('simple'));
    });

    test('session prompt opens the first turn in character', () async {
      final r = _Rig();
      await r.engine.start();
      r.engine.sessionPrompt = 'Roleplay a job interview.';
      r.stt.emit('hello I am ready', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.seen.single.first['content'], 'Roleplay a job interview.');
    });
  });
}

class _FakeStt implements SpeechPort {
  @override
  String? lastError;
  void Function(String, bool)? onResult;
  @override
  bool get isListening => false;

  @override
  Future<bool> initialize(
          {void Function()? onError, void Function()? onDone}) async =>
      true;
  @override
  Future<void> listen(
      {required String locale,
      required void Function(String words, bool isFinal) onResult}) async {
    this.onResult = onResult;
  }

  @override
  Future<void> stop() async {}
  void emit(String w, {bool finalResult = false}) =>
      onResult?.call(w, finalResult);
}

class _FakeAi implements AiService {
  int calls = 0;
  final List<List<Map<String, String>>> seen = [];
  @override
  Future<String> complete(ApiConfig config, List<Map<String, String>> messages,
      {List<ApiConfig>? fallbacks,
      CancelToken? cancel,
      AiContext? context}) async {
    if (context != null && context.onText == null) return ''; // a check
    calls++;
    seen.add(List.of(messages));
    return 'Sure thing.';
  }
}

class _FakeTts implements TtsService {
  _FakeTts({this.prepareOk = true});
  final bool prepareOk;
  final List<String> spoken = [];
  @override
  String get label => 'fake';
  @override
  void Function()? onStart;
  @override
  void preload(String text, ApiConfig config) {}
  @override
  Future<bool> prepare(ApiConfig config) async => prepareOk;
  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) async {
    spoken.add(text);
    return TtsOutcome.spoken;
  }

  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

class _Rig {
  final _FakeStt stt = _FakeStt();
  final _FakeAi ai = _FakeAi();
  final _FakeTts fish = _FakeTts(prepareOk: false);
  final _FakeTts android = _FakeTts();
  late final CallEngine engine =
      CallEngine(stt: stt, ai: ai, fish: fish, android: android);
  _Rig() {
    engine.config = const ApiConfig(apiKey: 'sk-user');
    engine.allConfigs = [engine.config!];
  }
}
