import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../widgets/chalk_text.dart';
import '../services/call_engine.dart';
import '../services/call_recorder.dart';
import '../services/chat_history_store.dart';
import '../services/chat_settings.dart';
import '../services/grammar_correction.dart';
import '../services/learning_profile.dart';
import '../services/lesson.dart';
import '../services/lyra_error.dart';
import '../services/network_status_service.dart';
import '../services/practice_library.dart';
import '../services/settings_store.dart';
import '../services/tutor_prefs.dart';
import '../services/tutor_reply.dart';
import '../services/vocabulary_store.dart';
import '../theme.dart';
import '../widgets/correction_card.dart';
import 'chat_history_screen.dart';
import 'learning_screen.dart';
import 'settings_screen.dart';
import 'welcome_screen.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key, this.engine, this.chatStore, this.prefsStore});

  /// Overrides for tests; production uses the real engine and storage.
  final CallEngine? engine;
  final ChatHistoryStore? chatStore;
  final TutorPrefsStore? prefsStore;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final LessonStore _lessons = LessonStore();
  late final TutorPrefsStore _prefsStore =
      widget.prefsStore ?? TutorPrefsStore();
  late final CallEngine _engine =
      widget.engine ?? CallEngine(lessons: _lessons);
  late final SettingsStore _store = SettingsStore();
  late final ChatHistoryStore _chats = widget.chatStore ?? ChatHistoryStore();
  late final CallRecorder _recorder =
      CallRecorder(_chats, onNewMessages: _learnFrom);

  /// The saved chat being continued. Its own settings apply until it ends.
  ChatConversation? _chat;

  /// Messages of the call that are not in the engine's history any more, and
  /// how many old ones are: the review at the end shows this call only.
  final List<Map<String, String>> _fullParts = [];
  int _oldMessages = 0;
  final NetworkStatusService _net = NetworkStatusService();

  NetStatus _netStatus = NetStatus.notConfigured;
  bool _probing = false;

  /// Loaded once, reused by the start button: a secure-storage read in the tap
  /// handler is an await before the call can even begin.
  ApiConfig? _config;

  Timer? _autosaveDebounce;

  /// Languages, corrections and learning summary. The start button waits for
  /// the first load, so a call never begins in the wrong language.
  late Future<void> _tutorReady = _loadTutor();

  /// Profile updates run one after another; each one reads, changes and saves.
  Future<void> _learning = Future.value();

  /// Name of the practice picked in the learning hub, saved with the chat.
  String _activity = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine.onConversationEnded = _onConversationEnded;
    _engine.onLessonCompleted = _onLessonCompleted;
    _engine.onChatFull = (messages) {
      _recorder.rollOver(messages);
      _fullParts.addAll(messages.skip(_oldMessages));
      _oldMessages = 0;
    };
    _recorder.meta = () => {
          ...chatMeta(_engine.prefs),
          if (_engine.recap.isNotEmpty) 'recap': _engine.recap,
          if (_engine.sessionPrompt.isNotEmpty)
            'practice': _engine.sessionPrompt,
          if (_engine.lesson != null) 'lesson': _engine.lesson!.topic,
          if (_engine.sessionPrompt.isNotEmpty && _activity.isNotEmpty)
            'activity': _activity,
        };
    // The engine is a Listenable, but the screen does NOT setState on it.
    // Each engine-dependent block below wraps itself in a ListenableBuilder, so
    // a streaming transcript only rebuilds the transcript block instead of the
    // whole screen several times a second.
    _loadConfig();
  }

  Future<void> _loadTutor() async {
    final saved = await _prefsStore.load();
    final chat = _chat;
    final prefs = chat == null ? saved : withChatSettings(saved, chat.meta);
    final profile = await LearnerProfileStore().load();
    final words = await VocabularyStore().load();
    if (!mounted) return;
    _engine
      ..prefs = prefs
      ..profile = profile
      ..savedWords = words
      ..dueWords = [
        for (final w in dueEntries(words, _today()))
          if (w.language == prefs.languages.target) w.display
      ].take(3).toList();
  }

  static String _today() => DateTime.now().toIso8601String().substring(0, 10);

  void _onConversationEnded(List<Map<String, String>> messages) {
    _recorder.finish(messages);
    final review = _engine.prefs.corrections == CorrectionMode.after;
    final found = [..._fullParts, ...messages.skip(_oldMessages)]
        .map(correctionOf)
        .whereType<Correction>()
        .toList();
    _fullParts.clear();
    _oldMessages = 0;
    if (_chat != null) {
      _chat = null; // the next call uses the ordinary settings again
      _tutorReady = _loadTutor();
    }
    if (!review) return;
    if (found.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Only at the end of a call, not on top of a new one.
      if (mounted && _engine.state == CallState.idle) _showReview(found);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  void _showReview(List<Correction> corrections) => showModalBottomSheet<void>(
        context: context,
        backgroundColor: Palette.tile,
        isScrollControlled: true,
        builder: (_) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .8),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.all(20),
              children: [
                Text('Corrections from this call',
                    style: chalk(28, weight: FontWeight.w700)),
                const SizedBox(height: 10),
                for (final c in corrections)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: CorrectionCard(c,
                        language: _engine.prefs.languages.target,
                        showOriginal: true),
                  ),
              ],
            ),
          ),
        ),
      );

  void _onLessonCompleted(LessonState lesson) =>
      _updateProfile((p) => LearningPlanner.recordLesson(
          p, '${LearningPlanner.topicPrefix}${topicKey(lesson.topic)}', true));

  Future<void> _updateProfile(LearnerProfile Function(LearnerProfile) change) =>
      _learning = _learning.then((_) async {
        try {
          final store = LearnerProfileStore();
          final next = change(await store.load());
          await store.save(next);
          if (mounted) _engine.profile = next;
        } catch (_) {}
      });

  /// Post-frame: the first frame must not wait on secure storage or a probe.
  void _loadConfig() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadConfigAsync());
  }

  /// One secure-storage pass for both the active profile and the fallback
  /// list — the old path read the same key twice through two stores.
  Future<void> _loadConfigAsync() async {
    final List<ApiConfig> all;
    final int active;
    try {
      all = await _store.loadAll();
      active = await _store.loadActiveIndex();
    } catch (_) {
      return; // the start button reads again and reports a lasting failure
    }
    if (!mounted) return;
    final c = all.isEmpty
        ? const ApiConfig(apiKey: '')
        : all[active.clamp(0, all.length - 1)];
    _config = c;
    await _engine.loadConfig(c, configs: all);
    await _tutorReady;
    if (!mounted) return;
    _refreshStatus(c);
    if (all.isEmpty && !_engine.prefs.setupSeen) await _openWelcome();
  }

  Future<void> _openWelcome() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
          builder: (_) => WelcomeScreen(settings: _store, prefs: _prefsStore)),
    );
    if (!mounted) return;
    await (_tutorReady = _loadTutor());
    // Marked in memory too: if saving failed, do not ask in a loop.
    _engine.prefs = _engine.prefs.copyWith(setupSeen: true);
    if (mounted) await _loadConfigAsync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _autosaveDebounce?.cancel();
    _engine.dispose();
    _net.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    // Persist the conversation instead of losing it to a kill/lock.
    if (s == AppLifecycleState.paused) {
      // Android may freeze or kill the app right after this: no debounce.
      _autosaveDebounce?.cancel();
      _autosaveDebounce = null;
      _autosave();
      _engine.suspend();
    } else if (s == AppLifecycleState.inactive) {
      _scheduleAutosave();
    } else if (s == AppLifecycleState.resumed) {
      _engine.resumeAfterSuspend();
    }
  }

  void _autosave() {
    if (_engine.history.isNotEmpty) _recorder.save(_engine.history);
  }

  /// `inactive` fires for the notification shade, dialogs and screen-off, so
  /// the same pause can arrive several times. Collapse them into one write that
  /// runs after the current frame, never inline in a gesture.
  void _scheduleAutosave() {
    _autosaveDebounce?.cancel();
    _autosaveDebounce = Timer(const Duration(milliseconds: 400), () {
      _autosaveDebounce = null;
      _autosave();
    });
  }

  /// Folds newly saved messages into durable learning state (profile, error
  /// patterns, vocab candidates, streak). Best-effort: learning must never
  /// break history saving.
  Future<void> _learnFrom(List<Map<String, String>> msgs) async {
    final prefs = _engine.prefs;
    final pending = <VocabEntry>[];
    await _updateProfile((p) => observeConversation(p, msgs,
        today: _today(),
        onVocab: pending.add,
        language: prefs.languages.target,
        keepFacts: prefs.shareLearning,
        // Mistakes say something about the level only if they were all
        // tracked, in the language being learned.
        judgeLevel: prefs.languages.speechCode == prefs.languages.target &&
            (prefs.corrections == CorrectionMode.always ||
                prefs.corrections == CorrectionMode.after)));
    final vocab = VocabularyStore();
    for (final e in pending) {
      try {
        await vocab.add(e);
      } catch (_) {}
    }
  }

  /// Learning hub: one entry point for missions, review, roleplay, stories
  /// and progress. A picked practice returns a session prompt that starts
  /// the next voice call in that mode, reusing the existing call flow.
  Future<void> _openLearning({bool offlineFirst = false}) async {
    final res = await Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, animation, __) => FadeTransition(
          opacity: animation,
          child: LearningScreen(offlineFirst: offlineFirst),
        ),
      ),
    );
    if (!mounted) return;
    await (_tutorReady = _loadTutor()); // words or data may have changed
    if (!mounted || res is! Map) return;
    final prompt = '${res['prompt'] ?? ''}'.trim();
    final topic = '${res['lessonTopic'] ?? ''}'.trim();
    if (prompt.isNotEmpty || topic.isNotEmpty) {
      if (_engine.state == CallState.idle) await _leaveChat();
      if (topic.isNotEmpty) {
        _engine.lesson = await _lessons.open(topic);
      } else {
        _activity = '${res['title'] ?? ''}';
        _engine.sessionPrompt = prompt;
      }
      if (!mounted) return;
      if (_engine.state == CallState.idle) {
        await _toggleCall();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Practice ready: ${res['title'] ?? 'session'}. It starts on your next turn.',
              style: chalk(18)),
        ));
      }
    }
  }

  Future<void> _refreshStatus([ApiConfig? cfg]) async {
    final c = cfg ?? _config ?? _engine.config;
    if (c == null || !c.isConfigured) {
      if (mounted) setState(() => _netStatus = NetStatus.notConfigured);
      return;
    }
    final status = await _net.probe(c);
    if (!mounted) return;
    setState(() {
      _netStatus = status;
      _probing = false;
    });
  }

  /// Fire-and-forget variant for the start button: the probe only paints a
  /// label, so it must never sit between the tap and the call starting. The
  /// service collapses it with any probe already running.
  void _refreshStatusInBackground(ApiConfig c) {
    if (!c.isConfigured) return;
    setState(() => _probing = true);
    _net.probe(c).then((status) {
      if (!mounted) return;
      setState(() {
        _netStatus = status;
        _probing = false;
      });
    });
  }

  /// Ends a continued chat whose call stopped with a problem, before
  /// something new begins.
  Future<void> _leaveChat() async {
    if (_chat == null) return;
    await _engine.endCall();
    _chat = null;
    await (_tutorReady = _loadTutor());
  }

  /// Talks on in a saved chat, with the settings it had.
  Future<void> _continueChat(ChatConversation picked) async {
    _scaffoldKey.currentState?.closeDrawer();
    if (_engine.state != CallState.idle || _engine.history.isNotEmpty) {
      await _engine.endCall();
    }
    await _recorder.settled; // it may be the chat that was just open
    final chat = await _chats.find(picked.id);
    if (!mounted) return;
    if (chat == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('This chat could not be opened.', style: chalk(18))));
      return;
    }
    _chat = chat;
    _activity = chat.meta['activity'] ?? '';
    _tutorReady = _loadTutor();
    await _toggleCall(chat: chat);
  }

  Future<void> _openChat(ChatConversation chat) async {
    final topic = chat.meta['lesson'];
    LessonState? lesson;
    if (topic != null) {
      // A finished lesson stays finished; the chat goes on as conversation.
      lesson = (await _lessons.loadAll())
          .where((l) => !l.isDone && topicKey(l.topic) == topicKey(topic))
          .firstOrNull;
    }
    if (!mounted) return;
    final full = chat.messages.length >= _engine.chatLimit;
    _fullParts.clear();
    _oldMessages = full ? 0 : chat.messages.length;
    full
        ? _recorder.startAfter(chat.id)
        : _recorder.resume(chat.id, chat.messages.length);
    await _engine.continueChat(
        messages: full ? const [] : chat.messages,
        earlier: full ? chat.messages : const [],
        recap: chat.meta['recap'] ?? '',
        practice: chat.meta['practice'] ?? '',
        lesson: lesson);
  }

  Future<void> _toggleCall(
      {bool resume = false, ChatConversation? chat}) async {
    if (_engine.state == CallState.idle) {
      if (!resume && chat == null) await _leaveChat();
      try {
        _engine.config = _config ??= await _store.load();
      } catch (_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              'Saved settings could not be read. Try again, or restart the app.',
              style: chalk(18)),
        ));
        return;
      }
      await _tutorReady;
      if (!mounted) return;
      _refreshStatusInBackground(_engine.config!);
      await (chat == null ? _engine.start(resume: resume) : _openChat(chat));
      if (!mounted) return;
      // A voice warning during the call is not a failed start.
      if (_engine.error != null && _engine.state == CallState.idle) {
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: Palette.tile,
            title: Text("Can't start the call",
                style: chalk(24, weight: FontWeight.w700, color: Colors.white)),
            content:
                Text(_engine.error!, style: chalk(18, color: Colors.white70)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: Text('OK', style: chalk(18, color: Palette.lilac)),
              ),
            ],
          ),
        );
      }
    } else {
      await _engine.endCall(); // saves through onConversationEnded
    }
  }

  /// Retry = re-probe, then reopen the call, keeping the conversation so far.
  Future<void> _retry() async {
    _engine.clearMessages();
    await _refreshStatus();
    // Still in a call (e.g. a voice warning): retrying must not hang it up.
    if (!mounted || _engine.state != CallState.idle) return;
    if (_netStatus == NetStatus.offline) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Internet connection unavailable. Check Wi-Fi or mobile data.',
            style: chalk(18)),
      ));
      return;
    }
    await _toggleCall(resume: true);
  }

  void _openSettings() {
    Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, animation, __) => FadeTransition(
          opacity: animation,
          child: SettingsScreen(store: _store),
        ),
      ),
    ).then((_) {
      if (!mounted) return;
      _tutorReady = _loadTutor();
      _loadConfigAsync();
    });
  }

  bool get _hasMessage =>
      _engine.userMessage?.isNotEmpty == true ||
      _engine.lyraMessage != null ||
      _engine.lastTurn != null ||
      _engine.notice != null ||
      _engine.error != null;

  String get _netLabel {
    if (_probing) return 'Checking connection…';
    switch (_netStatus) {
      case NetStatus.online:
        return 'Connected to OpenRouter';
      case NetStatus.providerDown:
        return 'OpenRouter is busy — try again shortly';
      case NetStatus.offline:
        return 'Internet connection unavailable';
      case NetStatus.notConfigured:
        return 'Add your OpenRouter API key in Settings';
    }
  }

  bool get _showsText => _engine.prefs.showNotes;

  void _toggleNotes() {
    _engine.prefs = _engine.prefs.copyWith(showNotes: !_showsText);
    setState(() {});
    _keepNotesChoice().ignore(); // only a convenience
  }

  /// The other settings in use may belong to one chat only.
  Future<void> _keepNotesChoice() async {
    final shown = _showsText;
    final saved = await _prefsStore.load();
    await _prefsStore.save(saved.copyWith(showNotes: shown));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: Drawer(
        width: MediaQuery.of(context).size.width * 0.82,
        backgroundColor: Palette.background,
        child: ChatHistoryScreen(store: _chats, onContinue: _continueChat),
      ),
      backgroundColor: Palette.background,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, box) => ListenableBuilder(
            listenable: _engine,
            // Only the parts below that depend on the words rebuild with them.
            builder: (_, __) => _engine.state == CallState.idle
                ? _home(box.maxHeight)
                : _inCall(box.maxHeight),
          ),
        ),
      ),
    );
  }

  /// Everything of a fixed size shrinks together on short screens or with a
  /// large system font, so the buttons always stay visible.
  static Widget _fit(double maxHeight, Widget child) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: FittedBox(fit: BoxFit.scaleDown, child: child),
      );

  Widget _home(double height) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                IconButton(
                    tooltip: 'Settings',
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings_outlined,
                        color: Colors.white70)),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: _hasMessage
                  ? _messageBox(everything: _showsText)
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(children: [
                        _Avatar(
                            name: _engine.prefs.contactName,
                            state: CallState.idle),
                        const SizedBox(height: 18),
                        Text(_engine.prefs.contactName,
                            style: chalk(42, weight: FontWeight.w500)),
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: _refreshStatus,
                          child: Text(_netLabel,
                              style: chalk(17,
                                  color: _netStatus == NetStatus.online
                                      ? Colors.white60
                                      : Palette.blush)),
                        ),
                      ]),
                    ),
            ),
          ),
          _fit(
            height * .5,
            SizedBox(
              width: 340,
              child: Column(children: [
                _Tile(
                  icon: Icons.school_outlined,
                  title: 'Learning',
                  detail: 'Lessons, roleplay, interviews, word review',
                  onTap: _openLearning,
                ),
                const SizedBox(height: 10),
                _Tile(
                  icon: Icons.history_rounded,
                  title: 'Past calls',
                  detail: 'Read them, or continue one',
                  onTap: () => _scaffoldKey.currentState?.openDrawer(),
                ),
                const SizedBox(height: 18),
                _CallPill(
                    icon: Icons.call_rounded,
                    label: 'Call',
                    background: Colors.white,
                    foreground: Colors.black,
                    onTap: _toggleCall),
                const SizedBox(height: 24),
              ]),
            ),
          ),
        ],
      );

  /// Looks like an ordinary phone call. What was said, and the corrections,
  /// stay behind the Notes button until the learner opens them.
  Widget _inCall(double height) {
    final state = _engine.state;
    final busy = state == CallState.speaking || state == CallState.thinking;
    final correction =
        CallEngine.visibleCorrection(_engine.lastTurn, _engine.prefs);
    final reading = _hasMessage &&
        (_showsText || _engine.error != null || _engine.notice != null);
    return Column(
      children: [
        const SizedBox(height: 20),
        _fit(
          height * .2,
          Column(children: [
            Text(_engine.prefs.contactName,
                style: chalk(42, weight: FontWeight.w500)),
            const SizedBox(height: 4),
            _TimerText(engine: _engine),
            const SizedBox(height: 4),
            Text(
                switch (state) {
                  CallState.connecting => 'Connecting',
                  CallState.listening => _engine.muted ? 'Muted' : 'Listening',
                  CallState.thinking => 'One moment',
                  _ => 'Speaking',
                },
                style: chalk(17, color: Colors.white54)),
            if (_engine.lesson != null && _showsText)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: Text(
                    'Lesson: ${_engine.lesson!.topic} · ${_engine.lesson!.progressLabel}',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: chalk(17, color: Colors.white70)),
              ),
          ]),
        ),
        Expanded(
          child: Center(
            child: reading
                ? _messageBox(everything: _showsText)
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: RepaintBoundary(
                          child: _Avatar(
                              name: _engine.prefs.contactName,
                              state:
                                  _engine.muted && state == CallState.listening
                                      ? CallState.connecting
                                      : state)),
                    ),
                  ),
          ),
        ),
        _fit(
          height * .52,
          SizedBox(
            width: 340,
            child: Column(children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _CallButton(
                    icon: _engine.muted
                        ? Icons.mic_off_rounded
                        : Icons.mic_none_rounded,
                    label: 'Mute',
                    on: _engine.muted,
                    onTap: state == CallState.connecting
                        ? null
                        : _engine.toggleMute),
                _CallButton(
                    icon: Icons.stop_rounded,
                    label: 'Interrupt',
                    // Dimmed when there is nothing to interrupt.
                    onTap: busy ? _engine.stopAndProcess : null),
                _CallButton(
                    icon: Icons.notes_rounded,
                    label: 'Notes',
                    on: _showsText,
                    dot: !_showsText && correction != null,
                    onTap: _toggleNotes),
              ]),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                _CallButton(
                    icon: Icons.replay_rounded,
                    label: 'Repeat',
                    onTap: _engine.canRepeat ? _engine.repeatLast : null),
                _CallButton(
                    icon: Icons.slow_motion_video_rounded,
                    label: 'Slower',
                    on: _engine.slowSpeech,
                    onTap: _engine.toggleSlow),
                _CallButton(
                    icon: Icons.school_outlined,
                    label: 'Learning',
                    onTap: _openLearning),
              ]),
              const SizedBox(height: 22),
              _CallPill(
                  icon: Icons.call_end_rounded,
                  label: 'End call',
                  background: Palette.red,
                  foreground: Colors.white,
                  onTap: _toggleCall),
              const SizedBox(height: 24),
            ]),
          ),
        ),
      ],
    );
  }

  static String _timingLine(List<TurnTiming> all) {
    String s(num ms) => (ms / 1000).toStringAsFixed(1);
    final t = all.last;
    final average = all.fold(0, (n, t) => n + t.totalMs) / all.length;
    return 'Wait ${s(t.waitMs)} + ${t.fromPhone ? 'phone' : 'AI'} ${s(t.aiMs)} '
        '+ voice ${s(t.voiceMs)} = ${s(t.totalMs)} s'
        '${all.length > 1 ? '\nAverage of ${all.length}: ${s(average)} s' : ''}';
  }

  /// Transcript, reply and corrections, or only a problem that needs attention
  /// when [everything] is false.
  Widget _messageBox({required bool everything}) {
    // While the learner thinks about an answer, the last reply and its
    // correction stay readable.
    final waiting = _engine.userMessage?.isNotEmpty != true;
    final said =
        _engine.lyraMessage ?? (waiting ? _engine.lastTurn?.text : null);
    final correction = said == null
        ? null
        : CallEngine.visibleCorrection(_engine.lastTurn, _engine.prefs);
    final offline = const {
      LyraErrorCode.noInternet,
      LyraErrorCode.openRouterTimeout,
      LyraErrorCode.openRouterUnavailable,
    }.contains(_engine.errorCode);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      padding: const EdgeInsets.all(20),
      constraints: const BoxConstraints(maxHeight: 400),
      decoration: BoxDecoration(
        color: Palette.tile,
        borderRadius: BorderRadius.circular(28),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_engine.error != null) ...[
              Icon(Icons.error_outline_rounded, color: Palette.blush, size: 24),
              const SizedBox(height: 8),
              Text(_engine.error!,
                  textAlign: TextAlign.center,
                  style: chalk(20, color: Palette.blush)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  ChalkChip('Retry', color: Palette.blush, onTap: _retry),
                  if (offline)
                    ChalkChip('Practise offline',
                        onTap: () => _openLearning(offlineFirst: true)),
                ],
              ),
              const SizedBox(height: 8),
            ],
            if (_engine.notice != null) ...[
              Text(_engine.notice!,
                  textAlign: TextAlign.center,
                  style: chalk(17, color: Palette.amber)),
              const SizedBox(height: 8),
            ],
            if (everything && _engine.userMessage?.isNotEmpty == true) ...[
              Text('You', style: chalk(17, color: Colors.white54)),
              const SizedBox(height: 4),
              Text(_engine.userMessage!,
                  textAlign: TextAlign.center,
                  style:
                      chalk(22, color: Colors.white.withValues(alpha: 0.95))),
              const SizedBox(height: 16),
            ],
            if (everything && said != null) ...[
              Text('Lyra', style: chalk(17, color: Colors.white54)),
              const SizedBox(height: 4),
              Text(said,
                  textAlign: TextAlign.center,
                  style:
                      chalk(22, color: Colors.white.withValues(alpha: 0.95))),
              if (_engine.lastTurn?.text == said &&
                  _engine.lastTurn!.english.isNotEmpty)
                EnglishMeaning(_engine.lastTurn!.english, centered: true),
              if (correction != null) ...[
                const SizedBox(height: 10),
                CorrectionCard(correction,
                    language: _engine.prefs.languages.target),
              ],
              for (final v in _engine.lastTurn?.vocab ?? const <VocabNote>[])
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: VocabCard(v)),
              if (_engine.prefs.showTiming && _engine.timings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_timingLine(_engine.timings),
                      textAlign: TextAlign.center,
                      style: chalk(16, color: Colors.white60)),
                ),
              if (_engine.canRepeat && _engine.state != CallState.idle) ...[
                const SizedBox(height: 12),
                ChalkChip('Say it more simply', onTap: _engine.explainSimply),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

// Timer
class _TimerText extends StatefulWidget {
  final CallEngine engine;
  const _TimerText({required this.engine});

  @override
  State<_TimerText> createState() => _TimerTextState();
}

class _TimerTextState extends State<_TimerText> {
  Timer? _timer;
  int _seconds = 0;

  @override
  void initState() {
    super.initState();
    _seconds = 0;
    _timer = Timer.periodic(
        const Duration(seconds: 1), (_) => setState(() => _seconds++));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String get _fmt =>
      '${(_seconds ~/ 60).toString().padLeft(2, '0')}:${(_seconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Text(_fmt,
        style: const TextStyle(
            fontSize: 17,
            color: Colors.white70,
            fontFeatures: [FontFeature.tabularFigures()]));
  }
}

