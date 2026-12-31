import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/languages.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/lesson.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/phrasebook.dart';
import 'package:lyra/services/practice_library.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_prompt.dart';
import 'package:lyra/services/tutor_reply.dart';
import 'package:lyra/services/vocabulary_store.dart';

import 'call_engine_test.dart' show FakeAi, FakeStt, FakeTts;

class RecordingAi extends FakeAi {
  final contexts = <AiContext>[];
  @override
  Future<String> complete(ApiConfig config, List<Map<String, String>> messages,
      {List<ApiConfig>? fallbacks, CancelToken? cancel, AiContext? context}) {
    contexts.add(context!);
    return super.complete(config, messages,
        fallbacks: fallbacks, cancel: cancel, context: context);
  }
}

String event(String text) => 'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text}
            }
          ]
        })}\n\n';

void main() {
  group('one open connection', () {
    late HttpServer server;
    late List<int> ports;
    late List<Map> bodies;
    late Future<void> Function(HttpRequest r, int n) answer;
    late OpenRouterDirectService api;
    late ApiConfig cfg;

    Future<void> stream(HttpRequest r, int n) async {
      r.response.headers.contentType = ContentType('text', 'event-stream');
      r.response.write(event('Reply number $n is here. '));
      r.response.write('data: [DONE]\n\n');
      await r.response.close();
    }

    setUp(() async {
      ports = [];
      bodies = [];
      answer = stream;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((r) async {
        ports.add(r.connectionInfo!.remotePort);
        bodies.add(jsonDecode(await utf8.decodeStream(r)) as Map);
        try {
          await answer(r, ports.length);
        } catch (_) {} // the client went away
      });
      api = OpenRouterDirectService(
          staleLimit: const Duration(milliseconds: 300),
          retryBase: Duration.zero);
      cfg =
          ApiConfig(apiKey: 'k', aiBaseUrl: 'http://127.0.0.1:${server.port}');
    });
    tearDown(() async {
      api.dispose();
      await server.close(force: true);
    });

    Future<String> ask({CancelToken? cancel, void Function(String)? onText}) =>
        api.complete(
            cfg,
            const [
              {'role': 'user', 'content': 'hi'}
            ],
            cancel: cancel,
            context: AiContext('S', onText: onText ?? (_) {}, fastest: true));

    Future<void> breathe() =>
        Future<void>.delayed(const Duration(milliseconds: 40));

    test('is used again for every turn', () async {
      for (var i = 1; i <= 4; i++) {
        expect(await ask(), 'Reply number $i is here.');
        await breathe();
      }
      expect(ports.toSet(), hasLength(1));
    });

    test('cancelling one turn leaves the next one working', () async {
      final cancel = CancelToken();
      final started = Completer<void>();
      answer = (r, n) async {
        if (n > 1) return stream(r, n);
        r.response.headers.contentType = ContentType('text', 'event-stream');
        r.response.bufferOutput = false;
        r.response.write(event('A long story begins here. And'));
        await Completer<void>().future;
      };
      final first = ask(
          cancel: cancel,
          onText: (_) {
            if (!started.isCompleted) started.complete();
          });
      final failed = expectLater(
          first,
          throwsA(isA<Exception>()
              .having((e) => '$e', 'message', 'Request cancelled.')));
      await started.future;
      cancel.cancel();
      await failed;
      expect(await ask(), 'Reply number 2 is here.');
    });

    test('that has died silently is replaced at once, without an error',
        () async {
      await ask();
      await breathe();
      answer = (r, n) async {
        // The old connection never answers again, as after a VPN change.
        if (n == 2) await Completer<void>().future;
        await stream(r, n);
      };
      final clock = Stopwatch()..start();
      expect(await ask(), 'Reply number 3 is here.');
      expect(clock.elapsedMilliseconds, lessThan(1500));
      expect(ports[2], isNot(ports[0]));
    });

    test('that was closed by the server is replaced', () async {
      await ask();
      await breathe();
      answer = (r, n) async {
        if (n == 2) {
          (await r.response.detachSocket(writeHeaders: false)).destroy();
          return;
        }
        await stream(r, n);
      };
      expect(await ask(), 'Reply number 3 is here.');
    });

    test('a slow first answer on a new connection is not cut short', () async {
      answer = (r, n) async {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await stream(r, n);
      };
      expect(await ask(), 'Reply number 1 is here.');
      expect(ports, hasLength(1));
    });

    test('other endpoints are not sent OpenRouter routing options', () async {
      await ask();
      expect(bodies.single.containsKey('provider'), isFalse);
    });
  });

  group('answers from the phone', () {
    String? term(String s) => askedMeaning(s);

    test('recognises the question however it is asked', () {
      for (final q in [
        'What does no cap mean?',
        'what does "no cap" mean',
        'hey Lyra what does no cap mean please',
        "What's the meaning of no cap?",
        'what is the meaning of the word no cap in English',
        'Can you tell me what does no cap mean',
        'define no cap',
        'meaning of no cap',
      ]) {
        expect(term(q), 'no cap', reason: q);
        expect(answerFromPhone(q, explanation: 'en'), isNotNull, reason: q);
      }
    });

    test('leaves everything else to the AI', () {
      for (final s in [
        'What does it mean?',
        'what does that mean',
        'What does thrive mean?',
        'I said no cap to my friend',
        'What does your job mean to you and your family these days?',
        'no cap that was fun',
      ]) {
        expect(answerFromPhone(s, explanation: 'en'), isNull, reason: s);
      }
    });

    test('spelling variants and articles match', () {
      for (final q in [
        'what does low key mean',
        'what does TL;DR mean',
        'what does red flag mean',
        'what does a red flag mean',
        'what does to break the ice mean',
        'what does cold feet mean',
        'what does F.O.M.O. mean',
      ]) {
        expect(answerFromPhone(q, explanation: 'en'), isNotNull, reason: q);
      }
    });

    test('every built-in entry is complete and can be found', () {
      expect(
          phrasebook.map((p) => p.term).toSet(), hasLength(phrasebook.length));
      for (final p in phrasebook) {
        expect(
            [p.meaning, p.example, p.tone, p.usage], everyElement(isNotEmpty),
            reason: p.term);
        expect(p.example, matches(RegExp(r'[.!?]$')), reason: p.term);
        expect(p.usage, endsWith('.'), reason: p.term);
        final r =
            answerFromPhone('what does ${p.term} mean', explanation: 'en');
        expect(r?.vocab.single.term, p.term);
      }
    });

    test('saved words answer only in the language of explanations', () {
      const saved = [
        VocabEntry(
            term: 'thrive',
            display: 'thrive',
            meaning: 'to grow well',
            example: 'Plants thrive here'),
        VocabEntry(term: 'brave', display: 'brave', meaning: 'ధైర్యవంతుడు'),
      ];
      TutorReply? ask(String w, String lang) =>
          answerFromPhone('what does $w mean', explanation: lang, saved: saved);
      expect(ask('thrive', 'en')!.text,
          '"thrive" means to grow well. For example: Plants thrive here.');
      expect(ask('brave', 'te')!.text, contains('ధైర్యవంతుడు'));
      expect(ask('brave', 'en'), isNull);
      expect(ask('thrive', 'te'), isNull);
      expect(ask('thrive', 'es'), isNull);
      expect(ask('no cap', 'te'), isNull, reason: 'built-in ones are English');
    });
  });

  group('in a call', () {
    late RecordingAi ai;
    late FakeStt stt;
    late FakeTts voice;
    late CallEngine engine;
    setUp(() async {
      ai = RecordingAi();
      stt = FakeStt();
      voice = FakeTts('phone');
      engine = CallEngine(
          stt: stt,
          ai: ai,
          fish: FakeTts('fish')..prepareResult = false,
          android: voice)
        ..config = const ApiConfig(apiKey: 'k');
      await engine.start();
    });
    tearDown(() => engine.dispose());
    Future<void> say(String s) async {
      stt.emit(s, finalResult: true);
      await pumpEventQueue();
    }

    test('a slang question is spoken, shown and saved with no request',
        () async {
      await say('What does no cap mean?');
      expect(ai.calls, 0);
      expect(voice.spoken.single, contains('I am telling the truth'));
      expect(engine.lastTurn!.vocab.single.term, 'no cap');
      expect(vocabOf(engine.history.last).single.term, 'no cap');
      expect(engine.state, CallState.listening);
      expect(engine.timings.single.fromPhone, isTrue);
      // The AI knows about it afterwards.
      await say('give me another example');
      expect(ai.seen.single.first['content'], contains('no cap'));
    });

    test('lessons and roleplays still ask the AI', () async {
      engine.sessionPrompt = 'ROLEPLAY';
      await say('What does no cap mean?');
      expect(ai.calls, 1);
      expect(ai.contexts.last.system, isNot(contains('"facts"')));
      engine.lesson = LessonState.start('Slang');
      await say('What does no cap mean?');
      expect(ai.calls, 2);
    });

    test('a chat sends ten messages, a practice up to twenty', () async {
      for (var i = 0; i < 12; i++) {
        await say('turn $i');
      }
      expect(ai.seen.last, hasLength(10));
      expect(ai.seen.last.last['content'], 'turn 11');
      engine.sessionPrompt = 'STORY';
      await say('and then');
      expect(ai.seen.last, hasLength(20));
    });

    test('facts outlive the shorter history', () async {
      ai.reply =
          'Nice to meet you, Ravi! [[LYRA]]{"facts":["Name is Ravi","Studies physics"]}';
      await say('I am Ravi and I study physics');
      expect(voice.spoken.single, 'Nice to meet you, Ravi!');
      ai.reply = 'Okay then.';
      for (var i = 0; i < 12; i++) {
        await say('turn $i');
      }
      expect(ai.seen.last.toString(), isNot(contains('physics')));
      expect(ai.contexts.last.system, contains('Studies physics'));
    });

    test('facts from earlier calls need permission', () async {
      engine.profile = const LearnerProfile(facts: ['Has a dog']);
      await say('hello');
      expect(ai.contexts.last.system, contains('Has a dog'));
      engine.prefs = engine.prefs.copyWith(shareLearning: false);
      await say('hello again');
      expect(ai.contexts.last.system, isNot(contains('Has a dog')));
    });

    test('timing splits the delay and ignores repeats', () async {
      ai.delay = const Duration(milliseconds: 80);
      stt.emit('hello');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      stt.emit('hello', finalResult: true);
      await Future<void>.delayed(const Duration(milliseconds: 160));
      final t = engine.timings.single;
      expect(t.waitMs, inInclusiveRange(40, 120));
      expect(t.aiMs, inInclusiveRange(70, 150));
      expect(t.totalMs, t.waitMs + t.aiMs + t.voiceMs);
      await engine.repeatLast();
      expect(engine.timings, hasLength(1));
    });

    test('the provider choice follows the setting', () async {
      await say('one');
      engine.prefs = engine.prefs.copyWith(fastest: false);
      await say('two');
      expect(ai.contexts.map((c) => c.fastest), [true, false]);
    });
  });

  test('facts are bounded, saved only when allowed, and in the profile file',
      () {
    expect(mergeFacts(['A', 'b'], ['a.', 'c']), ['b', 'a.', 'c']);
    expect(mergeFacts(const [], [for (var i = 0; i < 20; i++) 'f$i']),
        hasLength(maxFacts));
    final chat = [
      {'role': 'user', 'content': 'x'},
      assistantMessage(const TutorReply('ok', facts: ['Likes tea'])),
    ];
    LearnerProfile learn(bool keep) =>
        observeConversation(const LearnerProfile(), chat,
            today: '2026-12-29', keepFacts: keep);
    expect(LearnerProfile.fromJson(learn(true).toJson()).facts, ['Likes tea']);
    expect(learn(false).facts, isEmpty);
    expect(LearnerProfile.fromJson(const {}).facts, isEmpty);
  });

  test('the notes ask for facts and rule out private ones', () {
    final p = buildTutorPrompt(
        prefs: const TutorPrefs(languages: LanguagePrefs()),
        profile: const LearnerProfile());
    expect(p, contains('- "facts": only if'));
    expect(p, contains('Never health'));
  });

  test('new settings are saved, with safe defaults for older files', () {
    final d = TutorPrefs.fromJson(const {});
    expect((d.fastest, d.showTiming), (true, false));
    final p = TutorPrefs.fromJson(
        const TutorPrefs(fastest: false, showTiming: true).toJson());
    expect((p.fastest, p.showTiming), (false, true));
  });
}
