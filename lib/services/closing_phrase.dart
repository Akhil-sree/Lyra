/// Decides whether an utterance is the learner ending the call.
///
/// A plain substring match hung up on sentences like "Did you see your friend"
/// or "How do I say goodbye", so the farewell must come at the end of the
/// utterance and be said to Lyra rather than talked about. When unsure this
/// returns false: a missed goodbye costs one tap, a false one drops the call.
bool isClosingPhrase(String text) {
  var t = text
      .toLowerCase()
      .replaceAll('\u2019', "'")
      .replaceAll(RegExp(r"[^a-z0-9'\s]"), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\bi will\b'), "i'll")
      .replaceAll(RegExp(r'\bwe will\b'), "we'll");

  while (t.isNotEmpty) {
    final farewell = _before(t, _farewells);
    if (farewell != null) return _saidToLyra(farewell);
    final seeYou = _before(t, _seeYou);
    if (seeYou != null) return _onlyWords(seeYou, _seeYouLeads);
    final command = _before(t, _commands);
    if (command != null) return _onlyWords(command, _commandLeads);
    final rest = _before(t, _tails);
    if (rest == null) return false;
    t = rest;
  }
  return false;
}

const _farewells = ['goodbye', 'good bye', 'good night', 'goodnight', 'bye'];
const _seeYou = ['see you', 'see ya', 'talk to you later', 'talk later'];
const _commands = [
  'stop conversation',
  'stop the conversation',
  'stop this conversation',
  'end conversation',
  'end the conversation',
  'end this conversation',
  'end call',
  'end the call',
  'end this call',
];

/// Words that may follow a farewell without changing its meaning.
const _tails = [
  'lyra',
  'later',
  'soon',
  'tomorrow',
  'again',
  'next time',
  'next week',
  'tonight',
  'then',
  'now',
  'for now',
  'for today',
  'everyone',
  'my friend',
  'friend',
  'dear',
  'thanks',
  'thank you',
  'thank you so much',
  'take care',
  'have a nice day',
  'have a good day',
  'have a great day',
  'sweet dreams',
  'please',
];

/// Just before a farewell these mean it is being described, not said:
/// "how do I say goodbye", "I had a good night".
const _mentionCues = {
  'say',
  'says',
  'said',
  'saying',
  'tell',
  'told',
  'mean',
  'means',
  'word',
  'phrase',
  'wave',
  'waved',
  'waving',
  'called',
  'between',
};
const _nounCues = {
  'a',
  'the',
  'my',
  'his',
  'her',
  'our',
  'their',
  'your',
  'very',
  'or'
};

const _polite = {
  'ok',
  'okay',
  'alright',
  'all',
  'right',
  'well',
  'so',
  'thanks',
  'thank',
  'you',
  'much',
  'lyra',
  'and',
  'then',
  'yes',
  'yeah',
  'no',
  'great',
  'cool',
  'fine',
  'now',
  'bye',
  'goodbye',
};
const _seeYouLeads = {..._polite, "i'll", "we'll", "let's"};
const _commandLeads = {
  ..._polite,
  'please',
  'can',
  'could',
  "let's",
  'let',
  'us',
  'i',
  'want',
  'to',
  'would',
  'like',
  "i'd",
  'we',
  'just',
  'need',
};

/// Text before the longest of [phrases] that ends [t], or null.
String? _before(String t, List<String> phrases) {
  String? best;
  for (final p in phrases) {
    if (t != p && !t.endsWith(' $p')) continue;
    final rest = t.substring(0, t.length - p.length).trim();
    if (best == null || rest.length < best.length) best = rest;
  }
  return best;
}

bool _saidToLyra(String before) {
  if (before.isEmpty) return true;
  final words = before.split(' ');
  if (_nounCues.contains(words.last)) return false;
  final near = words.length > 3 ? words.sublist(words.length - 3) : words;
  return !near.any(_mentionCues.contains);
}

bool _onlyWords(String before, Set<String> allowed) =>
    before.isEmpty || before.split(' ').every(allowed.contains);
