import 'dart:convert';
import 'dart:io';

import 'package:characters/characters.dart';
import 'package:path_provider/path_provider.dart';

import 'languages.dart';
import 'safe_file.dart';

/// When Lyra shows corrections.
enum CorrectionMode {
  always('Always'),
  important('Important mistakes only'),
  after('After the conversation'),
  off('Off');

  const CorrectionMode(this.label);
  final String label;
}

/// How Lyra talks and teaches. Not secret, so it is a plain file next to the
/// learner profile; API keys stay in secure storage.
class TutorPrefs {
  final LanguagePrefs languages;
  final CorrectionMode corrections;

  /// Read corrections aloud as well as showing them.
  final bool speakCorrections;

  /// Lyra greets the learner instead of waiting for them.
  final bool lyraStarts;

  /// Send the short learning summary (level, goals, top mistakes, words due)
  /// with each request. Saved conversations are sent only when the
  /// learner continues one.
  final bool shareLearning;
  final String tone; // casual|balanced|professional

  /// Silence after the last word before Lyra answers, in milliseconds.
  final int waitMs;

  /// Prefer the provider that answers soonest over the cheapest one.
  final bool fastest;

  /// Show how long each part of a reply took.
  final bool showTiming;
  final bool setupSeen;

  /// Name on the call screen, so a call can look like any other call.
  final String contactName;

  /// Show the conversation and corrections during a call.
  final bool showNotes;

  const TutorPrefs({
    this.languages = const LanguagePrefs(),
    this.corrections = CorrectionMode.always,
    this.speakCorrections = true,
    this.lyraStarts = true,
    this.shareLearning = true,
    this.tone = 'balanced',
    this.setupSeen = false,
    this.waitMs = 1500,
    this.fastest = true,
    this.showTiming = false,
    this.contactName = defaultContact,
    this.showNotes = false,
  });

  static const defaultContact = 'Lyra';

  static String contactFrom(Object? v) {
    final s = v is String ? v.trim() : '';
    return s.isEmpty ? defaultContact : s.characters.take(24).toString();
  }

  static const waits = {
    1000: 'Quick (1 second)',
    1500: 'Normal (1.5 seconds)',
    2500: 'Relaxed (2.5 seconds)',
    4000: 'Time to think (4 seconds)',
  };

  static const tones = ['casual', 'balanced', 'professional'];

  TutorPrefs copyWith({
    LanguagePrefs? languages,
    CorrectionMode? corrections,
    bool? speakCorrections,
    bool? lyraStarts,
    bool? shareLearning,
    String? tone,
    bool? setupSeen,
    int? waitMs,
    bool? fastest,
    bool? showTiming,
    String? contactName,
    bool? showNotes,
  }) =>
      TutorPrefs(
        languages: languages ?? this.languages,
        corrections: corrections ?? this.corrections,
        speakCorrections: speakCorrections ?? this.speakCorrections,
        lyraStarts: lyraStarts ?? this.lyraStarts,
        shareLearning: shareLearning ?? this.shareLearning,
        tone: tone ?? this.tone,
        setupSeen: setupSeen ?? this.setupSeen,
        waitMs: waitMs ?? this.waitMs,
        fastest: fastest ?? this.fastest,
        showTiming: showTiming ?? this.showTiming,
        contactName: contactName ?? this.contactName,
        showNotes: showNotes ?? this.showNotes,
      );

  Map<String, dynamic> toJson() => {
        'version': 1,
        'languages': languages.toJson(),
        'corrections': corrections.name,
        'speakCorrections': speakCorrections,
        'lyraStarts': lyraStarts,
        'shareLearning': shareLearning,
        'tone': tone,
        'setupSeen': setupSeen,
        'waitMs': waitMs,
        'fastest': fastest,
        'showTiming': showTiming,
        'contactName': contactName,
        'showNotes': showNotes,
      };

  factory TutorPrefs.fromJson(Map j) => TutorPrefs(
        languages: LanguagePrefs.fromJson(j['languages']),
        corrections: CorrectionMode.values.firstWhere(
            (m) => m.name == j['corrections'],
            orElse: () => CorrectionMode.always),
        speakCorrections: j['speakCorrections'] != false,
        lyraStarts: j['lyraStarts'] != false,
        shareLearning: j['shareLearning'] != false,
        tone: tones.contains(j['tone']) ? j['tone'] as String : 'balanced',
        setupSeen: j['setupSeen'] == true,
        waitMs: waits.containsKey(j['waitMs']) ? j['waitMs'] as int : 1500,
        fastest: j['fastest'] != false,
        showTiming: j['showTiming'] == true,
        contactName: contactFrom(j['contactName']),
        showNotes: j['showNotes'] == true,
      );
}

class TutorPrefsStore {
  final Directory? _root;
  TutorPrefsStore({Directory? root}) : _root = root;

  Future<String> get _path async {
    final dir = Directory(_root?.path ??
        '${(await getApplicationDocumentsDirectory()).path}/lyra_learning');
    await dir.create(recursive: true);
    return '${dir.path}/preferences.json';
  }

  /// Installs from before this file existed get the defaults, which match how
  /// Lyra behaved then: English throughout, corrections always on and spoken.
  Future<TutorPrefs> load() async {
    try {
      return await readJsonFile(
              await _path, (j) => TutorPrefs.fromJson(j as Map)) ??
          const TutorPrefs();
    } catch (_) {
      return const TutorPrefs();
    }
  }

  Future<void> save(TutorPrefs p) async =>
      writeFileAtomically(await _path, jsonEncode(p.toJson()));
}
