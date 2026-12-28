import 'package:http/http.dart' as http;

/// Internal failure categories shared by the AI and TTS services. Only
/// [LyraException.message] is ever shown to the user, so keys, provider bodies
/// and stack traces stay inside the app.
enum LyraErrorCode {
  noInternet,
  openRouterNotConfigured,
  openRouterAuth,
  openRouterRateLimit,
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
  http.Client? _client;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    try {
      _client?.close();
    } catch (_) {}
    _client = null;
  }

  void attach(http.Client c) {
    _client = c;
    if (_cancelled) c.close();
  }

  void detach() {
    _client = null;
  }
}