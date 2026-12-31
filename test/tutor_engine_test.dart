import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/languages.dart';
import 'package:lyra/services/lesson.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tts_service.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_reply.dart';

import 'call_engine_test.dart' show FakeAi, FakeStt, FakeTts;

/// Answers from a script and records the instructions sent with each turn.
class ScriptedAi extends FakeAi {
  final List<String> script = [];
  final List<String> systems = [];

  /// Holds back the answers to separate checks.
  Completer<void>? checkGate;

  @override
  Future<String> complete(ApiConfig config, List<Map<String, String>> messages,
      {List<ApiConfig>? fallbacks,
      CancelToken? cancel,
      AiContext? context}) async {
    if (context!.onText == null) {
      await checkGate?.future;
      return super.complete(config, messages, cancel: cancel, context: context);
    }
    systems.add(context.system);
    if (script.isNotEmpty) reply = script.removeAt(0);
    return super.complete(config, messages,
        fallbacks: fallbacks, cancel: cancel, context: context);
  }
}

/// Records the locale and speed of everything the phone says.
class LocaleTts extends FakeTts {
  LocaleTts() : super('phone');
  final List<(String, String)> said = [];
  final List<double> rates = [];
  Set<String> missing = {};

  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) async {
    rates.add(config.speechRate);
    if (missing.contains(config.language)) return TtsOutcome.noVoice;
    said.add((config.language, text));
    return super.speak(text, config);
  }
}

class LocaleStt extends FakeStt {
  String? locale;
  @override
  Future<void> listen(
      {required String locale, required void Function(String, bool) onResult}) {
    this.locale = locale;
    return super.listen(locale: locale, onResult: onResult);
  }
}

const _corrected =
    'That sounds fun! What did you do? [[LYRA]]{"correction":{"corrected":"Today I went to college","explanation":"Past events use went.","category":"tense","important":false}}';

