import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/theme.dart';
import 'package:lyra/widgets/chalk_text.dart';

/// Regression cover for the memoized style helper. `GoogleFonts.caveat()` used
/// to run ~20 times per screen rebuild — a weight-variant scan, ~25
/// allocations and a Future + microtask each — while speech recognition
/// streamed partials. The resolver is injected here so the test never lets
/// google_fonts reach for the network.
void main() {
  var lookups = 0;
  late ChalkStyles styles;

  setUp(() {
    // Fresh cache per test so lookup counts are independent of ordering.
    lookups = 0;
    styles = ChalkStyles(resolve: (size,
        {color = Colors.white,
        weight = FontWeight.w400,
        height,
        letterSpacing}) {
      lookups++;
      return TextStyle(
          fontSize: size,
          color: color,
          fontWeight: weight,
          height: height,
          letterSpacing: letterSpacing,
          fontFamily: 'Caveat');
    });
  });

  test('identical arguments reuse one TextStyle instance', () {
    final a = styles(22, color: Palette.lilac);
    final b = styles(22, color: Palette.lilac);
    expect(identical(a, b), isTrue);
    expect(lookups, 1);
  });

  test('distinct arguments get distinct styles', () {
    expect(identical(styles(22), styles(24)), isFalse);
    expect(identical(styles(22, color: Palette.lilac), styles(22)), isFalse);
    expect(identical(styles(24, weight: FontWeight.w700), styles(24)), isFalse);
    expect(lookups, 4);
  });

  test('every argument participates in the cache key', () {
    styles(22);
    final afterFirst = lookups;
    styles(22, color: Palette.blush);
    styles(22, weight: FontWeight.w700);
    styles(22, height: 1);
    styles(22, letterSpacing: 2);
    expect(lookups, afterFirst + 4,
        reason: 'changing any argument must produce a new style');
  });

  test('a full call-screen rebuild adds no new style work', () {
    // Exactly the styles the call screen resolves on every rebuild.
    void buildStyles() {
      styles(88, weight: FontWeight.w700, height: 1);
      styles(42, weight: FontWeight.w500, letterSpacing: 4);
      styles(44, weight: FontWeight.w500, letterSpacing: 2);
      styles(30, weight: FontWeight.w500);
      styles(22);
      styles(20, color: Palette.blush);
      styles(18);
    }

    buildStyles();
    final resolved = lookups;
    for (var i = 0; i < 500; i++) {
      buildStyles();
    }
    expect(lookups, resolved,
        reason: '500 rebuilds must not re-resolve a single style');
  });

  test('the resolver receives the arguments it was given', () {
    styles(30, color: Palette.teal, weight: FontWeight.w600, height: 1.5);
    final style =
        styles(30, color: Palette.teal, weight: FontWeight.w600, height: 1.5);
    expect(style.fontSize, 30);
    expect(style.color, Palette.teal);
    expect(style.fontWeight, FontWeight.w600);
    expect(style.height, 1.5);
    expect(lookups, 1);
  });
}