/// The contact picture inside a ring of dots that shows who is talking.
class _Avatar extends StatefulWidget {
  final String name;
  final CallState state;
  const _Avatar({required this.name, required this.state});

  @override
  State<_Avatar> createState() => _AvatarState();
}

class _AvatarState extends State<_Avatar> with SingleTickerProviderStateMixin {
  late final AnimationController _turn = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1800));

  bool get _moves =>
      widget.state == CallState.thinking || widget.state == CallState.speaking;

  @override
  void initState() {
    super.initState();
    if (_moves) _turn.repeat();
  }

  @override
  void didUpdateWidget(_Avatar old) {
    super.didUpdateWidget(old);
    if (_moves == _turn.isAnimating) return;
    _moves ? _turn.repeat() : _turn.stop();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 190,
        child: CustomPaint(
          painter: _DotRing(widget.state, _turn),
          child: Center(
            child: Container(
              width: 136,
              height: 136,
              alignment: Alignment.center,
              decoration: const BoxDecoration(
                  shape: BoxShape.circle, color: Palette.tile),
              child: Text(widget.name.characters.first.toUpperCase(),
                  style: chalk(70, weight: FontWeight.w400)),
            ),
          ),
        ),
      );
}

class _DotRing extends CustomPainter {
  final CallState state;
  final Animation<double> turn;
  _DotRing(this.state, this.turn) : super(repaint: turn);

