import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/main.dart';
import 'package:lyra/theme.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('App renders', (WidgetTester tester) async {
    // Lyra is a portrait phone app: emulate a tall surface so the fixed home
    // layout (title, ring, buttons) is measured the way users see it. Width
    // stays at the default 800 so test font metrics (Caveat falls back
    // off-device) measure exactly as the pre-existing suite expects.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    // Mirror main(): LyraApp must sit under its ThemeNotifier provider.
    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ThemeNotifier(),
        child: const LyraApp(),
      ),
    );
    expect(find.byType(LyraApp), findsOneWidget);
    // Learning hub entry lives on the home screen, reusing the chalk-link
    // pattern — no new tab or dashboard card.
    expect(find.text('Learn · Practice · Review'), findsOneWidget);
  });
}
