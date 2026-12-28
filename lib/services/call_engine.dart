import 'dart:async';

import 'package:flutter/foundation.dart';

import 'closing_phrase.dart';
import 'lyra_error.dart';
import 'openrouter_service.dart';
import 'settings_store.dart';
import 'speech_port.dart';
import 'tts_service.dart';
import 'tts_sanitize.dart';

enum CallState { idle, connecting, listening, thinking, speaking }

/// Which voice engine produced the current reply.
enum TtsEngine { none, fishSpeech, systemTts }

/// TTS priority (single source of truth, surfaced in Settings):
///   PRIMARY_TTS  = fish_speech   (remote Fish Speech API)
///   FALLBACK_TTS = flutter_tts   (on-device OS engine)
///
/// The phone calls OpenRouter and Fish Speech directly over the Internet:
/// no Lyra server, no PC, no LAN.
class CallEngine extends ChangeNotifier {
  final SpeechPort _stt;
  final AiService _ai;
  final TtsService _fish;
  final TtsService _android;

  /// Partial speech results arrive several times per second. Repainting the
  /// transcript on every one of them is wasted work and reads as stutter, so
  /// visual updates are rate-limited. A final result always notifies at once,
  /// so the recognized text is never held back.
  final Duration _partialNotifyInterval;
  final Stopwatch _clock = Stopwatch()..start();
  int? _lastNotifyMs;

  CallEngine({
    SpeechPort? stt,
    AiService? ai,
    TtsService? fish,
    TtsService? android,
    Duration partialNotifyInterval = const Duration(milliseconds: 120),
    Duration relistenDelay = const Duration(milliseconds: 600),
    Duration Function(String text) silentReadingTime = _readingTime,
  })  : _stt = stt ?? PlatformSpeechPort(),
        _ai = ai ?? OpenRouterDirectService(),
        _fish = fish ?? FishSpeechTtsService(),
        _android = android ?? AndroidTtsService(),
        _partialNotifyInterval = partialNotifyInterval,
        _relistenDelay = relistenDelay,
        _silentReadingTime = silentReadingTime;

  final Duration _relistenDelay;

  /// How long a reply stays on screen when no voice could speak it.
  final Duration Function(String text) _silentReadingTime;

  static Duration _readingTime(String text) =>
      Duration(milliseconds: (text.length * 50).clamp(2000, 8000));

  /// Mic sessions that died within [_quickDeath] in a row. Silence also ends a
  /// session, but only after seconds; dying at once means the mic is broken,
  /// taken by another app, or the recognizer has no network.
  static const maxQuickDropouts = 5;
  static const _quickDeath = Duration(milliseconds: 1500);
  int _quickDropouts = 0;
  int _listenId = 0;
  int _listenStartedMs = 0;
  bool _recovering = false;

  bool _fishReady = false;
  TtsEngine _activeTts = TtsEngine.none;

  CallState state = CallState.idle;
  ApiConfig? config;
  List<ApiConfig> allConfigs = [];
  final List<Map<String, String>> history = [];

  String _lastCaptured = '';
  bool _sttReady = false;
  bool _finalizing = false;
  bool _disposed = false;

  /// Monotonic turn id. Every turn captures it; a turn whose id is stale is
  /// discarded, so an interrupted reply can never be spoken or appended.
  int _turnId = 0;
  CancelToken? _turnCancel;

  String? userMessage;
  String? lyraMessage;
  String? error;
  bool interrupted = false;
  String? _lastReply;

  /// Last reply actually spoken. Unlike [lyraMessage] (cleared on every
  /// relisten), this survives across turns so "repeat that" works at any
  /// time. Cleared only when the call ends or messages are cleared.

  /// Voice-command flags for the current turn. Slow speech applies to the
  /// on-device fallback engine (Fish has no rate knob); simple English is an
  /// instruction appended to the AI input only, never stored in history.
  bool slowSpeech = false;
  bool simpleEnglish = false;

  /// Practice mode set by the learning hub (roleplay / interview / story /
  /// pronunciation). Sent once as the opening instruction of the next call's
  /// first AI request, then stays in history naturally. Empty = free talk.
  String get sessionPrompt => _sessionPrompt;
  set sessionPrompt(String value) {
    _sessionPrompt = value;
    _sessionPromptUsed = false;
  }

  String _sessionPrompt = '';
  bool _sessionPromptUsed = false;

  /// Receives each finished conversation just before it is cleared, whether it
  /// ended by button, by goodbye, or by starting a new call.
  void Function(List<Map<String, String>> messages)? onConversationEnded;

