import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/lesson.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_prompt.dart';
import 'package:lyra/services/tutor_reply.dart';

LessonSignal sig(AnswerResult? r, [String q = 'Next question?']) =>
    LessonSignal(result: r, question: q);

LessonState answer(LessonState s, AnswerResult? r) =>
    s.apply(sig(r), 'reply', answered: true);

String prompt(LessonState s) => buildTutorPrompt(
    prefs: const TutorPrefs(), profile: const LearnerProfile(), lesson: s);

void main() {
  /// A lesson past the opening question, on its first concept.
  LessonState begun([String topic = 'Machine learning']) =>
      LessonState.start(topic)
          .apply(sig(null, 'What do you know?'), '', answered: true)
          .apply(sig(null, 'What is ML?'), '', answered: true);

  test('machine learning follows the expected concepts', () {
    expect(LessonState.start('machine learning').concepts.map((c) => c.title), [
      'What is machine learning?',
      'What is data?',
      'What is a model?',
      'Supervised learning',
      'Unsupervised learning',
      'Reinforcement learning',
    ]);
  });

  test('asks what the learner knows before teaching anything', () {
    final s = LessonState.start('Machine learning');
    expect(prompt(s), contains('Do not teach yet'));
    final asked = s.apply(sig(null, 'Have you used it?'), '', answered: true);
    expect(asked.phase, LessonPhase.assess, reason: 'nothing answered yet');
    final going = asked.apply(sig(null), '', answered: true);
    expect(going.phase, LessonPhase.learning);
    expect(going.index, 0);
  });

  test('skips what the learner already knows', () {
    final s = LessonState.start('ml')
        .apply(sig(null, 'What do you know?'), '', answered: true)
        .apply(const LessonSignal(known: [1, 2, 99], question: 'q?'), '',
            answered: true);
    expect(s.current!.title, 'What is a model?');
    expect(s.covered, 2);
  });

  test('moves on only after a correct answer', () {
    var s = begun();
    s = answer(s, AnswerResult.wrong);
    expect((s.index, s.attempts), (0, 1));
    expect(prompt(s), contains('Do not move on'));
    s = answer(s, AnswerResult.other);
    expect((s.index, s.attempts), (0, 1), reason: 'a side question is free');
    s = answer(s, null);
    expect(s.index, 0, reason: 'no report means no progress');
    s = answer(s, AnswerResult.correct);
    expect((s.index, s.attempts), (1, 0));
    expect(prompt(s), contains('"What is data?"'));
  });

  test('three misses mark the concept for review instead of blocking', () {
    var s = begun();
    for (var i = 0; i < 2; i++) {
      s = answer(s, AnswerResult.partial);
    }
    expect(prompt(s), contains('kindly give the answer'));
    s = answer(s, AnswerResult.wrong);
    expect(s.index, 1);
    expect(s.concepts.first.status, ConceptStatus.review);
  });

  test('completes after the last concept and stays complete', () {
    var s = begun();
    for (var i = 0; i < 6; i++) {
      expect(s.isDone, isFalse);
      s = answer(s, AnswerResult.correct);
    }
    expect(s.isDone, isTrue);
    expect(s.covered, 6);
    expect(answer(s, AnswerResult.wrong).isDone, isTrue);
    expect(prompt(s), contains('complete'));
  });

  test('being greeted again never counts as an answer', () {
    final s = begun();
    final after =
        s.apply(sig(AnswerResult.correct), 'Welcome back!', answered: false);
    expect(after.index, s.index);
  });

  test('any subject: uses the model plan, or a sensible one without it', () {
    final s = LessonState.start('Photosynthesis');
    expect(s.needsPlan, isTrue);
    expect(prompt(s), contains('"plan"'));
    expect(
        s
            .apply(const LessonSignal(plan: ['Light', 'Water'], question: 'q?'),
                '',
                answered: true)
            .concepts
            .map((c) => c.title),
        ['Light', 'Water']);
    final own = s.apply(null, 'Do you like plants?', answered: true);
    expect(own.concepts.length, greaterThan(3));
    expect(own.question, 'Do you like plants?');
  });

  group('storage', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('lyra_lesson'));
    tearDown(() => root.deleteSync(recursive: true));

    test('resumes at the exact concept and question after a restart', () async {
      final s = answer(begun(), AnswerResult.correct);
      await LessonStore(root: root).save(s);

      final back = await LessonStore(root: root).open(' machine  LEARNING ');
      expect(back.id, s.id);
      expect(back.current!.title, 'What is data?');
      expect(back.question, 'Next question?');
      expect(back.concepts.first.status, ConceptStatus.learned);
      expect((await LessonStore(root: root).latestUnfinished())!.id, s.id);
    });

    test('a finished topic starts again; quick saves do not collide', () async {
      final store = LessonStore(root: root);
      var done = begun();
      for (var i = 0; i < 6; i++) {
        done = answer(done, AnswerResult.correct);
      }
      final other = LessonState.start('Python');
      await Future.wait([store.save(done), store.save(other)]);
      expect(await store.loadAll(), hasLength(2));
      expect((await store.open('machine learning')).id, isNot(done.id));
      await store.remove(done.id);
      expect((await store.loadAll()).single.topic, 'Python');
      await store.clear();
      expect(await store.loadAll(), isEmpty);
    });

    test('damaged files and entries do not break the list', () async {
      File('${root.path}/lessons.json')
          .writeAsStringSync('{"lessons":[5,{"id":"1","topic":"Ok"}]}');
      expect((await LessonStore(root: root).loadAll()).single.topic, 'Ok');
      File('${root.path}/lessons.json').writeAsStringSync('{oops');
      expect(await LessonStore(root: root).loadAll(), isEmpty);
    });
  });
}
