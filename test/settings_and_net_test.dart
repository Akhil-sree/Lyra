import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyra/services/network_status_service.dart';
import 'package:lyra/services/settings_store.dart';

const _cfg = ApiConfig(apiKey: 'sk-user');

void main() {
  group('ApiConfig', () {
    test('is configured by the OpenRouter key, not by any server URL', () {
      expect(const ApiConfig(apiKey: '   ').isConfigured, isFalse);
      expect(const ApiConfig(apiKey: 'sk-or-v1-x').isConfigured, isTrue);
    });

    test('round-trips every provider setting', () {
      const c = ApiConfig(
        apiKey: 'k',
        model: 'm',
        fishUrl: 'https://fish.example.com',
        fishKey: 'fk',
        ttsVoice: 'ref-1',
        speechRate: 0.6,
        language: 'en_GB',
      );
      final back = ApiConfig.fromJson(Map<String, String>.from(c.toJson()));
      expect(back.apiKey, 'k');
      expect(back.model, 'm');
      expect(back.fishUrl, 'https://fish.example.com');
      expect(back.fishKey, 'fk');
      expect(back.ttsVoice, 'ref-1');
      expect(back.speechRate, 0.6);
      expect(back.language, 'en_GB');
    });

    test('keeps an existing key/model/rate/language through an upgrade', () {
      // Shape written by the pre-direct build (FastAPI URL included).
      final c = ApiConfig.fromJson(const {
        'backendUrl': 'http://10.0.2.2:8000',
        'baseUrl': 'http://10.0.2.2:8000',
        'apiKey': 'sk-or-v1-old',
        'model': 'openai/gpt-4o-mini',
        'ttsVoice': 'ref-9',
        'speechRate': '0.55',
        'language': 'en_US',
      });
      expect(c.apiKey, 'sk-or-v1-old');
      expect(c.model, 'openai/gpt-4o-mini');
      expect(c.ttsVoice, 'ref-9');
      expect(c.speechRate, 0.55);
      expect(c.language, 'en_US');
    });

    test('drops the retired Lyra server URL instead of reusing it', () {
      final c = ApiConfig.fromJson(
          const {'backendUrl': 'http://10.0.2.2:8000', 'apiKey': 'k'});
      expect(c.fishUrl, isEmpty);
      expect(c.fishBaseUrl, isEmpty);
      expect(c.fishEnabled, isFalse);
    });

    test('defaults applied when optional fields are absent', () {
      final c = ApiConfig.fromJson(const {'apiKey': 'k'});
      expect(c.speechRate, 0.48);
      expect(c.language, 'en_US');
      expect(c.model, isEmpty);
      expect(c.fishEnabled, isFalse);
    });

    test('a Fish key alone selects the Fish cloud base', () {
      const c = ApiConfig(apiKey: 'k', fishKey: 'fk');
      expect(c.fishEnabled, isTrue);
      expect(c.fishBaseUrl, startsWith('https://'));
      expect(c.fishBaseUrl, isNot(contains('localhost')));
      expect(c.fishBaseUrl, isNot(contains('127.0.0.1')));
    });

    test('an explicit Fish URL wins and loses trailing slashes', () {
      const c = ApiConfig(apiKey: 'k', fishUrl: 'https://fish.example.com///');
      expect(c.fishBaseUrl, 'https://fish.example.com');
    });

    test('model falls back to the build-time default, never hardcoded twice',
        () {
      expect(const ApiConfig(apiKey: 'k').openrouterModel, isNotEmpty);
      expect(const ApiConfig(apiKey: 'k', model: 'my/model').openrouterModel,
          'my/model');
    });

    test('label identifies a profile without exposing the key', () {
      expect(const ApiConfig(apiKey: 'sk-secret').label,
          isNot(contains('secret')));
      expect(const ApiConfig(apiKey: 'k', model: 'm').label, 'm');
    });
  });

  group('NetworkStatusService', () {
    NetworkStatusService svc(http.Client client) =>
        NetworkStatusService(client: client);

    test('online when OpenRouter answers', () async {
      final s = svc(MockClient((req) async {
        expect(req.url.path, '/api/v1/models');
        return http.Response(jsonEncode({'data': []}), 200);
      }));
      expect(await s.probe(_cfg), NetStatus.online);
      s.dispose();
    });

    test('a 401 still proves the route is up', () async {
      final s = svc(MockClient((_) async => http.Response('nope', 401)));
      expect(await s.probe(_cfg), NetStatus.online);
      s.dispose();
    });

    test('providerDown on a 5xx', () async {
      final s = svc(MockClient((_) async => http.Response('boom', 503)));
      expect(await s.probe(_cfg), NetStatus.providerDown);
      s.dispose();
    });

    test('offline on a socket failure', () async {
      final s =
          svc(MockClient((_) async => throw http.ClientException('refused')));
      expect(await s.probe(_cfg), NetStatus.offline);
      s.dispose();
    });

    test('offline on a DNS failure', () async {
      final s =
          svc(MockClient((_) async => throw const SocketException('dns')));
      expect(await s.probe(_cfg), NetStatus.offline);
      s.dispose();
    });

    test('notConfigured without a key and without any request', () async {
      var called = false;
      final s = svc(MockClient((_) async {
        called = true;
        return http.Response('{}', 200);
      }));
      expect(
          await s.probe(const ApiConfig(apiKey: '')), NetStatus.notConfigured);
      expect(called, isFalse);
      s.dispose();
    });

    test('concurrent probes share one request', () async {
      var calls = 0;
      final s = svc(MockClient((_) async {
        calls++;
        await Future.delayed(const Duration(milliseconds: 30));
        return http.Response('{}', 200);
      }));
      final results = await Future.wait([
        s.probe(_cfg),
        s.probe(_cfg),
        s.probe(_cfg),
      ]);
      expect(calls, 1, reason: 'tapping the status line must not fan out');
      expect(results, everyElement(NetStatus.online));
      s.dispose();
    });

    test('a later probe is not blocked by an earlier one', () async {
      var calls = 0;
      final s = svc(MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      }));
      await s.probe(_cfg);
      await s.probe(_cfg);
      expect(calls, 2, reason: 'single-flight, not a permanent cache');
      s.dispose();
    });
  });
}