  /// Local voice commands handled without an LLM round-trip or with a
  /// modified request. Static so tests can cover them without audio.
  static bool isRepeatRequest(String text) {
    final t = text.toLowerCase();
    return t.contains('repeat') ||
        t.contains('say that again') ||
        t.contains('say it again') ||
        t.contains('come again');
  }

  static bool isSlowerRequest(String text) {
    final t = text.toLowerCase();
    return t.contains('slower') ||
        t.contains('speak slowly') ||
        t.contains('slow down');
  }

  static bool isSimplerRequest(String text) {
    final t = text.toLowerCase();
    return t.contains('simpler') ||
        t.contains('simple english') ||
        t.contains('easier words') ||
        t.contains('easy english');
  }

  TtsEngine get activeTts => _activeTts;
  bool get fishReady => _fishReady;

  /// [configs] is the already-loaded profile list; without it the store is
  /// read again. Callers that have just loaded it should pass it in.
  Future<void> loadConfig(ApiConfig c, {List<ApiConfig>? configs}) async {
    config = c;
    allConfigs = configs ?? await SettingsStore().loadAll();
    _notify();
  }

  Future<bool> initSpeech() async {
    if (_sttReady) return true;
    _sttReady = await _stt.initialize(
        onError: () => _onSttClosed(failed: true),
        onDone: () => _onSttClosed(failed: false));
    return _sttReady;
  }

  /// The OS recognizer closed. Use what it heard, or reopen the mic — but only
  /// while the engine is actually listening, never on top of a reply that is
  /// being spoken. An error and a "done" for the same session recover once.
  Future<void> _onSttClosed({required bool failed}) async {
    if (_disposed || state != CallState.listening || _finalizing) return;
    if (_recovering) return;
    _recovering = true;
    final id = _listenId;
    final diedFast = _clock.elapsedMilliseconds - _listenStartedMs <
        _quickDeath.inMilliseconds;
    await Future.delayed(_relistenDelay);
    if (_disposed || id != _listenId) return;
    _recovering = false;
    if (state != CallState.listening || _finalizing) return;
    // A late "done" from an older session: the mic is open, leave it alone.
    if (!failed && _stt.isListening) return;
    if (_lastCaptured.isNotEmpty) {
      // It closed without a final result: do not lose what was said.
      _finalizing = true;
      await _processTurn(_lastCaptured);
      return;
    }
    _quickDropouts = diedFast ? _quickDropouts + 1 : 0;
    if (_quickDropouts >= maxQuickDropouts) {
      _quickDropouts = 0;
      await _stt.stop();
      if (_disposed || id != _listenId) return;
      _failStart(
          'Speech recognition keeps stopping. Check your internet and that no other app is using the microphone, then retry.');
      return;
    }
    await _listen();
  }

  /// Resolve which engine can actually speak, once per call.
  Future<void> initTts() async {
    final c = config;
    if (c == null) return;
    _fishReady = await _fish.prepare(c);
    await _android.prepare(c);
    _notify();
  }

  /// Starts a call with an empty conversation. [resume] keeps the current one,
  /// for retrying after a failed turn.
  Future<void> start({bool resume = false}) async {
    // Ending the call (or starting another) bumps the turn id, which cancels
    // this start at its next checkpoint instead of opening the mic afterwards.
    final myStart = ++_turnId;
    bool stale() => _disposed || myStart != _turnId;
    if (!resume) {
      _finishConversation();
      if (_sessionPromptUsed) sessionPrompt = '';
    }
    error = null;
    interrupted = false;
    _quickDropouts = 0;
    // _setState notifies; a second notify here would rebuild the screen twice
    // for one state change.
    _setState(CallState.connecting);
    if (config == null || !config!.isConfigured) {
      _failStart(
          'OpenRouter API key is missing. Open Settings and add your key.');
      return;
    }
    bool speechReady;
    try {
      speechReady = await initSpeech();
    } catch (_) {
      speechReady = false;
    }
    if (stale()) return;
    if (!speechReady) {
      _failStart(
          'Microphone/speech permission denied. Enable it in system settings to talk.');
      return;
    }
    await initTts();
    if (stale()) return;
    await _listen();
  }

  /// A call that could not start goes back to idle, so it can be retried.
  void _failStart(String message) {
    error = message;
    _setState(CallState.idle);
  }

