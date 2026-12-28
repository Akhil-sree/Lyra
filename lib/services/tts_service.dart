import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import 'settings_store.dart';

/// Result of one synthesis attempt. [interrupted] is distinct from [failed]
/// because a barge-in must not be mistaken for a broken voice engine — it
/// must not fall back and speak the stale reply.
enum TtsOutcome { spoken, failed, interrupted }

/// Voice engine. PRIMARY = [FishSpeechTtsService], FALLBACK = [AndroidTtsService].
abstract class TtsService {
  String get label;

  /// One-shot per call: build the engine and report whether it can speak.
  Future<bool> prepare(ApiConfig config);

  Future<TtsOutcome> speak(String text, ApiConfig config);

  /// Stops playback and releases anything waiting on it.
  Future<void> stop();

  void dispose();
}

/// Playback surface, so the audio pipeline is testable off-device.
/// ponytail: one implementation, but tests need to observe "played" and
/// "stopped" without the just_audio platform channel.
abstract class AudioSink {
  Future<void> playFile(String path);
  Future<void> stop();
  void dispose();
}

/// Fish Speech — PRIMARY voice.
///
/// Fish S2 needs ~12-24GB VRAM, so it cannot run on a phone. The Android app
/// calls a real internet-reachable Fish Speech endpoint over HTTPS:
/// `POST {base}/v1/tts` on a self-hosted fish-speech api_server.py, or the Fish
/// Audio cloud at https://api.fish.audio. There is no Lyra server in the path,
/// so the phone needs nothing but a network connection.
class FishSpeechTtsService implements TtsService {
  final http.Client _client;
  final AudioSink? _injectedSink;
  final Future<Directory> Function() _tempDir;
  final Duration _timeout;

  AudioSink? _sink;
  int _generation = 0;

  FishSpeechTtsService({
    http.Client? client,
    AudioSink? sink,
    Future<Directory> Function()? tempDir,
    Duration timeout = const Duration(seconds: 30),
  })  : _client = client ?? http.Client(),
        _injectedSink = sink,
        _tempDir = tempDir ?? getTemporaryDirectory,
        _timeout = timeout;

  @override
  String get label => 'fish_speech';

