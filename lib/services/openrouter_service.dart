import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import '../config.dart';
import 'lyra_error.dart';
import 'lyra_prompt.dart';
import 'settings_store.dart';

/// One conversation turn in, one assistant message out. CallEngine depends on
/// this and not on HTTP, so the turn loop (and its interruption rules) can be
/// exercised without a network.
abstract class AiService {
  Future<String> complete(
    ApiConfig config,
    List<Map<String, String>> messages, {
    List<ApiConfig>? fallbacks,
    CancelToken? cancel,
  });
}

/// Calls OpenRouter straight from the phone. No Lyra server, no PC, no LAN.
///
///   POST {LYRA_OPENROUTER_BASE_URL}/chat/completions
///     Authorization: Bearer (user key stored in secure storage)
///     {model, messages: [system, ...turns], temperature, max_tokens}
///   -> {choices: [{message: {content}}]}
///
/// Retries transient failures only (408/429/5xx + transport), bounded, with
/// exponential backoff + jitter. 400/401/403/404/422 are terminal.
class OpenRouterDirectService implements AiService {
  final http.Client? _injected;
  final Random _rng;
  final Duration _timeout;
  final Duration _connectTimeout;
  final Duration _retryBase;
  final Duration _retryMax;
  final int _maxRetries;

  /// Limit for one reply across every retry and fallback profile. Without it a
  /// slow provider could leave the learner on "Thinking" for minutes.
  final Duration _totalBudget;

  OpenRouterDirectService({
    http.Client? client,
    Random? rng,
    Duration timeout = const Duration(seconds: 45),
    Duration connectTimeout = const Duration(seconds: 10),
    Duration retryBase = const Duration(seconds: 1),
    Duration retryMax = const Duration(seconds: 8),
    int maxRetries = 2,
    Duration totalBudget = const Duration(seconds: 60),
  })  : _injected = client,
        _rng = rng ?? Random(),
        _timeout = timeout,
        _connectTimeout = connectTimeout,
        _retryBase = retryBase,
        _retryMax = retryMax,
        _maxRetries = maxRetries < 0 ? 0 : maxRetries,
        _totalBudget = totalBudget;

  static const double temperature = 0.9;
  static const int maxTokens = 256;
  static const String _replyFallback =
      "Sorry, I didn't catch that. Could you say that again?";

  @override
  Future<String> complete(
    ApiConfig config,
    List<Map<String, String>> messages, {
    List<ApiConfig>? fallbacks,
    CancelToken? cancel,
  }) async {
    final profiles = <ApiConfig>[
      config,
      ...?fallbacks?.where((c) => c.isConfigured && c.apiKey != config.apiKey),
    ];
    LyraException? lastError;
    final clock = Stopwatch()..start();
    for (final profile in profiles) {
      if (lastError != null && clock.elapsed >= _totalBudget) break;
      try {
        return await _send(profile, messages, cancel, clock);
      } on LyraException catch (e) {
        if (e.code == LyraErrorCode.cancelled) rethrow;
        lastError = e;
        if (cancel?.isCancelled == true) break;
      }
    }
    throw lastError ??
        const LyraException(LyraErrorCode.openRouterNotConfigured,
            'OpenRouter API key is missing. Add it in Settings.');
  }

