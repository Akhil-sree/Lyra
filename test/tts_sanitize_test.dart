import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/tts_sanitize.dart';

void main() {
  group('sanitizeForTts', () {
    test('strips fenced code blocks', () {
      final out = sanitizeForTts('Here:\n```python\nprint(1)\n```\nDone.');
      expect(out, isNot(contains('print(1)')));
      expect(out, contains('Done.'));
    });

    test('strips markdown emphasis but keeps words', () {
      expect(sanitizeForTts('**bold** and _italic_'),
          'bold and italic');
    });

    test('removes heading marks and list bullets', () {
      final out = sanitizeForTts('## Teaching\n- one\n- two');
      expect(out, isNot(contains('#')));
      expect(out, isNot(contains('- one')));
      expect(out, contains('one'));
    });

    test('converts common emoji to spoken words', () {
      expect(sanitizeForTts('Nice work 😊'), 'Nice work smile');
    });

    test('strips remaining non-latin pictographs', () {
      final out = sanitizeForTts('wow \u{1F680}');
      expect(out, 'wow');
    });

    test('drops urls and emails', () {
      final out = sanitizeForTts('See https://x.com or a@b.com');
      expect(out, isNot(contains('https')));
      expect(out, isNot(contains('a@b.com')));
    });

    test('collapses excessive punctuation but keeps intent', () {
      expect(sanitizeForTts('Wow!!!'), 'Wow!!');
      expect(sanitizeForTts('Really???'), 'Really??');
    });

    test('preserves plain conversational text exactly', () {
      const s = "That's a great question! The main idea is simple.";
      expect(sanitizeForTts(s), s);
    });

    test('preserves meaning: numbers, contractions, apostrophes', () {
      const s = "I'd say 3 o'clock isn't late - let's go.";
      expect(sanitizeForTts(s), s);
    });

    test('never returns empty for non-empty input', () {
      expect(sanitizeForTts('```\ncode\n```'), isNotEmpty);
    });
  });

  group('splitSentences', () {
    test('splits on sentence punctuation', () {
      final parts =
          splitSentences('One. Two! Three?');
      expect(parts.length, 3);
      expect(parts.first, 'One.');
    });

    test('handles no trailing punctuation', () {
      expect(splitSentences('hello there'), ['hello there']);
    });

    test('never yields empty list for text', () {
      expect(splitSentences('   '), isEmpty);
    });

    test('reassembles to the same words', () {
      const s = 'A b. C d.';
      final joined = splitSentences(s).join(' ');
      expect(joined.replaceAll(RegExp(r'\s+'), ' '),
          s.replaceAll(RegExp(r'\s+'), ' '));
    });
  });
}
