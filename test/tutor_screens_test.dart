import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyra/screens/call_screen.dart';
import 'package:lyra/screens/chat_detail_screen.dart';
import 'package:lyra/screens/learning_screen.dart';
import 'package:lyra/screens/settings_screen.dart';
import 'package:lyra/screens/welcome_screen.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/chat_history_store.dart';
import 'package:lyra/services/chat_settings.dart';
import 'package:lyra/services/connection_tester.dart';
import 'package:lyra/services/language_support.dart';
import 'package:lyra/services/languages.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/lesson.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_reply.dart';
import 'package:lyra/widgets/language_picker.dart';

import 'call_engine_test.dart' show Rig;
import 'call_screen_test.dart' show NoNetwork, settle;

const _reply =
    'Sounds fun! [[LYRA]]{"correction":{"corrected":"Today I went to college","natural":"I had college today","explanation":"Use went.","category":"tense"}}';

ConnectionTester tester0(int status) => ConnectionTester(
    client: MockClient((r) async => http.Response('{"data":[]}', status)));

/// Waits for something that follows real file writes, however busy the disk is.
Future<void> until(WidgetTester t, bool Function() done) async {
  for (var i = 0; i < 30 && !done(); i++) {
    await settle(t);
  }
  expect(done(), isTrue);
}

