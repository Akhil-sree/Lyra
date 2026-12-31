import 'package:flutter/material.dart';

import '../services/chat_history_store.dart';
import '../services/fluency_analytics.dart';
import '../services/grammar_correction.dart';
import '../services/languages.dart';
import '../services/learning_profile.dart';
import '../services/lesson.dart';
import '../services/practice_library.dart';
import '../services/pronunciation_practice.dart';
import '../services/tutor_prefs.dart';
import '../services/tutor_reply.dart';
import '../services/vocabulary_store.dart';
import '../theme.dart';
import '../widgets/chalk_text.dart';
import '../widgets/correction_card.dart';
import '../widgets/glass.dart';

/// Single learning hub reusing the chalk/glass design language.
///
/// Opened from the call screen's "Learn" link. Sections: Today's mission,
/// vocabulary review (graded, SRS), practice scenarios (roleplay, interview,
/// stories — each returns a session prompt that starts a voice call in that
/// mode), pronunciation drills (limited mode, honestly labelled), offline
/// lessons, progress, and privacy controls.
///
/// Returns `{'title': ..., 'prompt': ...}` via pop when the learner picks a
/// voice practice, `{'title': ..., 'lessonTopic': ...}` for a lesson, and null
/// when closed without a pick.
class LearningScreen extends StatefulWidget {
  const LearningScreen({super.key, this.offlineFirst = false, this.lessons});

  /// Puts what works without internet at the top.
  final bool offlineFirst;
  final LessonStore? lessons;

  @override
  State<LearningScreen> createState() => _LearningScreenState();
}

class _LearningScreenState extends State<LearningScreen> {
  final LearnerProfileStore _profiles = LearnerProfileStore();
  final VocabularyStore _vocab = VocabularyStore();
  final ChatHistoryStore _chats = ChatHistoryStore();

  late final LessonStore _lessonStore = widget.lessons ?? LessonStore();
  List<LessonState> _lessons = [];
  String _target = 'en';
  final _topicCtl = TextEditingController();
  int _mistakeIdx = 0;
  bool _showFix = false;

