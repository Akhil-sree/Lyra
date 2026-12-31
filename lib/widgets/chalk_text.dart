import 'package:flutter/material.dart';

/// Builds the text style for one argument set.
typedef ChalkResolver = TextStyle Function(
  double size, {
  Color color,
  FontWeight weight,
  double? height,
  double? letterSpacing,
});

/// The phone's own font. Sizes in the screens were chosen for the handwriting
/// font used before, which looks much smaller at the same size.
TextStyle _phoneFont(
  double size, {
  Color color = Colors.white,
  FontWeight weight = FontWeight.w400,
  double? height,
  double? letterSpacing,
}) =>
    TextStyle(
      fontSize: (size * .8).clamp(12, double.infinity).toDouble(),
      color: color,
      fontWeight: weight,
      height: height,
      letterSpacing: letterSpacing,
    );

/// Keeps one style per argument set: the call screen asks for about twenty on
/// every rebuild, several times a second while speech is recognised.
class ChalkStyles {
  ChalkStyles({ChalkResolver? resolve}) : _resolve = resolve ?? _phoneFont;

  final ChalkResolver _resolve;
  final Map<String, TextStyle> _cache = <String, TextStyle>{};

  TextStyle call(
    double size, {
    Color color = Colors.white,
    FontWeight weight = FontWeight.w400,
    double? height,
    double? letterSpacing,
  }) {
    final key =
        '$size/${color.toARGB32()}/${weight.index}/$height/$letterSpacing';
    return _cache.putIfAbsent(
      key,
      () => _resolve(size,
          color: color,
          weight: weight,
          height: height,
          letterSpacing: letterSpacing),
    );
  }

  /// Distinct styles resolved so far.
  int get size => _cache.length;
}

final ChalkStyles _shared = ChalkStyles();

/// The text style used across the app.
TextStyle chalk(
  double size, {
  Color color = Colors.white,
  FontWeight weight = FontWeight.w400,
  double? height,
  double? letterSpacing,
}) =>
    _shared.call(size,
        color: color,
        weight: weight,
        height: height,
        letterSpacing: letterSpacing);

/// Visible for tests: how many distinct styles the app has resolved.
int chalkCacheSize() => _shared.size;
