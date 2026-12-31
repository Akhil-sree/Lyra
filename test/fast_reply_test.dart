import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tts_service.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_reply.dart';

import 'call_engine_test.dart' show FakeAi, FakeStt, FakeTts;

const _cfg = ApiConfig(apiKey: 'k', fishKey: 'fk');
const _notes =
    '[[LYRA]]{"correction":{"corrected":"I went home","explanation":"Use went.","category":"tense"}}';
const _full = 'That sounds like fun! What did you do there? $_notes';

/// A reply the test releases piece by piece.
class StreamAi extends FakeAi {
  void Function(String)? onText;
  Completer<String> end = Completer();

  @override
  Future<String> complete(ApiConfig config, List<Map<String, String>> messages,
      {List<ApiConfig>? fallbacks, CancelToken? cancel, AiContext? context}) {
    if (context!.onText == null) {
      return super.complete(config, messages, cancel: cancel, context: context);
    }
    calls++;
    seen.add(List.of(messages));
    onText = context.onText;
    end = Completer();
    return end.future;
  }
}

/// Speech that lasts until the test ends it.
class SlowTts extends FakeTts {
  SlowTts() : super('fish');
  final List<Completer<TtsOutcome>> playing = [];

  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) {
    spoken.add(text);
    playing.add(Completer());
    return playing.last.future;
  }

  @override
  Future<void> stop() async {
    for (final p in playing.where((p) => !p.isCompleted)) {
      p.complete(TtsOutcome.interrupted);
    }
  }

  Future<void> finish() async {
    playing.last.complete(TtsOutcome.spoken);
    await pumpEventQueue();
  }
}

class Memory implements AudioSink {
  final played = <String>[];
  @override
  Future<void> playFile(String path) async =>
      played.add(File(path).readAsStringSync());
  @override
  Future<void> stop() async {}
  @override
  void dispose() {}
}

http.StreamedResponse sse(Stream<String> events) =>
    http.StreamedResponse(events.map(utf8.encode), 200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'});

String piece(String text) => 'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text}
            }
          ]
        })}\n\n';