  LearnerProfile _profile = const LearnerProfile();
  List<VocabEntry> _words = [];
  List<ChatConversation> _convos = [];
  bool _loading = true;
  final _wordCtl = TextEditingController();
  final _roleCtl = TextEditingController();
  final _jdCtl = TextEditingController();
  int _reviewIdx = 0;
  bool _showMeaning = false;
  StoryState? _story;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await _profiles.load();
    final w = await _vocab.load();
    final lessons = await _lessonStore.loadAll();
    final prefs = await TutorPrefsStore().load();
    List<ChatConversation> c = [];
    try {
      c = await _chats.loadAll();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _profile = p;
      _words = w;
      _lessons = lessons;
      _target = prefs.languages.target;
      _convos = c;
      _mistakes = c
          .expand((x) => x.messages)
          .map(correctionOf)
          .whereType<Correction>()
          .where(changesWording)
          .take(20)
          .toList();
      _loading = false;
    });
  }

  @override
  void dispose() {
    _wordCtl.dispose();
    _topicCtl.dispose();
    _roleCtl.dispose();
    _jdCtl.dispose();
    super.dispose();
  }

  String get _today {
    final n = DateTime.now();
    return '${n.year.toString().padLeft(4, '0')}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
  }

  List<VocabEntry> get _due => dueEntries(_words, _today);

  void _pick(String title, String prompt) =>
      Navigator.pop(context, {'title': title, 'prompt': prompt});

  Future<void> _grade(VocabEntry e, int grade) async {
    final next = gradeEntry(e, grade, _today);
    await _vocab.update(next);
    final all = await _vocab.load();
    if (!mounted) return;
    setState(() {
      _words = all;
      _showMeaning = false;
      if (_reviewIdx >= dueEntries(all, _today).length) _reviewIdx = 0;
    });
  }

  Future<void> _addWord() async {
    final t = _wordCtl.text.trim();
    if (t.isEmpty) return;
    final existing = _words.map((e) => e.term).toSet();
    if (!isWorthSaving(t, existing)) {
      _note('Already saved or too short.');
      return;
    }
    final ok = await _vocab.add(VocabEntry(
        term: normalizeTerm(t),
        display: t,
        language: _target,
        context: 'Saved by learner'));
    _wordCtl.clear();
    if (ok) {
      final all = await _vocab.load();
      if (mounted) setState(() => _words = all);
      _note('Saved. Review it tomorrow.');
    } else {
      _note('Could not save (limit reached or duplicate).');
    }
  }

  Future<void> _removeWord(String term) async {
    await _vocab.remove(term);
    final all = await _vocab.load();
    if (mounted) setState(() => _words = all);
  }

  Future<void> _clearLearning() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Palette.tile,
        title: Text('Delete learning data?',
            style: chalk(24, weight: FontWeight.w700, color: Colors.white)),
        content: Text(
            'Removes your level, goals, mistakes, vocabulary, review schedule and lesson progress on this phone. Conversations and language settings stay.',
            style: chalk(18, color: Colors.white70)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('Cancel', style: chalk(18, color: Palette.lilac))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('Delete', style: chalk(18, color: Palette.blush))),
        ],
      ),
    );
    if (ok != true) return;
    await _vocab.clear();
    await _profiles.clear();
    await _lessonStore.clear();
    if (mounted) {
      setState(() {
        _profile = const LearnerProfile();
        _words = [];
        _lessons = [];
      });
      _note('Learning data deleted.');
    }
  }

  void _note(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(s, style: chalk(18))));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      body: GlassBackground(
        child: SafeArea(
          child: _loading
              ? const Center(
                  child: CircularProgressIndicator(
                      color: Palette.lilac, strokeWidth: 2))
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Row(children: [
                      GlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        onTap: () => Navigator.pop(context),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text('My learning',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.titleLarge),
                      ),
                      const SizedBox(width: 8),
                      Text(
                          'Lv ${cefrLabel(_profile.estimatedLevel)}${_profile.levelAssessed ? '' : '~'}',
                          style: chalk(20, color: Palette.teal)),
                    ]),
                    const SizedBox(height: 6),
                    Text(
                        'Level ${cefrLabel(_profile.estimatedLevel)}${_profile.levelAssessed ? '' : ' (estimate)'} · '
                        'Streak ${_profile.streakDays}d · ${_due.length} review(s) due',
                        style: textTheme.bodyMedium),
                    const SizedBox(height: 16),
                    if (widget.offlineFirst) ...[
                      Text('No internet? These still work:',
                          style: chalk(24, color: Palette.amber)),
                      const SizedBox(height: 10),
                      ..._offlineSections(textTheme),
                    ],
                    _section('Learn a topic', _lessonBox()),
                    _section('Today · ${_profile.dailyGoalMinutes} min',
                        _missionList()),
                    if (!widget.offlineFirst) ..._offlineSections(textTheme),
                    _section('Slang and useful words', _wordLab()),
                    _section('Save a word', _addWordRow()),
                    _section('Roleplay', _roleplayList()),
                    _section('Interview coach', _interviewBox()),
                    _section('Story mode', _storyBox()),
                    _section('Pronunciation', _pronunciationBox()),
                    _section('Progress', _progressBox()),
                    _section('Privacy', _privacyBox()),
                    const SizedBox(height: 8),
                    Text(
                        'Speech rate is measured from recognized text, not acoustic fluency. '
                        'Pronunciation drills are text-match estimates unless an acoustic provider is set. '
                        'IELTS practice gives estimates, never band scores. Raw audio is never stored.',
                        style: textTheme.bodySmall),
                  ],
                ),
        ),
      ),
    );
  }

  /// Sections that need no internet.
  List<Widget> _offlineSections(TextTheme textTheme) => [
        _section(
            'Review words',
            _due.isEmpty
                ? Text(
                    'Nothing due. Save a word below or keep talking: words Lyra teaches you are added after calls.',
                    style: textTheme.bodyMedium)
                : _reviewCard()),
        if (_mistakes.isNotEmpty) _section('Fix your mistakes', _mistakeCard()),
        _section('Offline lessons', _offlineList()),
      ];

  static const _topicIdeas = [
    'Machine learning',
    'Python',
    'English tenses',
    'Public speaking',
    'Fractions',
    'Photosynthesis',
    'Budgeting',
  ];

  void _startLesson(String topic) {
    final t = topic.trim();
    if (t.isEmpty) {
      _note('Type a topic first.');
      return;
    }
    Navigator.pop(context, {'title': 'Lesson: $t', 'lessonTopic': t});
  }

  Widget _lessonBox() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: TextField(
                controller: _topicCtl,
                maxLength: 80,
                textInputAction: TextInputAction.go,
                onSubmitted: _startLesson,
                style: Theme.of(context).textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: 'Any subject, e.g. machine learning',
                  counterText: '',
                  filled: true,
                  fillColor: Palette.tileHigh,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GlassIconButton(
                icon: Icons.play_arrow_rounded,
                onTap: () => _startLesson(_topicCtl.text)),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final t in _topicIdeas)
              ChalkChip(t, onTap: () => _startLesson(t)),
          ]),
          for (final l in _lessons.take(10)) _lessonRow(l),
        ],
      );

  Widget _lessonRow(LessonState l) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.topic, style: chalk(21, weight: FontWeight.w600)),
                Text(l.progressLabel, style: chalk(16, color: Colors.white70)),
                if (l.isDone &&
                    l.concepts.any((c) => c.status == ConceptStatus.review))
                  Text(
                      'Worth another look: ${l.concepts.where((c) => c.status == ConceptStatus.review).map((c) => c.title).join(', ')}',
                      style: chalk(16, color: Palette.amber)),
                const SizedBox(height: 4),
                LinearProgressIndicator(
                  value: l.concepts.isEmpty ? 0 : l.covered / l.concepts.length,
                  color: Palette.teal,
                  backgroundColor: Colors.white12,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          ChalkChip(l.isDone ? 'Again' : 'Resume',
              color: Palette.teal, onTap: () => _startLesson(l.topic)),
          IconButton(
            tooltip: 'Delete lesson',
            icon: const Icon(Icons.close_rounded,
                size: 18, color: Colors.white54),
            onPressed: () async {
              await _lessonStore.remove(l.id);
              final all = await _lessonStore.loadAll();
              if (mounted) setState(() => _lessons = all);
            },
          ),
        ]),
      );

  Widget _wordLab() => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final k in wordLabKinds)
          ChalkChip(k.title,
              onTap: () => _pick(k.title,
                  wordLabPrompt(k.title, languageOf(_target).name, _profile))),
      ]);

  /// The learner's own recent mistakes, newest first.
  List<Correction> _mistakes = [];

  Widget _mistakeCard() {
    final c = _mistakes[_mistakeIdx % _mistakes.length];
    void next() => setState(() {
          _mistakeIdx++;
          _showFix = false;
        });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Say this correctly:', style: chalk(18, color: Colors.white70)),
        Text(c.original, style: chalk(22)),
        const SizedBox(height: 10),
        if (_showFix) ...[
          CorrectionCard(c, language: _target),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            ChalkChip('I got it right', color: Palette.teal, onTap: () async {
              next();
              final p = LearningPlanner.recordLesson(await _profiles.load(),
                  '${LearningPlanner.fixPrefix}${c.category}', true);
              await _profiles.save(p);
              if (mounted) setState(() => _profile = p);
            }),
            ChalkChip('Not yet', color: Palette.blush, onTap: next),
          ]),
        ] else
          ChalkChip('Show answer',
              onTap: () => setState(() => _showFix = true)),
      ],
    );
  }

  Widget _section(String title, Widget child) => Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: GlassPanel(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style:
                      chalk(26, weight: FontWeight.w700, color: Colors.white)),
              const SizedBox(height: 10),
              child,
            ],
          ),
        ),
      );

  Widget _missionList() {
    final steps = dailyMission(profile: _profile, due: _due);
    return Column(
      children: [
        for (final s in steps)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${s.minutes}m ', style: chalk(18, color: Palette.teal)),
                Expanded(
                  child: Text('${s.title}: ${s.detail}',
                      style: chalk(19, color: Colors.white)),
                ),
              ],
            ),
          ),
        const SizedBox(height: 6),
        ChalkChip("Start today's practice",
            color: Palette.teal,
            onTap: () => _pick("Today's practice", missionPrompt(steps))),
      ],
    );
  }

  Widget _reviewCard() {
    final due = _due;
    final e = due[_reviewIdx.clamp(0, due.length - 1)];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(e.display,
            style: chalk(32, weight: FontWeight.w700, color: Colors.white)),
        if (_showMeaning) ...[
          const SizedBox(height: 4),
          if (e.pronunciation.isNotEmpty)
            Text('Sounds like: ${e.pronunciation}',
                style: chalk(18, color: Palette.lilac)),
          if (e.meaning.isNotEmpty)
            Text(e.meaning, style: chalk(20, color: Colors.white70)),
          if (e.example.isNotEmpty)
            Text('“${e.example}”',
                style: chalk(19, color: Colors.white.withValues(alpha: .6))),
          if (e.tone.isNotEmpty || e.usage.isNotEmpty)
            Text([e.tone, e.usage].where((s) => s.isNotEmpty).join(' · '),
                style: chalk(18, color: Colors.white70)),
          Text(drillPrompt(e, 'sentence'),
              style: chalk(19, color: Palette.lilac)),
        ] else ...[
          const SizedBox(height: 4),
          Text(drillPrompt(e, 'recall'),
              style: chalk(19, color: Colors.white70)),
        ],
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: GestureDetector(
              onTap: () => setState(() => _showMeaning = !_showMeaning),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: .25)),
                ),
                child: Center(
                    child: Text(_showMeaning ? 'Hide' : 'Show',
                        style: chalk(18, color: Colors.white))),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: () => _grade(e, 1),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Palette.blush.withValues(alpha: .15),
                  border:
                      Border.all(color: Palette.blush.withValues(alpha: .6)),
                ),
                child: Center(
                    child:
                        Text('Forgot', style: chalk(18, color: Palette.blush))),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: GestureDetector(
              onTap: () => _grade(e, 4),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  color: Palette.teal.withValues(alpha: .15),
                  border: Border.all(color: Palette.teal.withValues(alpha: .6)),
                ),
                child: Center(
                    child:
                        Text('Knew it', style: chalk(18, color: Palette.teal))),
              ),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Text('${due.length} due', style: chalk(16, color: Colors.white54)),
          const Spacer(),
          if (due.length > 1)
            GestureDetector(
              onTap: () => setState(() {
                _reviewIdx = (_reviewIdx + 1) % due.length;
                _showMeaning = false;
              }),
              child: Text('Skip →', style: chalk(18, color: Palette.lilac)),
            ),
        ]),
        if (_words.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final w in _words.take(8))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                Expanded(
                    child: Text(
                        '${w.display} · ${w.status} · ${w.nextReview ?? 'new'}',
                        style: chalk(17, color: Colors.white70))),
                GestureDetector(
                  onTap: () => _removeWord(w.term),
                  child: Icon(Icons.close_rounded,
                      size: 18, color: Colors.white.withValues(alpha: .4)),
                ),
              ]),
            ),
        ],
      ],
    );
  }

  Widget _addWordRow() => Row(children: [
        Expanded(
          child: TextField(
            controller: _wordCtl,
            style: Theme.of(context).textTheme.bodyLarge,
            decoration: InputDecoration(
              hintText: 'e.g. accommodate',
              hintStyle: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(fontSize: 12),
              filled: true,
              fillColor: Palette.tileHigh,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
        ),
        const SizedBox(width: 8),
        GlassIconButton(icon: Icons.add_rounded, onTap: _addWord),
      ]);

  Widget _roleplayList() => Column(
        children: [
          for (final s in roleplayScenarios)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => _pick(s.title,
                    '${scenarioPrompt(s, _profile, '')}\nStart the ${s.title} now with a short opening line.'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: .05),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: .12)),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.title,
                                style: chalk(21,
                                    weight: FontWeight.w600,
                                    color: Colors.white)),
                            Text('${s.objective} · ${s.difficulty}',
                                style: chalk(16,
                                    color: Colors.white.withValues(alpha: .5))),
                          ]),
                    ),
                    Icon(Icons.play_arrow_rounded,
                        color: Palette.teal.withValues(alpha: .8)),
                  ]),
                ),
              ),
            ),
        ],
      );

  Widget _interviewBox() => Column(children: [
        TextField(
          controller: _roleCtl,
          style: Theme.of(context).textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: 'Target role (e.g. Java developer)',
            hintStyle:
                Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
            filled: true,
            fillColor: Palette.tileHigh,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _jdCtl,
          maxLines: 3,
          maxLength: 2000,
          style: Theme.of(context).textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: 'Paste job description or topic (optional)',
            hintStyle:
                Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 12),
            filled: true,
            fillColor: Palette.tileHigh,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
        const SizedBox(height: 8),
        GestureDetector(
          onTap: () {
            final role = _roleCtl.text.trim();
            if (role.isEmpty) {
              _note('Enter a target role first.');
              return;
            }
            _pick(
                'Mock interview: $role',
                interviewPrompt(
                    role: role,
                    jobDescription: _jdCtl.text,
                    profile: _profile));
          },
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              color: Palette.teal.withValues(alpha: .15),
              border: Border.all(color: Palette.teal.withValues(alpha: .6)),
            ),
            child: Center(
                child: Text('Start mock interview',
                    style: chalk(20, color: Palette.teal))),
          ),
        ),
      ]);

  Widget _storyBox() {
    final st = _story;
    if (st == null) {
      return Column(
        children: [
          for (final s in stories)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => setState(
                    () => _story = StoryState(storyId: s.id, nodeId: s.start)),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: .05),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: .12)),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s.title,
                                style: chalk(21,
                                    weight: FontWeight.w600,
                                    color: Colors.white)),
                            Text(s.objective,
                                style: chalk(16,
                                    color: Colors.white.withValues(alpha: .5))),
                          ]),
                    ),
                    Icon(Icons.play_arrow_rounded,
                        color: Palette.lilac.withValues(alpha: .8)),
                  ]),
                ),
              ),
            ),
        ],
      );
    }
    final node = st.node;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(st.story.title,
            style: chalk(22, weight: FontWeight.w700, color: Colors.white)),
        const SizedBox(height: 4),
        Text(node.scene, style: chalk(20, color: Colors.white)),
        const SizedBox(height: 10),
        if (!st.isDone) ...[
          for (var i = 0; i < node.choices.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: GestureDetector(
                onTap: () => setState(() => _story = st.choose(i)),
                child: Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border:
                        Border.all(color: Palette.lilac.withValues(alpha: .5)),
                  ),
                  child: Text(node.choices[i],
                      style: chalk(19, color: Palette.lilac)),
                ),
              ),
            ),
          GestureDetector(
            onTap: () => _pick(
                'Story: ${st.story.title}',
                'Interactive story "${st.story.title}". Objective: ${st.story.objective}. '
                    'Current scene: ${node.scene} Continue the story by voice: describe what happens next in 1-2 sentences, then ask me what I say or do.'),
            child: Text('Continue by voice →',
                style: chalk(19, color: Palette.teal)),
          ),
        ] else ...[
          Text('Story complete. Summarise what you learned in two sentences.',
              style: chalk(19, color: Palette.teal)),
        ],
        const SizedBox(height: 6),
        GestureDetector(
          onTap: () => setState(() => _story = null),
          child: Text('← All stories', style: chalk(18, color: Colors.white54)),
        ),
      ],
    );
  }

  Widget _pronunciationBox() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(capabilityLabel(PronunciationMode.limited, false),
              style: chalk(17, color: Colors.white70)),
          const SizedBox(height: 8),
          for (final d in contrastDrills.take(4))
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: GestureDetector(
                onTap: () => _pick(
                    'Pronunciation: ${d.text}',
                    'Pronunciation drill on "${d.text}" (${d.hint ?? d.kind}). '
                        'Say it once clearly as the model, ask me to repeat it, then give one short tip.'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: .05),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: .12)),
                  ),
                  child: Row(children: [
                    Expanded(
                        child: Text('${d.text} · ${d.hint ?? d.kind}',
                            style: chalk(19, color: Colors.white))),
                    Icon(Icons.play_arrow_rounded,
                        color: Palette.teal.withValues(alpha: .8)),
                  ]),
                ),
              ),
            ),
        ],
      );

  Widget _offlineList() => Column(
        children: [
          for (final l in offlineBundle)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: GestureDetector(
                onTap: () => showDialog(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: Palette.tile,
                    title: Text(l.title,
                        style: chalk(24,
                            weight: FontWeight.w700, color: Colors.white)),
                    content: SingleChildScrollView(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l.body, style: chalk(19, color: Colors.white)),
                            const SizedBox(height: 8),
                            for (final d in l.drills)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text('• $d',
                                    style: chalk(18, color: Palette.lilac)),
                              ),
                          ]),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: Text('Close',
                            style: chalk(18, color: Palette.teal)),
                      ),
                    ],
                  ),
                ),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: .05),
                    border:
                        Border.all(color: Colors.white.withValues(alpha: .12)),
                  ),
                  child: Row(children: [
                    Expanded(
                        child: Text(l.title,
                            style: chalk(20, color: Colors.white))),
                    Icon(Icons.offline_bolt_rounded,
                        color: Colors.white.withValues(alpha: .5)),
                  ]),
                ),
              ),
            ),
        ],
      );

  Widget _progressBox() {
    var sessions = _convos.length;
    var userWords = 0, corrections = 0, utterances = 0;
    for (final c in _convos) {
      final s = statsForConversation(c.messages);
      userWords += s.userWords;
      corrections += s.corrections;
      utterances += s.utterances;
    }
    final mins = utterances * 6 ~/ 60; // estimate labelled below
    final e100 = userWords == 0 ? null : corrections / userWords * 100;
    final recall = recallRate(_words);
    final trend = answerLengthTrend(_profile.samples);
    final lessonsDone = _lessons.where((l) => l.isDone).length;
    final top = _profile.errorCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
            weeklySummary(
                sessions: sessions,
                speakingMinutes: mins,
                errorsPer100: e100,
                recall: recall,
                dueReviews: _due.length,
                streakDays: _profile.streakDays),
            style: chalk(19, color: Colors.white)),
        const SizedBox(height: 6),
        Text(
            'Next: ${suggestedNextStep(errors: e100, recall: recall, dueReviews: _due.length, topWeakness: top.isEmpty ? 'general grammar' : top.first.key)}',
            style: chalk(19, color: Palette.teal)),
        const SizedBox(height: 4),
        Text('Speaking minutes are estimated from turn counts.',
            style: chalk(15, color: Colors.white54)),
        const SizedBox(height: 6),
        Text(
            'Lessons: $lessonsDone completed, ${_lessons.length - lessonsDone} in progress. Words saved: ${_words.length}.',
            style: chalk(17, color: Colors.white70)),
        if (trend != null)
          Text(
              'Answer length: ${trend.before.toStringAsFixed(1)} words before, ${trend.now.toStringAsFixed(1)} now. Longer answers often mean speaking is getting easier.',
              style: chalk(17, color: Colors.white70)),
        if (_profile.errorCounts.isNotEmpty)
          Text('To revise: ${top.take(3).map((e) => e.key).join(', ')}',
              style: chalk(17, color: Colors.white70)),
        Text('Your level is an estimate from practice, not a certificate.',
            style: chalk(15, color: Colors.white54)),
        if (_convos.isNotEmpty && _profile.errorCounts.isNotEmpty)
          Text('Top pattern: ${top.first.key} ×${top.first.value}',
              style: chalk(16, color: Colors.white54)),
      ],
    );
  }

  Future<void> _forgetFacts() async {
    try {
      final p = (await _profiles.load()).copyWith(facts: const []);
      await _profiles.save(p);
      if (mounted) setState(() => _profile = p);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not save. Try again.')));
    }
  }

  Widget _privacyBox() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              'Audio is never stored: Fish temp files are deleted after playback and speech stays as text. Keys stay in secure storage and go only to their providers. Each request sends the current conversation and, if you allow it in Settings, a short learning summary. Older chats are sent only if you continue them.',
              style: chalk(17, color: Colors.white70)),
          if (_profile.facts.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Lyra remembers: ${_profile.facts.join('; ')}',
                style: chalk(17, color: Colors.white70)),
            const SizedBox(height: 6),
            ChalkChip('Forget these', onTap: _forgetFacts),
          ],
          const SizedBox(height: 8),
          GestureDetector(
            onTap: _clearLearning,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: Palette.blush.withValues(alpha: .12),
                border: Border.all(color: Palette.blush.withValues(alpha: .6)),
              ),
              child: Text('Delete learning data',
                  style: chalk(18, color: Palette.blush)),
            ),
          ),
        ],
      );
}
