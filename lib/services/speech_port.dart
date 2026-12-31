import 'dart:async';

import 'package:speech_to_text/speech_to_text.dart';

/// Speech-recognition surface used by CallEngine. Exists so the turn state
/// machine (barge-in, stale-reply rejection, one request per turn) can be
/// driven in tests without the Android recognizer.
abstract class SpeechPort {
  /// Requests the OS permission and initialises the recognizer. [onError] is
  /// invoked when the OS recognizer drops out, [onDone] when it closes a
  /// session by itself, which after silence happens without any error or
  /// result. Recovery policy belongs to the caller, which knows the call state.
  Future<bool> initialize({void Function()? onError, void Function()? onDone});

  /// The recognizer's last error code, e.g. `error_language_not_supported`.
  String? get lastError;

  /// Whether a session is open right now.
  bool get isListening;

  /// Starts listening. [onResult] fires for partial and final results.
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onResult,
  });

  Future<void> stop();
}

/// speech_to_text wrapper.
class PlatformSpeechPort implements SpeechPort {
  final SpeechToText _stt = SpeechToText();

  void Function()? _onError;

  @override
  String? lastError;

  @override
  Future<bool> initialize({void Function()? onError, void Function()? onDone}) {
    _onError = onError;
    return _stt.initialize(
      onError: (e) {
        lastError = e.errorMsg;
        onError?.call();
      },
      onStatus: (s) {
        if (s == SpeechToText.doneStatus) onDone?.call();
      },
    );
  }

  @override
  bool get isListening => _stt.isListening;

  @override
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onResult,
  }) async {
    lastError = null;
    try {
      await _stt.listen(
        onResult: (r) => onResult(r.recognizedWords.trim(), r.finalResult),
        listenOptions: SpeechListenOptions(
          cancelOnError: false,
          partialResults: true,
          // Only an upper limit: CallEngine ends the turn sooner, after the
          // learner's chosen wait.
          pauseFor: const Duration(seconds: 5),
          localeId: locale,
        ),
      );
    } catch (_) {
      // Some devices throw when the mic is already open: report a dropout so
      // the caller reopens it instead of waiting on a mic that never started.
      _onError?.call();
    }
  }

  @override
  Future<void> stop() async {
    try {
      // A stuck recognizer must not hold up the reply.
      await _stt.stop().timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}