  Future<String> _send(
    ApiConfig config,
    List<Map<String, String>> messages,
    CancelToken? cancel,
    Stopwatch clock,
  ) async {
    if (!config.isConfigured) {
      throw const LyraException(LyraErrorCode.openRouterNotConfigured,
          'OpenRouter API key is missing. Open Settings and add your key.');
    }
    final turns = _window(messages);
    if (!turns.any((m) => m['role'] == 'user')) {
      throw const LyraException(LyraErrorCode.openRouterBadRequest,
          'Nothing to answer yet. Say something first.');
    }
    final model = config.openrouterModel;

    LyraException? lastError;
    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      _throwIfCancelled(cancel);
      if (attempt > 0) {
        _log('retry attempt=$attempt model=$model');
        await Future.delayed(_backoff(attempt));
        _throwIfCancelled(cancel);
      }
      final left = _totalBudget - clock.elapsed;
      if (left <= Duration.zero) break;
      final started = DateTime.now();
      _log('request_start model=$model turns=${turns.length} attempt=$attempt');
      try {
        final res = await _post(
            config, model, turns, cancel, left < _timeout ? left : _timeout);
        _throwIfCancelled(cancel);
        final ms = DateTime.now().difference(started).inMilliseconds;
        // OpenRouter also reports upstream failures as 200 + {"error": ...}.
        final status = _effectiveStatus(res);
        if (status >= 200 && status < 300) {
          final reply = _parseReply(res);
          _log('reply_ok model=$model status=${res.statusCode} ms=$ms');
          return reply;
        }
        _log('http_error status=$status model=$model ms=$ms');
        lastError = _httpError(res, status);
        if (!_isRetryable(status)) throw lastError;
      } on TimeoutException {
        lastError = const LyraException(LyraErrorCode.openRouterTimeout,
            'OpenRouter took too long to answer. Try again.');
      } on SocketException {
        // DNS failure, refused connection, no route: the phone has no usable
        // internet path. The app cannot tell a dead network from a blocked
        // one, so it says the thing it can actually observe.
        lastError = const LyraException(LyraErrorCode.noInternet,
            'Internet connection unavailable. Check Wi-Fi or mobile data.');
      } on TlsException {
        lastError = const LyraException(LyraErrorCode.noInternet,
            'No secure connection to OpenRouter. If this Wi-Fi has a sign-in page, sign in first.');
      } on http.ClientException {
        lastError = const LyraException(LyraErrorCode.noInternet,
            'Internet connection unavailable. Check Wi-Fi or mobile data.');
      } on FormatException {
        throw const LyraException(LyraErrorCode.openRouterUnavailable,
            'OpenRouter sent an unexpected response. Try again.');
      }
    }
    throw lastError ??
        const LyraException(LyraErrorCode.openRouterUnavailable,
            'OpenRouter is temporarily unavailable.');
  }

  /// Last [maxTurns] user/assistant turns. Client-side `system` messages are
  /// dropped: [systemPrompt] is the only prompt Lyra sends.
  static List<Map<String, String>> _window(List<Map<String, String>> messages) {
    final turns = messages
        .where((m) =>
            (m['role'] == 'user' || m['role'] == 'assistant') &&
            (m['content']?.trim().isNotEmpty == true))
        .toList();
    return turns.length > maxTurns
        ? turns.sublist(turns.length - maxTurns)
        : turns;
  }

  Future<http.Response> _post(
    ApiConfig config,
    String model,
    List<Map<String, String>> turns,
    CancelToken? cancel,
    Duration limit,
  ) async {
    final body = <String, Object?>{
      'model': model,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        ...turns,
      ],
      'temperature': temperature,
      'max_tokens': maxTokens,
    };
    final request = http.Request(
        'POST', Uri.parse('${LyraConfig.openrouterBaseUrl}/chat/completions'))
      ..headers['Content-Type'] = 'application/json'
      ..headers['Authorization'] = 'Bearer ${config.apiKey.trim()}'
      ..headers['X-Title'] = 'Lyra'
      ..body = jsonEncode(body);

    // Injected clients (tests) are reused and never closed by cancel.
    // In production each request owns its client so cancel() can drop the
    // socket mid-flight.
    final client = _injected ?? _newClient();
    cancel?.attach(client);
    try {
      // Timed out here, not in the caller, so `finally` also closes the socket.
      return await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(limit);
    } finally {
      cancel?.detach();
      if (_injected == null) client.close();
    }
  }

  /// ponytail: Dart's HttpClient has no connection-pool timeout, so
  /// connectionTimeout is the closest knob to the connect/pool phase. The
  /// request/read budget is enforced by the timeout in [_post].
  http.Client _newClient() => IOClient(HttpClient()
    ..connectionTimeout = _connectTimeout
    ..idleTimeout = _timeout);

  String _parseReply(http.Response res) {
    final data = jsonDecode(utf8.decode(res.bodyBytes));
    if (data is! Map) throw const FormatException('not an object');
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty) return _replyFallback;
    final first = choices.first;
    final message = first is Map ? first['message'] : null;
    final content = message is Map ? _text(message['content']) : '';
    if (content.trim().isEmpty) return _replyFallback;
    return content.trim();
  }

  /// The HTTP status, or the provider's own code when a 200 carries an error
  /// instead of a reply.
  static int _effectiveStatus(http.Response res) {
    if (res.statusCode < 200 || res.statusCode >= 300) return res.statusCode;
    try {
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      if (data is Map && data['error'] != null && data['choices'] == null) {
        final error = data['error'];
        final code = error is Map ? int.tryParse('${error['code']}') : null;
        return code != null && code >= 400 && code < 600 ? code : 502;
      }
    } catch (_) {} // malformed bodies are handled by _parseReply
    return res.statusCode;
  }

  /// OpenAI-style content is a string, but some gateways send content parts.
  static String _text(Object? content) {
    if (content is String) return content;
    if (content is List) {
      return content
          .whereType<Map>()
          .map((p) => p['text'])
          .whereType<String>()
          .join(' ');
    }
    return '';
  }

  LyraException _httpError(http.Response res, int status) {
    final detail = _detail(res);
    switch (status) {
      case 401:
      case 403:
        return LyraException(LyraErrorCode.openRouterAuth,
            'OpenRouter API key is invalid. Check it in Settings.');
      case 429:
        return const LyraException(LyraErrorCode.openRouterRateLimit,
            'OpenRouter rate limit reached. Wait a moment and retry.');
      case 404:
        return LyraException(LyraErrorCode.openRouterBadRequest,
            'Selected model is unavailable. Pick another model in Settings.');
      case 400:
      case 422:
        return LyraException(LyraErrorCode.openRouterBadRequest,
            detail.isEmpty ? 'OpenRouter rejected the request.' : detail);
      case 408:
        return const LyraException(LyraErrorCode.openRouterTimeout,
            'OpenRouter took too long to answer. Try again.');
    }
    if (status >= 500) {
      return const LyraException(LyraErrorCode.openRouterUnavailable,
          'OpenRouter is temporarily unavailable. Try again shortly.');
    }
    return LyraException(LyraErrorCode.openRouterBadRequest,
        detail.isEmpty ? 'OpenRouter returned $status.' : detail);
  }

  /// Provider error text, truncated. Never includes request headers, so it
  /// cannot leak the bearer token.
  static String _detail(http.Response res) {
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      if (body is Map && body['error'] is Map) {
        final msg = (body['error'] as Map)['message'];
        if (msg is String && msg.trim().isNotEmpty) {
        return msg.trim().substring(0, min(msg.trim().length, 200));
      }
      }
    } catch (_) {}
    return '';
  }

  static bool _isRetryable(int status) =>
      status == 408 || status == 429 || status >= 500;

  Duration _backoff(int attempt) {
    final ms = min(_retryBase.inMilliseconds * pow(2, attempt - 1).toInt(),
        _retryMax.inMilliseconds);
    return Duration(milliseconds: ms + _rng.nextInt(250));
  }

  static void _throwIfCancelled(CancelToken? cancel) {
    if (cancel?.isCancelled == true) {
      throw const LyraException(LyraErrorCode.cancelled, 'Request cancelled.');
    }
  }

  /// Structured, secret-free: no key, no Authorization header, no reply text.
  static void _log(String message) => developer.log(message, name: 'lyra.ai');

  void dispose() => _injected?.close();
}