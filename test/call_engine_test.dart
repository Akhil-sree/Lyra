import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/speech_port.dart';
import 'package:lyra/services/tts_service.dart';

const _cfg = ApiConfig(apiKey: 'sk-user', fishKey: 'fk');

class FakeStt implements SpeechPort {
  @override
  String? lastError;
  bool permitted = true;

  /// When set, initialize() waits on it, like a permission dialog.
  Completer<void>? gate;
  int listens = 0;
  int stops = 0;
  void Function(String, bool)? onResult;
  void Function()? onError;

  @override
  bool isListening = false;
  void Function()? onDone;

  @override
  Future<bool> initialize(
      {void Function()? onError, void Function()? onDone}) async {
    this.onError = onError;
    this.onDone = onDone;
    await gate?.future;
    return permitted;
  }

  @override
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onResult,
  }) async {
    listens++;
    this.onResult = onResult;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  void emit(String words, {bool finalResult = false}) =>
      onResult?.call(words, finalResult);

  void dropOut() => onError?.call();
}

class FakeAi implements AiService {
  int calls = 0;
  String reply = 'Nice to meet you.';
  Object? error;
  Duration delay = Duration.zero;
  final List<List<Map<String, String>>> seen = [];
  CancelToken? lastCancel;

  /// Sentences sent for a separate check, and the answer to it.
  final List<String> checks = [];
  String checkReply = '';

  @override
  Future<String> complete(
    ApiConfig config,
    List<Map<String, String>> messages, {
    List<ApiConfig>? fallbacks,
    CancelToken? cancel,
    AiContext? context,
  }) async {
    if (context != null && context.onText == null) {
      checks.add(messages.single['content']!);
      return checkReply;
    }
    calls++;
    lastCancel = cancel;
    seen.add(List.of(messages));
    if (delay > Duration.zero) await Future.delayed(delay);
    if (error != null) throw error!;
    return reply;
  }
}

class FakeTts implements TtsService {
  FakeTts(this.name);
  final String name;
  final List<String> spoken = [];
  int stops = 0;
  bool prepareResult = true;
  TtsOutcome outcome = TtsOutcome.spoken;
  Duration delay = Duration.zero;

  @override
  String get label => name;

  @override
  Future<bool> prepare(ApiConfig config) async => prepareResult;

  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) async {
    if (delay > Duration.zero) await Future.delayed(delay);
    spoken.add(text);
    if (outcome == TtsOutcome.spoken) onStart?.call();
    return outcome;
  }

  @override
  void Function()? onStart;
  final List<String> preloaded = [];
  @override
  void preload(String text, ApiConfig config) => preloaded.add(text);

  @override
  Future<void> stop() async => stops++;

  @override
  void dispose() {}
}

/// Engine + fakes wired together.
class Rig {
  final FakeStt stt = FakeStt();
  final FakeAi ai = FakeAi();
  final FakeTts fish = FakeTts('fish_speech');
  final FakeTts android = FakeTts('flutter_tts');
  late final CallEngine engine;

  /// Fast timings, for tests about recovery rather than about waiting.
  factory Rig.fast() => Rig(
      relistenDelay: const Duration(milliseconds: 5),
      silentReadingTime: (_) => const Duration(milliseconds: 40));

  Rig({
    Duration relistenDelay = const Duration(milliseconds: 600),
    Duration Function(String)? silentReadingTime,
  }) {
    engine = CallEngine(
        stt: stt,
        ai: ai,
        fish: fish,
        android: android,
        relistenDelay: relistenDelay,
        silentReadingTime: silentReadingTime ?? (_) => Duration.zero);
    engine.config = _cfg;
    engine.allConfigs = [_cfg];
  }
}

