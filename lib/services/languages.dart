/// A writing system, as Unicode ranges.
class Script {
  final List<(int, int)> ranges;
  const Script(this.ranges);

  bool contains(int rune) => ranges.any((r) => rune >= r.$1 && rune <= r.$2);

  static const devanagari = Script([(0x0900, 0x097F)]);
  static const bengali = Script([(0x0980, 0x09FF)]);
  static const gurmukhi = Script([(0x0A00, 0x0A7F)]);
  static const gujarati = Script([(0x0A80, 0x0AFF)]);
  static const odia = Script([(0x0B00, 0x0B7F)]);
  static const tamil = Script([(0x0B80, 0x0BFF)]);
  static const telugu = Script([(0x0C00, 0x0C7F)]);
  static const kannada = Script([(0x0C80, 0x0CFF)]);
  static const malayalam = Script([(0x0D00, 0x0D7F)]);
  static const sinhala = Script([(0x0D80, 0x0DFF)]);
  static const thai = Script([(0x0E00, 0x0E7F)]);
  static const lao = Script([(0x0E80, 0x0EFF)]);
  static const burmese = Script([(0x1000, 0x109F)]);
  static const georgian = Script([(0x10A0, 0x10FF)]);
  static const ethiopic = Script([(0x1200, 0x139F)]);
  static const khmer = Script([(0x1780, 0x17FF)]);
  static const greek = Script([(0x0370, 0x03FF), (0x1F00, 0x1FFF)]);
  static const cyrillic = Script([(0x0400, 0x052F)]);
  static const armenian = Script([(0x0530, 0x058F)]);
  static const hebrew = Script([(0x0590, 0x05FF)]);
  static const arabic = Script(
      [(0x0600, 0x06FF), (0x0750, 0x077F), (0xFB50, 0xFDFF), (0xFE70, 0xFEFC)]);
  static const kana = Script([(0x3040, 0x30FF)]);
  static const han = Script([(0x3400, 0x4DBF), (0x4E00, 0x9FFF)]);
  static const hangul =
      Script([(0xAC00, 0xD7AF), (0x1100, 0x11FF), (0x3130, 0x318F)]);

  /// Kana comes before Han, because only Japanese mixes the two.
  static const all = [
    kana, han, hangul, devanagari, bengali, gurmukhi, gujarati, odia, tamil,
    telugu, kannada, malayalam, sinhala, thai, lao, burmese, georgian,
    ethiopic, khmer, greek, cyrillic, armenian, hebrew, arabic, //
  ];

  /// The first script other than Latin used in [text], or null.
  static Script? of(String text) {
    for (final s in all) {
      if (text.runes.any(s.contains)) return s;
    }
    return null;
  }
}

/// Every language Lyra supports, in one table. Adding a language means adding
/// one entry here, and optionally its phrases in `voice_commands.dart`.
class LyraLanguage {
  /// ISO 639 code, in lower case; `zh-tw` for Mandarin as used in Taiwan.
  final String code;
  final String name;
  final String nativeName;

  /// Default speech and voice locale.
  final String locale;

  /// Writing systems other than Latin; empty for Latin.
  final List<Script> scripts;

  /// Spoken before a corrected sentence, in this language. Null when no
  /// reliable wording is known; English is used then.
  final String? correctionLead;

  /// Spoken before a better version of a sentence that was already correct.
  final String? professionalLead;

  /// Name of the language whose recognition and voice are used, because
  /// Android offers none for this one.
  final String? borrows;

  /// Whether Fish Speech is tried first. The others start with the phone's
  /// voice, because Fish support for them could not be confirmed.
  final bool fish;

  const LyraLanguage(this.code, this.name, this.nativeName, this.locale,
      {this.scripts = const [],
      this.correctionLead,
      this.professionalLead,
      this.borrows,
      this.fish = false});

  String get label => code == 'en' ? name : '$name · $nativeName';
}

