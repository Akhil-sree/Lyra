import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/screens/call_screen.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/chat_history_store.dart';
import 'package:lyra/services/tutor_prefs.dart';

import 'call_engine_test.dart' show Rig;

/// Keeps the tests off the network: the font download stays pending (the
/// fallback font is used) and the connection probe reports offline.
class NoNetwork extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoNetworkClient();
}

class _NoNetworkClient extends Fake implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      url.host.contains('gstatic')
          ? Completer<HttpClientRequest>().future
          : Future.error(const SocketException('offline'));

  @override
  void close({bool force = false}) {}
}

/// Lyra waits for the learner, so these tests control every turn.
class QuietPrefs extends TutorPrefsStore {
  @override
  Future<TutorPrefs> load() async => const TutorPrefs(lyraStarts: false);
}

void main() {
  late Directory root;
  late ChatHistoryStore store;
  setUp(() {
    root = Directory.systemTemp.createTempSync('lyra_screen');
    store = ChatHistoryStore(root: root);
    FlutterSecureStorage.setMockInitialValues(
        {'lyra_configs': '[{"apiKey":"k"}]', 'lyra_active_index': '0'});
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<Rig> open(WidgetTester tester,
      [Size size = const Size(800, 1600), double textScale = 1]) async {
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    HttpOverrides.global = NoNetwork();
    final r = Rig();
    await tester.pumpWidget(MaterialApp(
        home: CallScreen(
            engine: r.engine, chatStore: store, prefsStore: QuietPrefs())));
    await settle(tester);
    return r;
  }

  testWidgets('main button starts a call that looks like a phone call',
      (tester) async {
    final r = await open(tester);
    expect(find.text('Call'), findsOneWidget);
    expect(find.text('Learning'), findsOneWidget);
    expect(find.text('End call'), findsNothing);

    await tester.tap(find.byIcon(Icons.call_rounded));
    await settle(tester);
    expect(r.engine.state, CallState.listening);
    expect(find.text('Call'), findsNothing);
    for (final b in [
      'Lyra',
      'Mute',
      'Interrupt',
      'Notes',
      'Repeat',
      'Slower',
      'Learning',
      'End call',
    ]) {
      expect(find.text(b), findsOneWidget, reason: b);
    }
    await tester.tap(find.text('Mute'));
    await settle(tester);
    expect(r.engine.muted, isTrue);
    expect(find.text('Muted'), findsOneWidget);
  });

  for (final (size, scale) in [
    (const Size(320, 480), 1.0),
    (const Size(360, 640), 1.0),
    (const Size(360, 640), 2.0),
    (const Size(412, 915), 1.3),
  ]) {
    testWidgets('fits ${size.width}x${size.height} at text scale $scale',
        (tester) async {
      final r = await open(tester, size, scale);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.call_rounded));
      await settle(tester);
      expect(r.engine.state, CallState.listening);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('leaving the app saves at once, without the debounce',
      (tester) async {
    final r = await open(tester);
    await tester.tap(find.byIcon(Icons.call_rounded));
    await settle(tester);
    r.stt.emit('hello', finalResult: true);
    await settle(tester);
    for (final s in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
    // Only real time passes; the fake clock never reaches the 400 ms debounce.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(Duration.zero);
    }
    final saved = await tester.runAsync(store.loadAll);
    expect(saved!.single.messages, hasLength(2));
    for (final s in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(s);
    }
  });

  testWidgets('talk after a mid-call autosave still reaches history',
      (tester) async {
    final r = await open(tester);
    await tester.tap(find.byIcon(Icons.call_rounded));
    await settle(tester);
    r.stt.emit('before the pause', finalResult: true);
    await settle(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(
        (await tester.runAsync(store.loadAll))!.single.messages, hasLength(2));

    r.stt.emit('after the pause', finalResult: true);
    await settle(tester);
    await tester.runAsync(r.engine.endCall);
    await settle(tester);

    final saved = (await tester.runAsync(store.loadAll))!.single;
    expect(saved.messages.map((m) => m['content']),
        containsAll(['before the pause', 'after the pause']));
  });
}

/// Lets real file and plugin futures finish, then rebuilds.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}
