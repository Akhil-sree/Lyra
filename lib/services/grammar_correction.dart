import 'learning_profile.dart';

/// Structured grammar correction parsed from a tutor reply or produced
/// locally by rule-based fallback.
///
/// The live path is prompt-based: Lyra's system prompt appends
/// "(By the way — we say '[correct]', not '[wrong]'.)" to replies. This
/// parser extracts that suffix deterministically so corrections can be
/// counted, persisted as recurring patterns, and surfaced per feedback
/// style — without trusting the LLM for scoring.
class Correction {
  final String original;
  final String corrected;
  final String category;
  final String explanation;
  final String? naturalAlternative;
  final String? advancedAlternative;

  /// The same message as a confident professional would say it.
  final String? professionalAlternative;
  final bool interrupt;
  final double confidence; // 0..1, rule-based heuristic

  const Correction({
    required this.original,
    required this.corrected,
    required this.category,
    required this.explanation,
    this.naturalAlternative,
    this.advancedAlternative,
    this.professionalAlternative,
    this.interrupt = false,
    this.confidence = 0.5,
  });

  Map<String, dynamic> toJson() => {
        'original': original,
        'corrected': corrected,
        'category': category,
        'explanation': explanation,
        'naturalAlternative': naturalAlternative,
        'advancedAlternative': advancedAlternative,
        if (professionalAlternative != null)
          'professionalAlternative': professionalAlternative,
        'interrupt': interrupt,
        'confidence': confidence,
      };

  factory Correction.fromJson(Map j) {
    String? text(String key) => j[key] is String ? j[key] as String : null;
    return Correction(
      original: text('original') ?? '',
      corrected: text('corrected') ?? '',
      category: text('category') ?? 'grammar',
      explanation: text('explanation') ?? '',
      naturalAlternative: text('naturalAlternative'),
      advancedAlternative: text('advancedAlternative'),
      professionalAlternative: text('professionalAlternative'),
      interrupt: j['interrupt'] == true,
      confidence: (j['confidence'] as num?)?.toDouble() ?? 0.5,
    );
  }
}

final _suffix = RegExp(
    r"\(By the way\s*[—–-]\s*we say\s*'(.*?)'\s*,\s*not\s*'(.*?)'\.?\)",
    caseSensitive: false);

/// The reply without its correction suffix.
String stripCorrectionSuffix(String reply) =>
    reply.replaceFirst(_suffix, '').trim();

/// Parse the canonical correction suffix. Returns null when the reply has no
/// correction (the common case) — never invents one.
Correction? parseCorrectionSuffix(String reply) {
  final m = _suffix.firstMatch(reply);
  if (m == null) return null;
  final correct = (m.group(1) ?? '').trim();
  final wrong = (m.group(2) ?? '').trim();
  if (correct.isEmpty || wrong.isEmpty) return null;
  final category = classifyError(wrong, correct);
  return Correction(
    original: wrong,
    corrected: correct,
    category: category,
    explanation: _explain(category, wrong, correct),
    naturalAlternative: correct,
    confidence: 0.7,
  );
}

/// Rule-based error classifier. Order matters: specific patterns first.
String classifyError(String wrong, String correct) {
  final w = wrong.toLowerCase(), c = correct.toLowerCase();
  if (RegExp(r"\bdidn'?t\s+\w+ed\b").hasMatch(w)) return 'past-tense';
  if (w.contains("didn't ") && c.contains("didn't ")) {
    final wm = RegExp(r"didn'?t\s+(\w+)").firstMatch(w);
    final cm = RegExp(r"didn'?t\s+(\w+)").firstMatch(c);
    if (wm != null && cm != null && wm.group(1) != cm.group(1)) {
      return 'past-tense';
    }
  }
  if (RegExp(r"\binterested\s+to\b").hasMatch(w) &&
      RegExp(r"\binterested\s+in\b").hasMatch(c)) {
    return 'preposition';
  }
  if (w.split(' ').length <= 4 && c.split(' ').length <= 4) {
    if (_articleDiff(w, c)) return 'article';
    if (_prepositionDiff(w, c)) return 'preposition';
    if (_tenseDiff(w, c)) return 'tense';
    if (_agreementDiff(w, c)) return 'agreement';
  }
  if (_articleDiff(w, c)) return 'article';
  if (_prepositionDiff(w, c)) return 'preposition';
  if (_tenseDiff(w, c)) return 'tense';
  if (_agreementDiff(w, c)) return 'agreement';
  if (w.length < c.length - 3 || c.length < w.length - 3) {
    return 'word-choice';
  }
  return 'grammar';
}

