import 'closing_phrase.dart';
import 'languages.dart';

/// Things the learner can say that the app handles itself, in the most
/// used languages. In the others the AI understands the same requests. Phrases are matched as part of a short utterance, so talking
/// about repeating something is not mistaken for a request.
enum VoiceCommand { repeat, slower, normalSpeed, simpler }

const _phrases = <VoiceCommand, List<String>>{
  VoiceCommand.repeat: [
    'repeat', 'say that again', 'say it again', 'come again', //
    'మళ్ళీ చెప్ప', 'మళ్లీ చెప్ప', 'फिर से बोल', 'फिर से कह', 'दोबारा बोल',
    'दोबारा कह', 'மீண்டும் சொல்', 'மறுபடியும் சொல்', 'വീണ്ടും പറ',
    'ഒന്നുകൂടി പറ', 'पुन्हा सांग', 'परत सांग', 'ಮತ್ತೆ ಹೇಳ', 'ಇನ್ನೊಮ್ಮೆ ಹೇಳ',
    'repite', 'repítelo', 'puedes repetir', 'dilo otra vez', 'répète',
    'répéter', 'redis', 'wiederhol', 'sag das noch einmal',
    'sag das nochmal',
    'ripeti',
    'può ripetere',
    'puoi ripetere',
    'repita',
    'repete',
    'pode repetir',
    'herhaal',
    'zeg dat nog eens',
    'повтори',
    'скажи ещё раз',
    'скажи еще раз',
    'powtórz',
    'επανάλαβε',
    'ξαναπές',
    'もう一度言って',
    'もう一回言って',
    '다시 말해',
    '한번 더 말해',
    '한 번 더 말해',
    '再说一遍',
    '再说一次',
    '再說一遍',
    '再說一次',
    '再講一次',
    'พูดอีกครั้ง',
    'พูดอีกที',
    'nhắc lại',
    'nói lại',
    'ulangi',
    'फेरि भन',
    'আবার বল',
    'ફરીથી બોલ',
    'ફરીથી કહ',
    'ਫਿਰ ਤੋਂ ਬੋਲ',
    'ਦੁਬਾਰਾ ਬੋਲ',
    'دوبارہ بول',
    'دوبارہ کہ',
    'قل مرة أخرى',
    'كرر ما قلت',
    'أعد ما قلت',
    'tekrar et',
    'tekrar eder misin',
    'tekrar söyle',
  ],
  VoiceCommand.slower: [
    'slower', 'speak slowly', 'slow down', //
    'నెమ్మదిగా', 'धीरे बोल', 'धीरे धीरे', 'மெதுவாக', 'പതുക്കെ', 'हळू बोल',
    'हळूहळू', 'ನಿಧಾನವಾಗಿ', 'más despacio', 'más lento', 'plus lentement',
    'moins vite', 'langsamer',
    'più lento',
    'più lentamente',
    'più piano',
    'mais devagar',
    'langzamer',
    'медленнее',
    'повільніше',
    'wolniej',
    'πιο αργά',
    'もっとゆっくり',
    'ゆっくり話して',
    '천천히 말해',
    '더 천천히',
    '说慢',
    '慢一点',
    '說慢',
    '慢一點',
    '講慢',
    'พูดช้า',
    'ช้าลง',
    'chậm hơn',
    'nói chậm',
    'lebih pelan',
    'lebih perlahan',
    'बिस्तारै',
    'ধীরে বল',
    'আস্তে বল',
    'ધીમે બોલ',
    'ધીમેથી',
    'ਹੌਲੀ ਬੋਲ',
    'ਹੌਲੀ ਹੌਲੀ',
    'آہستہ بول',
    'ببطء',
    'daha yavaş',
  ],
  VoiceCommand.normalSpeed: [
    'normal speed', 'speak faster', 'speak normally', //
    'సాధారణ వేగం', 'सामान्य गति', 'வழக்கமான வேக', 'സാധാരണ വേഗ', 'सामान्य वेग',
    'ಸಾಮಾನ್ಯ ವೇಗ', 'más rápido', 'velocidad normal', 'plus vite',
    'vitesse normale', 'schneller', 'normale geschwindigkeit',
  ],
  VoiceCommand.simpler: [
    'simpler', 'simple english', 'easier words', 'easy english',
    'explain simply', 'explain it simply', "don't understand",
    'do not understand', //
    'సులభంగా', 'అర్థం కాలేదు', 'आसान शब्द', 'आसान भाषा', 'सरल', 'समझ नहीं आया',
    'எளிமையாக', 'புரியவில்லை', 'ലളിതമായി', 'മനസ്സിലായില്ല', 'सोप्या',
    'समजले नाही', 'समजलं नाही', 'ಸರಳವಾಗಿ', 'ಅರ್ಥವಾಗಲಿಲ್ಲ', 'más simple',
    'más fácil', 'más sencillo', 'no entiendo', 'plus simple',
    'plus simplement', 'je ne comprends pas', 'einfacher',
    'verstehe das nicht', 'verstehe ich nicht',
    'più semplice',
    'non ho capito',
    'non capisco',
    'mais simples',
    'não entendi',
    'não entendo',
    'eenvoudiger',
    'begrijp het niet',
    'snap het niet',
    'объясни проще',
    'не понимаю',
    'не понял',
    'простіше',
    'не розумію',
    'prościej',
    'nie rozumiem',
    'πιο απλά',
    'δεν κατάλαβα',
    'δεν καταλαβαίνω',
    '簡単に説明',
    'わかりません',
    '分かりません',
    '쉽게 설명',
    '이해가 안',
    '이해 못',
    '简单一点',
    '簡單一點',
    '听不懂',
    '聽不懂',
    '没听懂',
    '聽唔明',
    'ง่ายกว่านี้',
    'ไม่เข้าใจ',
    'đơn giản hơn',
    'không hiểu',
    'lebih sederhana',
    'tidak mengerti',
    'tidak faham',
    'बुझिनँ',
    'बुझिन',
    'সহজ করে',
    'বুঝতে পারিনি',
    'বুঝিনি',
    'સમજાયું નહીં',
    'ਸਮਝ ਨਹੀਂ ਆ',
    'آسان الفاظ',
    'سمجھ نہیں آ',
    'لم أفهم',
    'لا أفهم',
    'daha basit',
    'anlamadım',
  ],
};

