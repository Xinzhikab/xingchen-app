import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_local_measurements.dart';
import 'package:sw_app/player/player_playback_target.dart';

void main() {
  test('projected serverTime avoids double advancement and ignores wall clock skew', () {
    final received = DateTime(2026, 12, 18);
    final snapshot = <String, dynamic>{
      'isPlaying': true,
      'currentTime': 900,
      'playbackRate': 1.5,
      'updatedAt': received
          .subtract(const Duration(minutes: 10))
          .millisecondsSinceEpoch,
      'serverTime': received.millisecondsSinceEpoch,
    };
    final initial = PlayerPlaybackTarget.fromSnapshot(snapshot, received);
    expect(initial.position, 900);
    final next = PlayerPlaybackTarget.fromSnapshot(
      snapshot,
      received.add(const Duration(days: 2)),
      sinceReceived: const Duration(seconds: 20),
    );
    expect(next.position, 930);
    final skewBehind = PlayerPlaybackTarget.fromSnapshot(
      snapshot,
      received.subtract(const Duration(days: 2)),
      sinceReceived: const Duration(seconds: 20),
    );
    expect(skewBehind.position, 930);
    final seekSnapshot = {
      ...snapshot,
      'currentTime': 100,
      'serverTime': received
          .add(const Duration(seconds: 20))
          .millisecondsSinceEpoch,
    };
    final seek = PlayerPlaybackTarget.fromSnapshot(
      seekSnapshot,
      received,
      sinceReceived: Duration.zero,
    );
    expect(seek.position, 100);
    expect(
      seek.seekPosition(
        current: 100,
        duration: 1000,
        buffering: false,
        cooling: false,
      ),
      isNull,
    );
    final tick = PlayerPlaybackTarget.fromSnapshot(
      seekSnapshot,
      received,
      sinceReceived: const Duration(seconds: 2),
    );
    expect(tick.position, 103);
    expect(
      tick.seekPosition(
        current: 103,
        duration: 1000,
        buffering: false,
        cooling: false,
      ),
      isNull,
    );
  });
  test('only verified Android rendered event is eligible, web readiness remains missing', () {
    expect(hasVerifiedPlayerFrameSignal(web: true, android: true), isFalse);
    expect(hasVerifiedPlayerFrameSignal(web: false, android: false), isFalse);
    expect(hasVerifiedPlayerFrameSignal(web: false, android: true), isTrue);
  });
  test(
    'aggregate nearest-rank percentiles and failure rate retain no identifiers',
    () {
      var clock = Duration.zero;
      final bench = PlayerLocalMeasurements(elapsed: () => clock);
      final scope = Object();
      for (var i = 1; i <= 20; i++) {
        final operation = 'random-$i';
        clock = Duration.zero;
        bench.begin(operation, scope);
        clock = Duration(milliseconds: i);
        bench.peerState(operation, scope);
      }
      bench.failed('random-20');
      final summary = bench.snapshot();
      expect(summary['samples'], 20);
      expect(summary['peerStateP50Ms'], 10);
      expect(summary['peerStateP95Ms'], 19);
      expect(summary['failureRate'], .05);
      expect(summary['renderedFrameSamples'], 0);
      expect(summary.toString(), isNot(contains('random-')));
    },
  );
  test(
    'peer state and rendered frame have separate measured p50/p95',
    () async {
      var clock = Duration.zero;
      final bench = PlayerLocalMeasurements(elapsed: () => clock);
      final room = Object();
      bench.begin('random-operation', room);
      clock = const Duration(milliseconds: 20);
      expect(bench.peerState('random-operation', Object()), isNull);
      final ticket = bench.peerState('random-operation', room)!;
      final rendered = Completer<void>();
      final pending = bench.firstRenderedFrame(
        ticket,
        rendered.future,
        () => true,
      );
      // Metadata or downloaded bytes cannot complete the renderer's signal.
      clock = const Duration(milliseconds: 80);
      expect(bench.snapshot()['renderedFrameSamples'], 0);
      clock = const Duration(milliseconds: 100);
      rendered.complete();
      await pending;
      final result = bench.snapshot();
      expect(result['peerStateP50Ms'], 20);
      expect(result['renderedFrameP95Ms'], 100);
      expect(result.toString(), isNot(contains('random-operation')));
    },
  );

  test(
    'stale render, missing signal and failed operations never invent frames',
    () async {
      var clock = Duration.zero;
      final bench = PlayerLocalMeasurements(elapsed: () => clock, capacity: 2);
      final room = Object();
      bench.begin('old', room);
      final ticket = bench.peerState('old', room)!;
      await bench.firstRenderedFrame(ticket, Future.value(), () => false);
      expect(bench.snapshot()['renderedFrameP50Ms'], isNull);
      bench.begin('timeout', room);
      clock = const Duration(seconds: 30);
      bench.expirePending(const Duration(seconds: 30));
      expect(bench.snapshot()['failed'], 1);
      bench.begin('replacement', room);
      expect(bench.snapshot()['samples'], 2);
      expect(bench.peerState('old', room), isNull);
    },
  );

  test('server snapshot restores pause, seek and rate independently of local old position', () {
    final now = DateTime(2026, 12, 18);
    final paused = PlayerPlaybackTarget.fromSnapshot({
      'isPlaying': false,
      'currentTime': 60,
      'playbackRate': 1.5,
      'updatedAt': now
          .subtract(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
    }, now);
    expect(paused.playing, isFalse);
    expect(paused.position, 60);
    expect(paused.rate, 1.5);
    expect(
      paused.seekPosition(
        current: 800,
        duration: 300,
        buffering: false,
        cooling: false,
      ),
      60,
    );
    final playing = PlayerPlaybackTarget.fromSnapshot({
      'isPlaying': true,
      'currentTime': 60,
      'playbackRate': 2,
      'updatedAt': now
          .subtract(const Duration(seconds: 5))
          .millisecondsSinceEpoch,
    }, now);
    expect(playing.position, 70);
    expect(
      playing.seekPosition(
        current: 0,
        duration: 300,
        buffering: true,
        cooling: false,
      ),
      isNull,
    );
    expect(
      playing.seekPosition(
        current: 0,
        duration: 300,
        buffering: false,
        cooling: true,
      ),
      isNull,
    );
  });

  test('live snapshot permits pause and rate while never issuing seek', () {
    final live = PlayerPlaybackTarget.fromSnapshot({
      'isLive': true,
      'isPlaying': false,
      'playbackRate': 1.25,
      'currentTime': 900,
    }, DateTime(2026));
    expect(live.playing, isFalse);
    expect(live.rate, 1.25);
    expect(
      live.seekPosition(
        current: 0,
        duration: 1000,
        buffering: false,
        cooling: false,
        force: true,
      ),
      isNull,
    );
  });
}
