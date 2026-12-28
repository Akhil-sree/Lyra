import 'dart:async';

import 'package:speech_to_text/speech_to_text.dart';

/// Speech-recognition surface used by CallEngine. Exists so the turn state
/// machine (barge-in, stale-reply rejection, one request per turn) can be
/// driven in tests without the Android recognizer.
abstract class SpeechPort {
  /// Requests the OS permission and initialises the recognizer. [onError] is
  /// invoked when the OS recognizer drops out; recovery policy belongs to the
  /// caller, which knows the current call state.
  Future<bool> initialize({void Function()? onError});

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

  @override
  Future<bool> initialize({void Function()? onError}) =>
      _stt.initialize(onError: (e) => onError?.call());

  @override
  Future<void> listen({
    required String locale,
    required void Function(String words, bool isFinal) onResult,
  }) async {
    try {
      await _stt.listen(
        onResult: (r) => onResult(r.recognizedWords.trim(), r.finalResult),
        listenOptions: SpeechListenOptions(
          cancelOnError: false,
          partialResults: true,
          pauseFor: const Duration(seconds: 5),
          localeId: locale,
        ),
      );
    } catch (_) {
      // Some devices throw when the mic is already open; the caller relistens.
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _stt.stop();
    } catch (_) {}
  }
}