  static const _dots = 40;

  @override
  void paint(Canvas canvas, Size size) {
    final middle = size.center(Offset.zero);
    final radius = size.width / 2 - 6;
    for (var i = 0; i < _dots; i++) {
      final at = i / _dots;
      // How far behind the moving head this dot is, from 0 to 1.
      final behind = (turn.value - at) % 1.0;
      final light = switch (state) {
        CallState.listening => 1.0,
        CallState.thinking => max(.15, 1 - behind * 2),
        CallState.speaking =>
          .35 + .65 * (.5 + .5 * sin((at * 4 - turn.value * 2) * 2 * pi)),
        _ => .22,
      };
      final angle = at * 2 * pi - pi / 2;
      canvas.drawCircle(
          middle + Offset(cos(angle), sin(angle)) * radius,
          2.4,
          Paint()
            ..color = (state == CallState.speaking ? Palette.red : Colors.white)
                .withValues(alpha: light));
    }
  }

  @override
  bool shouldRepaint(_DotRing old) => old.state != state;
}

/// A round button as in a phone's call screen. White while switched on.
class _CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool on;

  /// A small red mark: there is something new behind this button.
  final bool dot;
  final VoidCallback? onTap;
  const _CallButton(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.on = false,
      this.dot = false});

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        enabled: onTap != null,
        toggled: on,
        label: dot ? '$label, new correction' : label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Opacity(
            opacity: onTap == null ? .35 : 1,
            child: SizedBox(
              width: 100,
              child: Column(children: [
                Badge(
                  isLabelVisible: dot,
                  smallSize: 12,
                  backgroundColor: Palette.red,
                  child: Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on ? Colors.white : Palette.tile),
                    child: Icon(icon,
                        size: 28, color: on ? Colors.black : Colors.white),
                  ),
                ),
                const SizedBox(height: 6),
                Text(label,
                    maxLines: 1, style: chalk(16, color: Colors.white70)),
              ]),
            ),
          ),
        ),
      );
}

/// The wide button that starts or ends a call.
class _CallPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color background, foreground;
  final VoidCallback onTap;
  const _CallPill(
      {required this.icon,
      required this.label,
      required this.background,
      required this.foreground,
      required this.onTap});

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 340,
        height: 68,
        child: FilledButton.icon(
          onPressed: onTap,
          style: FilledButton.styleFrom(
              backgroundColor: background,
              foregroundColor: foreground,
              shape: const StadiumBorder()),
          icon: Icon(icon, size: 26),
          label: Text(label,
              style: chalk(21, weight: FontWeight.w500, color: foreground)),
        ),
      );
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String title, detail;
  final VoidCallback onTap;
  const _Tile(
      {required this.icon,
      required this.title,
      required this.detail,
      required this.onTap});

  @override
  Widget build(BuildContext context) => Material(
        color: Palette.tile,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Row(children: [
              Icon(icon, size: 26, color: Colors.white),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: chalk(21, weight: FontWeight.w500)),
                    Text(detail, style: chalk(16, color: Colors.white60)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white38),
            ]),
          ),
        ),
      );
}
