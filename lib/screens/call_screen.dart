import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import '../widgets/chalk_text.dart';
import '../services/call_engine.dart';
import '../services/call_recorder.dart';
import '../services/chat_history_store.dart';
import '../services/learning_profile.dart';
import '../services/network_status_service.dart';
import '../services/practice_library.dart';
import '../services/settings_store.dart';
import '../services/vocabulary_store.dart';
import '../theme.dart';
import 'chat_history_screen.dart';
import 'learning_screen.dart';
import 'settings_screen.dart';

class CallScreen extends StatefulWidget {
  const CallScreen({super.key, this.engine, this.chatStore});

  /// Overrides for tests; production uses the real engine and storage.
  final CallEngine? engine;
  final ChatHistoryStore? chatStore;

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late final CallEngine _engine = widget.engine ?? CallEngine();
  late final SettingsStore _store = SettingsStore();
  late final CallRecorder _recorder = CallRecorder(
      widget.chatStore ?? ChatHistoryStore(),
      onNewMessages: _learnFrom);
  final NetworkStatusService _net = NetworkStatusService();

  NetStatus _netStatus = NetStatus.notConfigured;
  bool _probing = false;

  /// Loaded once, reused by the start button: a secure-storage read in the tap
  /// handler is an await before the call can even begin.
  ApiConfig? _config;

