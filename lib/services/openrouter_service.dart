import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'lyra_error.dart';
import 'lyra_prompt.dart';
import 'network_error.dart';
import 'settings_store.dart';
import 'tutor_reply.dart' show spokenSoFar;

/// Per-turn instructions from the tutor. Without them the basic [systemPrompt]
/// is used.
class AiContext {
  final String system;
  final int maxTokens;
  final int maxTurns;

  /// Receives everything written so far, each time more arrives. Once
  /// [spokenSoFar] finds something to say in it, the request no longer fails
  /// or restarts: a broken connection just ends the reply there.
  final void Function(String soFar)? onText;

  /// Ask OpenRouter for the provider that answers soonest. It then ignores
  /// price differences between providers of the same model.
  final bool fastest;

  /// Added to the learner's newest message in the request only.
  final String reminder;
  final double temperature;
  const AiContext(this.system,
      {this.maxTokens = 900,
      this.maxTurns = 20,
      this.onText,
      this.fastest = false,
      this.reminder = '',
      this.temperature = OpenRouterDirectService.temperature});
}

/// One conversation turn in, one assistant message out. CallEngine depends on
/// this and not on HTTP, so the turn loop (and its interruption rules) can be
/// exercised without a network.
abstract class AiService {
  Future<String> complete(
    ApiConfig config,
    List<Map<String, String>> messages, {
    List<ApiConfig>? fallbacks,
    CancelToken? cancel,
    AiContext? context,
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

  /// Longest silence in the middle of a reply that is already arriving.
  final Duration _stallLimit;

  /// How long a kept-open connection may stay silent before it is presumed
  /// dead, as after switching Wi-Fi or VPN.
  final Duration _staleLimit;

  /// One client for the whole session, so the connection stays open between
  /// turns instead of being set up again for each.
  http.Client? _shared;
  bool _connected = false;

  OpenRouterDirectService({
    http.Client? client,
    Random? rng,
    Duration timeout = const Duration(seconds: 45),
    Duration connectTimeout = const Duration(seconds: 10),
    Duration retryBase = const Duration(seconds: 1),
    Duration retryMax = const Duration(seconds: 8),
    int maxRetries = 2,
    Duration totalBudget = const Duration(seconds: 60),
    Duration stallLimit = const Duration(seconds: 8),
    Duration staleLimit = const Duration(seconds: 10),
  })  : _injected = client,
        _rng = rng ?? Random(),
        _timeout = timeout,
        _connectTimeout = connectTimeout,
        _retryBase = retryBase,
        _retryMax = retryMax,
        _maxRetries = maxRetries < 0 ? 0 : maxRetries,
        _totalBudget = totalBudget,
        _stallLimit = stallLimit,
        _staleLimit = staleLimit;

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
    AiContext? context,
  }) async {
    final profiles = <ApiConfig>[
      config,
      ...?fallbacks?.where((c) =>
          c.isConfigured &&
          (c.apiKey != config.apiKey || c.apiBaseUrl != config.apiBaseUrl)),
    ];
    LyraException? lastError;
    final clock = Stopwatch()..start();
    for (final profile in profiles) {
      if (lastError != null && clock.elapsed >= _totalBudget) break;
      try {
        return await _send(profile, messages, cancel, clock, context);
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
    AiContext? context,
  ) async {
    if (!config.isConfigured) {
      throw const LyraException(LyraErrorCode.openRouterNotConfigured,
          'OpenRouter API key is missing. Open Settings and add your key.');
    }
    final turns = _window(messages, context?.maxTurns ?? maxTurns);
    if (!turns.any((m) => m['role'] == 'user')) {
      throw const LyraException(LyraErrorCode.openRouterBadRequest,
          'Nothing to answer yet. Say something first.');
    }
    final reminder = context?.reminder ?? '';
    if (reminder.isNotEmpty && turns.last['role'] == 'user') {
      turns.last['content'] = '${turns.last['content']}\n\n$reminder';
    }
    final model = config.openrouterModel;

    LyraException? lastError;
    Duration? wait;
    for (var attempt = 0; attempt <= _maxRetries; attempt++) {
      _throwIfCancelled(cancel);
      if (attempt > 0) {
        _log('retry attempt=$attempt model=$model');
        await Future.delayed(wait ?? _backoff(attempt));
        wait = null;
        _throwIfCancelled(cancel);
      }
      final left = _totalBudget - clock.elapsed;
      if (left <= Duration.zero) break;
      final started = DateTime.now();
      _log('request_start model=$model turns=${turns.length} attempt=$attempt');
      try {
        final res = await _post(config, model, turns, cancel,
            left < _timeout ? left : _timeout, context);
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
        wait = _retryAfter(res);
      } on LyraException {
        rethrow;
      } on FormatException {
        throw const LyraException(LyraErrorCode.openRouterUnavailable,
            'OpenRouter sent an unexpected response. Try again.');
      } catch (e) {
        _throwIfCancelled(cancel); // cancelling closes the socket
        final known = networkError(e);
        if (known == null) rethrow;
        lastError = known;
      }
    }
    throw lastError ??
        const LyraException(LyraErrorCode.openRouterUnavailable,
            'OpenRouter is temporarily unavailable.');
  }

  /// Last [limit] user/assistant turns. Client-side `system` messages are
  /// dropped: [systemPrompt] is the only prompt Lyra sends.
  static List<Map<String, String>> _window(
      List<Map<String, String>> messages, int limit) {
    final turns = messages
        .where((m) =>
            (m['role'] == 'user' || m['role'] == 'assistant') &&
            (m['content']?.trim().isNotEmpty == true))
        // Only these two fields leave the phone; saved notes stay local.
        .map((m) => {'role': m['role']!, 'content': m['content']!})
        .toList();
    return turns.length > limit ? turns.sublist(turns.length - limit) : turns;
  }

  /// Sends one request. A connection kept from an earlier turn can have died
  /// unnoticed; then the request goes out once more on a new one, at once.
  Future<http.Response> _post(
    ApiConfig config,
    String model,
    List<Map<String, String>> turns,
    CancelToken? cancel,
    Duration limit,
    AiContext? context,
  ) async {
    final reused = _connected;
    final clock = Stopwatch()..start();
    try {
      return await _attempt(config, model, turns, cancel, limit, context,
          reused: reused);
    } catch (_) {
      if (cancel?.isCancelled == true) rethrow;
      _dropConnection();
      final left = limit - clock.elapsed;
      if (!reused || left <= Duration.zero) rethrow;
      _log('reconnect after_ms=${clock.elapsedMilliseconds}');
      return _attempt(config, model, turns, cancel, left, context,
          reused: false);
    }
  }

  void _dropConnection() {
    _connected = false;
    _shared?.close();
    _shared = null;
  }

  Future<http.Response> _attempt(
    ApiConfig config,
    String model,
    List<Map<String, String>> turns,
    CancelToken? cancel,
    Duration limit,
    AiContext? context, {
    required bool reused,
  }) async {
    final body = <String, Object?>{
      'model': model,
      'messages': [
        {'role': 'system', 'content': context?.system ?? systemPrompt},
        ...turns,
      ],
      'temperature': context?.temperature ?? temperature,
      'max_tokens': context?.maxTokens ?? maxTokens,
      if (context?.onText != null) 'stream': true,
      // A model name ending in one of these already chooses its provider.
      if (context?.fastest == true &&
          config.usesOpenRouter &&
          !RegExp(r':(nitro|floor)$').hasMatch(model))
        'provider': {'sort': 'latency'},
    };
    final abort = Completer<void>();
    void stop() {
      if (!abort.isCompleted) abort.complete();
    }

    final request = http.AbortableRequest(
        'POST', Uri.parse('${config.apiBaseUrl}/chat/completions'),
        abortTrigger: abort.future)
      ..headers['Content-Type'] = 'application/json'
      ..headers['Authorization'] = 'Bearer ${config.apiKey.trim()}'
      ..headers['X-Title'] = 'Lyra'
      ..body = jsonEncode(body);

    final client = _injected ?? (_shared ??= _newClient());
    cancel?.attach(stop);
    final written = StringBuffer();
    var open = true;
    try {
      var sent = client.send(request);
      // Streams answer quickly, if only with a keep-alive.
      if (reused && context?.onText != null) {
        sent = sent.timeout(_staleLimit);
      }
      return await sent.then((res) {
        _connected = true;
        final type = res.headers['content-type'] ?? '';
        // Errors, and endpoints that cannot stream, answer in one piece.
        if (context?.onText == null || !type.contains('event-stream')) {
          return http.Response.fromStream(res);
        }
        return _receive(res, written, (soFar) {
          if (open && cancel?.isCancelled != true) context!.onText!(soFar);
        });
      }).timeout(limit);
    } catch (_) {
      stop(); // timed out or broken: free the socket
      // Whatever was already spoken stands; asking again would repeat it.
      final spoken = spokenSoFar('$written').text;
      if (spoken.isEmpty || cancel?.isCancelled == true) rethrow;
      _log('stream_cut chars=${spoken.length}');
      return _whole(spoken);
    } finally {
      open = false;
      cancel?.detach();
    }
  }

  /// Collects a streamed reply into the ordinary response shape, so status,
  /// error and reply handling stay the same for both.
  Future<http.Response> _receive(http.StreamedResponse res,
      StringBuffer written, void Function(String soFar) onText) async {
    final lines = res.stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .timeout(_stallLimit, onTimeout: (sink) {
      if (written.isNotEmpty) sink.addError(TimeoutException('stalled'));
    });
    final events = StreamIterator(lines);
    while (await events.moveNext()) {
      final line = events.current;
      if (!line.startsWith('data:')) continue; // blank lines and keep-alives
      final data = line.substring(5).trim();
      if (data == '[DONE]') {
        // Read to the very end without waiting for it: a connection with
        // unread data cannot be used again.
        _drain(events).ignore();
        break;
      }
      final Object? event;
      try {
        event = jsonDecode(data);
      } on FormatException {
        continue;
      }
      if (event is! Map) continue;
      if (event['error'] != null) {
        events.cancel().ignore();
        final spoken = spokenSoFar('$written').text;
        if (spoken.isNotEmpty) return _whole(spoken);
        return http.Response.bytes(
            utf8.encode(jsonEncode({'error': event['error']})), 200);
      }
      final choices = event['choices'];
      final first =
          choices is List && choices.isNotEmpty ? choices.first : null;
      final delta = first is Map ? first['delta'] : null;
      final text = delta is Map ? _text(delta['content']) : '';
      if (text.isEmpty) continue;
      written.write(text);
      onText('$written');
    }
    return _whole('$written');
  }

  static Future<void> _drain(StreamIterator<String> events) async {
    try {
      while (await events.moveNext().timeout(const Duration(seconds: 2))) {}
    } finally {
      await events.cancel();
    }
  }

  static http.Response _whole(String text) => http.Response.bytes(
      utf8.encode(jsonEncode({
        'choices': [
          {
            'message': {'content': text}
          }
        ]
      })),
      200);

  /// ponytail: Dart's HttpClient has no connection-pool timeout, so
  /// connectionTimeout is the closest knob to the connect/pool phase. The
  /// request/read budget is enforced by the timeout in [_post].
  http.Client _newClient() => IOClient(HttpClient()
    ..connectionTimeout = _connectTimeout
    ..idleTimeout = const Duration(seconds: 90));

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
      case 402:
        return const LyraException(
            LyraErrorCode.openRouterCredits, creditsMessage);
      case 403
          when RegExp(r'limit|budget|credit|quota', caseSensitive: false)
              .hasMatch(detail):
        return const LyraException(LyraErrorCode.openRouterCredits,
            'This API key has reached its spending limit. Raise it or use another key.');
      case 403
          when RegExp(r'moderat|flagged|guardrail|policy', caseSensitive: false)
              .hasMatch(detail):
        return const LyraException(LyraErrorCode.openRouterBadRequest,
            'The AI provider declined that message. Try saying it another way.');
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

  /// The provider's own waiting time, when it is short enough to wait for.
  Duration? _retryAfter(http.Response res) {
    final s = int.tryParse(res.headers['retry-after'] ?? '');
    if (s == null || s < 0) return null;
    final wait = Duration(seconds: s);
    return wait < _retryMax ? wait : _retryMax;
  }

  static void _throwIfCancelled(CancelToken? cancel) {
    if (cancel?.isCancelled == true) {
      throw const LyraException(LyraErrorCode.cancelled, 'Request cancelled.');
    }
  }

  /// Structured, secret-free: no key, no Authorization header, no reply text.
  static void _log(String message) => developer.log(message, name: 'lyra.ai');

  void dispose() {
    _injected?.close();
    _dropConnection();
  }
}
