import 'package:flutter/material.dart';

import '../services/grammar_correction.dart';
import '../services/languages.dart';
import '../services/tutor_reply.dart';
import '../theme.dart';
import 'chalk_text.dart';

/// A correction, kept visually apart from what Lyra said.
class CorrectionCard extends StatelessWidget {
  final Correction correction;

  /// Language being learned, for the heading.
  final String language;
  final bool showOriginal;
  const CorrectionCard(this.correction,
      {super.key, this.language = 'en', this.showOriginal = false});

  @override
  Widget build(BuildContext context) {
    final c = correction;
    final mistake = changesWording(c);
    final soft = Colors.white.withValues(alpha: .65);
    Widget line(String title, String text, Color color) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text.rich(TextSpan(children: [
            TextSpan(text: '$title  ', style: chalk(16, color: soft)),
            TextSpan(text: text, style: chalk(19, color: color)),
          ])),
        );
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: Palette.tileHigh,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              mistake
                  ? 'Your corrected ${languageOf(language).name}'
                  : 'A better way to say it',
              style: chalk(18, weight: FontWeight.w700, color: Palette.teal)),
          if (showOriginal) line('You said', c.original, soft),
          if (mistake)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(c.corrected, style: chalk(20, color: Colors.white)),
            ),
          if (c.professionalAlternative != null)
            line('More professional', c.professionalAlternative!, Colors.white),
          if (c.naturalAlternative != null &&
              c.naturalAlternative != c.corrected)
            line('More natural', c.naturalAlternative!, Colors.white),
          if (c.advancedAlternative != null)
            line('Advanced', c.advancedAlternative!, Palette.lilac),
          if (c.explanation.isNotEmpty)
            line('Quick explanation', c.explanation, Colors.white70),
          if (mistake) line('Type', c.category, soft),
        ],
      ),
    );
  }
}

/// What a reply in another language means.
class EnglishMeaning extends StatelessWidget {
  final String text;
  final bool centered;
  const EnglishMeaning(this.text, {super.key, this.centered = false});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment:
              centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            Text('In English', style: chalk(16, color: Colors.white54)),
            const SizedBox(height: 2),
            Text(text,
                textAlign: centered ? TextAlign.center : TextAlign.start,
                style: chalk(20, color: Colors.white70)),
          ],
        ),
      );
}

/// A word Lyra taught.
class VocabCard extends StatelessWidget {
  final VocabNote note;
  const VocabCard(this.note, {super.key});

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: Palette.tileHigh,
          borderRadius: BorderRadius.circular(20),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                note.pronunciation.isEmpty
                    ? note.term
                    : '${note.term}  (${note.pronunciation})',
                style:
                    chalk(20, weight: FontWeight.w700, color: Palette.lilac)),
            for (final t in [
              note.meaning,
              if (note.example.isNotEmpty) '“${note.example}”',
              [note.tone, note.usage].where((s) => s.isNotEmpty).join(' · '),
            ])
              if (t.isNotEmpty)
                Text(t, style: chalk(17, color: Colors.white70)),
          ],
        ),
      );
}

/// A small pill button. The main action and a selected one are white.
class ChalkChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final Color color;
  final bool selected;
  const ChalkChip(this.label,
      {super.key,
      required this.onTap,
      this.color = Palette.lilac,
      this.selected = false});

  @override
  Widget build(BuildContext context) {
    final bright = selected || color == Palette.teal;
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
          decoration: BoxDecoration(
            color: bright ? Colors.white : Palette.tileHigh,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Text(label,
              style: chalk(18,
                  weight: FontWeight.w500,
                  color: bright
                      ? Colors.black
                      : color == Palette.lilac
                          ? Colors.white
                          : color)),
        ),
      ),
    );
  }
}
