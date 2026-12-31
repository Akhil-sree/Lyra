import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyra/services/connection_tester.dart';
import 'package:lyra/services/lyra_error.dart';
import 'package:lyra/services/network_error.dart';
import 'package:lyra/services/openrouter_service.dart';
import 'package:lyra/services/settings_store.dart';

const _key = 'sk-or-v1-very-secret';
const _cfg = ApiConfig(apiKey: _key);

http.Response _json(Object o, [int status = 200]) =>
    http.Response(jsonEncode(o), status);

Future<ConnectionResult> run(
    {http.Response? key,
    http.Response? models,
    Object? error,
    ApiConfig config = _cfg,
    List<http.BaseRequest>? seen}) async {
  final result = await ConnectionTester(client: MockClient((r) async {
    seen?.add(r);
    if (error != null) throw error;
    return r.url.path.endsWith('/key')
        ? key ??
            _json({
              'data': {'limit_remaining': null}
            })
        : models ??
            _json({
              'data': [
                {'id': 'openai/gpt-4o-mini'}
              ]
            });
  })).test(config);
  expect(result.message, isNot(contains('secret')), reason: 'key leaked');
  return result;
}

void main() {
  test('a valid key and model pass, with authenticated requests only',
      () async {
    final seen = <http.BaseRequest>[];
    final r = await run(seen: seen);
    expect(r.ok, isTrue);
    expect(seen.map((s) => s.url.path), ['/api/v1/key', '/api/v1/models']);
    for (final s in seen) {
      expect(s.headers['Authorization'], 'Bearer $_key');
      expect(s.url.toString(), isNot(contains('secret')));
    }
  });

  test('each problem gets its own explanation', () async {
    final cases = {
      await run(key: _json({}, 401)): 'not valid',
      await run(key: _json({}, 402)): 'credits',
      await run(key: _json({}, 403)): 'not allowed',
      await run(key: _json({}, 429)): 'limiting',
      await run(key: _json({}, 503)): 'having problems',
      await run(
          key: _json({
        'data': {'limit_remaining': 0}
      })): 'spending limit',
      await run(
          models: _json({
        'data': [
          {'id': 'other/model'}
        ]
      })): 'not found',
      await run(key: http.Response('<html>', 200)): 'Unexpected answer',
      await run(config: const ApiConfig(apiKey: ' ')): 'Enter your API key',
      await run(error: TimeoutException('x')): 'too long',
      await run(error: const HandshakeException('x')): 'secure connection',
    };
    cases.forEach((r, text) {
      expect(r.ok, isFalse);
      expect(r.message, contains(text));
    });
  });

  test('another OpenAI-compatible endpoint is tested without /key', () async {
    final seen = <http.BaseRequest>[];
    await run(
        seen: seen,
        config: const ApiConfig(
            apiKey: _key, aiBaseUrl: 'https://ai.example.com/v1/'));
    expect(seen.single.url.toString(), 'https://ai.example.com/v1/models');
  });

  test('network messages name the cause and never ask to drop the VPN', () {
    final messages = {
      const SocketException('Failed host lookup: openrouter.ai'): 'DNS',
      const SocketException('Connection timed out'): 'timed out',
      const SocketException('Connection refused'): 'refused',
      const HandshakeException('bad'): 'secure connection',
      const SocketException('Network is unreachable'): 'Wi-Fi or mobile data',
    };
    messages.forEach((e, text) {
      final m = networkError(e)!.message;
      expect(m, contains(text));
      expect(m.toLowerCase(), isNot(contains('vpn')));
    });
    expect(networkError(StateError('bug')), isNull);
  });

  group('chat requests', () {
    const messages = [
      {'role': 'user', 'content': 'hi', 'data': '{"private":1}'}
    ];
    Future<Object?> fail(int status, String detail) async {
      try {
        await OpenRouterDirectService(
                client: MockClient((_) async => _json({
                      'error': {'message': detail}
                    }, status)),
                retryBase: Duration.zero,
                maxRetries: 0)
            .complete(_cfg, messages);
      } on LyraException catch (e) {
        return e.code;
      }
      return null;
    }

    test('credits, budgets and moderation are told apart from a bad key',
        () async {
      expect(await fail(402, 'x'), LyraErrorCode.openRouterCredits);
      expect(await fail(403, 'Key limit exceeded'),
          LyraErrorCode.openRouterCredits);
      expect(await fail(403, 'Input was flagged'),
          LyraErrorCode.openRouterBadRequest);
      expect(await fail(403, 'no'), LyraErrorCode.openRouterAuth);
    });

    test('custom endpoint and per-turn instructions are used; notes stay local',
        () async {
      late http.Request seen;
      await OpenRouterDirectService(client: MockClient((r) async {
        seen = r;
        return _json({
          'choices': [
            {
              'message': {'content': 'ok'}
            }
          ]
        });
      })).complete(
          const ApiConfig(apiKey: _key, aiBaseUrl: 'https://ai.example.com/v1'),
          messages,
          context: const AiContext('BE KIND', maxTokens: 700));
      expect(seen.url.toString(), 'https://ai.example.com/v1/chat/completions');
      final body = jsonDecode(seen.body) as Map;
      expect((body['messages'] as List).first['content'], 'BE KIND');
      expect(body['max_tokens'], 700);
      expect(seen.body, isNot(contains('private')));
      expect(seen.body, isNot(contains('secret')));
    });

    test('a long Retry-After is capped', () async {
      var n = 0;
      final clock = Stopwatch()..start();
      await OpenRouterDirectService(
          retryMax: const Duration(milliseconds: 20),
          client: MockClient((_) async => n++ == 0
              ? http.Response('{}', 429, headers: {'retry-after': '3600'})
              : _json({
                  'choices': [
                    {
                      'message': {'content': 'ok'}
                    }
                  ]
                }))).complete(_cfg, messages);
      expect(n, 2);
      expect(clock.elapsedMilliseconds, lessThan(1500));
    });
  });

  test('endpoint survives storage; older profiles default to OpenRouter',
      () async {
    FlutterSecureStorage.setMockInitialValues({
      'lyra_api_key': 'old-key',
      'lyra_configs': '[{"apiKey":"k","baseUrl":"http://10.0.2.2:8000"}]',
    });
    final store = SettingsStore();
    final old = (await store.loadAll()).single;
    expect(old.usesOpenRouter, isTrue, reason: 'retired field stays ignored');
    await store.saveAll(
        [const ApiConfig(apiKey: 'k', aiBaseUrl: 'https://ai.example.com')], 0);
    expect((await store.load()).apiBaseUrl, 'https://ai.example.com');

    await store.saveAll([], 0);
    const raw = FlutterSecureStorage();
    expect((await raw.readAll()).values.join(), isNot(contains('key')),
        reason: 'deleting a profile removes every copy of the key');
  });
}