void main() {
  group('what can be spoken early', () {
    test('only whole sentences, until the notes begin', () {
      expect(spokenSoFar('That sounds like fun! What did').text,
          'That sounds like fun!');
      expect(spokenSoFar('That sounds like fun').text, '');
      expect(spokenSoFar('That sounds like fun!').text, '',
          reason: 'could still become "fun!!" or "fun!)"');
      expect(spokenSoFar('Nice! What').text, '', reason: 'too short alone');
      expect(spokenSoFar('Nice! [[LYRA'), (text: 'Nice!', done: true));
      expect(spokenSoFar('No dots here [[LYRA]]{').text, 'No dots here');
      expect(spokenSoFar('మీరు ఈ రోజు ఎలా ఉన్నారు? చెప్పండి').text,
          'మీరు ఈ రోజు ఎలా ఉన్నారు?');
      expect(spokenSoFar('आज आपका दिन कैसा रहा। बताइए').text,
          'आज आपका दिन कैसा रहा।');
    });

    test('titles, numbers and bold text are not cut in half', () {
      for (final s in [
        'Yesterday I met Dr. Rao there',
        'It costs about 3.5 dollars',
        'Here are the steps: 1. Open it',
        'Remember **this rule. It helps',
      ]) {
        expect(spokenSoFar(s).text, '', reason: s);
      }
    });

    test('every prefix agrees with the final reply and leaks no notes', () {
      for (final raw in [
        _full,
        'Great, well done today!\n```json\n$_notes\n```',
        'Great, well done today! {"correction":null,"vocab":[]}',
        "Great, well done today! (By the way — we say 'I went.', not 'I goed'.) ",
        'Use [this one] here please. Then a set {1, 2} is fine. Ok?',
      ]) {
        final text = parseTutorReply(raw).text;
        for (var i = 0; i <= raw.length; i++) {
          final early = spokenSoFar(raw.substring(0, i)).text;
          expect(text, startsWith(early), reason: raw.substring(0, i));
        }
      }
    });
  });

  group('streamed requests', () {
    const messages = [
      {'role': 'user', 'content': 'hi'}
    ];
    late List<String> heard;
    late int requests;
    late Map body;
    setUp(() {
      heard = [];
      requests = 0;
    });

    Future<String> ask(Future<http.StreamedResponse> Function(int n) answer,
            {CancelToken? cancel, int retries = 1}) =>
        OpenRouterDirectService(
                retryBase: Duration.zero,
                maxRetries: retries,
                stallLimit: const Duration(milliseconds: 60),
                client: MockClient.streaming((r, bytes) async {
                  body = jsonDecode(await bytes.bytesToString()) as Map;
                  return answer(++requests);
                }))
            .complete(_cfg, messages,
                cancel: cancel, context: AiContext('S', onText: heard.add));

    test('text arrives in order, across split characters and keep-alives',
        () async {
      final bytes = utf8.encode(
          ': OPENROUTER PROCESSING\n\n${piece('Olá, ')}${piece('నమస్తే!')}data: [DONE]\n\n');
      final reply = await ask((_) async => http.StreamedResponse(
          Stream.fromIterable([
            for (final b in bytes) [b]
          ]),
          200,
          headers: {'content-type': 'text/event-stream'}));
      expect(body['stream'], isTrue);
      expect(heard, ['Olá, ', 'Olá, నమస్తే!']);
      expect(reply, 'Olá, నమస్తే!');
    });

    test('the fastest provider is requested only when wanted', () async {
      Future<Object?> provider(String model, bool fastest) async {
        await OpenRouterDirectService(
            client: MockClient.streaming((r, bytes) async {
          body = jsonDecode(await bytes.bytesToString()) as Map;
          return sse(Stream.value(piece('Fine now.')));
        })).complete(ApiConfig(apiKey: 'k', model: model), messages,
            context: AiContext('S', onText: heard.add, fastest: fastest));
        return body['provider'];
      }

      expect(await provider('', true), {'sort': 'latency'});
      expect(await provider('', false), isNull);
      expect(await provider('a/b:floor', true), isNull,
          reason: 'that model name asks for the cheapest provider');
    });

    test('endpoints that cannot stream still work', () async {
      final reply = await ask((_) async => http.StreamedResponse(
          Stream.value(
              utf8.encode('{"choices":[{"message":{"content":"ok"}}]}')),
          200,
          headers: {'content-type': 'application/json'}));
      expect(reply, 'ok');
    });

    test('a failure before any speech is retried', () async {
      final reply = await ask((n) async => n == 1
          ? sse(Stream.value('data: {"error":{"code":502,"message":"x"}}\n\n'))
          : sse(Stream.value(piece('Fine now.'))));
      expect((requests, reply), (2, 'Fine now.'));
    });

    test('an error inside the stream keeps its meaning', () async {
      await expectLater(
          ask((_) async => sse(
              Stream.value('data: {"error":{"code":402,"message":"x"}}\n\n'))),
          throwsA(isA<LyraException>()
              .having((e) => e.code, 'code', LyraErrorCode.openRouterCredits)));
      expect(requests, 1);
    });

    test('a break after speech began ends the reply without repeating it',
        () async {
      const start = 'That sounds like fun! What did';
      Stream<String> broken() async* {
        yield piece(start);
        throw const SocketException('reset');
      }

      // Sends the beginning, then stays open without another word.
      Stream<String> stalled() =>
          (StreamController<String>()..add(piece(start))).stream;

      for (final s in [
        broken(),
        stalled(),
        Stream.fromIterable([piece(start), 'data: {"error":{"code":502}}\n\n']),
      ]) {
        requests = 0;
        expect(await ask((_) async => sse(s)), 'That sounds like fun!');
        expect(requests, 1);
      }
    });

    test('cancelling stops the text and is not treated as a reply', () async {
      final cancel = CancelToken();
      final source = StreamController<String>();
      final result = ask((_) async => sse(source.stream), cancel: cancel);
      final failed = expectLater(
          result,
          throwsA(isA<LyraException>()
              .having((e) => e.code, 'code', LyraErrorCode.cancelled)));
      source.add(piece('That sounds like fun! '));
      await pumpEventQueue();
      cancel.cancel();
      source.add(piece('More text here.'));
      await source.close();
      await failed;
      expect(heard, ['That sounds like fun! ']);
    });
  });

  group('in a call', () {
    late StreamAi ai;
    late FakeStt stt;
    late SlowTts voice;
    late CallEngine engine;

    setUp(() async {
      ai = StreamAi();
      stt = FakeStt();
      voice = SlowTts();
      engine =
          CallEngine(stt: stt, ai: ai, fish: voice, android: FakeTts('phone'))
            ..config = _cfg;
      await engine.start();
    });
    tearDown(() => engine.dispose());

    Future<void> say(String s) async {
      stt.emit(s, finalResult: true);
      await pumpEventQueue();
    }

    Future<void> receive(String soFar) async {
      ai.onText!(soFar);
      await pumpEventQueue();
    }

    test('speaks the first sentence while the rest is still arriving',
        () async {
      await say('I go home');
      await receive('That sounds like');
      expect(engine.state, CallState.thinking);
      await receive('That sounds like fun! What');
      expect(engine.state, CallState.speaking);
      expect(voice.spoken, ['That sounds like fun!']);
      expect(engine.lyraMessage, 'That sounds like fun!');

      await receive('That sounds like fun! What did you do there? [[LYRA]]{');
      expect(voice.preloaded.last, 'What did you do there?',
          reason: 'fetched before the first sentence ends');
      ai.end.complete(_full);
      await pumpEventQueue();
      expect(voice.spoken, hasLength(1), reason: 'one voice at a time');
      expect(engine.lastTurn!.correction!.corrected, 'I went home');

      for (var i = 0; i < 5; i++) {
        await voice.finish();
      }
      expect(voice.spoken, [
        'That sounds like fun!',
        'What did you do there?',
        'You can say:',
        'I went home',
        'Use went.',
      ]);
      expect(engine.history.map((m) => m['content']),
          ['I go home', 'That sounds like fun! What did you do there?']);
      expect(engine.state, CallState.listening);
    });

    test('waits, still speaking, when the voice is faster than the AI',
        () async {
      await say('hello');
      await receive('That sounds like fun! What');
      await voice.finish();
      expect(engine.state, CallState.speaking);
      ai.end.complete(_full);
      await pumpEventQueue();
      expect(voice.spoken.last, 'What did you do there?');
    });

    test('interrupting keeps what was heard and drops the rest', () async {
      await say('hello');
      await receive('That sounds like fun! What');
      await engine.interrupt();
      expect(engine.state, CallState.listening);
      ai.onText!('That sounds like fun! What did you do there? Tell');
      ai.end.complete(_full);
      await pumpEventQueue();
      expect(voice.spoken, ['That sounds like fun!']);
      expect(engine.history.map((m) => m['content']),
          ['hello', 'That sounds like fun!']);
      expect(engine.state, CallState.listening);
    });

    test('ending the call mid-reply saves what was heard', () async {
      List<Map<String, String>>? saved;
      engine.onConversationEnded = (m) => saved = m;
      await say('hello');
      await receive('That sounds like fun! What');
      await engine.endCall();
      expect(saved!.last['content'], 'That sounds like fun!');
      ai.end.complete(_full);
      await pumpEventQueue();
      expect(engine.state, CallState.idle);
      expect(engine.history, isEmpty);
    });

    test('a goodbye ends the call only after everything is said', () async {
      await say('goodbye');
      await receive('It was lovely talking to you! See');
      ai.end.complete('It was lovely talking to you! See you soon.');
      await pumpEventQueue();
      await voice.finish();
      expect(engine.state, CallState.speaking);
      await voice.finish();
      expect(voice.spoken.last, 'See you soon.');
      expect(engine.state, CallState.idle);
    });

    test('an unexpected failure after speaking began stops cleanly', () async {
      await say('hello');
      await receive('That sounds like fun! What');
      ai.end.completeError(StateError('bug'));
      await pumpEventQueue();
      expect((engine.state, engine.history.length), (CallState.idle, 2));
      expect(engine.error, isNotNull);
    });
  });

  group('waiting for the learner', () {
    Future<(CallEngine, FakeStt, FakeAi)> listening(int ms) async {
      final stt = FakeStt(), ai = FakeAi();
      final e = CallEngine(
          stt: stt, ai: ai, fish: FakeTts('f'), android: FakeTts('a'))
        ..config = _cfg
        ..prefs = TutorPrefs(lyraStarts: false, waitMs: ms);
      addTearDown(e.dispose);
      await e.start();
      return (e, stt, ai);
    }

    Future<void> pause(int ms) => Future.delayed(Duration(milliseconds: ms));

    test('answers after the chosen silence, restarted by each word', () async {
      final (_, stt, ai) = await listening(200);
      await pause(300);
      expect(ai.calls, 0, reason: 'silence before speaking is not an answer');
      final firstSession = stt.onResult!;
      stt.emit('I went');
      await pause(120);
      stt.emit('I went home');
      await pause(120);
      expect(ai.calls, 0);
      await pause(160);
      expect(ai.calls, 1);
      expect(ai.seen.single.last['content'], 'I went home');
      firstSession('I went home', true);
      await pause(20);
      expect(ai.calls, 1, reason: 'a late final result is the same turn');
    });

    test('a longer wait is respected, and ending the call cancels it',
        () async {
      final (e, stt, ai) = await listening(400);
      stt.emit('hmm let me think');
      await pause(200);
      expect(ai.calls, 0);
      await e.endCall();
      await pause(300);
      expect(ai.calls, 0);
    });

    test('the choice is saved; older and odd files get the default', () {
      expect(
          TutorPrefs.fromJson(const TutorPrefs(waitMs: 4000).toJson()).waitMs,
          4000);
      expect(TutorPrefs.fromJson({}).waitMs, 1500);
      expect(TutorPrefs.fromJson({'waitMs': 1}).waitMs, 1500);
    });
  });

  test('Fish plays audio fetched early, without asking twice', () async {
    final dir = Directory.systemTemp.createTempSync('lyra_fish');
    addTearDown(() => dir.deleteSync(recursive: true));
    final asked = <String>[];
    var failNext = false;
    final sink = Memory();
    final fish = FishSpeechTtsService(
        sink: sink,
        tempDir: () async => dir,
        client: MockClient((r) async {
          final text = (jsonDecode(r.body) as Map)['text'] as String;
          asked.add(text);
          if (failNext) {
            failNext = false;
            return http.Response('', 429);
          }
          return http.Response('audio:$text', 200,
              headers: {'content-type': 'audio/wav'});
        }));
    await fish.prepare(_cfg);
    fish.preload('two', _cfg);
    expect(await fish.speak('two', _cfg), TtsOutcome.spoken);
    expect(asked, ['two']);

    failNext = true;
    fish.preload('three', _cfg);
    expect(await fish.speak('three', _cfg), TtsOutcome.spoken,
        reason: 'one hiccup does not lose the voice');

    fish.preload('stale', _cfg);
    await fish.stop();
    expect(await fish.speak('new', _cfg), TtsOutcome.spoken);
    expect(sink.played, ['audio:two', 'audio:three', 'audio:new']);
    expect(dir.listSync(), isEmpty);
  });
}