  void _finishConversation() {
    if (history.isNotEmpty) onConversationEnded?.call(List.of(history));
    history.clear();
    _lastReply = null;
    slowSpeech = false;
    simpleEnglish = false;
  }

  Future<void> _listen() async {
    if (_disposed) return;
    _lastCaptured = '';
    _finalizing = false;
    _recovering = false;
    _listenId++;
    _listenStartedMs = _clock.elapsedMilliseconds;
    userMessage = null;
    lyraMessage = null;
    error = null;
    // Set the fields first so _setState's single notify publishes a consistent
    // snapshot instead of two rebuilds (one stale, one final).
    _setState(CallState.listening);
    final c = config;
    if (c == null) return;
    await _stt.listen(locale: c.language, onResult: _onResult);
  }

  void _onResult(String words, bool isFinal) {
    if (_disposed) return;
    // An empty final after real words must not erase them.
    if (words.trim().isEmpty && _lastCaptured.isNotEmpty) return;
    _lastCaptured = words.trim();
    userMessage = _lastCaptured;
    if (_lastCaptured.isNotEmpty) _quickDropouts = 0;

    // Exactly one LLM request per finalized turn: the _finalizing guard plus
    // the check below stop duplicate sends from partial/repeat callbacks.
    if (isFinal && !_finalizing && _lastCaptured.isNotEmpty) {
      _finalizing = true;
      _notify(); // the exact final text, never throttled
      _processTurn(_lastCaptured);
      return;
    }
    if (_dueForPartialNotify()) _notify();
  }

  bool _dueForPartialNotify() {
    final intervalMs = _partialNotifyInterval.inMilliseconds;
    if (intervalMs <= 0) return true;
    final now = _clock.elapsedMilliseconds;
    final last = _lastNotifyMs;
    if (last == null || now - last >= intervalMs) return true;
    return false;
  }

  void _notify() {
    if (_disposed) return;
    _lastNotifyMs = _clock.elapsedMilliseconds;
    notifyListeners();
  }

  Future<void> _processTurn(String text) async {
    if (_disposed) return;
    final myTurn = ++_turnId;
    _turnCancel?.cancel();
    final cancel = CancelToken();
    _turnCancel = cancel;

    final closing = isClosingPhrase(text);

    // "Repeat that" replays the last reply locally: no LLM request, no
    // duplicate turn, history untouched.
    if (!closing && isRepeatRequest(text) && _lastReply != null) {
      await _stt.stop();
      await _speak(_lastReply!, myTurn);
      return;
    }
    slowSpeech = isSlowerRequest(text);
    simpleEnglish = isSimplerRequest(text);

    if (!closing) await _stt.stop();

    history.add({'role': 'user', 'content': text});
    _setState(CallState.thinking);

    String reply;
    try {
      // Simple-English requests add one instruction to the AI input only;
      // the stored history keeps exactly what the learner said.
      var aiHistory = simpleEnglish
          ? [
              ...history.sublist(0, history.length - 1),
              {
                'role': 'user',
                'content':
                    '$text\n(Please reply in simple, short English sentences.)'
              },
            ]
          : history;
      // Practice modes (roleplay/interview/story) open with one instruction
      // so the tutor stays in character from the first reply.
      if (sessionPrompt.trim().isNotEmpty && history.length <= 2) {
        _sessionPromptUsed = true;
        aiHistory = [
          {'role': 'user', 'content': sessionPrompt.trim()},
          ...aiHistory,
        ];
      }
      reply = await _ai.complete(config!, aiHistory,
          fallbacks: allConfigs.where((c) => c != config).toList(),
          cancel: cancel);
      error = null;
    } on LyraException catch (e) {
      if (_disposed || myTurn != _turnId) return;
      if (e.code != LyraErrorCode.cancelled) {
        _setError(e.message);
        _setState(CallState.idle);
      }
      return;
    } catch (_) {
      if (_disposed || myTurn != _turnId) return;
      _setError('Something went wrong. Tap start call to retry.');
      _setState(CallState.idle);
      return;
    }
    if (_disposed || myTurn != _turnId) return; // interrupted mid-flight

    history.add({'role': 'assistant', 'content': reply});
    await _speak(reply, myTurn, endAfter: closing);
  }

  Future<void> _speak(String text, int myTurn, {bool endAfter = false}) async {
    if (_disposed || myTurn != _turnId) return;
    lyraMessage = text;
    _lastReply = text;
    _setState(CallState.speaking);

    await _speakWithEngine(text, myTurn);

    if (_disposed || myTurn != _turnId) return; // interrupted during playback
    if (endAfter) {
      _finishConversation();
      sessionPrompt = '';
      userMessage = null;
      lyraMessage = null;
      _setState(CallState.idle);
    } else {
      await _listen();
    }
  }

