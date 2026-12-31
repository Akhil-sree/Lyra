import 'dart:math';

/// Pronunciation practice with honest capability labels.
///
/// No acoustic scoring is available on-device: the LLM cannot assess
/// pronunciation from a transcript, and this module never invents phoneme
/// scores. Two modes:
///
/// - [PronunciationMode.limited]: transcript-similarity drills (listen,
///   repeat, compare words). Scores are labelled "text-match estimates".
/// - [PronunciationMode.provider]: integration seam for a future acoustic
///   provider (e.g. cloud assessment). Until configured, calls fall back to
///   limited mode and say so.
enum PronunciationMode { limited, provider }

abstract class AcousticAssessor {
  /// Word-level scores 0..100. Null = provider unavailable.
  Future<Map<String, double>?> assess(String expected, String audioPath);
}

class PronunciationTarget {
  final String text; // word, minimal pair, or sentence
  final String kind; // phoneme|contrast|stress|rhythm|repeat
  final String? hint; // e.g. "/v/ vs /w/"
  const PronunciationTarget(this.text, {this.kind = 'repeat', this.hint});
}

const List<PronunciationTarget> contrastDrills = [
  PronunciationTarget('very / wary', kind: 'contrast', hint: '/v/ vs /w/'),
  PronunciationTarget('vine / wine', kind: 'contrast', hint: '/v/ vs /w/'),
  PronunciationTarget('ship / sheep', kind: 'contrast', hint: '/ɪ/ vs /iː/'),
  PronunciationTarget('full / fool', kind: 'contrast', hint: '/ʊ/ vs /uː/'),
  PronunciationTarget('photograph / photography',
      kind: 'stress', hint: 'word stress shifts'),
  PronunciationTarget('I didn\'t say you stole the money',
      kind: 'rhythm', hint: 'sentence stress changes meaning'),
];

class PronunciationAttempt {
  final String expected;
  final String heard; // STT transcript of the repeat
  final double matchScore; // 0..100 text similarity, NOT acoustic
  final String date;
  const PronunciationAttempt(
      {required this.expected,
      required this.heard,
      required this.matchScore,
      required this.date});
}

/// Word-level text overlap 0..100. Labelled estimate, not a phoneme score.
double textMatchScore(String expected, String heard) {
  final ew = expected
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z\s]"), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toSet();
  final hw = heard
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z\s]"), ' ')
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toSet();
  if (ew.isEmpty) return 0;
  final hit = ew.intersection(hw).length;
  return hit / ew.length * 100;
}

/// Levenshtein-based similarity for repeat drills (0..100).
double repeatSimilarity(String expected, String heard) {
  final a = expected.toLowerCase().trim(), b = heard.toLowerCase().trim();
  if (a.isEmpty || b.isEmpty) return 0;
  final dist = _lev(a, b);
  final maxLen = max(a.length, b.length);
  return (1 - dist / maxLen) * 100;
}

int _lev(String a, String b) {
  final m = a.length, n = b.length;
  if (m == 0) return n;
  if (n == 0) return m;
  var prev = List<int>.generate(n + 1, (j) => j);
  for (var i = 1; i <= m; i++) {
    var cur = <int>[i];
    for (var j = 1; j <= n; j++) {
      cur.add(min(min(prev[j] + 1, cur[j - 1] + 1),
          prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)));
    }
    prev = cur;
  }
  return prev[n];
}

String feedbackFor(double score) {
  if (score >= 85) return 'Clear match. Try a harder contrast next.';
  if (score >= 60) {
    return 'Close — listen again and repeat the stressed sounds.';
  }
  return 'Quite different — play the model once more, then repeat slowly.';
}

/// History helpers: previously difficult sounds = attempts < 60.
List<String> difficultSounds(List<PronunciationAttempt> attempts) => attempts
    .where((a) => a.matchScore < 60)
    .map((a) => a.expected)
    .toSet()
    .toList();

String capabilityLabel(PronunciationMode mode, bool providerReady) {
  if (mode == PronunciationMode.provider && providerReady) {
    return 'Acoustic assessment ready.';
  }
  return 'Limited practice mode: text-match estimates only, no phoneme scores.';
}
