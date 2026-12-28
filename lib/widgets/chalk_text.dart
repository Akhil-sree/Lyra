import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// A style that [GoogleFonts.caveat] would produce, for one argument set.
typedef ChalkResolver = TextStyle Function(
  double size, {
  Color color,
  FontWeight weight,
  double? height,
  double? letterSpacing,
});

TextStyle _resolveWithGoogleFonts(
  double size, {
  Color color = Colors.white,
  FontWeight weight = FontWeight.w400,
  double? height,
  double? letterSpacing,
}) =>
    GoogleFonts.caveat(
      fontSize: size,
      color: color,
      fontWeight: weight,
      height: height,
      letterSpacing: letterSpacing,
    );

/// Memoizing cache for the Caveat text styles.
///
/// `GoogleFonts.caveat()` is not a cheap constant: on *every* call it
/// copyWith's a base style, allocates a variant, scans the whole weight map to
/// find the closest match, then creates a Future and a closure to register in
/// `pendingFontFutures` — even when the font is already loaded. The call screen
/// builds ~20 of these per rebuild, and it rebuilds several times a second
/// while speech recognition streams partial transcripts. On a cold cache the
/// first of them also kicks off a font fetch from the build path.
///
/// A style depends only on its arguments, so it is resolved once per distinct
/// argument set. Output is identical to `GoogleFonts.caveat(...)`.
class ChalkStyles {
  ChalkStyles({ChalkResolver? resolve}) : _resolve = resolve ?? _resolveWithGoogleFonts;

  final ChalkResolver _resolve;
  final Map<String, TextStyle> _cache = <String, TextStyle>{};

  TextStyle call(
    double size, {
    Color color = Colors.white,
    FontWeight weight = FontWeight.w400,
    double? height,
    double? letterSpacing,
  }) {
    final key = '$size/${color.toARGB32()}/${weight.index}/$height/$letterSpacing';
    return _cache.putIfAbsent(
      key,
      () => _resolve(size,
          color: color, weight: weight, height: height, letterSpacing: letterSpacing),
    );
  }

  /// Distinct styles resolved so far — i.e. real font lookups performed.
  int get size => _cache.length;
}

final ChalkStyles _shared = ChalkStyles();

/// Memoized `GoogleFonts.caveat(...)`. Drop-in replacement.
TextStyle chalk(
  double size, {
  Color color = Colors.white,
  FontWeight weight = FontWeight.w400,
  double? height,
  double? letterSpacing,
}) =>
    _shared.call(size,
        color: color, weight: weight, height: height, letterSpacing: letterSpacing);

/// Visible for tests: how many distinct styles the app has resolved.
int chalkCacheSize() => _shared.size;