  @override
  Future<bool> prepare(ApiConfig config) async {
    if (!config.fishEnabled) return false;
    if (_sink == null) {
      if (_injectedSink != null) {
        _sink = _injectedSink;
      } else {
        try {
          _sink = JustAudioSink();
        } catch (_) {
          return false;
        }
      }
    }
    // Cloud has no health endpoint worth polling: an API key is the readiness
    // signal, and a wrong key shows up as a failed synthesis with a real
    // reason. A self-hosted server gets one cheap health call per call.
    if (config.fishKey.trim().isNotEmpty) return true;
    final base = config.fishBaseUrl;
    if (base.isEmpty) return false;
    try {
      final res = await _client
          .get(Uri.parse('$base/v1/health'))
          .timeout(const Duration(seconds: 8));
      return res.statusCode == 200;
    } catch (e) {
      _log('fish_unavailable stage=health reason=${e.runtimeType}');
      return false;
    }
  }

  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) async {
    final base = config.fishBaseUrl;
    final sink = _sink;
    if (base.isEmpty || text.trim().isEmpty || sink == null) {
      return TtsOutcome.failed;
    }
    final myGen = ++_generation;
    try {
      final headers = <String, String>{'Content-Type': 'application/json'};
      final key = config.fishKey.trim();
      if (key.isNotEmpty) headers['Authorization'] = 'Bearer $key';
      final body = <String, Object?>{'text': text, 'format': 'wav'};
      final ref = config.ttsVoice.trim();
      if (ref.isNotEmpty) body['reference_id'] = ref;

      final res = await _client
          .post(Uri.parse('$base/v1/tts'),
              headers: headers, body: jsonEncode(body))
          .timeout(_timeout);
      if (myGen != _generation) return TtsOutcome.interrupted;

      if (res.statusCode == 401 || res.statusCode == 403) {
        _log('fish_auth status=${res.statusCode}');
        return TtsOutcome.failed;
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        _log('fish_error status=${res.statusCode}');
        return TtsOutcome.failed;
      }
      final audio = res.bodyBytes;
      if (!_isAudio(res.headers['content-type'] ?? '', audio)) {
        _log('fish_bad_audio content_type=${res.headers['content-type']} bytes=${audio.length}');
        return TtsOutcome.failed;
      }
      if (myGen != _generation) return TtsOutcome.interrupted;

      final dir = await _tempDir();
      final path =
          '${dir.path}/lyra_fish_${DateTime.now().microsecondsSinceEpoch}.wav';
      final file = File(path);
      try {
        await file.writeAsBytes(audio, flush: true);
        await sink.playFile(path);
      } finally {
        // Never leave audio on disk, whatever happened above.
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      _log('fish_ok bytes=${audio.length}');
      return myGen == _generation ? TtsOutcome.spoken : TtsOutcome.interrupted;
    } on TimeoutException {
      _log('fish_timeout');
      return TtsOutcome.failed;
    } on SocketException {
      _log('fish_unavailable stage=connect');
      return TtsOutcome.failed;
    } on http.ClientException {
      _log('fish_unavailable stage=request');
      return TtsOutcome.failed;
    } catch (e) {
      _log('fish_error reason=${e.runtimeType}');
      return TtsOutcome.failed;
    }
  }

  /// An error envelope (JSON/text) with HTTP 200 is not audio. Accept wav and
  /// friends; anything explicitly non-audio is rejected before playback.
  static bool _isAudio(String contentType, List<int> bytes) {
    if (bytes.isEmpty) return false;
    final ct = contentType.toLowerCase();
    if (ct.startsWith('text/') || ct.contains('json') || ct.contains('html')) {
      return false;
    }
    return true;
  }

  @override
  Future<void> stop() async {
    _generation++; // invalidate an in-flight fetch
    try {
      await _sink?.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _generation++;
    _client.close();
    _sink?.dispose();
    _sink = null;
  }

  /// Reason only — no text, no key, no local path.
  static void _log(String message) => developer.log(message, name: 'lyra.tts');
}

/// Android/on-device engine — FALLBACK voice, always available. Keeps the call
/// usable when Fish Speech is unconfigured, unreachable or broken.
class AndroidTtsService implements TtsService {
  FlutterTts? _tts;
  final FlutterTts? _injected;
  final Duration _prepareLimit;
  final Duration Function(String text, double rate) _speakLimit;

  AndroidTtsService({
    FlutterTts? tts,
    Duration prepareLimit = const Duration(seconds: 5),
    Duration Function(String text, double rate) speakLimit = _defaultSpeakLimit,
  })  : _injected = tts,
        _prepareLimit = prepareLimit,
        _speakLimit = speakLimit;

  /// About three times the normal speaking time, so only a stuck engine hits it.
  static Duration _defaultSpeakLimit(String text, double rate) => Duration(
      milliseconds: 15000 + (text.length * 200 * 0.48 / rate).round());

  @override
  String get label => 'flutter_tts';

  @override
  Future<bool> prepare(ApiConfig config) async {
    _tts ??= _injected ?? FlutterTts();
    final tts = _tts!;
    try {
      // The plugin queues calls until an engine binds, which never happens on
      // a phone without one, so the call must not wait on it forever.
      await () async {
        await tts.setLanguage(config.language);
        await tts.setSpeechRate(config.speechRate);
        await tts.setPitch(1.15);
        await tts.setVolume(1.0);
        await tts.awaitSpeakCompletion(true);
      }()
          .timeout(_prepareLimit);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<TtsOutcome> speak(String text, ApiConfig config) async {
    final tts = _tts;
    if (tts == null || text.trim().isEmpty) return TtsOutcome.failed;
    try {
      final result =
          await tts.speak(text).timeout(_speakLimit(text, config.speechRate));
      // 0 is the plugin's failure code; other platforms may return null.
      return result == 0 ? TtsOutcome.failed : TtsOutcome.spoken;
    } catch (e) {
      _log('android_tts_error reason=${e.runtimeType}');
      tts.stop().ignore();
      return TtsOutcome.failed;
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _tts?.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    // Stop first: dropping the reference to a still-speaking engine leaves it
    // talking over the next turn. The platform channel can already be gone,
    // and dispose must not throw, so the future is deliberately unobserved.
    final tts = _tts;
    _tts = null;
    tts?.stop().ignore();
  }

  static void _log(String message) =>
      developer.log(message, name: 'lyra.tts');
}

/// just_audio playback of a local file. One subscription per utterance,
/// cancelled in stop() — an interrupted playback resolves instead of hanging.
class JustAudioSink implements AudioSink {
  final AudioPlayer _player;
  VoidCallback? _pending;

  final Duration _playbackGrace;

  JustAudioSink({
    AudioPlayer? player,
    Duration playbackGrace = const Duration(seconds: 10),
  })  : _player = player ?? AudioPlayer(),
        _playbackGrace = playbackGrace;

  /// Plays [path] to the end. Returns early when [stop] is called and throws
  /// when the player fails, so the caller can fall back to the phone voice.
  @override
  Future<void> playFile(String path) async {
    final done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    void fail(Object e) {
      if (!done.isCompleted) done.completeError(e);
    }

    _pending = finish;
    StreamSubscription<PlayerState>? sub;
    try {
      await _player.stop();
      final length = await _player.setFilePath(path);
      if (done.isCompleted) return; // stopped while loading: stay silent
      // Subscribe only once the new file is loaded. The stream replays its
      // latest state, which until then is the previous reply's "completed".
      sub = _player.playerStateStream.listen((s) {
        if (s.processingState == ProcessingState.completed) finish();
      }, onError: fail);
      // Not awaited: play() may never complete if audio focus is refused, so
      // the time limit below is what guarantees the turn moves on.
      _player.play().catchError(fail);
      await done.future.timeout(
          (length ?? const Duration(minutes: 2)) + _playbackGrace);
    } catch (_) {
      _player.stop().ignore();
      rethrow;
    } finally {
      if (_pending == finish) _pending = null;
      await sub?.cancel();
    }
  }

  @override
  Future<void> stop() async {
    _pending?.call();
    _pending = null;
    try {
      await _player.stop();
    } catch (_) {}
  }

  @override
  void dispose() {
    _pending?.call();
    _pending = null;
    _player.dispose().ignore();
  }
}