  /// PRIMARY fish_speech -> FALLBACK flutter_tts. A failed primary falls back
  /// in the same turn, so the user always hears the reply — but an
  /// *interrupted* primary does not, because the fallback would speak a reply
  /// the user just cut off.
  Future<void> _speakWithEngine(String text, int myTurn) async {
    // Sanitize once for every engine so markdown/emoji never reach audio.
    final clean = sanitizeForTts(text);
    if (clean.isEmpty) return;
    if (_fishReady) {
      final outcome = await _fish.speak(clean, config!);
      if (_disposed || myTurn != _turnId) return;
      if (outcome == TtsOutcome.spoken) {
        _activeTts = TtsEngine.fishSpeech;
        _notify();
        return;
      }
      if (outcome == TtsOutcome.interrupted) return;
      _fishReady = false; // demote for the rest of the call, no per-turn retry
      _setError('Fish voice unavailable. Using phone voice instead.');
    }
    // The fallback rate lives in the platform engine (set in prepare), not
    // in speak, so re-apply it every fallback turn: slow turns speak slower,
    // normal turns restore the Settings rate.
    await _android.prepare(_effectiveConfig());
    final outcome = await _android.speak(clean, _effectiveConfig());
    if (_disposed || myTurn != _turnId) return;
    _activeTts = outcome == TtsOutcome.spoken
        ? TtsEngine.systemTts
        : TtsEngine.none;
    _notify();
    if (outcome == TtsOutcome.failed) {
      _setError('No voice is available on this phone. Showing the reply as text.');
      await Future.delayed(_silentReadingTime(clean));
    }
  }

  /// Slower on-device speech for "speak slower" turns. Fish Speech has no
  /// rate knob, so this only affects the flutter_tts fallback; Fish turns
  /// play at the server voice rate. Returns the config to speak with.
  ApiConfig _effectiveConfig() {
    final c = config!;
    if (!slowSpeech) return c;
    final slower = (c.speechRate * 0.6).clamp(0.1, 1.0);
    return ApiConfig(
      apiKey: c.apiKey,
      model: c.model,
      fishUrl: c.fishUrl,
      fishKey: c.fishKey,
      ttsVoice: c.ttsVoice,
      speechRate: slower,
      language: c.language,
    );
  }

  /// Barge-in: stop playback + cancel the pending request, then treat the
  /// captured speech as the new turn.
  Future<void> stopAndProcess() async {
    if (state == CallState.listening) {
      await _stt.stop();
      if (_lastCaptured.isNotEmpty && !_finalizing) {
        _finalizing = true;
        _processTurn(_lastCaptured);
      } else {
        _setState(CallState.idle);
      }
      return;
    }
    if (state == CallState.speaking || state == CallState.thinking) {
      interrupted = true;
      await interrupt();
      return;
    }
  }

  /// Interrupt the current reply without ending the call. After this the
  /// engine listens again, so the user's next words form a new turn.
  Future<void> interrupt() async {
    if (state != CallState.speaking && state != CallState.thinking) return;
    interrupted = true;
    _turnId++; // stale turns are dropped on their next checkpoint
    _turnCancel?.cancel();
    _turnCancel = null;
    await _stopAllAudio();
    if (_disposed) return;
    _setState(CallState.idle);
    await _listen();
  }

  Future<void> _stopAllAudio() async {
    await _fish.stop();
    await _android.stop();
  }

  void clearMessages() {
    userMessage = null;
    lyraMessage = null;
    error = null;
    _lastReply = null;
    _notify();
  }

  Future<void> endCall() async {
    _turnId++;
    _turnCancel?.cancel();
    _turnCancel = null;
    _finishConversation();
    sessionPrompt = '';
    final myEnd = _turnId;
    await _stt.stop();
    await _stopAllAudio();
    if (_disposed || myEnd != _turnId) return; // a new call already started
    userMessage = null;
    lyraMessage = null;
    error = null;
    interrupted = false;
    _setState(CallState.idle);
  }

  void _setState(CallState s) {
    if (_disposed) return;
    state = s;
    _notify();
  }

  void _setError(String msg) {
    if (_disposed) return;
    error = msg;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    _turnCancel?.cancel();
    _stt.stop();
    _fish.dispose();
    _android.dispose();
    super.dispose();
  }
}