void main() {
  late Directory root;
  setUp(() {
    root = Directory.systemTemp.createTempSync('lyra_ui');
    HttpOverrides.global = NoNetwork();
    TestWidgetsFlutterBinding.ensureInitialized();
    // Every store lives under this directory.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => root.path);
    FlutterSecureStorage.setMockInitialValues(
        {'lyra_configs': '[{"apiKey":"k"}]', 'lyra_active_index': '0'});
  });
  tearDown(() => root.deleteSync(recursive: true));

  void phone(WidgetTester t, [Size size = const Size(800, 1600)]) {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  Future<Rig> call(WidgetTester t,
      {TutorPrefs prefs = const TutorPrefs(lyraStarts: false),
      bool notes = true}) async {
    phone(t);
    final store = TutorPrefsStore(root: root);
    await t.runAsync(() => store.save(prefs.copyWith(showNotes: notes)));
    final r = Rig();
    await t.pumpWidget(MaterialApp(
        home: CallScreen(
            engine: r.engine,
            chatStore: ChatHistoryStore(root: Directory('${root.path}/chats')),
            prefsStore: store)));
    await settle(t);
    return r;
  }

  Future<void> start(WidgetTester t) async {
    await t.tap(find.byIcon(Icons.call_rounded));
    await settle(t);
  }

  testWidgets('the correction is shown apart and stays while listening',
      (t) async {
    final r = await call(t);
    await start(t);
    r.ai.reply = _reply;
    r.stt.emit('Today I go college', finalResult: true);
    await settle(t);
    expect(r.engine.state, CallState.listening);
    expect(find.text('Sounds fun!'), findsOneWidget);
    expect(find.text('Your corrected English'), findsOneWidget);
    expect(find.text('Today I went to college'), findsOneWidget);
    expect(find.textContaining('Use went.'), findsOneWidget);
    for (final b in ['Repeat', 'Slower', 'Say it more simply']) {
      expect(find.text(b), findsOneWidget);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('a reply in another language shows its English meaning',
      (t) async {
    final r = await call(t,
        prefs: const TutorPrefs(
            lyraStarts: false,
            languages: LanguagePrefs(conversation: 'es', target: 'es')));
    await start(t);
    r.ai.reply = '¡Hola! ¿Cómo estás? [[LYRA]]{"english":"Hi! How are you?"}';
    r.stt.emit('hola', finalResult: true);
    await settle(t);
    expect(find.text('¡Hola! ¿Cómo estás?'), findsOneWidget);
    expect(find.text('In English'), findsOneWidget);
    expect(find.text('Hi! How are you?'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('a past chat is continued with its own settings', (t) async {
    final chats = ChatHistoryStore(root: Directory('${root.path}/chats'));
    const spanish = TutorPrefs(
        tone: 'professional',
        languages: LanguagePrefs(conversation: 'es', target: 'es'));
    final old = (await t.runAsync(() => chats.save([
          {'role': 'user', 'content': 'hola'},
          {'role': 'assistant', 'content': '¡Hola!'},
        ], meta: chatMeta(spanish))))!;
    final r = await call(t);
    r.ai.reply = 'Muy bien. [[LYRA]]{"english":"Very good."}';
    await t.tap(find.text('Past calls'));
    await settle(t);
    await t.tap(find.text('Continue'));
    await until(t, () => r.engine.state == CallState.listening);
    expect(r.engine.prefs.languages.conversation, 'es');
    expect(r.engine.prefs.tone, 'professional');
    r.stt.emit('estoy bien', finalResult: true);
    await settle(t);
    await t.runAsync(r.engine.endCall);
    await settle(t);
    final all = (await t.runAsync(chats.loadAll))!;
    expect(all.single.id, old.id);
    expect(all.single.messages, hasLength(4));
    // The next new call is back to the ordinary settings.
    await start(t);
    expect(r.engine.prefs.languages.conversation, 'en');
    expect(r.engine.history, isEmpty);
    final prefs = (await t.runAsync(TutorPrefsStore(root: root).load))!;
    expect(prefs.languages.conversation, 'en');
  });

  testWidgets('words stay hidden until Notes is opened', (t) async {
    final r = await call(t,
        notes: false,
        prefs: const TutorPrefs(lyraStarts: false, contactName: 'Mom'));
    await start(t);
    bool dot() => t
        .widget<Badge>(find.ancestor(
            of: find.byIcon(Icons.notes_rounded), matching: find.byType(Badge)))
        .isLabelVisible;
    expect(find.text('Mom'), findsOneWidget);
    expect(dot(), isFalse);
    r.ai.reply = _reply;
    r.stt.emit('Today I go college', finalResult: true);
    await settle(t);
    expect(find.text('Sounds fun!'), findsNothing);
    expect(find.text('Your corrected English'), findsNothing);
    expect(find.text('Lyra'), findsNothing);
    expect(dot(), isTrue, reason: 'a correction is waiting');
    await t.tap(find.text('Notes'));
    await settle(t);
    expect(find.text('Your corrected English'), findsOneWidget);
    expect(dot(), isFalse);
    expect(t.takeException(), isNull);
  });

  testWidgets('reply timing is shown only when switched on', (t) async {
    final r = await call(t);
    await start(t);
    r.stt.emit('hello', finalResult: true);
    await settle(t);
    expect(find.textContaining('Wait '), findsNothing);
    r.engine.prefs = r.engine.prefs.copyWith(showTiming: true);
    r.stt.emit('hello again', finalResult: true);
    await settle(t);
    expect(find.textContaining('voice'), findsOneWidget);
    expect(find.textContaining('Average of 2'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('"after the conversation" shows one review at the end',
      (t) async {
    final r = await call(t,
        prefs: const TutorPrefs(
            lyraStarts: false, corrections: CorrectionMode.after));
    await start(t);
    r.ai.reply = _reply;
    r.stt.emit('Today I go college', finalResult: true);
    await settle(t);
    expect(find.text('Your corrected English'), findsNothing);
    await t.runAsync(r.engine.endCall);
    await settle(t);
    expect(find.text('Corrections from this call'), findsOneWidget);
    expect(find.text('Your corrected English'), findsOneWidget);
  });

  testWidgets('no connection offers offline practice', (t) async {
    final r = await call(t);
    r.ai.error = const LyraException(LyraErrorCode.noInternet, 'No internet');
    await start(t);
    r.stt.emit('hello', finalResult: true);
    await settle(t);
    await t.tap(find.text('Practise offline'));
    await settle(t);
    expect(find.text('No internet? These still work:'), findsOneWidget);
    expect(find.text('Offline lessons'), findsOneWidget);
  });

  testWidgets('first launch asks for a key; a bad key is kept for fixing',
      (t) async {
    FlutterSecureStorage.setMockInitialValues({});
    final r = await call(t);
    expect(find.byType(WelcomeScreen), findsOneWidget);
    await t.tap(find.text('Skip for now'));
    await until(t, () => find.byType(WelcomeScreen).evaluate().isEmpty);
    expect(r.engine.prefs.setupSeen, isTrue);

    var status = 401;
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => Navigator.push(
                    c,
                    MaterialPageRoute<void>(
                        builder: (_) => WelcomeScreen(
                            settings: SettingsStore(),
                            prefs: TutorPrefsStore(root: root),
                            tester: ConnectionTester(
                                client: MockClient((_) async =>
                                    http.Response('{"data":[]}', status)))))),
                child: const Text('open')))));
    await settle(t);
    await t.tap(find.text('open'));
    await settle(t);
    await t.enterText(find.byType(TextField), 'my-key');
    await t.tap(find.text('Test key and start'));
    await settle(t);
    expect(find.textContaining('not valid'), findsOneWidget);
    expect(find.text('my-key'), findsOneWidget);
    status = 200;
    await t.tap(find.text('Test key and start'));
    await until(t, () => find.byType(WelcomeScreen).evaluate().isEmpty);
    expect((await t.runAsync(SettingsStore().load))!.apiKey, 'my-key');
  });

  testWidgets('settings save every choice and warn about missing languages',
      (t) async {
    phone(t, const Size(360, 6000));
    final prefs = TutorPrefsStore(root: root);
    await t.pumpWidget(MaterialApp(
        home: SettingsScreen(
            store: SettingsStore(),
            prefsStore: prefs,
            tester: tester0(200),
            languageCheck: (stt, tts) async =>
                LanguageSupport(speaks: tts != 'te_IN'))));
    await settle(t);
    expect(t.takeException(), isNull);
    expect(find.textContaining('no Telugu voice'), findsNothing);

    Future<void> choose(String under, String option) async {
      final field = find.descendant(
          of: find
              .ancestor(of: find.text(under), matching: find.byType(Column))
              .first,
          matching: find.byType(LanguagePicker));
      await t.tap(field.first);
      await settle(t);
      await t.enterText(find.widgetWithText(TextField, 'Search languages'),
          option.split(' ').first.toLowerCase());
      await settle(t);
      await t.tap(find.widgetWithText(ListTile, option));
      await settle(t);
    }

    await choose('My language', 'Hindi · हिन्दी');
    await t.tap(find.text('Advanced'));
    await settle(t);
    expect(t.takeException(), isNull);
    await choose('Lyra talks with me in', 'Telugu · తెలుగు');
    expect(find.textContaining('no Telugu voice'), findsOneWidget);
    await t.tap(find.text('Read corrections aloud'));
    await settle(t);
    await t.tap(find.text('Test connection'));
    await settle(t);
    expect(find.textContaining('Connected.'), findsOneWidget);
    await t.tap(find.text('Save'));
    await settle(t);
    var saved = (await t.runAsync(prefs.load))!;
    // Real file writes take as long as the disk needs.
    for (var i = 0; i < 20 && saved.languages.conversation != 'te'; i++) {
      await settle(t);
      saved = (await t.runAsync(prefs.load))!;
    }
    expect(saved.languages.conversation, 'te');
    expect((saved.languages.native, saved.languages.correction), ('hi', 'hi'),
        reason: 'explanations follow the learner\'s own language');
    expect(saved.speakCorrections, isFalse);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('a better way to say it has its own heading', (t) async {
    final r = await call(t);
    await start(t);
    r.ai.reply =
        'Nice! [[LYRA]]{"correction":{"corrected":"I will send it soon","professional":"I will send it shortly.","category":"none"}}';
    r.stt.emit('I will send it soon', finalResult: true);
    await settle(t);
    expect(find.text('A better way to say it'), findsOneWidget);
    expect(find.textContaining('I will send it shortly.'), findsOneWidget);
    expect(find.text('Your corrected English'), findsNothing);
  });

  testWidgets('a key can be deleted, after a question', (t) async {
    phone(t, const Size(800, 6000));
    await t.pumpWidget(MaterialApp(
        home: SettingsScreen(
            store: SettingsStore(),
            tester: tester0(200),
            languageCheck: (_, __) async => const LanguageSupport())));
    await settle(t);
    await t.tap(find.text('Advanced'));
    await settle(t);
    await t.tap(find.text('Delete this key'));
    await settle(t);
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(await t.runAsync(SettingsStore().loadAll), hasLength(1));
    await t.tap(find.text('Delete this key'));
    await settle(t);
    await t.tap(find.text('Delete'));
    await settle(t);
    expect(await t.runAsync(SettingsStore().loadAll), isEmpty);
  });

  testWidgets('an insecure endpoint is refused', (t) async {
    phone(t, const Size(800, 6000));
    await t.pumpWidget(MaterialApp(
        home: SettingsScreen(
            store: SettingsStore(),
            tester: tester0(200),
            languageCheck: (_, __) async => const LanguageSupport())));
    await settle(t);
    await t.tap(find.text('Advanced'));
    await settle(t);
    await t.enterText(
        find.byWidgetPredicate((w) =>
            w is TextField &&
            w.decoration?.hintText == 'https://openrouter.ai/api/v1'),
        'http://example.com');
    await t.tap(find.text('Test connection'));
    await settle(t);
    expect(find.textContaining('secure address'), findsOneWidget);
  });

  testWidgets('the hub shows saved lessons, words, slang and own mistakes',
      (t) async {
    phone(t, const Size(360, 14000));
    final dir = Directory('${root.path}/lyra_learning');
    final chats = Directory('${root.path}/lyra_chats')..createSync();
    final parsed = parseTutorReply(_reply, userText: 'Today I go college');
    File('${chats.path}/1.json').writeAsStringSync(jsonEncode(ChatConversation(
        id: '1',
        title: 'Chat',
        createdAt: DateTime(2026),
        updatedAt: DateTime(2026),
        messages: [
          {'role': 'user', 'content': 'Today I go college'},
          assistantMessage(parsed),
        ]).toJson()));
    final lesson = LessonState.start('Machine learning').skip();
    await t.runAsync(() => LessonStore(root: dir).save(lesson));
    await t.runAsync(() => LearnerProfileStore(root: dir)
        .save(const LearnerProfile(facts: ['Likes tea'])));

    Object? picked;
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () async => picked = await Navigator.push<Object?>(
                    c,
                    MaterialPageRoute<Object?>(
                        builder: (_) => const LearningScreen())),
                child: const Text('open')))));
    Future<void> open() async {
      await t.tap(find.text('open'));
      await settle(t);
      await settle(t);
    }

    await open();
    expect(t.takeException(), isNull);
    expect(find.textContaining('Concept 1 of 6'), findsOneWidget);
    for (final s in [
      'Today · 10 min',
      'Save a word',
      'Roleplay',
      'Interview coach',
      'Story mode',
      'Pronunciation',
      'Offline lessons',
      'Progress',
      'Privacy',
      'Fix your mistakes',
    ]) {
      expect(find.text(s), findsOneWidget, reason: s);
    }
    await t.tap(find.text('Show answer'));
    await settle(t);
    expect(find.text('Today I went to college'), findsOneWidget);

    await t.tap(find.text('Forget these'));
    await until(t, () => find.textContaining('Likes tea').evaluate().isEmpty);
    expect((await t.runAsync(LearnerProfileStore(root: dir).load))!.facts,
        isEmpty);

    await t.tap(find.text('Resume'));
    await settle(t);
    expect((picked as Map)['lessonTopic'], 'Machine learning');
    await open();
    await t.tap(find.text('Gen Z slang'));
    await settle(t);
    expect((picked as Map)['prompt'], contains('current youth slang'));
  });

  testWidgets('a saved chat shows languages and corrections', (t) async {
    phone(t);
    final m = assistantMessage(
        parseTutorReply(_reply, userText: 'Today I go college'));
    await t.pumpWidget(MaterialApp(
        home: ChatDetailScreen(
            conversation: ChatConversation(
                id: '1',
                title: 'Chat',
                createdAt: DateTime(2026),
                updatedAt: DateTime(2026),
                meta: const {
          'target': 'es',
          'conversation': 'es',
          'lesson': 'AI'
        },
                messages: [
          {'role': 'user', 'content': 'x'},
          m
        ]))));
    await settle(t);
    expect(find.text('Your corrected Spanish'), findsOneWidget);
    expect(find.textContaining('Spanish • Lesson: AI'), findsOneWidget);
    expect(find.textContaining('Today I go college'), findsOneWidget);
  });
}