bool _articleDiff(String w, String c) {
  const arts = {'a', 'an', 'the'};
  final ws = w.split(' ').toSet(), cs = c.split(' ').toSet();
  return ws.difference(cs).intersection(arts).isNotEmpty ||
      cs.difference(ws).intersection(arts).isNotEmpty;
}

bool _prepositionDiff(String w, String c) {
  const preps = {
    'in',
    'on',
    'at',
    'to',
    'for',
    'of',
    'with',
    'from',
    'about',
    'into'
  };
  final ws = w.split(' ').toSet(), cs = c.split(' ').toSet();
  return ws.difference(cs).intersection(preps).isNotEmpty ||
      cs.difference(ws).intersection(preps).isNotEmpty;
}

bool _tenseDiff(String w, String c) {
  final tense = {
    'was',
    'were',
    'is',
    'are',
    'went',
    'go',
    'gone',
    'did',
    'done',
    'have',
    'has',
    'had',
    'will',
    'would'
  };
  final ws = w.split(' ').toSet(), cs = c.split(' ').toSet();
  return ws.difference(cs).intersection(tense).isNotEmpty ||
      cs.difference(ws).intersection(tense).isNotEmpty;
}

bool _agreementDiff(String w, String c) {
  final agree = {
    'he',
    'she',
    'they',
    'we',
    'i',
    'it',
    'has',
    'have',
    'is',
    'are',
    'was',
    'were',
    'goes',
    'go',
    'does',
    'do'
  };
  final ws = w.split(' ').toSet(), cs = c.split(' ').toSet();
  return ws.difference(cs).intersection(agree).isNotEmpty ||
      cs.difference(ws).intersection(agree).isNotEmpty;
}

String _explain(String category, String wrong, String correct) {
  switch (category) {
    case 'past-tense':
      return 'After "didn\'t," use the base form of the verb.';
    case 'preposition':
      return 'This verb pairs with a different preposition in natural English.';
    case 'article':
      return 'Check whether this noun needs a, an, the, or no article.';
    case 'tense':
      return 'Keep the verb tense consistent with the time you mean.';
    case 'agreement':
      return 'The subject and verb must agree in number and person.';
    case 'word-choice':
      return 'A more natural word fits this context better.';
    default:
      return 'Compare the two versions and note what changed.';
  }
}

/// Feedback-style gate: gentle surfaces only major/recurring errors without
/// breaking flow; balanced adds recurring ones; detailed surfaces all.
bool shouldSurface(Correction c, FeedbackStyle style, int occurrences) {
  const major = {'past-tense', 'tense', 'agreement'};
  switch (style) {
    case FeedbackStyle.gentle:
      return major.contains(c.category) && (c.interrupt || occurrences >= 3);
    case FeedbackStyle.balanced:
      return major.contains(c.category) || occurrences >= 2;
    case FeedbackStyle.detailed:
      return true;
  }
}