const lyraLanguages = <LyraLanguage>[
  LyraLanguage('en', 'English', 'English', 'en_US',
      correctionLead: 'You can say:',
      professionalLead: 'A more professional way to say it:',
      fish: true),
  LyraLanguage('te', 'Telugu', 'తెలుగు', 'te_IN',
      scripts: [Script.telugu],
      correctionLead: 'ఇలా చెప్పవచ్చు:',
      professionalLead: 'మరింత వృత్తిపరంగా ఇలా చెప్పవచ్చు:'),
  LyraLanguage('ta', 'Tamil', 'தமிழ்', 'ta_IN',
      scripts: [Script.tamil],
      correctionLead: 'இப்படிச் சொல்லலாம்:',
      professionalLead: 'இன்னும் தொழில்முறையாக இப்படிச் சொல்லலாம்:',
      fish: true),
  LyraLanguage('kn', 'Kannada', 'ಕನ್ನಡ', 'kn_IN',
      scripts: [Script.kannada],
      correctionLead: 'ಹೀಗೆ ಹೇಳಬಹುದು:',
      professionalLead: 'ಹೆಚ್ಚು ವೃತ್ತಿಪರವಾಗಿ ಹೀಗೆ ಹೇಳಬಹುದು:'),
  LyraLanguage('ml', 'Malayalam', 'മലയാളം', 'ml_IN',
      scripts: [Script.malayalam],
      correctionLead: 'ഇങ്ങനെ പറയാം:',
      professionalLead: 'കൂടുതൽ പ്രൊഫഷണലായി ഇങ്ങനെ പറയാം:'),
  LyraLanguage('tcy', 'Tulu', 'ತುಳು', 'kn_IN',
      scripts: [Script.kannada], borrows: 'Kannada'),
  LyraLanguage('kok', 'Konkani', 'कोंकणी', 'mr_IN',
      scripts: [Script.devanagari], borrows: 'Marathi'),
  LyraLanguage('hi', 'Hindi', 'हिन्दी', 'hi_IN',
      scripts: [Script.devanagari],
      correctionLead: 'आप ऐसे कह सकते हैं:',
      professionalLead: 'और प्रोफ़ेशनल तरीके से ऐसे कह सकते हैं:',
      fish: true),
  LyraLanguage('mr', 'Marathi', 'मराठी', 'mr_IN',
      scripts: [Script.devanagari],
      correctionLead: 'असे म्हणता येईल:',
      professionalLead: 'अधिक व्यावसायिक पद्धतीने असे म्हणता येईल:'),
  LyraLanguage('sa', 'Sanskrit', 'संस्कृतम्', 'hi_IN',
      scripts: [Script.devanagari],
      correctionLead: 'एवं वक्तुं शक्यते:',
      borrows: 'Hindi'),
  LyraLanguage('ne', 'Nepali', 'नेपाली', 'ne_NP',
      scripts: [Script.devanagari],
      correctionLead: 'यसरी भन्न सकिन्छ:',
      professionalLead: 'अझ व्यावसायिक तरिकाले यसरी भन्न सकिन्छ:'),
  LyraLanguage('bn', 'Bengali', 'বাংলা', 'bn_IN',
      scripts: [Script.bengali],
      correctionLead: 'এভাবে বলতে পারেন:',
      professionalLead: 'আরও পেশাদারভাবে এভাবে বলতে পারেন:'),
  LyraLanguage('gu', 'Gujarati', 'ગુજરાતી', 'gu_IN',
      scripts: [Script.gujarati],
      correctionLead: 'તમે આમ કહી શકો:',
      professionalLead: 'વધુ વ્યાવસાયિક રીતે આમ કહી શકો:'),
  LyraLanguage('pa', 'Punjabi', 'ਪੰਜਾਬੀ', 'pa_IN',
      scripts: [Script.gurmukhi],
      correctionLead: 'ਤੁਸੀਂ ਇਸ ਤਰ੍ਹਾਂ ਕਹਿ ਸਕਦੇ ਹੋ:',
      professionalLead: 'ਹੋਰ ਪੇਸ਼ੇਵਰ ਤਰੀਕੇ ਨਾਲ ਇਸ ਤਰ੍ਹਾਂ ਕਹਿ ਸਕਦੇ ਹੋ:'),
  LyraLanguage('or', 'Odia', 'ଓଡ଼ିଆ', 'or_IN', scripts: [Script.odia]),
  LyraLanguage('as', 'Assamese', 'অসমীয়া', 'as_IN', scripts: [Script.bengali]),
  LyraLanguage('ur', 'Urdu', 'اردو', 'ur_PK',
      scripts: [Script.arabic],
      correctionLead: 'آپ یوں کہہ سکتے ہیں:',
      professionalLead: 'زیادہ پیشہ ورانہ انداز میں یوں کہہ سکتے ہیں:'),
  LyraLanguage('si', 'Sinhala', 'සිංහල', 'si_LK', scripts: [Script.sinhala]),
  LyraLanguage('zh', 'Chinese (Mandarin)', '普通话', 'zh_CN',
      scripts: [Script.han],
      correctionLead: '你可以这样说：',
      professionalLead: '更专业的说法是：',
      fish: true),
  LyraLanguage('zh-tw', 'Taiwanese Mandarin', '臺灣華語', 'zh_TW',
      scripts: [Script.han],
      correctionLead: '你可以這樣說：',
      professionalLead: '更專業的說法是：',
      fish: true),
  LyraLanguage('yue', 'Cantonese', '廣東話', 'yue_HK',
      scripts: [Script.han],
      correctionLead: '你可以咁講：',
      professionalLead: '更專業嘅講法係：'),
  LyraLanguage('ja', 'Japanese', '日本語', 'ja_JP',
      scripts: [Script.kana, Script.han],
      correctionLead: 'こう言えます。',
      professionalLead: 'もっと丁寧に言うと、こうなります。',
      fish: true),
  LyraLanguage('ko', 'Korean', '한국어', 'ko_KR',
      scripts: [Script.hangul],
      correctionLead: '이렇게 말할 수 있어요:',
      professionalLead: '더 전문적으로는 이렇게 말할 수 있어요:',
      fish: true),
  LyraLanguage('th', 'Thai', 'ไทย', 'th_TH',
      scripts: [Script.thai],
      correctionLead: 'คุณพูดได้ว่า',
      professionalLead: 'ถ้าจะให้เป็นทางการกว่านี้ พูดได้ว่า'),
  LyraLanguage('vi', 'Vietnamese', 'Tiếng Việt', 'vi_VN',
      correctionLead: 'Bạn có thể nói:',
      professionalLead: 'Chuyên nghiệp hơn, bạn có thể nói:'),
  LyraLanguage('id', 'Indonesian', 'Bahasa Indonesia', 'id_ID',
      correctionLead: 'Kamu bisa bilang:',
      professionalLead: 'Lebih profesional, kamu bisa bilang:'),
  LyraLanguage('ms', 'Malay', 'Bahasa Melayu', 'ms_MY',
      correctionLead: 'Anda boleh kata:'),
  LyraLanguage('fil', 'Filipino', 'Filipino', 'fil_PH'),
  LyraLanguage('jv', 'Javanese', 'Basa Jawa', 'jv_ID'),
  LyraLanguage('su', 'Sundanese', 'Basa Sunda', 'su_ID'),
  LyraLanguage('km', 'Khmer', 'ខ្មែរ', 'km_KH', scripts: [Script.khmer]),
  LyraLanguage('lo', 'Lao', 'ລາວ', 'lo_LA', scripts: [Script.lao]),
  LyraLanguage('my', 'Burmese', 'မြန်မာ', 'my_MM', scripts: [Script.burmese]),
  LyraLanguage('mn', 'Mongolian', 'Монгол', 'mn_MN',
      scripts: [Script.cyrillic]),
  LyraLanguage('es', 'Spanish', 'Español', 'es_ES',
      correctionLead: 'Puedes decir:',
      professionalLead: 'De forma más profesional, puedes decir:',
      fish: true),
  LyraLanguage('fr', 'French', 'Français', 'fr_FR',
      correctionLead: 'Tu peux dire :',
      professionalLead: 'De façon plus professionnelle, tu peux dire :',
      fish: true),
  LyraLanguage('de', 'German', 'Deutsch', 'de_DE',
      correctionLead: 'Du kannst sagen:',
      professionalLead: 'Professioneller kannst du sagen:',
      fish: true),
  LyraLanguage('it', 'Italian', 'Italiano', 'it_IT',
      correctionLead: 'Puoi dire:',
      professionalLead: 'In modo più professionale, puoi dire:',
      fish: true),
  LyraLanguage('pt', 'Portuguese', 'Português', 'pt_BR',
      correctionLead: 'Você pode dizer:',
      professionalLead: 'De forma mais profissional, você pode dizer:',
      fish: true),
  LyraLanguage('nl', 'Dutch', 'Nederlands', 'nl_NL',
      correctionLead: 'Je kunt zeggen:',
      professionalLead: 'Professioneler kun je zeggen:',
      fish: true),
  LyraLanguage('el', 'Greek', 'Ελληνικά', 'el_GR',
      scripts: [Script.greek],
      correctionLead: 'Μπορείς να πεις:',
      professionalLead: 'Πιο επαγγελματικά, μπορείς να πεις:'),
  LyraLanguage('ru', 'Russian', 'Русский', 'ru_RU',
      scripts: [Script.cyrillic],
      correctionLead: 'Можно сказать так:',
      professionalLead: 'Более профессионально можно сказать так:',
      fish: true),
  LyraLanguage('uk', 'Ukrainian', 'Українська', 'uk_UA',
      scripts: [Script.cyrillic],
      correctionLead: 'Можна сказати так:',
      professionalLead: 'Більш професійно можна сказати так:'),
  LyraLanguage('pl', 'Polish', 'Polski', 'pl_PL',
      correctionLead: 'Możesz powiedzieć:',
      professionalLead: 'Bardziej profesjonalnie możesz powiedzieć:',
      fish: true),
  LyraLanguage('sv', 'Swedish', 'Svenska', 'sv_SE',
      correctionLead: 'Du kan säga:',
      professionalLead: 'Mer professionellt kan du säga:'),
  LyraLanguage('nb', 'Norwegian', 'Norsk', 'nb_NO',
      correctionLead: 'Du kan si:'),
  LyraLanguage('da', 'Danish', 'Dansk', 'da_DK',
      correctionLead: 'Du kan sige:'),
  LyraLanguage('fi', 'Finnish', 'Suomi', 'fi_FI',
      correctionLead: 'Voit sanoa:'),
  LyraLanguage('cs', 'Czech', 'Čeština', 'cs_CZ'),
  LyraLanguage('sk', 'Slovak', 'Slovenčina', 'sk_SK'),
  LyraLanguage('hu', 'Hungarian', 'Magyar', 'hu_HU'),
  LyraLanguage('ro', 'Romanian', 'Română', 'ro_RO'),
  LyraLanguage('bg', 'Bulgarian', 'Български', 'bg_BG',
      scripts: [Script.cyrillic]),
  LyraLanguage('sr', 'Serbian', 'Српски', 'sr_RS', scripts: [Script.cyrillic]),
  LyraLanguage('hr', 'Croatian', 'Hrvatski', 'hr_HR'),
  LyraLanguage('sl', 'Slovenian', 'Slovenščina', 'sl_SI'),
  LyraLanguage('lt', 'Lithuanian', 'Lietuvių', 'lt_LT'),
  LyraLanguage('lv', 'Latvian', 'Latviešu', 'lv_LV'),
  LyraLanguage('et', 'Estonian', 'Eesti', 'et_EE'),
  LyraLanguage('is', 'Icelandic', 'Íslenska', 'is_IS'),
  LyraLanguage('ca', 'Catalan', 'Català', 'ca_ES'),
  LyraLanguage('gl', 'Galician', 'Galego', 'gl_ES'),
  LyraLanguage('eu', 'Basque', 'Euskara', 'eu_ES'),
  LyraLanguage('ar', 'Arabic', 'العربية', 'ar_SA',
      scripts: [Script.arabic],
      correctionLead: 'يمكنك أن تقول:',
      professionalLead: 'بأسلوب أكثر مهنية يمكنك أن تقول:',
      fish: true),
  LyraLanguage('fa', 'Persian', 'فارسی', 'fa_IR',
      scripts: [Script.arabic],
      correctionLead: 'می‌توانید بگویید:',
      professionalLead: 'رسمی‌تر می‌توانید بگویید:'),
  LyraLanguage('he', 'Hebrew', 'עברית', 'he_IL', scripts: [Script.hebrew]),
  LyraLanguage('tr', 'Turkish', 'Türkçe', 'tr_TR',
      correctionLead: 'Şöyle diyebilirsin:',
      professionalLead: 'Daha profesyonel olarak şöyle diyebilirsin:'),
  LyraLanguage('az', 'Azerbaijani', 'Azərbaycan', 'az_AZ'),
  LyraLanguage('kk', 'Kazakh', 'Қазақша', 'kk_KZ', scripts: [Script.cyrillic]),
  LyraLanguage('uz', 'Uzbek', 'Oʻzbek', 'uz_UZ'),
  LyraLanguage('ka', 'Georgian', 'ქართული', 'ka_GE',
      scripts: [Script.georgian]),
  LyraLanguage('hy', 'Armenian', 'Հայերեն', 'hy_AM',
      scripts: [Script.armenian]),
  LyraLanguage('am', 'Amharic', 'አማርኛ', 'am_ET', scripts: [Script.ethiopic]),
  LyraLanguage('sw', 'Swahili', 'Kiswahili', 'sw_KE'),
  LyraLanguage('af', 'Afrikaans', 'Afrikaans', 'af_ZA'),
  LyraLanguage('zu', 'Zulu', 'isiZulu', 'zu_ZA'),
];

