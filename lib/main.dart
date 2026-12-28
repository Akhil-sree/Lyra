import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'theme.dart';
import 'screens/call_screen.dart';

void main() {
  runApp(
    ChangeNotifierProvider(
      create: (_) => ThemeNotifier(),
      child: const LyraApp(),
    ),
  );
}

class LyraApp extends StatelessWidget {
  const LyraApp({super.key});

  @override
  Widget build(BuildContext context) {
    final themeNotifier = Provider.of<ThemeNotifier>(context);
    return MaterialApp(
      title: 'Lyra',
      debugShowCheckedModeBanner: false,
      themeMode: themeNotifier.mode,
      theme: LyraTheme.light,
      darkTheme: LyraTheme.dark,
      home: const CallScreen(),
    );
  }
}
