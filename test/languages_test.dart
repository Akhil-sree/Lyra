import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lyra/services/language_support.dart';
import 'package:lyra/services/languages.dart';
import 'package:lyra/services/learning_profile.dart';
import 'package:lyra/services/lesson.dart';
import 'package:lyra/services/tutor_prefs.dart';
import 'package:lyra/services/tutor_prompt.dart';
import 'package:lyra/services/voice_commands.dart';

void main() {
  test('every language has a unique code, a locale and matching scripts', () {
    final codes = [for (final l in lyraLanguages) l.code];
    expect(codes.toSet(), hasLength(codes.length));
    expect(codes.length, greaterThanOrEqualTo(60));
    expect(
        codes,
        containsAll([
          'en', 'te', 'ta', 'kn', 'ml', 'tcy', 'kok', 'hi', 'mr', 'sa', 'ne',
          'it',
          'fr', 'el', 'ja', 'ko', 'zh', 'zh-tw', 'th', 'ru', //
        ]));
    for (final l in lyraLanguages) {
      expect(languageOf(l.code), same(l));
      expect(l.locale, matches(r'^[a-z]{2,3}_[A-Z]{2}$'));
      // A borrowed locale belongs to the language that is named.
      expect(languageOf(l.locale).name, l.borrows ?? l.name);
      for (final s in [l.nativeName, l.correctionLead, l.professionalLead]) {
        if (s == null) continue;
        expect(usesScriptOf(s, l.code), isTrue, reason: '${l.name}: $s');
      }
      final saved = LanguagePrefs.fromJson(
          LanguagePrefs(target: l.code, speech: l.code).toJson());
      expect((saved.target, saved.speech), (l.code, l.code));
      // The voice for its own text is its own, even in an English app.
      expect(
          LanguagePrefs(target: l.code)
              .voiceLocale(l.nativeName, l.code, 'en_US'),
          l.locale,
          reason: l.name);
    }
  });

  test('locales from Android are recognised', () {
    for (final (locale, code) in [
      ('zh_CN', 'zh'), ('cmn-Hans-CN', 'zh'), ('zh-TW', 'zh-tw'),
      ('cmn-Hant-TW', 'zh-tw'), ('yue-Hant-HK', 'yue'), ('iw_IL', 'he'),
      ('in_ID', 'id'), ('xx', 'en'), //
    ]) {
      expect(languageOf(locale).code, code, reason: locale);
    }
    expect(localeFor('zh', 'zh_TW'), 'zh_CN');
    expect(localeFor('pt', 'pt_PT'), 'pt_PT');
    expect(localeFor('en', 'xx_YY'), 'en_US');
  });

  test('words are counted without spaces too', () {
    expect(countWords('I went home'), 3);
    expect(countWords('  '), 0);
    expect(countWords('昨日は友達と映画を見ました'), greaterThanOrEqualTo(4));
    expect(countWords('你好'), 1);
    expect(countWords('เมื่อวานฉันไปดูหนังกับเพื่อน'), greaterThanOrEqualTo(4));
    expect(countWords('어제 친구를 만났어요'), 3);
  });

  test('a borrowed voice is explained', () {
    expect(borrowNote({'te', 'en'}), isNull);
    expect(borrowNote({'sa'}), contains('uses Hindi'));
  });

  test('accent applies only to its own language', () {
    const p = LanguagePrefs();
    expect(p.speechLocale('en_GB'), 'en_GB');
    expect(p.copyWith(conversation: 'te').speechLocale('en_GB'), 'te_IN');
    expect(p.copyWith(conversation: 'te', speech: 'en').speechLocale('en_GB'),
        'en_GB');
  });

  test('the voice follows the script of the text', () {
    const p = LanguagePrefs(
        native: 'mr', target: 'en', explanation: 'mr', correction: 'mr');
    expect(p.voiceLocale('Hello', 'en', 'en_US'), 'en_US');
    expect(p.voiceLocale('तू कसा आहेस', 'mr', 'en_US'), 'mr_IN');
    // Hindi and Marathi share a script: the learner's own language wins.
    expect(p.voiceLocale('नमस्कार', 'en', 'en_US'), 'mr_IN');
    expect(
        const LanguagePrefs().voiceLocale('వెళ్ళాను', 'en', 'en_US'), 'te_IN');
    // Latin text stated as Telugu cannot be read by a Telugu-only choice.
    expect(p.voiceLocale('went', 'mr', 'en_US'), 'en_US');
    expect(
        const LanguagePrefs(conversation: 'es').voiceLocale('Hola', 'es', ''),
        'es_ES');
  });

  test('a Telugu speaker learning English is taught in Telugu', () {
    const prefs = TutorPrefs(
        languages:
            LanguagePrefs(native: 'te', explanation: 'te', correction: 'te'));
    final chat =
        buildTutorPrompt(prefs: prefs, profile: const LearnerProfile());
    expect(chat, contains('practising English'));
    expect(chat, contains('Speak English'));
    expect(chat, contains('short sentence in Telugu'));
    final lesson = buildTutorPrompt(
        prefs: prefs,
        profile: const LearnerProfile(),
        lesson: LessonState.start('AI'));
    expect(lesson, contains('Speak Telugu'));
  });

  test('a Spanish learner can have English explanations', () {
    final p = buildTutorPrompt(
        prefs: const TutorPrefs(
            languages: LanguagePrefs(target: 'es', conversation: 'es')),
        profile: const LearnerProfile());
    expect(p, contains('Speak Spanish'));
    expect(p, contains('Explain word meanings and ideas in English'));
    expect(p, contains('real mistake in Spanish'), reason: 'corrects Spanish');
  });

  test('settings change what is sent', () {
    const profile =
        LearnerProfile(goals: ['visa interview'], errorCounts: {'article': 4});
    String build(TutorPrefs p) =>
        buildTutorPrompt(prefs: p, profile: profile, dueWords: ['thrive']);
    final on = build(const TutorPrefs());
    expect(on, allOf(contains('visa interview'), contains('thrive')));
    final private = build(const TutorPrefs(shareLearning: false));
    expect(private, isNot(contains('visa interview')));
    expect(private, isNot(contains('article: ')));
    expect(private, isNot(contains('thrive')));
    final off = build(const TutorPrefs(corrections: CorrectionMode.off));
    expect(off, contains('Do not correct'));
    expect(off, isNot(contains('"correction"')));
  });

  group('preferences', () {
    late Directory root;
    setUp(() => root = Directory.systemTemp.createTempSync('lyra_prefs'));
    tearDown(() => root.deleteSync(recursive: true));

    test('round-trip, and defaults for installs without the file', () async {
      final store = TutorPrefsStore(root: root);
      expect((await store.load()).corrections, CorrectionMode.always);
      expect((await store.load()).languages.target, 'en');
      await store.save(const TutorPrefs(
          corrections: CorrectionMode.after,
          speakCorrections: false,
          lyraStarts: false,
          shareLearning: false,
          tone: 'casual',
          setupSeen: true,
          languages: LanguagePrefs(native: 'ta', speech: 'ta', voice: 'en')));
      final p = await TutorPrefsStore(root: root).load();
      expect(p.toJson(), (await store.load()).toJson());
      expect(p.corrections, CorrectionMode.after);
      expect(p.languages.native, 'ta');
      expect(p.languages.speech, 'ta');
      expect((p.speakCorrections, p.lyraStarts, p.shareLearning),
          (false, false, false));
    });

    test('unknown values fall back instead of failing', () {
      final p = TutorPrefs.fromJson({
        'languages': {'target': 'xx', 'speech': null},
        'corrections': 'sometimes',
        'contactName': '   ',
        'tone': 7,
      });
      expect(p.languages.target, 'en');
      expect(p.languages.speech, '');
      expect(p.corrections, CorrectionMode.always);
      expect(p.contactName, 'Lyra');
      expect(p.tone, 'balanced');
    });
  });

  group('voice commands', () {
    test('work in every language', () {
      for (final (command, phrases) in [
        (
          VoiceCommand.repeat,
          [
            'Could you repeat that?',
            'మళ్ళీ చెప్పు',
            'फिर से बोलो',
            'மீண்டும் சொல்லுங்கள்',
            'വീണ്ടും പറയൂ',
            'पुन्हा सांगा',
            'ಮತ್ತೆ ಹೇಳಿ',
            'puedes repetir',
            'tu peux répéter',
            'kannst du das wiederholen',
          ]
        ),
        (
          VoiceCommand.slower,
          [
            'speak slowly please',
            'నెమ్మదిగా మాట్లాడు',
            'धीरे बोलो',
            'மெதுவாக பேசு',
            'പതുക്കെ പറയൂ',
            'हळू बोला',
            'ನಿಧಾನವಾಗಿ ಹೇಳಿ',
            'más despacio',
            'plus lentement',
            'langsamer bitte',
          ]
        ),
        (
          VoiceCommand.simpler,
          [
            "I don't understand",
            'అర్థం కాలేదు',
            'समझ नहीं आया',
            'புரியவில்லை',
            'മനസ്സിലായില്ല',
            'ലളിതമായി പറയൂ',
            'समजले नाही',
            'ಅರ್ಥವಾಗಲಿಲ್ಲ',
            'no entiendo',
            'je ne comprends pas',
            'das verstehe ich nicht',
          ]
        ),
      ]) {
        for (final p in phrases) {
          expect(isCommand(command, p), isTrue, reason: p);
        }
      }
    });

    test('commands in the newer languages', () {
      for (final (command, p) in [
        (VoiceCommand.repeat, 'もう一度言ってください'),
        (VoiceCommand.repeat, '请再说一遍'),
        (VoiceCommand.repeat, 'Puoi ripetere?'),
        (VoiceCommand.slower, '천천히 말해 주세요'),
        (VoiceCommand.slower, 'Медленнее, пожалуйста'),
        (VoiceCommand.slower, 'Πιο αργά παρακαλώ'),
        (VoiceCommand.simpler, 'मैले बुझिनँ'),
        (VoiceCommand.simpler, 'لم أفهم'),
      ]) {
        expect(isCommand(command, p), isTrue, reason: p);
      }
      for (final s in ['さようなら。', '再见！', 'до свидания', 'arrivederci']) {
        expect(isFarewell(s), isTrue, reason: s);
      }
    });

    test('a long story that mentions repeating is not a command', () {
      expect(
          isCommand(VoiceCommand.repeat,
              'My teacher makes us repeat every new word ten times before we can go home'),
          isFalse);
    });

    test('goodbye in other languages must stand alone', () {
      for (final s in [
        'adiós',
        'Au revoir!',
        'अलविदा',
        'Tschüss Lyra',
        'bye'
      ]) {
        expect(isFarewell(s), isTrue, reason: s);
      }
      expect(isFarewell('¿cómo se dice adiós en inglés?'), isFalse);
    });

    test('lesson requests', () {
      expect(lessonTopic('Teach me machine learning.'), 'machine learning');
      expect(lessonTopic('can you teach me about black holes please'),
          'black holes');
      expect(lessonTopic('teach me how to cook rice'), 'cook rice');
      expect(lessonTopic('నాకు గణితం నేర్పించు'), 'గణితం');
      expect(lessonTopic('मुझे मशीन लर्निंग सिखाओ'), 'मशीन लर्निंग');
      expect(lessonTopic('Enséñame física'), 'física');
      expect(lessonTopic('Bring mir Mathe bei'), 'Mathe');
      for (final s in [
        'teach me a new word',
        'teach me some slang',
        'my teacher is nice',
        'I went to college',
      ]) {
        expect(lessonTopic(s), isNull, reason: s);
      }
      expect(isResumeLesson('Please continue my lesson'), isTrue);
      expect(isStopLesson("let's stop the lesson"), isTrue);
      expect(isNextConcept('next concept please'), isTrue);
    });
  });

  test('missing language support is named, unknown support is not', () {
    expect(const LanguageSupport().warning('Telugu'), isNull);
    expect(const LanguageSupport(hears: true, speaks: true).warning('Telugu'),
        isNull);
    expect(const LanguageSupport(speaks: false).warning('Telugu'),
        contains('no Telugu voice'));
    expect(const LanguageSupport(hears: false).warning('Telugu'),
        contains('speech recognition'));
  });
}