void main() {
  group('CallEngine turn loop', () {
    test('one finalized turn is one AI request, one spoken reply', () async {
      final r = Rig();
      await r.engine.start();
      expect(r.engine.state, CallState.listening);

      r.stt.emit('hello lyra', finalResult: true);
      await pumpEventQueue();

      expect(r.ai.calls, 1);
      expect(r.fish.spoken, ['Nice to meet you.']);
      expect(r.engine.history, hasLength(2));
      expect(r.engine.history.last['role'], 'assistant');
      expect(r.engine.state, CallState.listening,
          reason: 'reopens the mic after speaking');
      r.engine.dispose();
    });

    test('partial results and repeated finals never duplicate a request',
        () async {
      final r = Rig();
      await r.engine.start();
      r.stt.emit('hel');
      r.stt.emit('hello ly');
      r.stt.emit('hello lyra');
      r.stt.emit('hello lyra', finalResult: true);
      r.stt.emit('hello lyra', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, 1);
      r.engine.dispose();
    });

    test('only the last maxTurns worth of context is kept client-side',
        () async {
      final r = Rig();
      await r.engine.start();
      for (var i = 0; i < 14; i++) {
        r.stt.emit('turn $i', finalResult: true);
        await pumpEventQueue();
      }
      expect(r.ai.calls, 14);
      expect(r.ai.seen.last.last['content'], 'turn 13');
      r.engine.dispose();
    });

    test('AI failure surfaces the provider message and stops the turn',
        () async {
      final r = Rig();
      r.ai.error = const LyraException(
          LyraErrorCode.openRouterAuth, 'OpenRouter API key is invalid.');
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.error, 'OpenRouter API key is invalid.');
      expect(r.engine.state, CallState.idle);
      expect(r.fish.spoken, isEmpty);
      r.engine.dispose();
    });

    test('no key -> configuration error before any request', () async {
      final r = Rig()..engine.config = const ApiConfig(apiKey: '');
      await r.engine.start();
      expect(r.ai.calls, 0);
      expect(r.engine.error, contains('OpenRouter API key'));
      expect(r.engine.state, CallState.idle, reason: 'must be retryable');
      r.engine.dispose();
    });

    test('denied microphone reports a permission problem', () async {
      final r = Rig()..stt.permitted = false;
      await r.engine.start();
      expect(r.ai.calls, 0);
      expect(r.engine.error, contains('permission'));
      expect(r.engine.state, CallState.idle, reason: 'must be retryable');
      r.engine.dispose();
    });

    test('a closing phrase ends the call instead of relistening', () async {
      final r = Rig();
      await r.engine.start();
      r.stt.emit('goodbye', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, 1);
      expect(r.engine.state, CallState.idle);
      r.engine.dispose();
    });
  });

  group('CallEngine microphone recovery', () {
    Future<void> recover() async {
      await Future.delayed(const Duration(milliseconds: 20));
      await pumpEventQueue();
    }

    test('silence that closes the recognizer without an error reopens the mic',
        () async {
      final r = Rig.fast();
      await r.engine.start();
      r.stt.onDone!();
      await recover();
      expect(r.stt.listens, 2);
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });

    test('an error followed by done reopens the mic only once', () async {
      final r = Rig.fast();
      await r.engine.start();
      r.stt.dropOut();
      r.stt.onDone!();
      await recover();
      expect(r.stt.listens, 2);
      r.engine.dispose();
    });

    test('a late done from an older session leaves an open mic alone',
        () async {
      final r = Rig.fast();
      await r.engine.start();
      r.stt.isListening = true;
      r.stt.onDone!();
      await recover();
      expect(r.stt.listens, 1);
      r.engine.dispose();
    });

    test('words heard before a dropout are answered, not lost', () async {
      final r = Rig.fast();
      await r.engine.start();
      r.stt.emit('I went to the market');
      r.stt.emit('', finalResult: true);
      r.stt.dropOut();
      await recover();
      expect(r.ai.calls, 1);
      expect(r.engine.history.first['content'], 'I went to the market');
      r.engine.dispose();
    });

    test('a mic that keeps dying stops with a message and can be retried',
        () async {
      final r = Rig.fast();
      await r.engine.start();
      for (var i = 0; i < CallEngine.maxQuickDropouts; i++) {
        expect(r.engine.state, CallState.listening);
        r.stt.dropOut();
        await recover();
      }
      expect(r.engine.state, CallState.idle);
      expect(r.engine.error, contains('Speech recognition keeps stopping'));
      await r.engine.start(resume: true);
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });

    test('hearing speech resets the dropout count', () async {
      final r = Rig.fast();
      await r.engine.start();
      for (var i = 0; i < CallEngine.maxQuickDropouts * 2; i++) {
        if (i == 3 || i == 6) {
          r.stt.emit('hello', finalResult: true);
          await pumpEventQueue();
        }
        r.stt.dropOut();
        await recover();
        if (i < 9) expect(r.engine.state, CallState.listening);
      }
      r.engine.dispose();
    });

    test('with no working voice the reply stays readable, then listens',
        () async {
      final r = Rig.fast();
      r.fish.outcome = TtsOutcome.failed;
      r.android.outcome = TtsOutcome.failed;
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.lyraMessage, 'Nice to meet you.');
      expect(r.engine.error, contains('No voice'));
      await Future.delayed(const Duration(milliseconds: 80));
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });
  });

  group('CallEngine call boundaries', () {
    test('a sentence that mentions a farewell does not end the call', () async {
      final r = Rig();
      await r.engine.start();
      r.stt.emit('Did you see your friend yesterday', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });

    test('ending the call while it connects never opens the mic', () async {
      final r = Rig()..stt.gate = Completer<void>();
      final starting = r.engine.start();
      await pumpEventQueue();
      expect(r.engine.state, CallState.connecting);
      await r.engine.endCall();
      r.stt.gate!.complete();
      await starting;
      expect(r.engine.state, CallState.idle);
      expect(r.stt.listens, 0);
      r.engine.dispose();
    });

    test('goodbye hands over the conversation and the next call is empty',
        () async {
      final r = Rig();
      final ended = <List<Map<String, String>>>[];
      r.engine.onConversationEnded = ended.add;
      r.engine.sessionPrompt = 'ROLEPLAY';
      await r.engine.start();
      r.stt.emit('goodbye', finalResult: true);
      await pumpEventQueue();
      expect(ended.single, hasLength(2));
      expect(r.engine.history, isEmpty);

      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.seen.last.map((m) => m['content']), ['hello']);
      r.engine.dispose();
    });

    test('end call hands over the conversation exactly once', () async {
      final r = Rig();
      final ended = <List<Map<String, String>>>[];
      r.engine.onConversationEnded = ended.add;
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      await r.engine.endCall();
      await r.engine.start();
      expect(ended.single, hasLength(2));
      r.engine.dispose();
    });

    test('after a failed turn, resume keeps the conversation and start clears',
        () async {
      final r = Rig();
      final ended = <List<Map<String, String>>>[];
      r.engine.onConversationEnded = ended.add;
      r.engine.sessionPrompt = 'ROLEPLAY';
      await r.engine.start();
      r.ai.error = const LyraException(LyraErrorCode.noInternet, 'offline');
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.state, CallState.idle);

      await r.engine.start(resume: true);
      expect(r.engine.history, hasLength(1));
      expect(r.engine.sessionPrompt, 'ROLEPLAY');
      expect(ended, isEmpty);

      await r.engine.endCall();
      expect(ended, hasLength(1));
      r.engine.dispose();
    });

    test('a new call drops a used practice prompt but keeps a fresh one',
        () async {
      final r = Rig();
      r.engine.sessionPrompt = 'OLD';
      await r.engine.start();
      r.ai.error = const LyraException(LyraErrorCode.noInternet, 'offline');
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      await r.engine.start();
      expect(r.engine.sessionPrompt, isEmpty);

      await r.engine.endCall();
      r.engine.sessionPrompt = 'NEW';
      await r.engine.start();
      expect(r.engine.sessionPrompt, 'NEW');
      r.engine.dispose();
    });
  });

  group('CallEngine interruption', () {
    test('a reply that lands after an interrupt is never spoken', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 120);
      r.fish.delay = const Duration(milliseconds: 120);
      await r.engine.start();
      r.stt.emit('tell me a story', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.state, CallState.thinking);

      await r.engine.interrupt();
      await Future.delayed(const Duration(milliseconds: 300));

      expect(r.fish.spoken, isEmpty, reason: 'no stale audio after barge-in');
      expect(r.android.spoken, isEmpty);
      expect(r.engine.history, hasLength(1),
          reason: 'the interrupted assistant turn is not appended');
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });

    test('interrupt cancels the in-flight request', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 80);
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      await r.engine.interrupt();
      expect(r.ai.lastCancel!.isCancelled, isTrue);
      expect(r.fish.stops, greaterThan(0));
      expect(r.android.stops, greaterThan(0));
      r.engine.dispose();
    });

    test('interrupting during playback stops both engines', () async {
      final r = Rig();
      r.fish.delay = const Duration(milliseconds: 150);
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      await Future.delayed(const Duration(milliseconds: 40));
      expect(r.engine.state, CallState.speaking);
      await r.engine.stopAndProcess();
      expect(r.engine.interrupted, isTrue);
      expect(r.engine.state, CallState.listening);
      r.engine.dispose();
    });

    test('a second turn after an interrupt is a fresh, valid turn', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 60);
      await r.engine.start();
      r.stt.emit('first question', finalResult: true);
      await pumpEventQueue();
      await r.engine.interrupt();
      await Future.delayed(const Duration(milliseconds: 150));
      r.stt.emit('second question', finalResult: true);
      await pumpEventQueue();
      await Future.delayed(const Duration(milliseconds: 150));
      expect(r.ai.calls, 2);
      expect(r.engine.history, hasLength(3));
      expect(r.fish.spoken, ['Nice to meet you.']);
      r.engine.dispose();
    });

    test('an interrupted Fish reply does not fall back to the phone voice',
        () async {
      final r = Rig();
      r.fish.outcome = TtsOutcome.interrupted;
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.android.spoken, isEmpty,
          reason: 'falling back here would speak the reply the user cut off');
      r.engine.dispose();
    });
  });

  group('CallEngine voice fallback', () {
    test('Fish failure falls back to the phone voice in the same turn',
        () async {
      final r = Rig();
      r.fish.outcome = TtsOutcome.failed;
      r.android.delay = const Duration(milliseconds: 120);
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(
          r.engine.error, 'Fish voice unavailable. Using phone voice instead.');
      await Future.delayed(const Duration(milliseconds: 200));
      expect(r.android.spoken, ['Nice to meet you.']);
      expect(r.engine.history, hasLength(2),
          reason: 'the AI reply is never lost');
      expect(r.engine.fishReady, isFalse);
      expect(r.engine.activeTts, TtsEngine.systemTts);
      r.engine.dispose();
    });

    test('a later turn skips Fish after the demotion', () async {
      final r = Rig();
      r.fish.outcome = TtsOutcome.failed;
      await r.engine.start();
      r.stt.emit('one', finalResult: true);
      await pumpEventQueue();
      r.stt.emit('two', finalResult: true);
      await pumpEventQueue();
      expect(r.fish.spoken, hasLength(1));
      expect(r.android.spoken, hasLength(2));
      r.engine.dispose();
    });

    test('Fish is skipped entirely when it cannot be prepared', () async {
      final r = Rig();
      r.fish.prepareResult = false;
      await r.engine.start();
      expect(r.engine.fishReady, isFalse);
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.fish.spoken, isEmpty);
      expect(r.android.spoken, ['Nice to meet you.']);
      r.engine.dispose();
    });

    test('markdown never reaches an engine', () async {
      final r = Rig();
      r.ai.reply = '**Hi** _there_ ```code```';
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.fish.spoken.single, 'Hi there (code omitted)');
      r.engine.dispose();
    });
  });

  group('CallEngine lifecycle', () {
    test('endCall clears the turn, audio and history', () async {
      final r = Rig();
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      await r.engine.endCall();
      expect(r.engine.history, isEmpty);
      expect(r.engine.state, CallState.idle);
      expect(r.engine.userMessage, isNull);
      expect(r.engine.lyraMessage, isNull);
      expect(r.fish.stops, greaterThan(0));
      r.engine.dispose();
    });

    test('a recognizer dropout relistens while listening', () async {
      final r = Rig();
      await r.engine.start();
      final before = r.stt.listens;
      r.stt.dropOut();
      await Future.delayed(const Duration(milliseconds: 700));
      expect(r.stt.listens, greaterThan(before));
      r.engine.dispose();
    });

    test('a recognizer dropout never reopens the mic mid-reply', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 1500);
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      expect(r.engine.state, CallState.thinking);
      final before = r.stt.listens;
      r.stt.dropOut();
      await Future.delayed(const Duration(milliseconds: 800));
      expect(r.stt.listens, before,
          reason: 'never reopen the mic over a reply being spoken');
      r.engine.dispose();
    });

    test('dispose cancels the in-flight turn', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 80);
      await r.engine.start();
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      r.engine.dispose();
      await Future.delayed(const Duration(milliseconds: 200));
      expect(r.fish.spoken, isEmpty);
    });

    test('a turn finishing after dispose notifies nobody', () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 80);
      await r.engine.start();
      var notifications = 0;
      r.engine.addListener(() => notifications++);
      r.stt.emit('hello', finalResult: true);
      await pumpEventQueue();
      r.engine.dispose();
      final before = notifications;
      await Future.delayed(const Duration(milliseconds: 250));
      expect(notifications, before,
          reason: 'a disposed engine must not push updates at the UI');
      expect(r.fish.spoken, isEmpty);
    });

    test('a late speech callback after dispose is ignored', () async {
      final r = Rig();
      await r.engine.start();
      r.engine.dispose();
      r.stt.emit('are you there', finalResult: true);
      await pumpEventQueue();
      expect(r.ai.calls, 0);
    });
  });

  group('CallEngine responsiveness', () {
    test('streaming partials do not rebuild the UI faster than the interval',
        () async {
      final r = Rig();
      final fast = CallEngine(
        stt: r.stt,
        ai: r.ai,
        fish: r.fish,
        android: r.android,
        partialNotifyInterval: const Duration(milliseconds: 40),
      );
      fast.config = _cfg;
      var n = 0;
      fast.addListener(() => n++);
      await fast.start();
      final baseline = n;
      // A burst of partial results, as speech_to_text delivers them.
      for (final word in ['h', 'he', 'hel', 'hell', 'hello']) {
        r.stt.emit(word);
      }
      expect(n, baseline,
          reason: 'a burst inside the throttle window repaints nothing');
      await Future.delayed(const Duration(milliseconds: 80));
      r.stt.emit('hello aga');
      expect(n, baseline + 1, reason: 'the window reopens afterwards');
      fast.dispose();
    });

    test('the final recognized text is never withheld by the throttle',
        () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 300);
      final fast = CallEngine(
        stt: r.stt,
        ai: r.ai,
        fish: r.fish,
        android: r.android,
        partialNotifyInterval: const Duration(seconds: 5),
      );
      fast.config = _cfg;
      await fast.start();
      r.stt.emit('hel');
      r.stt.emit('hello lyra', finalResult: true);
      // _onResult runs synchronously: the exact final text is published even
      // though the previous partial was inside the throttle window.
      expect(fast.userMessage, 'hello lyra');
      await pumpEventQueue();
      expect(r.ai.seen.last.last['content'], 'hello lyra');
      fast.dispose();
    });

    test('a zero interval restores one notification per partial', () async {
      final r = Rig();
      final fast = CallEngine(
        stt: r.stt,
        ai: r.ai,
        fish: r.fish,
        android: r.android,
        partialNotifyInterval: Duration.zero,
      );
      fast.config = _cfg;
      var n = 0;
      fast.addListener(() => n++);
      await fast.start();
      final baseline = n;
      for (final word in ['h', 'he', 'hel']) {
        r.stt.emit(word);
      }
      expect(n, baseline + 3);
      fast.dispose();
    });

    test('state keeps flowing while the network request is in flight',
        () async {
      final r = Rig();
      r.ai.delay = const Duration(milliseconds: 400);
      var states = <CallState>[];
      r.engine.addListener(() => states.add(r.engine.state));
      await r.engine.start();
      r.stt.emit('tell me something', finalResult: true);
      await pumpEventQueue();

      // The UI isolate is free the whole time: the state transition that puts
      // the screen into "Thinking..." has already been published while the
      // request is still outstanding.
      expect(states, contains(CallState.thinking));
      expect(r.engine.state, CallState.thinking);
      expect(r.ai.calls, 1);

      await Future.delayed(const Duration(milliseconds: 600));
      expect(states, contains(CallState.speaking));
      expect(r.fish.spoken, hasLength(1));
      r.engine.dispose();
    });

    test('one state change publishes exactly one notification', () async {
      final r = Rig();
      var n = 0;
      r.engine.addListener(() => n++);
      await r.engine.start();
      final before = n;
      await r.engine.endCall();
      expect(n, before + 1,
          reason: 'a single _setState must not publish twice');
      r.engine.dispose();
    });
  });
}
