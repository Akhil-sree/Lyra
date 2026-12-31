import 'languages.dart';
import 'tutor_reply.dart';
import 'vocabulary_store.dart';

/// Answers "what does ... mean?" from the phone: no request, no waiting, and
/// it works offline. Anything it does not know goes to the AI as usual.

typedef _P = ({
  String term,
  String meaning,
  String example,
  String tone,
  String usage,
});

/// Expressions with one clear meaning. Meanings change with place and time, so
/// keep this to well-known ones.
const phrasebook = <_P>[
  // Slang and internet
  (
    term: 'no cap',
    meaning: 'I am telling the truth',
    example: 'That was the best pizza ever, no cap.',
    tone: 'very casual slang',
    usage: 'Use it with friends, not at work.'
  ),
  (
    term: 'rizz',
    meaning: 'charm, especially when flirting',
    example: 'He has so much rizz.',
    tone: 'very casual slang',
    usage: 'Mostly used by young people.'
  ),
  (
    term: 'lowkey',
    meaning: 'a little, or secretly',
    example: 'I lowkey want to stay home tonight.',
    tone: 'casual slang',
    usage: 'Use it with friends.'
  ),
  (
    term: 'highkey',
    meaning: 'very much, and openly',
    example: 'I highkey love this song.',
    tone: 'casual slang',
    usage: 'Use it with friends.'
  ),
  (
    term: 'fomo',
    meaning:
        'fear of missing out: the worry that others are having fun without you',
    example: 'I went to the party because of FOMO.',
    tone: 'casual',
    usage: 'Fine with friends and in informal writing.'
  ),
  (
    term: 'yolo',
    meaning: 'you only live once, so take the chance',
    example: 'I booked the trip. YOLO!',
    tone: 'casual, a bit dated',
    usage: 'Often said as a joke now.'
  ),
  (
    term: 'goat',
    meaning: 'the greatest of all time',
    example: 'Many fans say Messi is the GOAT.',
    tone: 'casual slang',
    usage: 'A strong compliment, common in sport.'
  ),
  (
    term: 'sus',
    meaning: 'suspicious, or hard to trust',
    example: 'That email looks sus.',
    tone: 'casual slang',
    usage: 'Say "suspicious" at work.'
  ),
  (
    term: 'bruh',
    meaning: 'a word to show surprise or annoyance, like "oh come on"',
    example: 'Bruh, you forgot the tickets?',
    tone: 'very casual slang',
    usage: 'Only with close friends.'
  ),
  (
    term: 'vibe check',
    meaning: 'noticing the mood or energy of a person or place',
    example: 'This cafe passes the vibe check.',
    tone: 'casual slang',
    usage: 'Use it with friends.'
  ),
  (
    term: 'main character energy',
    meaning: 'acting with the confidence of the star of a film',
    example: 'She walked in with main character energy.',
    tone: 'playful slang',
    usage: 'Can be a compliment or gentle teasing.'
  ),
  (
    term: 'touch grass',
    meaning: 'spend less time online and go outside',
    example: 'You have been gaming all day. Go touch grass.',
    tone: 'joking, can be rude',
    usage: 'Only with friends who like teasing.'
  ),
  (
    term: 'rent free',
    meaning: 'when you cannot stop thinking about something',
    example: 'That song lives in my head rent free.',
    tone: 'casual slang',
    usage: 'Usually "lives in my head rent free".'
  ),
  (
    term: 'glow up',
    meaning: 'a big improvement in how someone looks or lives',
    example: 'He had a real glow up after college.',
    tone: 'casual, positive',
    usage: 'Use it with friends.'
  ),
  (
    term: 'side eye',
    meaning: 'a look that shows you doubt or dislike something',
    example: 'She gave me side eye when I took the last cake.',
    tone: 'casual',
    usage: 'Fine in everyday talk.'
  ),
  (
    term: 'red flag',
    meaning: 'a warning sign that something may be wrong',
    example: 'He was rude to the waiter, and that is a red flag.',
    tone: 'neutral',
    usage: 'Fine with friends and at work.'
  ),
  (
    term: 'green flag',
    meaning: 'a good sign about a person or situation',
    example: 'He listens carefully. That is a green flag.',
    tone: 'casual, positive',
    usage: 'Often about dating or jobs.'
  ),
  (
    term: 'spill the tea',
    meaning: 'tell the gossip',
    example: 'What happened at the wedding? Spill the tea!',
    tone: 'playful slang',
    usage: 'Use it with friends.'
  ),
  (
    term: 'hits different',
    meaning: 'feels special or better than usual',
    example: 'Hot tea hits different when it rains.',
    tone: 'casual slang',
    usage: 'Use it with friends.'
  ),
  (
    term: 'understood the assignment',
    meaning: 'did exactly what was needed, and did it well',
    example: 'Your outfit is perfect. You understood the assignment!',
    tone: 'playful compliment',
    usage: 'Use it with friends.'
  ),
  (
    term: 'it is what it is',
    meaning: 'we cannot change this, so we accept it',
    example: 'We missed the bus. It is what it is.',
    tone: 'casual',
    usage: 'Can sound uncaring if someone is upset.'
  ),
  (
    term: 'asap',
    meaning: 'as soon as possible',
    example: 'Please call me back ASAP.',
    tone: 'direct',
    usage: 'Common at work, but it can sound pushy.'
  ),
  (
    term: 'btw',
    meaning: 'by the way',
    example: 'BTW, the meeting is at five.',
    tone: 'casual writing',
    usage: 'Use it in messages, not formal emails.'
  ),
  (
    term: 'imo',
    meaning: 'in my opinion',
    example: 'IMO the first design is better.',
    tone: 'casual writing',
    usage: 'Use it in chats and messages.'
  ),
  (
    term: 'tbh',
    meaning: 'to be honest',
    example: 'TBH, I did not like the film.',
    tone: 'casual writing',
    usage: 'Use it in messages with friends.'
  ),
  (
    term: 'idk',
    meaning: 'I don\'t know',
    example: 'IDK where he went.',
    tone: 'casual writing',
    usage: 'Use it in messages, not at work.'
  ),
  (
    term: 'brb',
    meaning: 'be right back',
    example: 'BRB, someone is at the door.',
    tone: 'casual writing',
    usage: 'Use it in chats.'
  ),
  (
    term: 'fyi',
    meaning: 'for your information',
    example: 'FYI, the office is closed on Friday.',
    tone: 'neutral',
    usage: 'Common at work. It can sound cold if you are correcting someone.'
  ),
  (
    term: 'tldr',
    meaning: 'too long, didn\'t read: a very short summary',
    example: 'TLDR: we got the project.',
    tone: 'casual writing',
    usage: 'Put it before a short summary.'
  ),
  // Idioms
  (
    term: 'break the ice',
    meaning:
        'do or say something to make people feel relaxed when they first meet',
    example: 'He told a joke to break the ice.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'piece of cake',
    meaning: 'something very easy',
    example: 'The test was a piece of cake.',
    tone: 'casual',
    usage: 'Fine in everyday talk.'
  ),
  (
    term: 'under the weather',
    meaning: 'a little ill',
    example: 'I am feeling under the weather today.',
    tone: 'neutral, polite',
    usage: 'Good for telling your boss you are not well.'
  ),
  (
    term: 'hit the sack',
    meaning: 'go to bed',
    example: 'I am tired, so I will hit the sack.',
    tone: 'casual',
    usage: 'Use it with friends and family.'
  ),
  (
    term: 'once in a blue moon',
    meaning: 'very rarely',
    example: 'I eat fast food once in a blue moon.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'cost an arm and a leg',
    meaning: 'be very expensive',
    example: 'That phone costs an arm and a leg.',
    tone: 'casual',
    usage: 'Fine in everyday talk.'
  ),
  (
    term: 'spill the beans',
    meaning: 'tell a secret',
    example: 'Who spilled the beans about the party?',
    tone: 'casual',
    usage: 'Fine in everyday talk.'
  ),
  (
    term: 'let the cat out of the bag',
    meaning: 'tell a secret by mistake',
    example: 'I let the cat out of the bag about her gift.',
    tone: 'casual',
    usage: 'Fine in everyday talk.'
  ),
  (
    term: 'bite the bullet',
    meaning: 'do something difficult that you have been avoiding',
    example: 'I bit the bullet and went to the dentist.',
    tone: 'neutral',
    usage: 'Fine with friends and at work.'
  ),
  (
    term: 'cut corners',
    meaning: 'do something badly to save time or money',
    example: 'Do not cut corners on safety.',
    tone: 'neutral, critical',
    usage: 'Common at work.'
  ),
  (
    term: 'call it a day',
    meaning: 'stop working for today',
    example: 'We are tired, so let us call it a day.',
    tone: 'neutral',
    usage: 'Common at work.'
  ),
  (
    term: 'on the same page',
    meaning: 'having the same understanding',
    example: 'Let us talk so we are on the same page.',
    tone: 'neutral',
    usage: 'Very common at work.'
  ),
  (
    term: 'think outside the box',
    meaning: 'think in a new and creative way',
    example: 'We need to think outside the box.',
    tone: 'neutral',
    usage: 'Common in business, and a little overused.'
  ),
  (
    term: 'the ball is in your court',
    meaning: 'it is your turn to decide or act',
    example: 'I made an offer, so the ball is in your court.',
    tone: 'neutral',
    usage: 'Good for work and negotiations.'
  ),
  (
    term: 'kill two birds with one stone',
    meaning: 'do two things with one action',
    example:
        'I walk to work and kill two birds with one stone: exercise and saving money.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'beat around the bush',
    meaning: 'avoid saying something directly',
    example: 'Stop beating around the bush and tell me.',
    tone: 'casual, direct',
    usage: 'It can sound impatient.'
  ),
  (
    term: 'get cold feet',
    meaning: 'become too nervous to do something you planned',
    example: 'He got cold feet before the speech.',
    tone: 'casual',
    usage: 'Often about weddings or big decisions.'
  ),
  (
    term: 'better late than never',
    meaning: 'doing something late is better than not doing it',
    example: 'You finally called! Better late than never.',
    tone: 'friendly',
    usage: 'Fine anywhere, sometimes teasing.'
  ),
  (
    term: 'learn the ropes',
    meaning: 'learn how to do a new job',
    example: 'It took me a month to learn the ropes.',
    tone: 'neutral',
    usage: 'Good for work and interviews.'
  ),
  (
    term: 'burn the midnight oil',
    meaning: 'work or study very late at night',
    example: 'She burned the midnight oil before the exam.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'long story short',
    meaning: 'here is the short version',
    example: 'Long story short, I got the job.',
    tone: 'casual',
    usage: 'Useful when telling a story.'
  ),
  // Phrasal verbs
  (
    term: 'give up',
    meaning: 'stop trying',
    example: 'Do not give up. You are improving.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'hang out',
    meaning: 'spend relaxed time together',
    example: 'We hang out at the cafe on Sundays.',
    tone: 'casual',
    usage: 'Use it with friends.'
  ),
  (
    term: 'look forward to',
    meaning: 'feel happy about something that will happen',
    example: 'I look forward to meeting you.',
    tone: 'neutral, polite',
    usage: 'Great in emails. Use a noun or an -ing word after it.'
  ),
  (
    term: 'put off',
    meaning: 'move something to a later time',
    example: 'We put off the meeting until Monday.',
    tone: 'neutral',
    usage: 'In formal writing, say "postpone".'
  ),
  (
    term: 'run out of',
    meaning: 'have nothing left of something',
    example: 'We ran out of milk.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'figure out',
    meaning: 'find the answer by thinking',
    example: 'I figured out how to fix it.',
    tone: 'neutral, a little casual',
    usage: 'Fine at work.'
  ),
  (
    term: 'get along with',
    meaning: 'have a friendly relationship with someone',
    example: 'I get along with my brother.',
    tone: 'neutral',
    usage: 'Fine anywhere.'
  ),
  (
    term: 'come up with',
    meaning: 'think of an idea or plan',
    example: 'She came up with a great name.',
    tone: 'neutral',
    usage: 'Good for work and interviews.'
  ),
  (
    term: 'show off',
    meaning: 'try to impress people too much',
    example: 'He bought that car just to show off.',
    tone: 'casual, critical',
    usage: 'It is not a compliment.'
  ),
  (
    term: 'catch up',
    meaning:
        'talk with someone you have not seen for a while, or reach the same level',
    example: 'Let us catch up over coffee.',
    tone: 'neutral',
    usage: 'Fine with friends and at work.'
  ),
  // Work and interviews
  (
    term: 'touch base',
    meaning: 'talk briefly to share news',
    example: 'Let us touch base tomorrow.',
    tone: 'business',
    usage: 'Common in offices.'
  ),
  (
    term: 'circle back',
    meaning: 'talk about something again later',
    example: 'I will circle back after lunch.',
    tone: 'business',
    usage: 'Common in offices. Some people find it overused.'
  ),
  (
    term: 'team player',
    meaning: 'someone who works well with others',
    example: 'I am a team player and I like sharing ideas.',
    tone: 'professional',
    usage: 'In interviews, add a real example.'
  ),
  (
    term: 'in a nutshell',
    meaning: 'in a few words',
    example: 'In a nutshell, sales went up.',
    tone: 'neutral',
    usage: 'Good for summaries.'
  ),
  (
    term: 'deadline',
    meaning: 'the latest time something must be finished',
    example: 'The deadline is Friday.',
    tone: 'neutral',
    usage: 'Very common at work and school.'
  ),
];

