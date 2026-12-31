import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:lyra/services/settings_store.dart';
import 'package:lyra/services/tts_service.dart';

class FakeFlutterTts extends Fake implements FlutterTts {
  bool stuck = false;
  dynamic result = 1;
  int stops = 0;
  void Function()? started;

  @override
  void setStartHandler(void Function() callback) => started = callback;

  Future<dynamic> _reply([dynamic value = 1]) =>
      stuck ? Completer<dynamic>().future : Future.value(value);

  @override
  Future<dynamic> setLanguage(String language) => _reply();
  @override
  Future<dynamic> setSpeechRate(double rate) => _reply();
  @override
  Future<dynamic> setPitch(double pitch) => _reply();
  @override
  Future<dynamic> setVolume(double volume) => _reply();
  @override
  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) => _reply();
  @override
  Future<dynamic> speak(String text, {bool focus = false}) => _reply(result);
  @override
  Future<dynamic> stop() async => stops++;
}

void main() {
  const cfg = ApiConfig(apiKey: 'k');
  late FakeFlutterTts tts;
  late AndroidTtsService service;
  setUp(() {
    tts = FakeFlutterTts();
    service = AndroidTtsService(
        tts: tts,
        prepareLimit: const Duration(milliseconds: 30),
        speakLimit: (_, __) => const Duration(milliseconds: 30));
  });

  test('a working engine speaks', () async {
    expect(await service.prepare(cfg), isTrue);
    expect(await service.speak('hello', cfg), TtsOutcome.spoken);
  });

  test('a phone without an engine is reported instead of waiting forever',
      () async {
    tts.stuck = true;
    expect(await service.prepare(cfg), isFalse);
  });

  test('an engine that never finishes is stopped and reported', () async {
    await service.prepare(cfg);
    tts.stuck = true;
    expect(await service.speak('hello', cfg), TtsOutcome.failed);
    expect(tts.stops, 1);
  });

  test('the plugin failure code counts as failed', () async {
    await service.prepare(cfg);
    tts.result = 0;
    expect(await service.speak('hello', cfg), TtsOutcome.failed);
  });

  test('Android 11+ is told the app uses the voice engine', () {
    expect(File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
        contains('android.intent.action.TTS_SERVICE'));
  });
}
