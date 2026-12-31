import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_recorder.dart';
import 'package:lyra/services/chat_history_store.dart';
import 'package:lyra/services/fluency_analytics.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/practice_library.dart';
import 'package:lyra/services/tutor_reply.dart';
import 'package:lyra/services/vocabulary_store.dart';

void main() {
  LearnerProfile speak(LearnerProfile p,
          {int turns = 30,
          int words = 400,
          int errors = 0,
          bool judge = true}) =>
      LearningPlanner.recordSpeech(
          p,
          PracticeSample('2026-12-28',
              turns: turns, words: words, errors: errors),
          judgeLevel: judge);

  test('level moves one step on evidence, then needs new evidence', () {
    const b1 = LearnerProfile(estimatedLevel: CefrLevel.b1);
    expect(speak(b1, turns: 5, words: 60).estimatedLevel, CefrLevel.b1);
    final up = speak(b1);
    expect(up.estimatedLevel, CefrLevel.b2);
    expect(speak(up, turns: 1, words: 9).estimatedLevel, CefrLevel.b2);
    expect(speak(b1, errors: 80).estimatedLevel, CefrLevel.a2);
    expect(speak(b1, errors: 30).estimatedLevel, CefrLevel.b1);
    expect(speak(b1, judge: false).estimatedLevel, CefrLevel.b1);
    expect(
        speak(const LearnerProfile(), errors: 80).estimatedLevel, CefrLevel.a1);
  });

  test('lessons promote once, and only language lessons count', () {
    var p = const LearnerProfile();
    for (var i = 0; i < 8; i++) {
      p = LearningPlanner.recordLesson(
          p, '${LearningPlanner.topicPrefix}ml$i', true);
      p = LearningPlanner.recordLesson(
          p, '${LearningPlanner.fixPrefix}tense', true);
    }
    expect(LearningPlanner.maybePromote(p).estimatedLevel, CefrLevel.a1);
    for (var i = 0; i < 5; i++) {
      p = LearningPlanner.recordLesson(p, 'travel$i', true);
    }
    p = LearningPlanner.maybePromote(p);
    expect(p.estimatedLevel, CefrLevel.a2);
    expect(LearningPlanner.maybePromote(p).estimatedLevel, CefrLevel.a2,
        reason: 'used to promote again after every call');
  });

  test('a call records speech, mistakes and only taught words', () {
    final reply = parseTutorReply(
        'Wonderful, tell me everything! [[LYRA]]{"correction":{"corrected":"I went home","category":"tense"},'
        '"vocab":[{"term":"Break the ice","meaning":"start talking","tone":"friendly"}]}',
        userText: 'I go home');
    final words = <VocabEntry>[];
    final p = observeConversation(
        const LearnerProfile(),
        [
          {'role': 'assistant', 'content': 'Hello there, lovely evening!'},
          {'role': 'user', 'content': 'I go home'},
          assistantMessage(reply),
        ],
        today: '2026-12-28',
        onVocab: words.add,
        language: 'en');
    expect(p.errorCounts, {'tense': 1});
    expect((p.samples.single.turns, p.samples.single.words), (1, 3));
    expect(words.single.term, 'break the ice');
    expect(words.single.tone, 'friendly');
    // Reviewing keeps the details.
    expect(gradeEntry(words.single, 4, '2026-12-28').tone, 'friendly');
  });

  test('speaking history is bounded and trend needs enough days', () {
    var p = const LearnerProfile();
    for (var i = 0; i < 50; i++) {
      p = LearningPlanner.recordSpeech(
          p, PracticeSample('d$i', turns: 2, words: 2 + i),
          judgeLevel: false);
    }
    expect(p.samples, hasLength(LearningPlanner.maxSamples));
    final t = answerLengthTrend(p.samples)!;
    expect(t.now, greaterThan(t.before));
    expect(answerLengthTrend(p.samples.sublist(0, 3)), isNull);
  });

  group('older saved data', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('lyra_old'));
    tearDown(() => root.deleteSync(recursive: true));

    test('version 1 profile and words load and gain the new fields', () async {
      File('${root.path}/profile.json').writeAsStringSync(jsonEncode({
        'estimatedLevel': 'b1',
        'goals': ['travel'],
        'errorCounts': {'tense': 4},
        'streakDays': 6,
      }));
      File('${root.path}/vocab.json').writeAsStringSync(jsonEncode([
        {'term': 'thrive', 'display': 'thrive', 'repetitions': 2}
      ]));
      final store = LearnerProfileStore(root: root);
      var p = await store.load();
      expect((p.estimatedLevel, p.streakDays, p.samples.length),
          (CefrLevel.b1, 6, 0));
      await store.save(speak(p, turns: 3, words: 20));
      p = await store.load();
      expect(p.errorCounts, {'tense': 4});
      expect((p.samples.single.words, p.evidence.words), (20, 20));
      final w = (await VocabularyStore(root: root).load()).single;
      expect((w.repetitions, w.language, w.tone), (2, 'en', ''));
    });

    test('version 1 chats open, rename and keep their messages', () async {
      File('${root.path}/100.json').writeAsStringSync(jsonEncode({
        'id': '100',
        'title': 'Old chat',
        'createdAt': '2026-01-01T10:00:00.000',
        'updatedAt': '2026-01-01T10:00:00.000',
        'messages': [
          {'role': 'user', 'content': 'hello'}
        ],
      }));
      final store = ChatHistoryStore(root: root);
      expect((await store.loadAll()).single.meta, isEmpty);
      expect(await store.rename('100', 'New name'), isTrue);
      final c = (await ChatHistoryStore(root: root).loadAll()).single;
      expect((c.title, c.messages.single['content']), ('New name', 'hello'));
    });

    test('a call where the learner said nothing is not saved', () async {
      final store = ChatHistoryStore(root: root);
      await CallRecorder(store).finish([
        {'role': 'assistant', 'content': 'Hey! How are you?'}
      ]);
      expect(await store.loadAll(), isEmpty);
    });

    test('languages and lesson are kept through rename and later saves',
        () async {
      final store = ChatHistoryStore(root: root);
      final rec = CallRecorder(store)
        ..meta = () => {'target': 'es', 'lesson': 'AI'};
      await rec.save([
        {'role': 'user', 'content': 'hola'}
      ]);
      final id = (await store.loadAll()).single.id;
      await store.rename(id, 'Mi clase');
      await rec.save([
        {'role': 'user', 'content': 'hola'},
        {'role': 'assistant', 'content': 'hola!'}
      ]);
      final c = (await ChatHistoryStore(root: root).loadAll()).single;
      expect(c.meta, {'target': 'es', 'lesson': 'AI'});
      expect((c.title, c.messages.length), ('Mi clase', 2));
    });
  });
}
