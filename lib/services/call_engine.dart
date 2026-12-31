import 'dart:async';
import 'dart:collection';
import 'dart:developer' as developer;
import 'dart:math' show max;

import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';

import 'grammar_correction.dart';
import 'languages.dart';
import 'learning_profile.dart';
import 'lesson.dart';
import 'lyra_error.dart';
import 'openrouter_service.dart';
import 'phrasebook.dart';
import 'settings_store.dart';
import 'speech_port.dart';
import 'tts_service.dart';
import 'tts_sanitize.dart';
import 'tutor_prefs.dart';
import 'tutor_prompt.dart';
import 'tutor_reply.dart';
import 'vocabulary_store.dart';
import 'voice_commands.dart';

enum CallState { idle, connecting, listening, thinking, speaking }

/// Which voice engine produced the current reply.
enum TtsEngine { none, fishSpeech, systemTts }

/// One stretch of speech in one language. A correction can mix the learner's
/// language with the one being learned, and each needs its own voice.
typedef SpokenPart = ({String text, String language});

/// Where the time went between the learner's last word and Lyra's first sound.
class TurnTiming {
  final int waitMs; // silence before the turn was taken
  final int aiMs; // until there was a sentence to say
  final int voiceMs; // until it could be heard
  final bool fromPhone; // answered without a request
  const TurnTiming(this.waitMs, this.aiMs, this.voiceMs,
      {this.fromPhone = false});

  int get totalMs => waitMs + aiMs + voiceMs;
}

/// One reply being spoken, possibly while the rest of it is still arriving.
class _Speech {
  _Speech(this._language, this._preload);

  final String _language;
  final void Function(SpokenPart) _preload;
  final _queue = Queue<SpokenPart>();
  String _text = '';
  int _taken = 0;
  bool _closed = false;
  Completer<void>? _waiting;

  /// The reply text so far. The first sentence is said at once; what arrives
  /// meanwhile is said together, so there is at most one join in most replies.
  void hear(String text, {required bool done}) {
    // Never go back over something already said.
    if (!text.startsWith(_text.substring(0, _taken))) return;
    _text = text;
    if (_taken == 0 || done) _take();
    _wake();
  }

  void add(SpokenPart part) {
    _queue.add(part);
    if (_queue.length == 1) _preload(part);
    _wake();
  }

  /// Nothing more will be added.
  void close() {
    _closed = true;
    _wake();
  }

  Future<SpokenPart?> next() async {
    while (true) {
      if (_queue.isEmpty) _take();
      if (_queue.isNotEmpty) {
        final part = _queue.removeFirst();
        if (_queue.isNotEmpty) _preload(_queue.first);
        return part;
      }
      if (_closed) return null;
      await (_waiting = Completer<void>()).future;
    }
  }

  void _take() {
    final rest = _text.substring(_taken).trim();
    _taken = _text.length;
    if (rest.isNotEmpty) add((text: rest, language: _language));
  }