  Timer? _autosaveDebounce;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _engine.onConversationEnded = _recorder.finish;
    // The engine is a Listenable, but the screen does NOT setState on it.
    // Each engine-dependent block below wraps itself in a ListenableBuilder, so
    // a streaming transcript only rebuilds the transcript block instead of the
    // whole screen several times a second.
    _loadConfig();
  }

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
    if (!mounted) return;
    _refreshStatus(c);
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
    } else if (s == AppLifecycleState.inactive) {
      _scheduleAutosave();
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
    try {
      final profiles = LearnerProfileStore();
      final vocab = VocabularyStore();
      var p = await profiles.load();
      final n = DateTime.now();
      final today =
          '${n.year.toString().padLeft(4, '0')}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
      final pending = <VocabEntry>[];
      p = observeConversation(p, msgs, today: today, onVocab: pending.add);
      await profiles.save(p);
      for (final e in pending) {
        try {
          await vocab.add(e);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Learning hub: one entry point for missions, review, roleplay, stories
  /// and progress. A picked practice returns a session prompt that starts
  /// the next voice call in that mode, reusing the existing call flow.
  Future<void> _openLearning() async {
    final res = await Navigator.push(
      context,
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, animation, __) => FadeTransition(
          opacity: animation,
          child: const LearningScreen(),
        ),
      ),
    );
    if (!mounted) return;
    if (res is Map &&
        res['prompt'] is String &&
        (res['prompt'] as String).trim().isNotEmpty) {
      _engine.sessionPrompt = (res['prompt'] as String).trim();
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

  Future<void> _toggleCall({bool resume = false}) async {
    if (_engine.state == CallState.idle) {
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
      if (!mounted) return;
      _refreshStatusInBackground(_engine.config!);
      await _engine.start(resume: resume);
      if (!mounted) return;
      if (_engine.error != null) {
        showDialog(
          context: context,
          builder: (_) => AlertDialog(
            backgroundColor: const Color(0xFF1F1F1F),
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
      _loadConfigAsync();
    });
  }

  bool get _hasMessage =>
      _engine.userMessage?.isNotEmpty == true ||
      _engine.lyraMessage != null ||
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      drawer: Drawer(
        width: MediaQuery.of(context).size.width * 0.82,
        backgroundColor: const Color(0xFF1F1F1F),
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF1F1F1F), Color(0xFF0D0D0D)],
            ),
          ),
          child: const ChatHistoryScreen(),
        ),
      ),
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF1F1F1F), Color(0xFF0D0D0D)],
          ),
        ),
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) => Column(
              children: [
                // Settings
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: () => _scaffoldKey.currentState?.openDrawer(),
                        child: Icon(Icons.menu_rounded,
                            size: 20,
                            color: Colors.white.withValues(alpha: .4)),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: _openSettings,
                        child: Icon(Icons.settings_rounded,
                            size: 20,
                            color: Colors.white.withValues(alpha: .4)),
                      ),
                    ],
                  ),
                ),

                // Shrinks on short screens or large system fonts, so the
                // transcript and the call buttons always stay visible.
                ConstrainedBox(
                  constraints: BoxConstraints(
                      maxHeight: max(120, box.maxHeight - _reservedHeight)),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Duration. Own rebuild scope: the timer ticks itself once a
                        // second, and this row must not repaint for every transcript
                        // update.
                        ListenableBuilder(
                          listenable: _engine,
                          builder: (_, __) => _engine.state == CallState.idle
                              ? const SizedBox.shrink()
                              : _TimerText(engine: _engine),
                        ),

                        const SizedBox(height: 8),

                        // Name + underline never change. Isolated so the pulsing state
                        // text below cannot repaint them.
                        RepaintBoundary(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Transform.rotate(
                                angle: -0.026,
                                child: Text(
                                  'Lyra',
                                  style: chalk(
                                    88,
                                    weight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1,
                                  ),
                                ),
                              ),
                              Transform.rotate(
                                angle: -0.017,
                                child: CustomPaint(
                                  size: Size(260, 14),
                                  painter: _UnderlinePainter(),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 16),

                        // Ring + state text. This block animates (the state text pulses
                        // forever), so it is repaint-isolated from the transcript.
                        RepaintBoundary(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ListenableBuilder(
                                listenable: _engine,
                                builder: (_, __) =>
                                    _ChalkRing(state: _engine.state),
                              ),
                              const SizedBox(height: 16),
                              ListenableBuilder(
                                listenable: _engine,
                                builder: (_, __) => _StateText(
                                    state: _engine.state,
                                    interrupted: _engine.interrupted),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: GestureDetector(
                            onTap: _refreshStatus,
                            child: Text(_netLabel,
                                style: chalk(
                                  16,
                                  color: _netStatus == NetStatus.online
                                      ? Palette.teal.withValues(alpha: .7)
                                      : Palette.blush.withValues(alpha: .8),
                                )),
                          ),
                        ),
                        // Learning hub entry. Same chalk-link pattern as the status
                        // label above: no new tab, no dashboard card, just a doorway
                        // into missions, review, roleplay and progress.
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: GestureDetector(
                            onTap: _openLearning,
                            child: Text('Learn · Practice · Review',
                                style: chalk(
                                  20,
                                  color: Palette.lilac.withValues(alpha: .85),
                                )),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Message overlay - fixed size box, scrollable, NOT full screen.
                // The only block a streaming transcript is allowed to rebuild.
                Expanded(
                  child: ListenableBuilder(
                    listenable: _engine,
                    builder: (_, __) {
                      if (!_hasMessage) return const SizedBox.shrink();
                      return Center(child: _messageBox());
                    },
                  ),
                ),

                // Buttons - always at bottom, never blocked. Their enabled state and
                // labels depend on the call state, so this row rebuilds on state
                // changes only, never on a transcript update.
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 32),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: ListenableBuilder(
                        listenable: _engine,
                        builder: (_, __) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Column(
                              children: [
                                GestureDetector(
                                  onTap: _engine.state != CallState.idle
                                      ? _toggleCall
                                      : null,
                                  child: _ChalkCircleButton(
                                    size: 100,
                                    enabled: _engine.state != CallState.idle,
                                    child: Transform.rotate(
                                      angle: pi / 4.5,
                                      child: Icon(Icons.phone_rounded,
                                          color: Colors.white, size: 36),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Transform.rotate(
                                  angle: -0.026,
                                  child: Text('end call',
                                      style: chalk(
                                        30,
                                        weight: FontWeight.w500,
                                        color:
                                            Colors.white.withValues(alpha: 0.8),
                                      )),
                                ),
                              ],
                            ),
                            const SizedBox(width: 90),
                            Column(
                              children: [
                                GestureDetector(
                                  onTap: _engine.state == CallState.idle
                                      ? _toggleCall
                                      : (_engine.state == CallState.speaking ||
                                              _engine.state ==
                                                  CallState.thinking)
                                          ? _engine.stopAndProcess
                                          : null,
                                  child: _ChalkCircleButton(
                                    size: 100,
                                    // Dimmed when there is nothing to interrupt.
                                    enabled: _engine.state !=
                                            CallState.connecting &&
                                        _engine.state != CallState.listening,
                                    child: Icon(
                                        _engine.state == CallState.idle
                                            ? Icons.play_arrow_rounded
                                            : Icons.stop_rounded,
                                        color: Colors.white,
                                        size: 40),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Transform.rotate(
                                  angle: -0.026,
                                  child: Text(
                                      _engine.state == CallState.idle
                                          ? 'start call'
                                          : 'interrupt',
                                      style: chalk(
                                        30,
                                        weight: FontWeight.w500,
                                        color:
                                            Colors.white.withValues(alpha: 0.8),
                                      )),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Height kept free for the top bar, the call buttons and a few transcript
  /// lines.
  static const _reservedHeight = 310.0;

  /// Transcript / reply / error card. Kept out of `build` so it is rebuilt in
  /// its own scope instead of dragging the whole screen with it.
  Widget _messageBox() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
      padding: const EdgeInsets.all(20),
      constraints: const BoxConstraints(maxHeight: 280),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.1),
          width: 1,
        ),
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
              GestureDetector(
                onTap: _retry,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                  decoration: BoxDecoration(
                    color: Palette.blush.withValues(alpha: .15),
                    borderRadius: BorderRadius.circular(16),
                    border:
                        Border.all(color: Palette.blush.withValues(alpha: .6)),
                  ),
                  child: Text('Retry', style: chalk(18, color: Palette.blush)),
                ),
              ),
            ],
            if (_engine.userMessage?.isNotEmpty == true) ...[
              Text('You',
                  style:
                      chalk(24, weight: FontWeight.w700, color: Palette.teal)),
              const SizedBox(height: 4),
              Text(_engine.userMessage!,
                  textAlign: TextAlign.center,
                  style:
                      chalk(22, color: Colors.white.withValues(alpha: 0.95))),
              const SizedBox(height: 16),
            ],
            if (_engine.lyraMessage != null) ...[
              Text('Lyra',
                  style:
                      chalk(24, weight: FontWeight.w700, color: Palette.lilac)),
              const SizedBox(height: 4),
              Text(_engine.lyraMessage!,
                  textAlign: TextAlign.center,
                  style:
                      chalk(22, color: Colors.white.withValues(alpha: 0.95))),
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
    return Transform.rotate(
      angle: -0.017,
      child: Text(_fmt,
          style: chalk(
            42,
            weight: FontWeight.w500,
            color: Colors.white.withValues(alpha: 0.9),
            letterSpacing: 4,
          )),
    );
  }
}

// 2D chalk ring
class _ChalkRing extends StatelessWidget {
  final CallState state;
  const _ChalkRing({required this.state});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 130,
      height: 130,
      child: CustomPaint(
        painter: _ChalkRingPainter(active: state != CallState.idle),
        child: Center(
          child: Icon(Icons.phone_rounded, color: Colors.white, size: 40),
        ),
      ),
    );
  }
}

class _ChalkRingPainter extends CustomPainter {
  final bool active;
  _ChalkRingPainter({required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = size.width / 2 - 8;

    final outlinePaint = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.85 : 0.4)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final circlePath = Path();
    for (int i = 0; i <= 80; i++) {
      final angle = (i / 80) * 2 * pi;
      final wobble = (Random(i + 42).nextDouble() - 0.5) * 2.5;
      final px = cx + (r + wobble) * cos(angle);
      final py = cy + (r + wobble) * sin(angle);
      i == 0 ? circlePath.moveTo(px, py) : circlePath.lineTo(px, py);
    }
    circlePath.close();
    canvas.drawPath(circlePath, outlinePaint);

    final innerR = r - 16;
    if (innerR > 10) {
      final innerPaint = Paint()
        ..color = Colors.white.withValues(alpha: active ? 0.35 : 0.15)
        ..strokeWidth = 1.0
        ..style = PaintingStyle.stroke;

      final innerPath = Path();
      for (int i = 0; i <= 80; i++) {
        final angle = (i / 80) * 2 * pi;
        final wobble = (Random(i + 99).nextDouble() - 0.5) * 2.0;
        final px = cx + (innerR + wobble) * cos(angle);
        final py = cy + (innerR + wobble) * sin(angle);
        i == 0 ? innerPath.moveTo(px, py) : innerPath.lineTo(px, py);
      }
      innerPath.close();
      canvas.drawPath(innerPath, innerPaint);
    }

    final fillPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.06)
      ..strokeWidth = 0.6
      ..style = PaintingStyle.stroke;

    canvas.save();
    canvas.clipPath(circlePath);
    for (double i = -size.height; i < size.width + size.height; i += 8) {
      canvas.drawLine(
          Offset(i, 0), Offset(i + size.height, size.height), fillPaint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ChalkRingPainter old) => old.active != active;
}

// Chalk circle button
class _ChalkCircleButton extends StatelessWidget {
  final double size;
  final bool enabled;
  final Widget child;
  const _ChalkCircleButton({
    required this.size,
    required this.enabled,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1.0 : 0.3,
      child: SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _ChalkCirclePainter(),
          child: Center(child: child),
        ),
      ),
    );
  }
}

// State text
class _StateText extends StatefulWidget {
  final CallState state;
  final bool interrupted;
  const _StateText({required this.state, this.interrupted = false});

  @override
  State<_StateText> createState() => _StateTextState();
}

class _StateTextState extends State<_StateText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2500),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final interrupted = widget.interrupted;
    final text = switch (widget.state) {
      CallState.idle => interrupted ? 'Interrupted' : 'Ready',
      CallState.connecting => 'Connecting...',
      CallState.listening => 'Listening...',
      CallState.thinking => 'Thinking...',
      CallState.speaking => 'Lyra is speaking...',
    };

    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final opacity =
            widget.state == CallState.idle ? 0.55 : 0.3 + 0.4 * _ctrl.value;
        return Transform.rotate(
          angle: 0.017,
          child: Text(text,
              style: chalk(
                44,
                weight: FontWeight.w500,
                color: Colors.white.withValues(alpha: opacity),
                letterSpacing: 2,
              )),
        );
      },
    );
  }
}