void main() {
  late ScriptedAi ai;
  late LocaleStt stt;
  late LocaleTts tts;
  late CallEngine engine;
  late Directory root;

  setUp(() {
    root = Directory.systemTemp.createTempSync('lyra_engine');
    ai = ScriptedAi();
    stt = LocaleStt();
    tts = LocaleTts();
    engine = CallEngine(
        stt: stt,
        ai: ai,
        fish: FakeTts('fish')..prepareResult = false,
        android: tts,
        lessons: LessonStore(root: root),
        silentReadingTime: (_) => Duration.zero)
      ..config = const ApiConfig(apiKey: 'k')
      ..prefs = const TutorPrefs();
  });
  tearDown(() async {
    engine.dispose();
    // Windows refuses while a last write is still finishing.
    for (var i = 0; root.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      try {
        root.deleteSync(recursive: true);
      } on FileSystemException {
        if (i == 50) rethrow;
      }
    }
  });

  /// Real file writes finish outside the microtask queue.
  Future<void> settle() async {
    for (var i = 0; i < 8; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  Future<void> say(String text) async {
    stt.emit(text, finalResult: true);
    await settle();
  }

  test('Lyra speaks first, then listens', () async {
    ai.reply = 'Hey! How was your day?';
    await engine.start();
    expect(tts.spoken, ['Hey! How was your day?']);
    expect(engine.history.single['role'], 'assistant');
    expect(engine.state, CallState.listening);
    expect(ai.seen.single.single['content'], contains('just connected'));
    await say('It was good');
    expect(ai.seen.last.map((m) => m['content']),
        ['Hey! How was your day?', 'It was good']);
  });

  test('a greeting that fails is reported and retried', () async {
    ai.error = const LyraException(LyraErrorCode.noInternet, 'offline');
    await engine.start();
    expect((engine.state, engine.errorCode),
        (CallState.idle, LyraErrorCode.noInternet));
    ai.error = null;
    await engine.start(resume: true);
    expect(engine.state, CallState.listening);
    expect(engine.errorCode, isNull);
  });

  test('retry resends what the learner said', () async {
    await engine.start();
    ai.error = const LyraException(LyraErrorCode.noInternet, 'offline');
    await say('I like mangoes');
    expect(engine.state, CallState.idle);
    ai.error = null;
    await engine.start(resume: true);
    expect(ai.seen.last.last['content'], 'I like mangoes');
    expect(engine.history.where((m) => m['role'] == 'user'), hasLength(1));
    expect(engine.state, CallState.listening);
  });

  test('reply and correction stay separate, and both are spoken', () async {
    await engine.start();
    tts.spoken.clear();
    ai.reply = _corrected;
    await say('Today I go to college');
    expect(tts.spoken, [
      'That sounds fun! What did you do?',
      'You can say:',
      'Today I went to college',
      'Past events use went.',
    ]);
    expect(engine.lastTurn!.correction!.corrected, 'Today I went to college');
    expect(engine.lyraMessage, isNull, reason: 'listening again');
    expect(engine.history.last['content'], 'That sounds fun! What did you do?');
    // The correction is not fed back to the model as conversation.
    await say('And then I slept');
    expect(ai.seen.last.toString(), isNot(contains('Past events')));
  });

  test('corrections can be silent, deferred, filtered or off', () async {
    await engine.start();
    ai.reply = _corrected;
    Future<int> spokenWith(TutorPrefs p) async {
      engine.prefs = p;
      tts.spoken.clear();
      await say('Today I go to college');
      return tts.spoken.length;
    }

    expect(await spokenWith(const TutorPrefs(speakCorrections: false)), 1);
    expect(engine.lastTurn!.correction, isNotNull);

    expect(
        await spokenWith(const TutorPrefs(corrections: CorrectionMode.after)),
        1);
    expect(CallEngine.visibleCorrection(engine.lastTurn, engine.prefs), isNull);
    expect(correctionOf(engine.history.last), isNotNull,
        reason: 'kept for the review after the call');

    for (final m in [CorrectionMode.important, CorrectionMode.off]) {
      expect(await spokenWith(TutorPrefs(corrections: m)), 1);
      expect(correctionOf(engine.history.last), isNull);
    }
  });

  group('a better way to say it', () {
    const better =
        'Nice. [[LYRA]]{"correction":{"corrected":"I will send it soon","professional":"I will send it to you shortly.","category":"none"}}';

    test('is suggested and spoken for a correct sentence', () async {
      await engine.start();
      tts.spoken.clear();
      ai.reply = better;
      await say('I will send it soon');
      expect(tts.spoken, [
        'Nice.',
        'A more professional way to say it:',
        'I will send it to you shortly.',
      ]);
      expect(ai.checks, isEmpty, reason: 'one request is enough');
      expect(correctionOf(engine.history.last)!.professionalAlternative,
          contains('shortly'));
    });

    test('a reply without a check is followed by one', () async {
      await engine.start();
      tts.spoken.clear();
      ai.reply = 'Sounds fun!';
      ai.checkReply =
          '```json\n{"corrected":"He goes to work every day","professional":"","explanation":"Use goes with he.","category":"agreement"}\n```';
      await say('He go to work every day');
      expect(ai.checks, ['He go to work every day']);
      expect(tts.spoken, [
        'Sounds fun!',
        'You can say:',
        'He goes to work every day',
        'Use goes with he.',
      ]);
      expect(engine.history, hasLength(3));
      expect(correctionOf(engine.history.last)!.category, 'agreement');
      expect(engine.lastTurn!.correction, isNotNull);
      expect(engine.state, CallState.listening);
    });

    test('an unusable check changes nothing', () async {
      await engine.start();
      ai.reply = 'Sounds fun!';
      ai.checkReply = 'I cannot do that';
      await say('He go to work every day');
      expect(
          engine.history.last, {'role': 'assistant', 'content': 'Sounds fun!'});
      expect((engine.error, engine.state), (null, CallState.listening));
    });

    test('no extra request when there is nothing to check', () async {
      await engine.start();
      ai.reply = 'Ok!';
      await say('yes please'); // too short
      await say('నేను రేపు ఇంటికి వెళ్తాను'); // not the language being learned
      engine.prefs = const TutorPrefs(corrections: CorrectionMode.off);
      await say('He go to work every day');
      expect(ai.checks, isEmpty);
    });
  });

  test('each part is spoken in its own language', () async {
    engine.prefs = const TutorPrefs(
        lyraStarts: false,
        languages:
            LanguagePrefs(native: 'te', explanation: 'te', correction: 'te'));
    await engine.start();
    expect(stt.locale, 'en_US');
    ai.reply =
        'Nice! [[LYRA]]{"correction":{"corrected":"I went home","explanation":"గతం గురించి went వాడాలి."}}';
    await say('I go home');
    expect(tts.said.map((s) => s.$1), ['en_US', 'te_IN', 'en_US', 'te_IN']);
  });

  test('switching language applies from the next turn', () async {
    await engine.start();
    engine.prefs = const TutorPrefs(
        languages: LanguagePrefs(target: 'es', conversation: 'es'));
    ai.reply = '¡Hola! ¿Cómo estás?';
    await say('hello');
    expect(ai.systems.last, contains('Speak Spanish'));
    expect(tts.said.last.$1, 'es_ES');
    expect(stt.locale, 'es_ES');
  });

  test('a missing voice is explained and the text stays', () async {
    tts.missing = {'te_IN'};
    engine.prefs = const TutorPrefs(
        lyraStarts: false,
        languages: LanguagePrefs(conversation: 'te', target: 'te'));
    await engine.start();
    ai.reply = 'నమస్తే';
    await say('నమస్తే');
    expect(engine.notice, contains('no Telugu voice'));
    expect(engine.lastTurn!.text, 'నమస్తే');
    expect(engine.state, CallState.listening);
  });

  test('an unsupported recognition language is named', () async {
    engine.prefs = const TutorPrefs(
        lyraStarts: false, languages: LanguagePrefs(conversation: 'kn'));
    await engine.start();
    stt.lastError = 'error_language_not_supported';
    for (var i = 0; i < CallEngine.maxQuickDropouts; i++) {
      stt.dropOut();
      await Future<void>.delayed(const Duration(milliseconds: 620));
    }
    expect(engine.error, contains('Kannada'));
  });

  group('lessons', () {
    test('"teach me" runs a lesson and saves the position', () async {
      await engine.start();
      ai.script.addAll([
        'Fun topic! Have you used it? [[LYRA]]{"lesson":{"question":"Have you used it?"}}',
        'ML means learning from examples. Can you name one? [[LYRA]]{"lesson":{"known":[],"question":"Can you name one?"}}',
        'Almost. Think of spam. Which mails are spam? [[LYRA]]{"lesson":{"result":"partial","question":"Which mails are spam?"}}',
        'Yes! Data is examples. What data has a shop? [[LYRA]]{"lesson":{"result":"correct","question":"What data has a shop?"}}',
      ]);
      await say('Teach me machine learning');
      expect(ai.systems.last, contains('Do not teach yet'));
      await say('no never');
      expect(engine.lesson!.progressLabel, contains('1 of 6'));
      await say('hmm a car');
      expect((engine.lesson!.index, engine.lesson!.attempts), (0, 1));
      await say('spam mail');
      expect(engine.lesson!.current!.title, 'What is data?');
      await engine.endCall();
      expect(engine.lesson, isNull);

      // A new session, as after an app restart.
      final saved = await LessonStore(root: root).open('machine learning');
      expect(saved.current!.title, 'What is data?');
      ai.reply = 'Welcome back! What data has a shop?';
      engine.lesson = saved;
      await engine.start();
      expect(ai.systems.last, contains('"What is data?"'));
      expect(ai.seen.last.last['content'], contains('continue our activity'));
      expect(engine.lesson!.index, 1, reason: 'a greeting is not an answer');
    });

    test('can be left, continued and skipped by voice', () async {
      await engine.start();
      ai.reply = 'Ok? [[LYRA]]{"lesson":{"question":"Ok?"}}';
      await say('teach me python');
      await say('a little');
      await say('skip this');
      final at = engine.lesson!.index;
      expect(at, 1);
      await say('stop the lesson');
      expect(engine.lesson, isNull);
      expect(ai.systems.last, isNot(contains('LESSON:')));
      await say('continue my lesson');
      expect((engine.lesson!.topic, engine.lesson!.index), ('python', at));
    });

    test('finishing reports completion once', () async {
      final done = <LessonState>[];
      engine.onLessonCompleted = done.add;
      engine.lesson = LessonState(
          id: '1',
          topic: 'T',
          concepts: const [Concept('only')],
          phase: LessonPhase.learning,
          question: 'q?',
          updatedAt: DateTime(2026));
      engine.prefs = engine.prefs.copyWith(lyraStarts: false);
      await engine.start();
      ai.reply = 'Perfect! [[LYRA]]{"lesson":{"result":"correct"}}';
      await say('answer');
      await say('thanks');
      expect(done, hasLength(1));
    });
  });

  test('a practice stays in character on every turn', () async {
    engine.sessionPrompt = 'ROLEPLAY';
    engine.prefs = engine.prefs.copyWith(lyraStarts: false);
    await engine.start();
    for (var i = 0; i < 15; i++) {
      await say('turn $i');
    }
    expect(ai.seen, hasLength(15));
    expect(ai.seen.map((m) => m.first['content']), everyElement('ROLEPLAY'));
    expect(ai.seen.last.length, lessThanOrEqualTo(20));
  });

  test('slower lasts until normal speed is asked for', () async {
    engine.prefs = engine.prefs.copyWith(lyraStarts: false);
    await engine.start();
    await say('speak slower please');
    await say('hello');
    expect(tts.rates.last, lessThan(0.48));
    await say('normal speed please');
    expect(tts.rates.last, 0.48);
  });

  test('Japanese is checked, and an unknown lead is said in English', () async {
    engine.prefs = const TutorPrefs(
        lyraStarts: false,
        languages:
            LanguagePrefs(conversation: 'ja', target: 'ja', correction: 'sw'));
    await engine.start();
    expect(stt.locale, 'ja_JP');
    ai.reply = 'いいですね。[[LYRA]]{"english":"Nice."}';
    ai.checkReply = '{"corrected":"昨日映画を見ました"}';
    await say('昨日映画を見ます');
    expect(tts.said, [
      ('ja_JP', 'いいですね。'),
      ('en_US', 'You can say:'),
      ('ja_JP', '昨日映画を見ました'),
    ]);
  });

  group('continuing a chat', () {
    List<Map<String, String>> talk(int n) => [
          for (var i = 0; i < n; i++)
            {'role': i.isEven ? 'user' : 'assistant', 'content': 'm$i'}
        ];

    test('Lyra welcomes the learner back and knows what was said', () async {
      final ended = <int>[];
      engine.onConversationEnded = (m) => ended.add(m.length);
      ai.checkReply = 'They planned a trip to Goa.';
      ai.reply = 'Welcome back!';
      await engine.continueChat(messages: talk(14), practice: 'ROLEPLAY');
      expect(ai.checks.single, contains('Learner: m0'));
      expect(ai.checks.single, isNot(contains('m4')), reason: 'sent in full');
      expect(ai.systems.last, contains('trip to Goa'));
      expect(ai.seen.last.first['content'], 'ROLEPLAY');
      expect(ai.seen.last.last['content'], contains('I am back'));
      expect(engine.history, hasLength(15));
      expect(engine.state, CallState.listening);
      await engine.endCall();
      expect(ended, [15]);
      expect(engine.recap, isEmpty);
      await engine.start();
      expect(ai.systems.last, isNot(contains('trip to Goa')));
    });

    test('works without a summary, and a short chat needs none', () async {
      ai.reply = 'Welcome back!';
      await engine.continueChat(messages: talk(4));
      expect(ai.checks, isEmpty);
      expect(ai.seen.last, hasLength(5));
      await engine.continueChat(messages: talk(12)); // the summary is empty
      expect((engine.state, engine.error), (CallState.listening, null));
    });

    test('a full chat moves on without stopping the call', () async {
      engine.dispose();
      engine = CallEngine(
          stt: stt,
          ai: ai,
          fish: FakeTts('fish')..prepareResult = false,
          android: tts,
          silentReadingTime: (_) => Duration.zero,
          chatLimit: 12)
        ..config = const ApiConfig(apiKey: 'k');
      final full = <int>[];
      engine.onChatFull = (m) => full.add(m.length);
      ai.checkReply = 'They talked about numbers.';
      await engine.start();
      for (var i = 0; i < 6; i++) {
        await say('turn $i');
      }
      expect(full, [12]);
      expect(engine.history, isEmpty);
      expect(engine.state, CallState.listening);
      await say('next');
      expect(engine.history, hasLength(2));
      expect(ai.seen.last.map((m) => m['content']),
          containsAll(['turn 5', 'next']));
      expect(ai.systems.last, contains('about numbers'));
    });
  });

  test('a summary that comes too late does not reach the next chat', () async {
    engine.dispose();
    engine = CallEngine(
        stt: stt,
        ai: ai,
        fish: FakeTts('fish')..prepareResult = false,
        android: tts,
        silentReadingTime: (_) => Duration.zero,
        chatLimit: 12)
      ..config = const ApiConfig(apiKey: 'k');
    await engine.start();
    for (var i = 0; i < 6; i++) {
      if (i == 5) ai.checkGate = Completer();
      await say('turn $i');
    }
    expect(engine.history, isEmpty, reason: 'moved on to a new chat');
    await engine.endCall();
    await engine.start();
    ai.checkReply = 'An old secret.';
    ai.checkGate!.complete();
    await settle();
    expect(engine.recap, isEmpty);
  });

  group('the English meaning', () {
    const te = TutorPrefs(
        lyraStarts: false,
        corrections: CorrectionMode.off,
        languages: LanguagePrefs(conversation: 'te', target: 'te'));

    test('comes with a reply in another language and is not spoken', () async {
      engine.prefs = te;
      await engine.start();
      ai.reply =
          'మీరు ఎలా ఉన్నారు? [[LYRA]]{"english":"How are you?","vocab":[]}';
      await say('నమస్తే');
      expect(ai.systems.last, contains('"english"'));
      expect(engine.lastTurn!.english, 'How are you?');
      expect(tts.spoken, ['మీరు ఎలా ఉన్నారు?']);
      expect(englishOf(engine.history.last), 'How are you?');
      expect(ai.checks, isEmpty);
    });

    test('is fetched when the reply came without it', () async {
      engine.prefs = te;
      await engine.start();
      ai.reply = 'మీరు ఎలా ఉన్నారు?';
      ai.checkReply = '{"english":"How are you?"}';
      await say('నమస్తే');
      expect(ai.checks, ['మీరు ఎలా ఉన్నారు?']);
      expect(englishOf(engine.history.last), 'How are you?');
      expect(engine.history, hasLength(2));
      expect(engine.state, CallState.listening);
    });

    test('is only for the replies that need it', () async {
      engine.prefs = const TutorPrefs(lyraStarts: false);
      await engine.start();
      await say('hello');
      expect(ai.checks, isEmpty);
      // Asked for another language in an English conversation.
      ai.reply = 'You say: మీరు ఎలా ఉన్నారు?';
      ai.checkReply = '{"english":"You say: How are you?"}';
      await say('thanks a lot');
      expect(ai.checks, hasLength(1));
      expect(engine.lastTurn!.english, 'You say: How are you?');
    });
  });

  test('mute closes the microphone until it is switched off', () async {
    engine.prefs = engine.prefs.copyWith(lyraStarts: false);
    await engine.start();
    stt.emit('half a sent');
    await engine.toggleMute();
    stt.emit('half a sentence', finalResult: true); // a late result
    stt.dropOut();
    await Future<void>.delayed(const Duration(milliseconds: 1700));
    expect((ai.calls, engine.state), (0, CallState.listening));
    expect(engine.history, isEmpty);
    await engine.toggleMute();
    await say('hello');
    expect(ai.calls, 1);
    // Muted during a reply: Lyra finishes, then the microphone stays closed.
    ai.delay = const Duration(milliseconds: 60);
    stt.emit('hello again', finalResult: true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await engine.toggleMute();
    stt.locale = null;
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect((engine.state, stt.locale), (CallState.listening, null));
    await engine.endCall();
    expect(engine.muted, isFalse);
  });

  test('repeat and simpler buttons', () async {
    ai.reply = 'Hello there';
    await engine.start();
    await engine.repeatLast();
    expect(tts.spoken, ['Hello there', 'Hello there']);
    expect(ai.calls, 1, reason: 'repeating needs no request');
    await engine.explainSimply();
    expect(ai.seen.last.last['content'], contains('simple, short English'));
    expect(engine.history, hasLength(3));
    expect(engine.state, CallState.listening);
  });

  test('going to the background stops the mic; coming back continues',
      () async {
    await engine.start();
    await say('hello');
    final before = List.of(engine.history);
    await engine.suspend();
    expect(engine.state, CallState.idle);
    final listens = stt.listens;
    stt.dropOut();
    await settle();
    expect(stt.listens, listens, reason: 'no mic in the background');
    await engine.resumeAfterSuspend();
    expect(engine.state, CallState.listening);
    expect(engine.history, before);
    await engine.endCall();
    await engine.resumeAfterSuspend();
    expect(engine.state, CallState.idle, reason: 'an ended call stays ended');
  });

  test('a request cut off by the background is sent again', () async {
    await engine.start();
    ai.delay = const Duration(milliseconds: 600);
    stt.emit('long question', finalResult: true);
    await settle();
    expect(engine.state, CallState.thinking);
    await engine.suspend();
    ai.delay = Duration.zero;
    await engine.resumeAfterSuspend();
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(ai.seen.last.last['content'], 'long question');
    expect(engine.history.where((m) => m['role'] == 'assistant'), hasLength(2));
  });
}