/// Unknown codes fall back to English, so a damaged setting stays usable.
LyraLanguage languageOf(String? code) {
  final full = (code ?? '').toLowerCase().replaceAll('_', '-');
  final base = languageBase(full);
  final c =
      RegExp(r'^(?:zh|cmn)-.*(?:tw|hant)').hasMatch(full) ? 'zh-tw' : base;
  return _byCode[c] ?? lyraLanguages.first;
}

final _byCode = {for (final l in lyraLanguages) l.code: l};

/// The language part of a locale. Android still uses some older codes.
String languageBase(String locale) {
  final b = locale.toLowerCase().split(RegExp('[-_]')).first;
  return const {
        'cmn': 'zh',
        'iw': 'he',
        'in': 'id',
        'tl': 'fil',
        'no': 'nb',
      }[b] ??
      b;
}

/// Whether [text] could be written in [code]'s language, judged by its script.
bool usesScriptOf(String text, String code) {
  final scripts = languageOf(code).scripts;
  return scripts.isEmpty
      ? Script.of(text) == null
      : text.runes.any((r) => scripts.any((s) => s.contains(r)));
}

/// Roughly how many words [text] has. Chinese, Japanese, Thai and a few others
/// put no spaces between words, so there it goes by the number of characters.
int countWords(String text) {
  var n = 0;
  for (final part in text.trim().split(RegExp(r'\s+'))) {
    if (part.isEmpty) continue;
    var short = 0, long = 0;
    for (final r in part.runes) {
      if (Script.han.contains(r) || Script.kana.contains(r)) short++;
      if (Script.thai.contains(r) ||
          Script.lao.contains(r) ||
          Script.khmer.contains(r) ||
          Script.burmese.contains(r)) {
        long++;
      }
    }
    n += short + long == 0 ? 1 : (short / 2 + long / 4).ceil();
  }
  return n;
}

