import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tts_service.dart';

/// Records what was played and whether the bytes really were on disk.
class FakeSink implements AudioSink {
  final List<String> played = [];
  bool existsAtPlay = false;
  int stops = 0;
  Object? playError;

  @override
  Future<void> playFile(String path) async {
    if (playError != null) throw playError!;
    played.add(path);
    existsAtPlay = File(path).existsSync();
  }

  @override
  Future<void> stop() async => stops++;

  @override
  void dispose() {}
}

const _cloud = ApiConfig(apiKey: 'sk', fishKey: 'fk', ttsVoice: 'ref-1');
const _selfHosted =
    ApiConfig(apiKey: 'sk', fishUrl: 'https://fish.example.com');

late Directory _tmp;

FishSpeechTtsService fish(http.Client client, FakeSink sink,
        {Duration timeout = const Duration(milliseconds: 300)}) =>
    FishSpeechTtsService(
      client: client,
      sink: sink,
      tempDir: () async => _tmp,
      timeout: timeout,
    );

List<int> wavBytes() => List<int>.generate(64, (i) => i % 256);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => _tmp = Directory.systemTemp.createTempSync('lyra_tts'));
  tearDown(() {
    if (_tmp.existsSync()) _tmp.deleteSync(recursive: true);
  });

  group('FishSpeechTtsService', () {
    test('prepares without any request when a cloud key is present', () async {
      var called = false;
      final s = fish(
          MockClient((_) async {
            called = true;
            return http.Response('', 500);
          }),
          FakeSink());
      expect(await s.prepare(_cloud), isTrue);
      expect(called, isFalse);
      s.dispose();
    });

    test('prepares false when Fish is not configured at all', () async {
      final s = fish(MockClient((_) async => http.Response('', 200)), FakeSink());
      expect(await s.prepare(const ApiConfig(apiKey: 'sk')), isFalse);
      s.dispose();
    });

    test('self-hosted server is health-checked once per call', () async {
      final calls = <String>[];
      final s = fish(
          MockClient((req) async {
            calls.add(req.url.path);
            return http.Response('{"status":"ok"}', 200);
          }),
          FakeSink());
      expect(await s.prepare(_selfHosted), isTrue);
      expect(calls, ['/v1/health']);
      s.dispose();
    });

    test('health failure means no Fish for this call', () async {
      final s = fish(MockClient((_) async => http.Response('down', 503)),
          FakeSink());
      expect(await s.prepare(_selfHosted), isFalse);
      s.dispose();
    });

    test('speaks: posts to /v1/tts with auth + reference and plays the audio',
        () async {
      Map<String, dynamic>? body;
      String? auth;
      String? path;
      final sink = FakeSink();
      final s = fish(
          MockClient((req) async {
            path = req.url.toString();
            auth = req.headers['Authorization'];
            body = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response.bytes(
                wavBytes(), 200, headers: {'content-type': 'audio/wav'});
          }),
          sink);
      expect(await s.prepare(_cloud), isTrue);
      expect(await s.speak('Hello there', _cloud), TtsOutcome.spoken);
      expect(path, 'https://api.fish.audio/v1/tts');
      expect(auth, 'Bearer fk');
      expect(body!['text'], 'Hello there');
      expect(body!['format'], 'wav');
      expect(body!['reference_id'], 'ref-1');
      expect(sink.played, hasLength(1));
      expect(sink.existsAtPlay, isTrue, reason: 'bytes must exist while playing');
      s.dispose();
    });

    test('the temp audio file is deleted after playback', () async {
      final sink = FakeSink();
      final s = fish(
          MockClient((_) async => http.Response.bytes(wavBytes(), 200,
              headers: {'content-type': 'audio/wav'})),
          sink);
      final played = await _record(s, sink);
      expect(File(played).existsSync(), isFalse, reason: 'no orphaned temp file');
      expect(_tmp.listSync().whereType<File>(), isEmpty);
      s.dispose();
    });

    test('the temp audio file is deleted even when playback throws', () async {
      final sink = FakeSink()..playError = StateError('decoder died');
      final s = fish(
          MockClient((_) async => http.Response.bytes(wavBytes(), 200,
              headers: {'content-type': 'audio/wav'})),
          sink);
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      expect(_tmp.listSync().whereType<File>(), isEmpty);
      s.dispose();
    });

    test('timeout -> failed (engine falls back)', () async {
      final s = fish(
          MockClient((_) async {
            await Future.delayed(const Duration(seconds: 5));
            return http.Response.bytes(wavBytes(), 200);
          }),
          FakeSink(),
          timeout: const Duration(milliseconds: 60));
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      s.dispose();
    });

    test('transport failure -> failed', () async {
      final s = fish(
          MockClient((_) async => throw http.ClientException('refused')),
          FakeSink());
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      s.dispose();
    });

    test('401 -> failed without ever touching the player', () async {
      final sink = FakeSink();
      final s = fish(MockClient((_) async => http.Response('nope', 401)), sink);
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      expect(sink.played, isEmpty);
      s.dispose();
    });

    test('500 -> failed', () async {
      final s = fish(MockClient((_) async => http.Response('boom', 500)),
          FakeSink());
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      s.dispose();
    });

    test('a JSON error envelope with 200 is rejected as bad audio', () async {
      final sink = FakeSink();
      final s = fish(
          MockClient((_) async => http.Response('{"error":"nope"}', 200,
              headers: {'content-type': 'application/json'})),
          sink);
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      expect(sink.played, isEmpty);
      s.dispose();
    });

    test('empty audio bytes are rejected', () async {
      final sink = FakeSink();
      final s = fish(
          MockClient(
              (_) async => http.Response.bytes([], 200, headers: {'content-type': 'audio/wav'})),
          sink);
      expect(await s.speak('hi', _cloud), TtsOutcome.failed);
      expect(sink.played, isEmpty);
      s.dispose();
    });

    test('stop() during a fetch reports interrupted, not failed', () async {
      final s = fish(
          MockClient((_) async {
            await Future.delayed(const Duration(milliseconds: 120));
            return http.Response.bytes(wavBytes(), 200,
                headers: {'content-type': 'audio/wav'});
          }),
          FakeSink());
      expect(await s.prepare(_cloud), isTrue);
      final fut = s.speak('hi', _cloud);
      await Future.delayed(const Duration(milliseconds: 20));
      await s.stop();
      expect(await fut, TtsOutcome.interrupted);
    });

    test('no Fish base means no request at all', () async {
      var called = false;
      final s = fish(MockClient((_) async {
        called = true;
        return http.Response.bytes(wavBytes(), 200);
      }), FakeSink());
      expect(await s.speak('hi', const ApiConfig(apiKey: 'sk')),
          TtsOutcome.failed);
      expect(called, isFalse);
      s.dispose();
    });

    test('blank text never reaches the provider', () async {
      var called = false;
      final s = fish(MockClient((_) async {
        called = true;
        return http.Response.bytes(wavBytes(), 200);
      }), FakeSink());
      expect(await s.speak('   ', _cloud), TtsOutcome.failed);
      expect(called, isFalse);
      s.dispose();
    });
  });

  group('AndroidTtsService', () {
    test('never touches the network', () async {
      // No FlutterTts engine exists in a unit test, so prepare() reports
      // false instead of pretending it is ready.
      final s = AndroidTtsService();
      expect(await s.speak('hi', const ApiConfig(apiKey: 'k')),
          TtsOutcome.failed);
      expect(await s.prepare(const ApiConfig(apiKey: 'k')), isFalse);
      await s.stop();
      s.dispose();
    });
  });
}

/// Speaks once and returns the path the sink was handed.
Future<String> _record(FishSpeechTtsService s, FakeSink sink) async {
  await s.prepare(_cloud);
  await s.speak('hello', _cloud);
  return sink.played.single;
}