import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/fluency_analytics.dart';
import 'package:lyra/services/grammar_correction.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/practice_library.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_reply.dart';

const _said = 'Today I go college and meet my friends.';
const _full = '''
That sounds fun! What did you and your friends do today?
[[LYRA]]{"correction":{"original":"Today I go college and meet my friends","corrected":"Today I went to college and met my friends.","natural":"I went to college today and hung out with my friends.","advanced":"","explanation":"Use \\"went\\" and \\"met\\" for completed past events.","category":"Tense","important":true},"vocab":[{"term":"hang out","meaning":"spend time together","pronunciation":"hang owt","example":"We hung out.","tone":"casual","usage":"with friends"}]}''';

void main() {
  test('separates the natural reply from the correction', () {
    final r = parseTutorReply(_full, userText: _said);
    expect(r.text, 'That sounds fun! What did you and your friends do today?');
    final c = r.correction!;
    expect(c.corrected, 'Today I went to college and met my friends.');
    expect(c.naturalAlternative, contains('hung out'));
    expect(c.advancedAlternative, isNull);
    expect(c.explanation, contains('completed past events'));
    expect(c.category, 'tense');
    expect(c.interrupt, isTrue);
    expect(r.vocab.single.term, 'hang out');
  });

  test('notes never leak into speech, however badly they are formatted', () {
    for (final raw in [
      'Hi there! [[LYRA]]{"correction":{"corr',
      'Hi there! [[LYRA]]',
      'Hi there! [[LY',
      'Hi there! [[LYRA]]not json at all',
      'Hi there!\n```json\n[[LYRA]]{}\n```',
      'Hi there!\n```json\n{"vocab": []}\n```',
      'Hi there!\n{"correction":null}',
      'Hi there! [[lyra]] {"lesson": 5, "vocab": "x", "correction": [1]}',
    ]) {
      final r = parseTutorReply(raw, userText: 'hello');
      expect(r.text, 'Hi there!', reason: raw);
      expect(r.correction, isNull, reason: raw);
    }
  });

  test('ordinary brackets and braces in a reply are kept', () {
    for (final s in ['A set is written {1, 2}.', 'Use [x] here.']) {
      expect(parseTutorReply(s).text, s);
    }
  });

  test('a correct sentence gets no correction', () {
    final r = parseTutorReply(
        'Nice! [[LYRA]]{"correction":{"original":"i went to college","corrected":"I went to college."}}',
        userText: 'i went to college');
    expect(r.correction, isNull);
  });

  test('a correct sentence can still get a more professional version', () {
    final r = parseTutorReply(
        'Nice! [[LYRA]]{"correction":{"original":"i will send it soon","corrected":"I will send it soon.","natural":"","professional":"I will send it shortly.","category":"none","important":true}}',
        userText: 'i will send it soon');
    final c = r.correction!;
    expect(changesWording(c), isFalse);
    expect((c.category, c.interrupt), ('suggestion', false));
    expect(c.professionalAlternative, 'I will send it shortly.');
    expect(correctionFor(CorrectionMode.important, c), isNull);
    final m = assistantMessage(r);
    expect(correctionOf(m)!.professionalAlternative, contains('shortly'));
    final p =
        observeConversation(const LearnerProfile(), [m], today: '2026-01-01');
    expect(p.errorCounts, isEmpty, reason: 'a suggestion is not a mistake');
  });

  test('knows whether the sentence was checked at all', () {
    bool checked(String notes) =>
        parseTutorReply('Hi! $notes', userText: 'I went home').checked;
    expect(
        checked('[[LYRA]]{"correction":{"corrected":"I went home"}}'), isTrue);
    for (final n in [
      '',
      '[[LYRA]]{}',
      '[[LYRA]]{"correction":null}',
      '[[LYRA]]{"correction":{"corr',
    ]) {
      expect(checked(n), isFalse, reason: n);
    }
  });

  test('the English meaning is readable before the other notes arrive', () {
    const start =
        'Hola. ¿Qué tal? [[LYRA]]{"english":"Hi. He said \\"hello\\".';
    expect(englishSoFar(start), '');
    expect(englishSoFar('$start"'), 'Hi. He said "hello".');
    expect(englishSoFar('$start","correction":{"corr'), 'Hi. He said "hello".');
    expect(
        spokenSoFar('Hola. ¿Qué tal? {"english":"H').text, 'Hola. ¿Qué tal?');
    expect(parseTutorReply('Hi! [[LYRA]]{"english":"Hi!"}').english, '',
        reason: 'an English reply needs no meaning');
  });

  test('speech can start after a sentence without a space', () {
    expect(spokenSoFar('それは楽しそうですね。何を').text, 'それは楽しそうですね。');
    expect(spokenSoFar('你昨天去哪里玩了？我').text, '你昨天去哪里玩了？');
    expect(spokenSoFar('はい。それ').text, '', reason: 'too short to start');
    expect(spokenSoFar('هل أنت بخير اليوم؟ أنا').text, 'هل أنت بخير اليوم؟');
  });

  test('works for scripts where vowels are combining marks', () {
    const c = Correction(
        original: 'मैं जाता हूँ',
        corrected: 'मैं जाती हूँ',
        category: 'agreement',
        explanation: '');
    expect(changesWording(c), isTrue);
  });

  test('an invented quote is replaced by what the learner really said', () {
    final r = parseTutorReply(
        'Ok. [[LYRA]]{"correction":{"original":"She go home","corrected":"I went home."}}',
        userText: 'I go home yesterday');
    expect(r.correction!.original, 'I go home yesterday');
  });

  test('the older correction suffix still works and is not read out', () {
    final r =
        parseTutorReply("Great! (By the way — we say 'I went', not 'I goed'.)");
    expect(r.text, 'Great!');
    expect(r.correction!.corrected, 'I went');
  });

  test('correction modes', () {
    Correction make(bool important) => Correction(
        original: 'a',
        corrected: 'b',
        category: 'tense',
        explanation: '',
        interrupt: important);
    final minor = make(false), major = make(true);
    expect(correctionFor(CorrectionMode.off, major), isNull);
    expect(correctionFor(CorrectionMode.always, minor), minor);
    expect(correctionFor(CorrectionMode.after, minor), minor);
    expect(correctionFor(CorrectionMode.important, major), major);
    expect(correctionFor(CorrectionMode.important, minor), isNull);
    expect(correctionFor(CorrectionMode.important, minor, seen: 3), minor,
        reason: 'a small mistake that keeps coming back matters');
  });

  test('details survive storage and old messages still read', () {
    final m = assistantMessage(parseTutorReply(_full, userText: _said));
    expect(m['content'], isNot(contains('LYRA')));
    expect(correctionOf(m)!.corrected, startsWith('Today I went'));
    expect(vocabOf(m).single.tone, 'casual');
    expect(assistantMessage(const TutorReply('hi')),
        {'role': 'assistant', 'content': 'hi'});

    const old = {
      'role': 'assistant',
      'content': "Ok (By the way — we say 'on Monday', not 'in Monday'.)"
    };
    expect(correctionOf(old)!.corrected, 'on Monday');
    expect(correctionOf({'content': 'x', 'data': '{broken'}), isNull);
    expect(
        statsForConversation([
          {'role': 'user', 'content': 'hi'},
          m,
          old
        ]).corrections,
        2);
  });
}
