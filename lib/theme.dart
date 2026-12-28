import 'package:flutter/material.dart';

class Palette {
  static const blush = Color(0xFFFF6B8B);
  static const amber = Color(0xFFFFB347);
  static const lilac = Color(0xFFB18CFF);
  static const teal = Color(0xFF4ECDC4);

  static const coral = Color(0xFFE0BF80);
  static const deepRed = Color(0xFFE57373);
  static const frostedPink = Color(0xFFF0B0CF);
  static const sketchPurple = Color(0xFF7E57C2);
  static const sketchBg = Color(0xFF1F1F1F);
  static const sketchBgBottom = Color(0xFF0D0D0D);
}

class ThemeNotifier extends ChangeNotifier {
  ThemeMode _mode = ThemeMode.dark;

  ThemeMode get mode => _mode;

  void toggle() {
    _mode = _mode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    notifyListeners();
  }
}

class LyraTheme {
  static ThemeData _base(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final fg = isDark ? Colors.white : const Color(0xFF2A2438);
    final fg2 =
        isDark ? Colors.white70 : const Color(0xFF5A5470);
    final bg =
        isDark ? Palette.sketchBg : const Color(0xFFF4F1FA);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: isDark ? Palette.lilac : const Color(0xFF7C5CE0),
        onPrimary: Colors.white,
        secondary: Palette.teal,
        onSecondary: Colors.white,
        surface:
            isDark ? const Color(0xFF161731) : const Color(0xFFF4F1FA),
        onSurface: fg,
        error: Palette.blush,
        onError: Colors.white,
      ),
      textTheme: TextTheme(
        bodyLarge: TextStyle(color: fg),
        bodyMedium: TextStyle(color: fg2),
        titleLarge: TextStyle(color: fg, fontWeight: FontWeight.w600),
      ),
    );
  }

  static ThemeData get light => _base(Brightness.light);
  static ThemeData get dark => _base(Brightness.dark);
}