// Chalk circle painter
class _ChalkCirclePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r = size.width / 2 - 4;

    final fillPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.1)
      ..strokeWidth = 0.6
      ..style = PaintingStyle.stroke;

    final clipPath = Path()
      ..addOval(Rect.fromCircle(center: Offset(cx, cy), radius: r));
    canvas.save();
    canvas.clipPath(clipPath);
    for (double i = -size.height; i < size.width + size.height; i += 7) {
      canvas.drawLine(
          Offset(i, 0), Offset(i + size.height, size.height), fillPaint);
    }
    canvas.restore();

    final outlinePaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final path = Path();
    final rng = Random(42);
    for (int i = 0; i <= 60; i++) {
      final angle = (i / 60) * 2 * pi;
      final wobble = rng.nextDouble() * 2 - 1;
      final px = cx + (r + wobble) * cos(angle);
      final py = cy + (r + wobble) * sin(angle);
      i == 0 ? path.moveTo(px, py) : path.lineTo(px, py);
    }
    path.close();
    canvas.drawPath(path, outlinePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// Underline painter
class _UnderlinePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white.withValues(alpha: 0.7)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    final rng = Random(7);
    final path = Path();
    path.moveTo(4, 8);
    for (double x = 4; x < size.width - 4; x += 2) {
      final y = 5 + rng.nextDouble() * 6 + sin(x / 30) * 2;
      path.lineTo(x, y);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