/// The seven independent language choices.
class LanguagePrefs {
  final String native;
  final String target;

  /// Lessons and word meanings.
  final String explanation;
  final String conversation;

  /// Explanations attached to corrections.
  final String correction;

  /// What the microphone listens for; empty = same as [conversation].
  final String speech;

  /// What the voice speaks; empty = whatever language the text is in.
  final String voice;

  const LanguagePrefs({
    this.native = 'en',
    this.target = 'en',
    this.explanation = 'en',
    this.conversation = 'en',
    this.correction = 'en',
    this.speech = '',
    this.voice = '',
  });

  LanguagePrefs copyWith({
    String? native,
    String? target,
    String? explanation,
    String? conversation,
    String? correction,
    String? speech,
    String? voice,
  }) =>
      LanguagePrefs(
        native: native ?? this.native,
        target: target ?? this.target,
        explanation: explanation ?? this.explanation,
        conversation: conversation ?? this.conversation,
        correction: correction ?? this.correction,
        speech: speech ?? this.speech,
        voice: voice ?? this.voice,
      );

  String get speechCode => speech.isEmpty ? conversation : speech;

  /// [accent] is the locale from the API profile, e.g. `en_GB`. It applies
  /// when it is for the language being used.
  String speechLocale(String accent) => localeFor(speechCode, accent);