/// Base form for the offline "didn't" rule. Irregulars + regular -ed with
/// the e-stem fixups learners actually say (live/love/use/like...). Returns
/// null when unsure — the online LLM is the primary path, so this prefers
/// silence over a mangled guess ("need" and "agreed" are left alone).
String? _baseForm(String verb) {
  const irregular = {
    'went': 'go',
    'ate': 'eat',
    'saw': 'see',
    'took': 'take',
    'came': 'come',
    'did': 'do',
    'had': 'have',
    'was': 'be',
    'were': 'be',
    'bought': 'buy',
    'thought': 'think',
    'brought': 'bring',
    'spoke': 'speak',
    'wrote': 'write',
    'drove': 'drive',
    'broke': 'break',
    'chose': 'choose',
    'died': 'die',
    'lied': 'lie',
    'tied': 'tie',
  };
  const eStems = {
    'liv': 'live',
    'lov': 'love',
    'mov': 'move',
    'us': 'use',
    'lik': 'like',
    'hop': 'hope',
    'danc': 'dance',
    'clos': 'close',
    'phon': 'phone',
    'smil': 'smile',
    'exercis': 'exercise',
    'practic': 'practice',
    'chang': 'change',
  };
  final lower = verb.toLowerCase();
  if (irregular.containsKey(lower)) return irregular[lower];
  if (lower.endsWith('eed')) return null;
  if (lower.endsWith('ied') && lower.length > 4) {
    return '${lower.substring(0, lower.length - 3)}y';
  }
  if (lower.endsWith('ed') && lower.length > 4) {
    final b = lower.substring(0, lower.length - 2);
    if (eStems.containsKey(b)) return eStems[b];
    if (b.endsWith('v')) return '${b}e';
    return b;
  }
  return null;
}

/// Local rule-based corrections for common slips. Runs fully offline as a
/// fallback when the LLM reply carries no correction suffix. Returns null
/// when no rule fires — never guesses.
Correction? localCorrect(String sentence) {
  final didnt =
      RegExp(r"\bI didn'?t (\w+)", caseSensitive: false).firstMatch(sentence);
  if (didnt != null) {
    final verb = didnt.group(1)!;
    final base = _baseForm(verb);
    if (base != null && base.toLowerCase() != verb.toLowerCase()) {
      final fixed =
          sentence.replaceRange(didnt.start, didnt.end, "I didn't $base");
      return Correction(
          original: sentence.trim(),
          corrected: fixed.trim(),
          category: 'past-tense',
          explanation: 'After "didn\'t," use the base form of the verb.',
          naturalAlternative: fixed.trim(),
          confidence: 0.85);
    }
  }
  if (RegExp(r'\bI am interested to (learn|study)\b', caseSensitive: false)
      .hasMatch(sentence)) {
    final fixed = sentence.replaceAll(
        RegExp(r'I am interested to (learn|study)', caseSensitive: false),
        'I am interested in learning');
    return Correction(
        original: sentence.trim(),
        corrected: fixed.trim(),
        category: 'preposition',
        explanation: '"Interested" pairs with "in" + -ing in natural English.',
        naturalAlternative: fixed.trim(),
        advancedAlternative: "I'm keen to deepen my knowledge further.",
        confidence: 0.85);
  }
  return null;
}

/// Three-way rewrite helper. [correct] and [natural] can be produced locally
/// for known patterns; [advanced] and unknown inputs need the LLM — callers
/// must use [advancedPrompt]/[rewritePrompt] via the existing AiService and
/// validate the reply is non-empty before showing it.
class Rewrites {
  final String correct;
  final String natural;
  final String? advanced;
  const Rewrites({required this.correct, required this.natural, this.advanced});
}

Rewrites rewriteLocal(String input) {
  final c = localCorrect(input);
  if (c != null) {
    return Rewrites(
        correct: c.corrected,
        natural: c.naturalAlternative ?? c.corrected,
        advanced: c.advancedAlternative);
  }
  return Rewrites(correct: input.trim(), natural: input.trim());
}

String rewritePrompt(String input, String level) =>
    'Rewrite this learner sentence at level "$level" (correct|natural|advanced). '
    'Preserve the intended meaning exactly; do not add facts or force advanced '
    'vocabulary into beginner replies. Reply with the rewrite only, 1-2 sentences:\n$input';

String advancedPrompt(String input) => rewritePrompt(input, 'advanced');