final _question = RegExp(
    r"^(?:(?:hey|hi|ok|okay|so|and|lyra|please|can you tell me|could you tell me|tell me|do you know|i want to know)\s+)*"
    r"(?:what does (.+?) (?:really |actually )?mean|what(?: is|'s|s) the meaning of (.+?)|what do you mean by (.+?)|what(?: is|'s|s) meant by (.+?)|(?:the )?meaning of (.+?)|define (.+?))"
    r"(?: in english| in slang| as slang| please| lyra)*$");

/// The expression being asked about, or null when it is not such a question.
String? askedMeaning(String text) {
  final t = _clean(text);
  final m = _question.firstMatch(t);
  if (m == null) return null;
  final term = [for (var i = 1; i <= m.groupCount; i++) m.group(i)]
      .whereType<String>()
      .first
      .replaceFirst(
          RegExp(r'^(?:the )?(?:word|phrase|term|slang|idiom|expression) '), '')
      .trim();
  // "What does it mean" is about the conversation, not about a phrase.
  return term.isEmpty || term.split(' ').length > 7 ? null : term;
}

/// The saved or built-in answer to "what does ... mean?" in the language
/// [explanation], or null. Spoken text and the word card come together.
TutorReply? answerFromPhone(String text,
    {required String explanation, List<VocabEntry> saved = const []}) {
  final asked = askedMeaning(text);
  if (asked == null) return null;
  final keys = {
    asked,
    asked.replaceFirst(RegExp(r'^(?:an?|the|to|be|it) '), ''),
  }.map(_key).toSet();

  if (explanation == 'en') {
    for (final p in phrasebook) {
      if (keys.contains(_key(p.term)) || keys.contains(_base(p.term))) {
        return TutorReply(
            '"${_title(p.term)}" means ${p.meaning}. For example: ${p.example} '
            '${p.usage} Want to try it in a sentence?',
            vocab: [
              VocabNote(
                  term: p.term,
                  meaning: p.meaning,
                  example: p.example,
                  tone: p.tone,
                  usage: p.usage)
            ]);
      }
    }
  }
  for (final e in saved) {
    if (e.meaning.isEmpty || !keys.contains(_key(e.term))) continue;
    if (!_isIn(e.meaning, explanation)) continue;
    final example = e.example.isEmpty ? '' : ' ${_sentence(e.example)}';
    return TutorReply(
        explanation == 'en'
            ? '"${e.display}" means ${_sentence(e.meaning)}'
                '${example.isEmpty ? '' : ' For example:$example'}'
            : '"${e.display}": ${_sentence(e.meaning)}$example',
        vocab: [
          VocabNote(
              term: e.display,
              meaning: e.meaning,
              example: e.example,
              pronunciation: e.pronunciation,
              tone: e.tone,
              usage: e.usage)
        ]);
  }
  return null;
}

/// Whether a saved meaning was written in [code]. Languages in Latin letters
/// share an alphabet with English, so there it cannot be told apart.
bool _isIn(String meaning, String code) =>
    (code == 'en' || languageOf(code).scripts.isNotEmpty) &&
    usesScriptOf(meaning, code);

String _clean(String s) => s
    .toLowerCase()
    .replaceAll('\u2019', "'")
    .replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), ' ')
    .replaceAll(RegExp(r'\bwhat s\b'), "what's")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

/// Spelling variants such as "low key", "no-cap" and "TL;DR" compare equal.
String _key(String s) => _clean(s).replaceAll(' ', '');

/// "get cold feet" is also asked about as "cold feet".
String _base(String term) =>
    _key(term.replaceFirst(RegExp(r'^(?:get|the|cost|think|it) '), ''));

String _title(String s) => const {
      'fomo',
      'yolo',
      'goat',
      'asap',
      'btw',
      'imo',
      'tbh',
      'idk',
      'brb',
      'fyi',
      'tldr'
    }.contains(s)
        ? s.toUpperCase()
        : s;

String _sentence(String s) =>
    RegExp(r'[.!?।]$').hasMatch(s.trim()) ? s.trim() : '${s.trim()}.';