  void _wake() {
    final w = _waiting;
    _waiting = null;
    w?.complete();
  }
}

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
    this.chatLimit = 200,
    LessonStore? lessons,
  })  : _stt = stt ?? PlatformSpeechPort(),
        _ai = ai ?? OpenRouterDirectService(),
        _fish = fish ?? FishSpeechTtsService(),
        _android = android ?? AndroidTtsService(),
        _partialNotifyInterval = partialNotifyInterval,
        _relistenDelay = relistenDelay,
        _silentReadingTime = silentReadingTime,
        _lessons = lessons {
    _fish.onStart = _onVoiceStart;
    _android.onStart = _onVoiceStart;
  }

  /// Messages in one chat before the call moves on to a new, linked one.
  final int chatLimit;

  /// Receives a chat that has reached [chatLimit], in the middle of a call.
  void Function(List<Map<String, String>> messages)? onChatFull;

  /// What was said before the messages in [history], in a few sentences.
  String get recap => _recap;
  String _recap = '';

  /// The last messages of the chat before this one: sent for context, but
  /// already saved over there.
  List<Map<String, String>> _earlier = const [];
  static const _contextTurns = 10;

  /// Where lesson progress is saved; null keeps it for this call only.
  final LessonStore? _lessons;

  /// How Lyra talks, corrects and which languages are used. The defaults here
  /// wait for the learner to speak; the call screen loads the saved choices.
  TutorPrefs prefs = const TutorPrefs(lyraStarts: false);
  LearnerProfile profile = const LearnerProfile();

  /// Saved words due for review, for Lyra to use in conversation.
  List<String> dueWords = const [];

  /// The learner's saved words, to answer questions about them at once.
  List<VocabEntry> savedWords = const [];

  /// The latest answers of this call, newest last. Durations only, no text.
  final List<TurnTiming> timings = [];
  int _lastWordMs = 0;
  ({int waitMs, int startMs, bool fromPhone})? _timed;
  int? _sayMs;

  void _onVoiceStart() {
    final t = _timed, said = _sayMs;
    if (_disposed || t == null || said == null) return;
    _timed = null;
    final timing = TurnTiming(
        t.waitMs, said - t.startMs, _clock.elapsedMilliseconds - said,
        fromPhone: t.fromPhone);
    timings.add(timing);
    if (timings.length > 20) timings.removeAt(0);
    developer.log(
        'wait=${timing.waitMs} ai=${timing.aiMs} voice=${timing.voiceMs} '
        'from_phone=${timing.fromPhone}',
        name: 'lyra.timing');
    _notify();
  }

  /// The lesson in progress, or null for free conversation and other practice.
  LessonState? get lesson => _lesson;
  LessonState? _lesson;
  set lesson(LessonState? value) {
    _lesson = value;
    if (value != null) sessionPrompt = '';
  }

  /// Called once when every concept of a lesson is covered.
  void Function(LessonState lesson)? onLessonCompleted;

  /// The last reply with its correction. Stays readable while the learner
  /// answers, after [lyraMessage] has been cleared.
  TutorReply? lastTurn;

  /// Something worth knowing that does not stop the call, such as a missing
  /// voice for the chosen language.
  String? notice;

  /// Category of [error], so the screen can offer offline practice.
  LyraErrorCode? errorCode;

  bool _suspended = false;

  /// Runs while the learner is silent after speaking.
  Timer? _endOfTurn;

  /// What Lyra has begun to say of a reply that has not fully arrived.
  String _heard = '';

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

  /// Last reply actually spoken. Unlike [lyraMessage] (cleared on every
  /// relisten), this survives across turns so "repeat that" works at any
  /// time. Cleared only when the call ends or messages are cleared.
  List<SpokenPart>? _lastReply;
  bool get canRepeat => _lastReply != null;

  /// Slow speech lasts until the learner asks for normal speed. It applies to
  /// the on-device engine (Fish has no rate knob). [simpleEnglish] covers one
  /// turn: an instruction added to the AI input only, never stored in history.
  bool slowSpeech = false;
  bool simpleEnglish = false;

  /// The microphone stays closed until the learner unmutes or hangs up.
  bool get muted => _muted;
  bool _muted = false;

  Future<void> toggleMute() async {
    if (!_inCall) return;
    _muted = !_muted;
    _notify();
    if (state != CallState.listening || _finalizing) return;
    if (!_muted) return _listen();
    _endOfTurn?.cancel();
    _listenId++; // whatever was half heard is not an answer
    _lastCaptured = '';
    userMessage = null;
    await _stt.stop();
  }

  /// Practice mode set by the learning hub (roleplay / interview / story /
  /// pronunciation). Sent with every request of the call, so Lyra stays in the
  /// scene. Empty = free talk.
  String get sessionPrompt => _sessionPrompt;
  set sessionPrompt(String value) {
    _sessionPrompt = value;
    if (value.isNotEmpty) _lesson = null;
    _sessionPromptUsed = false;
  }

  String _sessionPrompt = '';
  bool _sessionPromptUsed = false;

  /// Receives each finished conversation just before it is cleared, whether it
  /// ended by button, by goodbye, or by starting a new call.
  void Function(List<Map<String, String>> messages)? onConversationEnded;

  /// Local voice commands handled without an LLM round-trip or with a
  /// modified request. Static so tests can cover them without audio.
  static bool isRepeatRequest(String text) =>
      isCommand(VoiceCommand.repeat, text);
  static bool isSlowerRequest(String text) =>
      isCommand(VoiceCommand.slower, text);
  static bool isSimplerRequest(String text) =>
      isCommand(VoiceCommand.simpler, text);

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
    if (_recovering || _muted) return;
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
      if (_stt.lastError?.startsWith('error_language') == true) {
        _failStart(
            'This phone cannot recognise ${languageOf(prefs.languages.speechCode).name} speech. Download it in your phone\'s speech settings, or choose another speech language in Settings.');
        return;
      }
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
  /// [comeBack] lets Lyra welcome the learner back to a saved chat.
  Future<void> start({bool resume = false, bool comeBack = false}) async {
    // Ending the call (or starting another) bumps the turn id, which cancels
    // this start at its next checkpoint instead of opening the mic afterwards.
    final myStart = ++_turnId;
    bool stale() => _disposed || myStart != _turnId;
    _suspended = false;
    if (!resume) {
      _finishConversation();
      if (_sessionPromptUsed) sessionPrompt = '';
      timings.clear();
    }
    error = null;
    errorCode = null;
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
    if (comeBack && prefs.lyraStarts) {
      await _requestReply(null, _newTurn(), comeBack: true);
    } else if (!comeBack &&
        history.isNotEmpty &&
        history.last['role'] == 'user') {
      // The last request failed: send it again, so nothing has to be repeated.
      final said = history.last['content']!;
      await _requestReply(said, _newTurn(), closing: isFarewell(said));
    } else if (history.isEmpty && _earlier.isEmpty && prefs.lyraStarts) {
      await _requestReply(null, _newTurn());
    } else {
      await _listen();
    }
  }

  /// Reopens a saved chat. [messages] become part of this call again, while
  /// [earlier] belong to a chat that is full and only give context. [practice]
  /// is the roleplay or exercise it was, if any.
  Future<void> continueChat(
      {List<Map<String, String>> messages = const [],
      List<Map<String, String>> earlier = const [],
      String recap = '',
      String practice = '',
      LessonState? lesson}) async {
    final my = ++_turnId;
    _finishConversation();
    timings.clear();
    sessionPrompt = practice;
    _lesson = lesson;
    history.addAll(messages);
    _earlier = _tail(earlier);
    _recap = recap;
    error = null;
    errorCode = null;
    _setState(CallState.connecting);
    final past = earlier.isEmpty ? messages : earlier;
    if (past.length > _contextTurns && config?.isConfigured == true) {
      final cancel = _turnCancel = CancelToken();
      await _remember(past, cancel);
      if (_disposed || my != _turnId) return;
    }
    await start(resume: true, comeBack: true);
  }

  static List<Map<String, String>> _tail(List<Map<String, String>> all) =>
      all.length <= _contextTurns
          ? List.of(all)
          : all.sublist(all.length - _contextTurns);

  /// Sums up everything but the newest messages. Without a summary the call
  /// still works; Lyra just remembers less.
  Future<void> _remember(
      List<Map<String, String>> past, CancelToken cancel) async {
    final old = past.sublist(0, max(0, past.length - _contextTurns));
    if (old.isEmpty) return;
    final text = [
      if (_recap.isNotEmpty) 'Before that: $_recap',
      for (final m in old.skip(max(0, old.length - 80)))
        '${m['role'] == 'user' ? 'Learner' : 'Lyra'}: '
            '${(m['content'] ?? '').characters.take(240)}',
    ].join('\n');
    final chat = _earlier;
    final summary = (await _ask(recapPrompt, text, cancel)).trim();
    // The call may have ended, or moved on to another chat, meanwhile.
    if (cancel.isCancelled || !identical(chat, _earlier) || summary.isEmpty) {
      return;
    }
    _recap = summary.characters.take(1200).toString();
  }

  /// Moves on to a new chat once this one is full. The call itself goes on:
  /// the learner is speaking now, so nothing waits for the summary.
  void _rollOver() {
    if (history.length < chatLimit) return;
    final full = List.of(history);
    onChatFull?.call(full);
    history.clear();
    _earlier = _tail(full);
    _remember(full, CancelToken()).ignore();
  }

  /// Keeps the part of an interrupted reply the learner did hear, so the
  /// conversation still makes sense afterwards.
  void _keepHeard() {
    if (_heard.isEmpty) return;
    history.add({'role': 'assistant', 'content': _heard});
    _heard = '';
  }

  ({int id, CancelToken cancel}) _newTurn() {
    _keepHeard();
    _timed = null;
    _sayMs = null;
    _turnCancel?.cancel();
    final cancel = _turnCancel = CancelToken();
    return (id: ++_turnId, cancel: cancel);
  }

  /// Android stops the microphone for apps in the background. Stop cleanly
  /// and keep the conversation, so the call can carry on afterwards.
  Future<void> suspend() async {
    if (state == CallState.idle || state == CallState.connecting) return;
    _newTurn().cancel.cancel();
    _suspended = true;
    _setState(CallState.idle);
    await _stt.stop();
    await _stopAllAudio();
  }

  Future<void> resumeAfterSuspend() async {
    if (_suspended && state == CallState.idle) await start(resume: true);
  }

  /// A call that could not start goes back to idle, so it can be retried.
  void _failStart(String message) {
    error = message;
    _setState(CallState.idle);
  }

  void _finishConversation() {
    _keepHeard();
    if (history.isNotEmpty) onConversationEnded?.call(List.of(history));
    history.clear();
    _lastReply = null;
    lastTurn = null;
    notice = null;
    _suspended = false;
    slowSpeech = false;
    simpleEnglish = false;
    _muted = false;
    _recap = '';
    _earlier = const [];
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
    if (c == null || _muted) return;
    final id = _listenId;
    await _stt.listen(
        locale: prefs.languages.speechLocale(c.language),
        onResult: (words, isFinal) {
          // A late result from an earlier session is not a new answer.
          if (id == _listenId) _onResult(words, isFinal);
        });
  }

  void _onResult(String words, bool isFinal) {
    if (_disposed) return;
    // An empty final after real words must not erase them.
    if (words.trim().isEmpty && _lastCaptured.isNotEmpty) return;
    final changed = words.trim() != _lastCaptured;
    _lastCaptured = words.trim();
    if (changed) {
      _lastWordMs = _clock.elapsedMilliseconds;
      _awaitEndOfTurn();
    }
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

  /// Answers once the learner has been silent for the chosen time. Restarted
  /// by every new word, so thinking before speaking costs nothing.
  void _awaitEndOfTurn() {
    _endOfTurn?.cancel();
    final id = _listenId;
    _endOfTurn = Timer(Duration(milliseconds: prefs.waitMs), () {
      if (_disposed || id != _listenId) return;
      if (state != CallState.listening || _finalizing) return;
      _finalizing = true;
      _processTurn(_lastCaptured);
    });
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
    final turn = _newTurn();
    final now = _clock.elapsedMilliseconds;
    final timed = (waitMs: now - _lastWordMs, startMs: now, fromPhone: false);
    final closing = isFarewell(text);

    if (!closing) {
      await _stt.stop();
      if (_disposed || turn.id != _turnId) return;
      // "Repeat that" replays the last reply locally: no LLM request, no
      // duplicate turn, history untouched.
      if (isRepeatRequest(text) && _lastReply != null) {
        await _speak(_lastReply!, turn.id);
        return;
      }
      if (isSlowerRequest(text)) slowSpeech = true;
      if (isCommand(VoiceCommand.normalSpeed, text)) slowSpeech = false;
      await _followLessonRequest(text);
      if (_disposed || turn.id != _turnId) return;
    }
    simpleEnglish = isSimplerRequest(text);
    _timed = timed;

    // Only in free conversation: a lesson or a roleplay may mean something
    // else by the word.
    final known = _lesson == null && sessionPrompt.isEmpty
        ? answerFromPhone(text,
            explanation: prefs.languages.explanation, saved: savedWords)
        : null;
    if (known != null) {
      _timed = (waitMs: timed.waitMs, startMs: now, fromPhone: true);
      history.add({'role': 'user', 'content': text});
      history.add(assistantMessage(known));
      lastTurn = known;
      await _speak(
          [(text: known.text, language: prefs.languages.explanation)], turn.id);
      return;
    }

    history.add({'role': 'user', 'content': text});
    await _requestReply(text, turn, closing: closing);
  }

  /// Starting, resuming, skipping and leaving a lesson by voice.
  Future<void> _followLessonRequest(String text) async {
    final current = _lesson;
    if (current != null) {
      if (isStopLesson(text)) {
        _lesson = null; // progress is already saved
        return;
      }
      if (isNextConcept(text)) {
        await _keepLesson(current.skip());
        return;
      }
    }
    final topic = lessonTopic(text);
    try {
      if (topic != null) {
        if (current != null && topicKey(current.topic) == topicKey(topic)) {
          return;
        }
        lesson = await _lessons?.open(topic) ?? LessonState.start(topic);
      } else if (current == null && isResumeLesson(text)) {
        lesson = await _lessons?.latestUnfinished();
      }
    } catch (_) {} // unreadable storage: carry on as conversation
  }

  Future<void> _keepLesson(LessonState next) async {
    final wasDone = _lesson?.isDone ?? false;
    _lesson = next;
    if (next.isDone && !wasDone) onLessonCompleted?.call(next);
    try {
      await _lessons?.save(next);
    } catch (_) {} // the lesson still continues in memory
  }

  /// Asks for one reply and speaks it. [said] is what the learner just said,
  /// or null when Lyra opens the conversation.
  Future<void> _requestReply(String? said, ({int id, CancelToken cancel}) turn,
      {bool closing = false, bool comeBack = false}) async {
    final (id: myTurn, :cancel) = turn;
    userMessage = said;
    _setState(CallState.thinking);
    // A lesson that starts with this very message has no answer to judge yet.
    final lessonBefore = _lesson;

    final speech = _Speech(_replyLanguage, _preload);
    Future<void>? speaking;
    var complete = false;
    void onText(String soFar) {
      if (_disposed || myTurn != _turnId) return;
      if (complete) {
        // All speech is here; the meaning is the first of the notes.
        final shown = lastTurn;
        if (shown == null || shown.english.isNotEmpty) return;
        final meaning = englishSoFar(soFar);
        if (meaning.isEmpty || !differs(meaning, shown.text)) return;
        lastTurn = shown.withEnglish(meaning);
        return _notify();
      }
      final (:text, :done) = spokenSoFar(soFar);
      if (text.isEmpty || (text.length <= _heard.length && !done)) return;
      complete = done;
      _heard = text;
      lyraMessage = text;
      lastTurn = TutorReply(text);
      _lastReply = [(text: text, language: _replyLanguage)];
      speech.hear(text, done: done);
      if (speaking != null) return _notify();
      error = null;
      errorCode = null;
      speaking = _say(speech, myTurn, endAfter: closing);
    }

    /// A failure after Lyra began speaking: stop there, keeping what was said.
    void giveUp(String message) {
      if (speaking != null) {
        _newTurn();
        _stopAllAudio().ignore();
      }
      speech.close();
      _setError(message);
      _setState(CallState.idle);
    }

    TutorReply reply;
    try {
      final raw = await _ai.complete(
          config!, _aiMessages(said, comeBack: comeBack),
          fallbacks: allConfigs.where((c) => c != config).toList(),
          cancel: cancel,
          context: AiContext(
              buildTutorPrompt(
                  prefs: prefs,
                  profile: profile,
                  lesson: closing ? null : lessonBefore,
                  dueWords: dueWords,
                  practice: sessionPrompt.trim().isNotEmpty,
                  recap: _recap,
                  facts: mergeFacts(
                      prefs.shareLearning ? profile.facts : const [],
                      history.expand(factsOf))),
              fastest: prefs.fastest,
              reminder:
                  said == null ? '' : notesReminder(prefs, foreign: _foreign),
              // The meaning roughly doubles the length, and Indian scripts
              // take more tokens per word.
              maxTokens: _foreign ? 1600 : 900,
              onText: onText));
      reply = _accept(parseTutorReply(raw, userText: said ?? ''));
    } on LyraException catch (e) {
      if (_disposed || myTurn != _turnId) return speech.close();
      if (e.code != LyraErrorCode.cancelled) {
        errorCode = e.code;
        giveUp(e.message);
      }
      return speech.close();
    } catch (_) {
      if (_disposed || myTurn != _turnId) return speech.close();
      return giveUp('Something went wrong. Tap start call to retry.');
    }
    if (_disposed || myTurn != _turnId) return speech.close(); // interrupted
    _heard = ''; // the whole reply is kept instead
    if (speaking == null) {
      error = null;
      errorCode = null;
    }

    var saved = assistantMessage(reply);
    history.add(saved);
    lastTurn = reply;
    if (lessonBefore != null && !closing && identical(_lesson, lessonBefore)) {
      // Not awaited: saving must not delay the voice, and writes are chained.
      _keepLesson(lessonBefore.apply(reply.lesson, reply.text,
              answered: said != null))
          .ignore();
    }
    var parts = _partsOf(reply);
    void improve(TutorReply better) {
      reply = better;
      final at = history.indexWhere((m) => identical(m, saved));
      saved = assistantMessage(better);
      if (at >= 0) history[at] = saved;
      lastTurn = better;
      parts = _partsOf(better);
      _notify();
    }

    final needsEnglish = !closing &&
        reply.english.isEmpty &&
        // Lyra may use another language because she was asked to.
        (_foreign || !usesScriptOf(reply.text, 'en'));
    final needsCheck = !closing && said != null && _needsCheck(said, reply);
    if (needsEnglish || needsCheck) {
      // The reply came without some of its notes. Ask for just those while
      // Lyra is already talking, so nobody waits for them.
      lyraMessage = reply.text;
      _lastReply = parts;
      speech.hear(reply.text, done: true);
      speaking ??= _say(speech, myTurn);
      _notify();
      if (needsEnglish) {
        final meaning = parseEnglish(
            await _ask(englishPrompt, reply.text, cancel, maxTokens: 900),
            reply.text);
        if (_disposed || myTurn != _turnId) return speech.close();
        if (meaning.isNotEmpty) improve(reply.withEnglish(meaning));
      }
      if (needsCheck) {
        final found = _allowed(parseCheck(
            await _ask(
                buildCheckPrompt(prefs, profile.feedbackStyle), said, cancel),
            said));
        if (_disposed || myTurn != _turnId) return speech.close();
        if (found != null) improve(reply.withCorrection(found));
      }
    }
    if (speaking == null) {
      await _speak(parts, myTurn, endAfter: closing);
      if (!closing && myTurn == _turnId) _rollOver();
      return;
    }
    _lastReply = parts;
    lyraMessage = reply.text;
    speech.hear(reply.text, done: true);
    parts.skip(1).forEach(speech.add);
    speech.close();
    _notify();
    await speaking;
    if (!closing && myTurn == _turnId) _rollOver();
  }

  List<Map<String, String>> _aiMessages(String? said, {bool comeBack = false}) {
    // A scene or an interview refers back further than a chat does, and a
    // lesson keeps its own place.
    final limit = sessionPrompt.trim().isEmpty ? _contextTurns : 20;
    var recent = [
      for (final m in _earlier.followedBy(history))
        {'role': m['role']!, 'content': m['content']!}
    ];
    if (said == null) {
      recent.add({
        'role': 'user',
        'content': comeBack
            ? comeBackInstruction
            : openerInstruction(DateTime.now().minute,
                activity: _lesson != null || sessionPrompt.trim().isNotEmpty),
      });
    } else if (simpleEnglish) {
      // Added to the AI input only; history keeps what the learner said.
      recent.last = {
        'role': 'user',
        'content':
            '$said\n(Please explain that again in simple, short ${languageOf(prefs.languages.conversation).name} sentences.)'
      };
    }
    final practice = sessionPrompt.trim();
    final room = practice.isEmpty ? limit : limit - 1;
    if (recent.length > room) recent = recent.sublist(recent.length - room);
    if (practice.isEmpty) return recent;
    _sessionPromptUsed = true;
    return [
      {'role': 'user', 'content': practice},
      ...recent,
    ];
  }

  /// Longest a separate request for missing notes may take, most of it while
  /// Lyra is speaking.
  static const _askLimit = Duration(seconds: 6);

  /// Lyra is speaking a language that needs its meaning shown in English.
  bool get _foreign => languageOf(_replyLanguage).code != 'en';

  bool _needsCheck(String said, TutorReply reply) =>
      !reply.checked &&
      !simpleEnglish &&
      prefs.corrections != CorrectionMode.off &&
      countWords(said) >= 4 &&
      usesScriptOf(said, prefs.languages.target);

  /// One small request about [text]. A failure only means there is no note this
  /// time; it never disturbs the conversation.
  Future<String> _ask(String instructions, String text, CancelToken cancel,
      {int maxTokens = 400}) async {
    try {
      return await _ai
          .complete(
              config!,
              [
                {'role': 'user', 'content': text}
              ],
              cancel: cancel,
              context: AiContext(instructions,
                  maxTokens: maxTokens,
                  temperature: 0.2,
                  fastest: prefs.fastest))
          .timeout(_askLimit);
    } catch (_) {
      cancel.cancel(); // offline or too slow: do not ask for more this turn
      return '';
    }
  }

  Correction? _allowed(Correction? c) => correctionFor(prefs.corrections, c,
      seen: c == null ? 0 : profile.errorCounts[c.category] ?? 0);

  /// Applies the learner's correction setting to a parsed reply.
  TutorReply _accept(TutorReply r) {
    if (r.text.isEmpty) {
      throw const LyraException(LyraErrorCode.openRouterUnavailable,
          'The AI sent an empty reply. Try again.');
    }
    return TutorReply(r.text,
        // A request for simpler words is often a button, not their own words.
        correction: simpleEnglish ? null : _allowed(r.correction),
        checked: r.checked,
        english: r.english,
        vocab: r.vocab,
        lesson: r.lesson,
        facts: r.facts);
  }

  /// The correction to show during the call. In "after the conversation" mode
  /// it is only saved, for the review at the end.
  static Correction? visibleCorrection(TutorReply? r, TutorPrefs prefs) =>
      prefs.corrections == CorrectionMode.after ? null : r?.correction;

  String get _replyLanguage => _lesson == null
      ? prefs.languages.conversation
      : prefs.languages.explanation;

  List<SpokenPart> _partsOf(TutorReply reply) {
    final l = prefs.languages;
    final c = visibleCorrection(reply, prefs);
    final mistake = c != null && changesWording(c);
    final better = !mistake && c?.professionalAlternative != null;
    final own = languageOf(l.correction), english = languageOf('en');
    final lead = better ? own.professionalLead : own.correctionLead;
    return [
      (text: reply.text, language: _replyLanguage),
      if (c != null && prefs.speakCorrections) ...[
        (
          text: lead ??
              (better ? english.professionalLead! : english.correctionLead!),
          language: lead == null ? 'en' : l.correction
        ),
        (
          text: mistake ? c.corrected : betterVersion(c) ?? c.corrected,
          language: l.target
        ),
        // One sentence to learn per turn: the rest is on the screen.
        if (mistake && c.explanation.isNotEmpty)
          (text: c.explanation, language: l.correction),
      ],
    ];
  }

  /// Says the last reply again, during or after it.
  Future<void> repeatLast() async {
    final parts = _lastReply;
    if (parts == null || !_inCall) return;
    final turn = _newTurn();
    await _stt.stop();
    await _stopAllAudio();
    if (_disposed || turn.id != _turnId) return;
    await _speak(parts, turn.id);
  }

  /// Asks for the last reply in simpler words.
  Future<void> explainSimply() async {
    if (_lastReply == null || !_inCall) return;
    final turn = _newTurn();
    await _stt.stop();
    await _stopAllAudio();
    if (_disposed || turn.id != _turnId) return;
    const said = 'Can you explain that more simply?';
    simpleEnglish = true;
    history.add({'role': 'user', 'content': said});
    await _requestReply(said, turn);
  }

  void toggleSlow() {
    slowSpeech = !slowSpeech;
    _notify();
  }

  bool get _inCall =>
      state == CallState.listening ||
      state == CallState.speaking ||
      state == CallState.thinking;

  Future<void> _speak(List<SpokenPart> parts, int myTurn,
      {bool endAfter = false}) async {
    if (_disposed || myTurn != _turnId) return;
    lyraMessage = lastTurn?.text ?? parts.first.text;
    _lastReply = parts;
    final speech = _Speech(parts.first.language, _preload);
    parts.forEach(speech.add);
    speech.close();
    await _say(speech, myTurn, endAfter: endAfter);
  }

  /// Says everything in [speech] as it becomes available, then listens again.
  Future<void> _say(_Speech speech, int myTurn, {bool endAfter = false}) async {
    _sayMs = _clock.elapsedMilliseconds;
    _setState(CallState.speaking);
    final unspoken = StringBuffer();
    while (true) {
      final part = await speech.next();
      if (_disposed || myTurn != _turnId) return; // interrupted
      if (part == null) break;
      if (!await _speakWithEngine(part, myTurn)) unspoken.write(part.text);
      if (_disposed || myTurn != _turnId) return; // interrupted
    }
    if (unspoken.isNotEmpty) {
      await Future.delayed(_silentReadingTime('$unspoken'));
      if (_disposed || myTurn != _turnId) return;
    }
    if (endAfter) {
      _finishConversation();
      sessionPrompt = '';
      _lesson = null;
      userMessage = null;
      lyraMessage = null;
      _setState(CallState.idle);
    } else {
      await _listen();
    }
  }

  /// Fetches Fish audio for the part that comes next.
  void _preload(SpokenPart part) {
    final c = config;
    final clean = sanitizeForTts(part.text);
    if (c == null || !_fishReady || clean.isEmpty) return;
    final locale =
        prefs.languages.voiceLocale(clean, part.language, c.language);
    if (languageOf(locale).fish) _fish.preload(clean, c);
  }

  /// PRIMARY fish_speech -> FALLBACK flutter_tts. A failed primary falls back
  /// in the same turn, so the user always hears the reply — but an
  /// *interrupted* primary does not, because the fallback would speak a reply
  /// the user just cut off.
  ///
  /// Returns false when nothing could say [part] aloud.
  Future<bool> _speakWithEngine(SpokenPart part, int myTurn) async {
    // Sanitize once for every engine so markdown/emoji never reach audio.
    final clean = sanitizeForTts(part.text);
    if (clean.isEmpty) return true;
    final c = config!;
    final locale =
        prefs.languages.voiceLocale(clean, part.language, c.language);
    final language = languageOf(locale);
    if (_fishReady && language.fish) {
      final outcome = await _fish.speak(clean, c);
      if (_disposed || myTurn != _turnId) return true;
      if (outcome == TtsOutcome.spoken) {
        _activeTts = TtsEngine.fishSpeech;
        _notify();
        return true;
      }
      if (outcome == TtsOutcome.interrupted) return true;
      _fishReady = false; // demote for the rest of the call, no per-turn retry
      _setError('Fish voice unavailable. Using phone voice instead.');
    }
    // Rate and language live in the platform engine (set in prepare), not in
    // speak, so apply them for every part.
    final voice = c.withVoice(
        language: locale,
        speechRate:
            slowSpeech ? (c.speechRate * 0.6).clamp(0.1, 1.0) : c.speechRate);
    await _android.prepare(voice);
    if (_disposed || myTurn != _turnId) return true;
    var outcome = await _android.speak(clean, voice);
    if (_disposed || myTurn != _turnId) return true;
    if (outcome == TtsOutcome.noVoice && _fishReady) {
      // Not a confirmed Fish language, but better than silence.
      outcome = await _fish.speak(clean, c);
      if (_disposed || myTurn != _turnId) return true;
      if (outcome == TtsOutcome.spoken) {
        _activeTts = TtsEngine.fishSpeech;
        _notify();
        return true;
      }
    }
    if (outcome == TtsOutcome.interrupted) return true;
    final spoken = outcome == TtsOutcome.spoken;
    _activeTts = spoken ? TtsEngine.systemTts : TtsEngine.none;
    if (outcome == TtsOutcome.noVoice) {
      notice =
          'This phone has no ${language.name} voice, so that part is shown as text. You can add a voice in Android Settings, under Text-to-speech.';
    }
    _notify();
    if (outcome == TtsOutcome.failed) {
      _setError(
          'No voice is available on this phone. Showing the reply as text.');
    }
    return spoken;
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
    _keepHeard();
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
    errorCode = null;
    _notify();
  }

  Future<void> endCall() async {
    _turnId++;
    _turnCancel?.cancel();
    _turnCancel = null;
    _finishConversation();
    sessionPrompt = '';
    _lesson = null;
    final myEnd = _turnId;
    await _stt.stop();
    await _stopAllAudio();
    if (_disposed || myEnd != _turnId) return; // a new call already started
    userMessage = null;
    lyraMessage = null;
    error = null;
    errorCode = null;
    interrupted = false;
    _setState(CallState.idle);
  }

  void _setState(CallState s) {
    if (_disposed) return;
    if (s != CallState.listening) _endOfTurn?.cancel();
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
    _endOfTurn?.cancel();
    _turnCancel?.cancel();
    _stt.stop();
    _fish.dispose();
    _android.dispose();
    if (_ai case final OpenRouterDirectService ai) ai.dispose();
    super.dispose();
  }
}
