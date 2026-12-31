import 'dart:convert';

import 'package:http/http.dart' as http;

import 'lyra_error.dart';
import 'network_error.dart';
import 'settings_store.dart';

/// Outcome of "Test connection". [message] never contains the key.
class ConnectionResult {
  final bool ok;
  final String message;
  const ConnectionResult(this.ok, this.message);
}

/// Checks the key and the model without generating anything, so a test costs
/// no credits: `GET /key` describes the key, `GET /models` lists the models.
class ConnectionTester {
  final http.Client _client;
  final Duration _timeout;
  ConnectionTester(
      {http.Client? client, Duration timeout = const Duration(seconds: 12)})
      : _client = client ?? http.Client(),
        _timeout = timeout;

  Future<ConnectionResult> test(ApiConfig config) async {
    if (!config.isConfigured) {
      return const ConnectionResult(false, 'Enter your API key first.');
    }
    final host = config.usesOpenRouter ? 'OpenRouter' : 'the AI service';
    try {
      // Other OpenAI-compatible services have no /key, but their model list
      // needs a valid key.
      if (config.usesOpenRouter) {
        final key = await _get(config, '/key');
        final problem = _problem(key, host);
        if (problem != null) return problem;
        final left = _keyLimitLeft(key);
        if (left != null && left <= 0) {
          return const ConnectionResult(false,
              'The key works, but it has reached its spending limit. Raise the limit at openrouter.ai or use another key.');
        }
      }
      final models = await _get(config, '/models');
      final problem = _problem(models, host);
      if (problem != null) return problem;
      final ids = _modelIds(models);
      final model = config.openrouterModel;
      // Variants such as ":nitro" are not all listed; compare the base id too.
      final base = model.split(':').first;
      if (ids.isNotEmpty && !ids.contains(model) && !ids.contains(base)) {
        return ConnectionResult(false,
            'The key works, but the model "$model" was not found. Check the model name.');
      }
      return ConnectionResult(true, 'Connected. Your key works with $model.');
    } catch (e) {
      final known = networkError(e, host: host);
      return ConnectionResult(
          false, known?.message ?? 'Unexpected answer from $host. Try again.');
    }
  }

  Future<http.Response> _get(ApiConfig c, String path) => _client.get(
        Uri.parse('${c.apiBaseUrl}$path'),
        headers: {'Authorization': 'Bearer ${c.apiKey.trim()}'},
      ).timeout(_timeout);

  static ConnectionResult? _problem(http.Response r, String host) {
    final s = r.statusCode;
    if (s >= 200 && s < 300) return null;
    return ConnectionResult(
        false,
        switch (s) {
          401 => 'This API key is not valid. Copy it again from your account.',
          402 => creditsMessage,
          403 =>
            'This key is not allowed to do that. Check its limits and permissions.',
          404 =>
            'No AI service was found at this address. Check the endpoint URL.',
          429 => '$host is limiting requests. Wait a moment and try again.',
          >= 500 => '$host is having problems. Try again shortly.',
          _ => '$host answered with an error ($s).',
        });
  }

  static num? _keyLimitLeft(http.Response r) {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final data = j is Map ? j['data'] : null;
    final left = data is Map ? data['limit_remaining'] : null;
    return left is num ? left : null; // null = no limit on this key
  }

  static Set<String> _modelIds(http.Response r) {
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    final data = j is Map ? j['data'] : null;
    return data is List
        ? {
            for (final m in data)
              if (m is Map && m['id'] is String) m['id'] as String
          }
        : const {};
  }

  void dispose() => _client.close();
}
