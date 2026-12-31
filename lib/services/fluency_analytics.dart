import 'dart:math';

import 'languages.dart';
import 'learning_profile.dart';
import 'tutor_reply.dart';
import 'vocabulary_store.dart';

export 'languages.dart' show countWords;

/// Fluency analytics over measured data only.
///
/// Every metric documents its limits in [metricLimits]. Speech rate from
/// recognized text + wall-clock is NOT acoustic fluency — listening time and
/// TTS delays are excluded where timestamps allow, otherwise the metric is
/// labelled as an estimate. Missing data yields null, never a fabricated
/// score. Compare like-with-like: repeated exercises of the same kind.
class SessionStats {
  final int speakingSeconds; // user-speech time only, excludes listening/TTS
  final int utterances;
  final int userWords;
  final int corrections;
  final double? speechRateWpm; // null when duration unknown
  final double? avgUtteranceWords;

  const SessionStats({
    this.speakingSeconds = 0,
    this.utterances = 0,
    this.userWords = 0,
    this.corrections = 0,
    this.speechRateWpm,
    this.avgUtteranceWords,
  });
}

const Map<String, String> metricLimits = {
  'speakingMinutes':
      'User-speech time from turn counts; excludes Lyra playback and silence gaps.',
  'speechRateWpm':
      'Words per minute from recognized text over speaking time. Not acoustic fluency; STT errors and pause windows affect it.',
  'avgUtteranceLength':
      'Mean user words per turn. Longer is not always better; clarity matters more.',
  'errorsPer100':
      'Parsed correction suffixes per 100 user words. Only what the tutor flagged; unflagged errors are missed.',
  'vocabVariety':
      'Unique words / total user words (type-token). Topic-dependent; compare similar exercises only.',
  'recallRate':
      'Vocabulary recall from graded reviews only. Never estimated by the LLM.',
  'pronunciation':
      'Clearly-labelled practice estimates unless an acoustic provider is configured.',
};

/// Build stats from one saved conversation. [correctionCount] = parsed
/// suffixes in assistant turns. [speakingSeconds] should exclude playback;
/// pass 0/unknown to leave the rate null rather than fake it.
SessionStats statsForConversation(
  List<Map<String, String>> messages, {
  int speakingSeconds = 0,
  int? correctionCount,
}) {
  final userTurns = messages
      .where((m) => m['role'] == 'user')
      .map((m) => m['content'] ?? '')
      .toList();
  final words = userTurns.fold(0, (a, t) => a + countWords(t));
  int corrections = correctionCount ?? 0;
  if (correctionCount == null) {
    for (final m in messages) {
      if (m['role'] == 'assistant' && correctionOf(m) != null) {
        corrections++;
      }
    }
  }
  double? wpm;
  if (speakingSeconds > 0 && words > 0) {
    wpm = words / (speakingSeconds / 60.0);
  }
  return SessionStats(
    speakingSeconds: speakingSeconds,
    utterances: userTurns.length,
    userWords: words,
    corrections: corrections,
    speechRateWpm: wpm,
    avgUtteranceWords: userTurns.isEmpty ? null : words / userTurns.length,
  );
}

double? errorsPer100(SessionStats s) =>
    s.userWords == 0 ? null : s.corrections / s.userWords * 100;

/// Type-token ratio over user turns. Null when no words.
double? vocabVariety(List<Map<String, String>> messages) {
  final words = messages
      .where((m) => m['role'] == 'user')
      .expand((m) => (m['content'] ?? '')
          .toLowerCase()
          .replaceAll(RegExp(r"[^a-z\s']"), ' ')
          .split(RegExp(r'\s+')))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.isEmpty) return null;
  return words.toSet().length / words.length;
}

double? recallRate(List<VocabEntry> entries) {
  final graded = entries.where((e) => e.attempts > 0).toList();
  if (graded.isEmpty) return null;
  final correct = graded.fold(0, (a, e) => a + e.correct);
  final attempts = graded.fold(0, (a, e) => a + e.attempts);
  return attempts == 0 ? null : correct / attempts;
}

String weeklySummary({
  required int sessions,
  required int speakingMinutes,
  required double? errorsPer100,
  required double? recall,
  required int dueReviews,
  required int streakDays,
}) {
  final b = StringBuffer();
  b.writeln('$sessions session(s), $speakingMinutes min speaking.');
  b.writeln('Streak: $streakDays day(s). Reviews due: $dueReviews.');
  if (errorsPer100 != null) {
    b.writeln(
        'Grammar flags: ${errorsPer100.toStringAsFixed(1)} per 100 words.');
  } else {
    b.writeln('Grammar flags: no user words measured yet.');
  }
  if (recall != null) {
    b.writeln(
        'Vocabulary recall: ${(recall * 100).round()}% on graded reviews.');
  } else {
    b.writeln('Vocabulary recall: no graded reviews yet.');
  }
  return b.toString().trim();
}

/// Next-step suggestion from measured gaps, deterministic priority.
String suggestedNextStep({
  required double? errors,
  required double? recall,
  required int dueReviews,
  required String topWeakness,
}) {
  if (dueReviews > 0) return 'Review $dueReviews due word(s) first.';
  if (errors != null && errors > 5) {
    return 'Targeted lesson: grammar:$topWeakness.';
  }
  if (recall != null && recall < 0.7) {
    return 'Re-drill recent vocabulary with cloze exercises.';
  }
  return 'Free conversation at your level, then one roleplay.';
}

/// Assessment record: comparable only against same [exerciseKind].
class Assessment {
  final String exerciseKind;
  final String date; // yyyy-mm-dd
  final double? score; // null = qualitative only
  final String notes;
  const Assessment(
      {required this.exerciseKind,
      required this.date,
      this.score,
      this.notes = ''});
}

List<Assessment> reassessmentsDue(
    List<Assessment> history, String today, int intervalDays) {
  if (history.isEmpty) return [];
  final sorted = List<Assessment>.of(history)
    ..sort((a, b) => a.date.compareTo(b.date));
  final last = sorted.last;
  try {
    final d = DateTime.parse(last.date);
    final t = DateTime.parse(today);
    if (t.difference(d).inDays >= intervalDays) return [last];
  } catch (_) {}
  return [];
}

double round1(double v) => (v * 10).roundToDouble() / 10;
double clampWpm(double wpm) => min(max(wpm, 0), 300);

/// How long the learner's answers are now compared with before, or null until
/// there are four practice days to compare. Longer answers usually mean more
/// ease with speaking; this is an indicator, not a score.
({double before, double now})? answerLengthTrend(List<PracticeSample> samples) {
  if (samples.length < 4) return null;
  final half = samples.length ~/ 2;
  double average(List<PracticeSample> s) =>
      s.fold(0, (n, x) => n + x.words) /
      max(1, s.fold(0, (n, x) => n + x.turns));
  return (
    before: average(samples.sublist(0, half)),
    now: average(samples.sublist(half)),
  );
}