bool isCommand(VoiceCommand command, String text) {
  final t = text.toLowerCase().replaceAll('\u2019', "'");
  if (countWords(t) > 12) return false;
  return _phrases[command]!.any(t.contains);
}

/// Goodbyes. Outside English only a farewell on its own counts, because
/// ending a call by mistake is worse than having to press the button.
bool isFarewell(String text) {
  if (isClosingPhrase(text)) return true;
  final t = text
      .toLowerCase()
      .replaceAll(RegExp(r'[.,!?¡¿।。！？、，؟۔]'), '')
      .replaceAll(RegExp(r'\blyra\b'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  return const {
    'వెళ్ళొస్తాను',
    'వెళ్లొస్తాను',
    'ఉంటాను',
    'బై',
    'अलविदा',
    'फिर मिलेंगे',
    'बाय',
    'போய் வருகிறேன்',
    'பிறகு சந்திப்போம்',
    'பை',
    'പിന്നെ കാണാം',
    'ബൈ',
    'पुन्हा भेटू',
    'निरोप घेतो',
    'निरोप घेते',
    'ಹೋಗಿ ಬರುತ್ತೇನೆ',
    'ಮತ್ತೆ ಸಿಗೋಣ',
    'ಬೈ',
    'adiós',
    'hasta luego',
    'hasta mañana',
    'chao',
    'au revoir',
    'à bientôt',
    'à demain',
    'tschüss',
    'auf wiedersehen',
    'bis morgen',
    'bis bald',
    'arrivederci',
    'a domani',
    'tchau',
    'até logo',
    'até amanhã',
    'tot ziens',
    'doei',
    'до свидания',
    'пока',
    'до завтра',
    'до побачення',
    'do widzenia',
    'αντίο',
    'τα λέμε',
    'さようなら',
    'またね',
    'じゃあね',
    'バイバイ',
    '안녕히 계세요',
    '다음에 봐',
    '再见',
    '再見',
    '拜拜',
    '明天见',
    '明天見',
    'ลาก่อน',
    'แล้วเจอกัน',
    'tạm biệt',
    'sampai jumpa',
    'selamat tinggal',
    'फेरि भेटौंला',
    'বিদায়',
    'আবার দেখা হবে',
    'આવજો',
    'ਫਿਰ ਮਿਲਾਂਗੇ',
    'خدا حافظ',
    'اللہ حافظ',
    'مع السلامة',
    'إلى اللقاء',
    'hoşça kal',
    'görüşürüz',
  }.contains(t);
}

final _teach = [
  RegExp(r'\bteach me(?: about| how to| to)?\s+(.+)', caseSensitive: false),
  RegExp(r'\b(?:start|give me) an? lesson (?:on|about|in)\s+(.+)',
      caseSensitive: false),
  RegExp(r'నాకు\s+(.+?)\s*(?:గురించి\s*)?నేర్పిం'),
  RegExp(r'मुझे\s+(.+?)\s*(?:के बारे में\s*)?(?:सिखा|पढ़ा)'),
  RegExp(r'எனக்கு\s+(.+?)\s*(?:பற்றி\s*)?(?:கற்றுக்|கற்றுத்|சொல்லிக்)'),
  RegExp(r'എനിക്ക്\s+(.+?)\s*(?:പഠിപ്പി)'),
  RegExp(r'मला\s+(.+?)\s*(?:शिकव)'),
  RegExp(r'ನನಗೆ\s+(.+?)\s*(?:ಬಗ್ಗೆ\s*)?(?:ಕಲಿಸ)'),
  RegExp(r'\benséñame(?: sobre| a)?\s+(.+)', caseSensitive: false),
  RegExp(r'(?:apprends|enseigne)[- ]moi(?: à)?\s+(.+)', caseSensitive: false),
  RegExp(r'\bbring mir\s+(.+?)\s+bei', caseSensitive: false),
];

/// One word or phrase is ordinary conversation, not a multi-step lesson.
final _single = RegExp(
    r'\b(?:word|words|slang|idiom|idioms|phrase|phrases|expression|expressions)\b',
    caseSensitive: false);

/// The subject of a "teach me ..." request, or null.
String? lessonTopic(String text) {
  for (final re in _teach) {
    var t = re.firstMatch(text)?.group(1)?.trim();
    if (t == null) continue;
    t = t
        .replaceAll(RegExp(r'[.!?।]+$'), '')
        .replaceAll(
            RegExp(r'\s+(?:please|now|today|step by step|from scratch|lyra)$',
                caseSensitive: false),
            '')
        .trim();
    if (t.isEmpty || _single.hasMatch(t)) return null;
    return t.length > 80 ? t.substring(0, 80) : t;
  }
  return null;
}

bool _short(String text, List<String> phrases) {
  final t = text.toLowerCase();
  return countWords(t) <= 8 && phrases.any(t.contains);
}

bool isResumeLesson(String text) => _short(text, const [
      'continue my lesson',
      'continue the lesson',
      'continue our lesson',
      'resume my lesson',
      'resume the lesson',
      'resume our lesson',
    ]);

bool isStopLesson(String text) => _short(text, const [
      'stop the lesson',
      'stop this lesson',
      'pause the lesson',
      'pause this lesson',
      'end the lesson',
      'end this lesson',
      'leave the lesson',
    ]);

bool isNextConcept(String text) =>
    _short(text, const ['next concept', 'next topic', 'skip this', 'move on']);