  /// Voice locale for [text], which is meant to be in [stated]. The script of
  /// the text wins, because a voice cannot read a script it does not know.
  String voiceLocale(String text, String stated, String accent) {
    final wanted = voice.isEmpty ? stated : voice;
    return localeFor(_matchScript(text, [wanted, stated]), accent);
  }

  String _matchScript(String text, List<String> preferred) {
    final script = Script.of(text);
    if (script == null) {
      // Latin text: use the first choice that is written in Latin letters.
      return [...preferred, conversation, target]
          .firstWhere((c) => languageOf(c).scripts.isEmpty, orElse: () => 'en');
    }
    bool writes(String c) => languageOf(c).scripts.contains(script);
    // Hindi and Marathi share a script: prefer one the learner chose.
    return [...preferred, native, explanation, correction, conversation, target]
        .firstWhere(writes,
            orElse: () => lyraLanguages
                .firstWhere((l) => l.borrows == null && writes(l.code))
                .code);
  }

  Map<String, dynamic> toJson() => {
        'native': native,
        'target': target,
        'explanation': explanation,
        'conversation': conversation,
        'correction': correction,
        'speech': speech,
        'voice': voice,
      };

  factory LanguagePrefs.fromJson(Object? json) {
    final j = json is Map ? json : const {};
    String code(String key) => languageOf('${j[key] ?? 'en'}').code;
    String optional(String key) {
      final v = '${j[key] ?? ''}';
      return v.isEmpty ? '' : languageOf(v).code;
    }

    return LanguagePrefs(
      native: code('native'),
      target: code('target'),
      explanation: code('explanation'),
      conversation: code('conversation'),
      correction: code('correction'),
      speech: optional('speech'),
      voice: optional('voice'),
    );
  }
}

String localeFor(String code, String accent) {
  final a = accent.trim();
  final l = languageOf(code);
  return a.isNotEmpty &&
          l.borrows == null &&
          languageOf(a).code == l.code &&
          languageBase(a) == languageBase(l.code)
      ? a
      : l.locale;
}
