import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/screens/call_screen.dart';
import 'package:lyra/services/call_engine.dart';
import 'package:lyra/services/chat_history_store.dart';

import 'call_engine_test.dart' show Rig;

/// Keeps the tests off the network: the font download stays pending (the
/// fallback font is used) and the connection probe reports offline.
class _NoNetwork extends HttpOverrides {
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

  Future<Rig> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    HttpOverrides.global = _NoNetwork();
    final r = Rig();
    await tester.pumpWidget(
        MaterialApp(home: CallScreen(engine: r.engine, chatStore: store)));
    await settle(tester);
    return r;
  }

  testWidgets('main button says start call when idle, interrupt in a call',
      (tester) async {
    final r = await open(tester);
    expect(find.text('start call'), findsOneWidget);
    expect(find.text('interrupt'), findsNothing);

    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await settle(tester);
    expect(r.engine.state, CallState.listening);
    expect(find.text('start call'), findsNothing);
    expect(find.text('interrupt'), findsOneWidget);
  });

  testWidgets('talk after a mid-call autosave still reaches history',
      (tester) async {
    final r = await open(tester);
    await tester.tap(find.byIcon(Icons.play_arrow_rounded));
    await settle(tester);
    r.stt.emit('before the pause', finalResult: true);
    await settle(tester);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump(const Duration(milliseconds: 500));
    await settle(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect((await tester.runAsync(store.loadAll))!.single.messages,
        hasLength(2));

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
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)));
    await tester.pump(const Duration(milliseconds: 20));
  }
}
