import 'package:flutter/material.dart';

/// Black, white and one red, like Nothing's phones. The names are older than
/// the colours: [teal] marks the main action and [lilac] everything quieter.
class Palette {
  static const blush = Color(0xFFFF5A52);
  static const amber = Color(0xFFF2C94C);
  static const lilac = Color(0xFFBDBDC2);
  static const teal = Color(0xFFFFFFFF);

  static const red = Color(0xFFD71921);
  static const background = Color(0xFF000000);
  static const tile = Color(0xFF1B1B1D);
  static const tileHigh = Color(0xFF2C2C2F);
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
    final fg2 = isDark ? Colors.white70 : const Color(0xFF5A5470);
    final bg = isDark ? Palette.background : const Color(0xFFF4F1FA);

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme(
        brightness: brightness,
        primary: isDark ? Colors.white : Colors.black,
        onPrimary: isDark ? Colors.black : Colors.white,
        secondary: Palette.red,
        onSecondary: Colors.white,
        surface: isDark ? Palette.tile : const Color(0xFFF4F1FA),
        onSurface: fg,
        error: Palette.blush,
        onError: Colors.white,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark ? Palette.tileHigh : null,
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none),
      ),
      snackBarTheme: const SnackBarThemeData(
          backgroundColor: Palette.tileHigh,
          behavior: SnackBarBehavior.floating,
          contentTextStyle: TextStyle(color: Colors.white)),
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
