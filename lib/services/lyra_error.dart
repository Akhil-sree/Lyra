/// Internal failure categories shared by the AI and TTS services. Only
/// [LyraException.message] is ever shown to the user, so keys, provider bodies
/// and stack traces stay inside the app.
enum LyraErrorCode {
  noInternet,
  openRouterNotConfigured,
  openRouterAuth,
  openRouterRateLimit,
  openRouterCredits,
  openRouterTimeout,
  openRouterUnavailable,
  openRouterBadRequest,
  fishAuth,
  fishTimeout,
  fishUnavailable,
  fishBadAudio,
  ttsFallback,
  cancelled,
  unknown,
}

const creditsMessage =
    'Your AI account has no credits left. Add credits, or choose a free model in Settings.';

/// A provider failure reduced to (code, human message). Never carries a
/// response body, a token or a file path.
class LyraException implements Exception {
  final LyraErrorCode code;
  final String message;

  const LyraException(this.code, this.message);

  @override
  String toString() => message;
}

/// Cooperative cancellation shared by STT/TTS/HTTP turns. Not a
/// Future.cancel: it aborts the in-flight socket so no stale reply can be
/// appended or spoken after the conversation state moved on.
class CancelToken {
  bool _cancelled = false;
  void Function()? _abort;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _abort?.call();
    _abort = null;
  }

  /// [abort] stops the running request, and only that one: the connection
  /// stays usable for the next.
  void attach(void Function() abort) {
    _abort = abort;
    if (_cancelled) abort();
  }

  void detach() {
    _abort = null;
  }
}
