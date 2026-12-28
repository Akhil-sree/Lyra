import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:lyra/services/tts_service.dart';

/// Mimics the parts of AudioPlayer that matter here: nothing sounds until
/// play(), and playerStateStream replays its latest state to new listeners.
class FakePlayer extends Fake implements AudioPlayer {
  final _states = StreamController<PlayerState>.broadcast(sync: true);
  PlayerState _last = PlayerState(false, ProcessingState.idle);
  int plays = 0;
  int stops = 0;
  Object? playError;
  Completer<void>? loading;

  void emit(ProcessingState s) {
    _last = PlayerState(plays > 0, s);
    _states.add(_last);
  }

  @override
  Stream<PlayerState> get playerStateStream => Stream.multi((c) {
        c.add(_last);
        final sub = _states.stream.listen(c.add);
        c.onCancel = sub.cancel;
      });

  @override
  Future<Duration?> setFilePath(String filePath,
      {Duration? initialPosition, bool preload = true, dynamic tag}) async {
    await loading?.future;
    emit(ProcessingState.ready);
    return const Duration(milliseconds: 20);
  }

  @override
  Future<void> play() async {
    plays++;
    if (playError != null) throw playError!;
  }

  // Keeps the last state, as the real player may until the next load.
  @override
  Future<void> stop() async => stops++;
}

void main() {
  late FakePlayer player;
  late JustAudioSink sink;
  setUp(() {
    player = FakePlayer();
    sink = JustAudioSink(
        player: player, playbackGrace: const Duration(milliseconds: 150));
  });

  Future<bool> isDone(Future<void> f) async {
    var done = false;
    f.then((_) => done = true).ignore();
    await pumpEventQueue();
    return done;
  }

  test('starts playback and waits for it to complete', () async {
    final f = sink.playFile('a.wav');
    expect(await isDone(f), isFalse);
    expect(player.plays, 1);
    player.emit(ProcessingState.completed);
    await f;
  });

  test('a second reply is not cut off by the first one\'s completed state',
      () async {
    final first = sink.playFile('a.wav');
    await pumpEventQueue();
    player.emit(ProcessingState.completed);
    await first;

    final second = sink.playFile('b.wav');
    expect(await isDone(second), isFalse);
    expect(player.plays, 2);
    player.emit(ProcessingState.completed);
    await second;
  });

  test('stop resolves playback that is in progress', () async {
    final f = sink.playFile('a.wav');
    await pumpEventQueue();
    await sink.stop();
    await f;
  });

  test('stop while loading means the reply is never played', () async {
    player.loading = Completer<void>();
    final f = sink.playFile('a.wav');
    await pumpEventQueue();
    await sink.stop();
    player.loading!.complete();
    await f;
    expect(player.plays, 0);
  });

  test('a player error is reported so the phone voice can take over', () {
    player.playError = StateError('decoder died');
    expect(sink.playFile('a.wav'), throwsStateError);
  });

  test('playback that never finishes times out instead of hanging', () {
    expect(sink.playFile('a.wav'), throwsA(isA<TimeoutException>()));
  });
}
