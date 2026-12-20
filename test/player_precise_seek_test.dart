import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_playback_target.dart';
import 'package:sw_app/player/player_source_playback.dart';

void main() {
  test('buffer transitions include the time after the last polling tick', () {
    for (var phase = 0; phase < 700; phase += 10) {
      final watch = PlaybackStallWatch();
      bool event(int t, bool waiting) => watch.update(
        1, Duration(milliseconds: t), Duration.zero, waiting,
      );
      for (final start in [1000, 8000]) {
        event(start, true);
        for (var t = start + phase; t < start + 4200; t += 700) {
          expect(event(t, true), isFalse);
        }
        expect(event(start + 4200, false), isFalse);
      }
      event(14000, false);
      event(16000, true);
      expect(watch.retryAfter, const Duration(milliseconds: 3600));
      event(18000, true);
      expect(event(19599, true), isFalse);
      expect(event(19600, true), isTrue, reason: 'phase $phase');
    }
  });

  test('vivo short stalls trigger recovery even with brief forward progress', () {
    final watch = PlaybackStallWatch();
    // First three completed waits after first frame on 3.8.38.
    const waits = [(987, 8069), (9152, 17602), (18768, 24814)];
    var detected = false;
    for (var ms = 0; ms < 25000; ms += 700) {
      final waiting = waits.any((span) => ms >= span.$1 && ms < span.$2);
      final played = waits.fold(ms, (n, span) =>
          n - (ms - span.$1).clamp(0, span.$2 - span.$1).toInt());
      final retry = watch.update(1, Duration(milliseconds: ms),
          Duration(milliseconds: played), waiting);
      if (retry) {
        expect(waiting, isTrue);
        expect(ms, greaterThanOrEqualTo(18768));
        detected = true;
      }
    }
    expect(detected, isTrue);
  });

  test('pause, reconnect and room changes disarm pending short-stall retry', () {
    for (final change in ['pause', 'reconnect', 'room', 'seek']) {
      final watch = PlaybackStallWatch();
      const key = ('room-a', 1, 1);
      for (var ms = 0; ms <= 16000; ms += 500) {
        watch.update(key, Duration(milliseconds: ms), Duration.zero,
            ms % 7000 < 4500);
      }
      expect(watch.retryAfter, const Duration(seconds: 1));
      final next = switch (change) {
        'room' => ('room-b', 1, 1),
        'reconnect' => ('room-a', 2, 1),
        'seek' => ('room-a', 1, 2),
        _ => key,
      };
      expect(watch.update(next, const Duration(milliseconds: 16500),
          Duration.zero, true, active: change != 'pause'), isFalse);
      expect(watch.retryAfter, isNull);
      expect(watch.update(next, const Duration(seconds: 17),
          Duration.zero, true), isFalse);
    }
  });

  test('isolated stalls, new scope, pause and seek never combine', () {
    for (final reset in ['gap', 'scope', 'seek', 'pause']) {
      final watch = PlaybackStallWatch();
      for (var i = 0; i < 30; i++) {
        final t = i + (i >= 14 && reset == 'gap' ? 40 : 0);
        final pos = i ~/ 7 + (i >= 14 && reset == 'seek' ? 60 : 0);
        expect(watch.update(i >= 14 && reset == 'scope' ? 2 : 1,
            Duration(seconds: t), Duration(seconds: pos),
            i % 7 != 6 && i < 20, active: !(reset == 'pause' && i == 13)),
            isFalse, reason: '$reset $i');
      }
    }
  });

  test('one automatic recovery per selected source, not per attempt', () {
    final watch = PlaybackStallWatch();
    expect(watch.takeAutomaticRetry(('room', 1, 'file')), isTrue);
    expect(watch.takeAutomaticRetry(('room', 1, 'file')), isFalse);
    expect(watch.takeAutomaticRetry(('room', 2, 'file')), isTrue);
  });

  PlayerPlaybackTarget target(
    double position, {
    bool playing = false,
    bool live = false,
  }) => PlayerPlaybackTarget.fromSnapshot({
    'currentTime': position,
    'isPlaying': playing,
    'isLive': live,
    'playbackRate': 1.5,
    'serverTime': 1000,
  }, DateTime(2026));

  test(
    'buffer recovery does not repeatedly chase the clock, new seeks still win',
    () {
      final tracker = PlayerPlaybackSeekTracker()..markAligned(1);
      tracker.bufferingStarted();
      for (var i = 0; i < 8; i++) {
        expect(
          tracker.next(
            operation: 1,
            target: target(15 + i.toDouble(), playing: true),
            current: 1,
            duration: 100,
            buffering: false,
            cooling: false,
          ),
          isNull,
        );
      }
      expect(
        tracker
            .next(
              operation: 2,
              target: target(30, playing: true),
              current: 1,
              duration: 100,
              buffering: false,
              cooling: false,
            )
            ?.position,
        30,
      );
    },
  );

  test('an expired playing clock never seeks to EOF, even across reconnects', () {
    final tracker = PlayerPlaybackSeekTracker();
    for (final generation in [1, 2]) {
      tracker.reset();
      for (var i = 0; i < 60; i += 8) {
        expect(tracker.next(
          operation: ('room', generation, 42),
          target: target(34343.0 + i, playing: true),
          current: 3.0 + i,
          duration: 2400,
          buffering: false,
          cooling: false,
        ), isNull);
      }
    }
    expect(tracker.next(
      operation: ('room', 2, 43),
      target: target(12.5),
      current: 59,
      duration: 2400,
      buffering: false,
      cooling: true,
    )?.position, 12.5);
  });

  test('opening beyond EOF resets only a decoder stranded at the end', () {
    const duration = Duration(minutes: 40);
    bool reset(double request, Duration current, {bool completed = false}) =>
        shouldResetExpiredStart(request, duration, current, completed: completed);
    expect(reset(34343, duration), isTrue);
    expect(reset(34343, Duration.zero, completed: true), isTrue);
    expect(reset(34343, Duration.zero), isFalse);
    expect(reset(34343, const Duration(seconds: 45)), isFalse);
    expect(reset(2399.9, duration), isFalse);
    expect(target(2400, playing: true).pastEnd(2400), isTrue);
    expect(target(2400).pastEnd(2400), isFalse);
    expect(target(34343, live: true).pastEnd(2400), isFalse);
    expect(target(34343, playing: true).pastEnd(36000), isFalse);
  });

  test('failed automatic alignment cannot restart a seek and buffer loop', () {
    final tracker = PlayerPlaybackSeekTracker()..markAligned(1);
    ({double position, int token})? tick(int op, double room, double local) =>
        tracker.next(operation: op, target: target(room, playing: true),
          current: local, duration: 2400, buffering: false, cooling: false);
    final first = tick(1, 50, 5)!;
    expect(tracker.complete(first.token), isTrue);
    for (var i = 1; i <= 7; i++) {
      tracker.bufferingStarted();
      for (var t = 0; t < 7; t++) {
        tracker.sampleProgress(Duration(seconds: t), buffering: false,
            now: Duration(seconds: t), rate: 1);
      }
      expect(tick(1, 50.0 + i * 8, 6), isNull);
    }
    expect(tick(2, 9.5, 6)?.position, 9.5);
  });

  test('a new room or reconnect accepts a seek even with the same revision', () {
    final tracker = PlayerPlaybackSeekTracker()..markAligned(('A', 1, 4));
    for (final scope in [('A', 1, 4), ('B', 2, 4), ('A', 3, 4)]) {
      final next = tracker.next(operation: scope, target: target(23, playing: true),
          current: 7, duration: 180, buffering: false, cooling: false);
      expect(next?.position, 23);
      expect(tracker.complete(next!.token), isTrue);
    }
  });

  test('successful alignment permits correction of a later independent drift', () {
    final tracker = PlayerPlaybackSeekTracker()..markAligned(1);
    ({double position, int token})? tick(double room, double local) =>
        tracker.next(operation: 1, target: target(room, playing: true),
          current: local, duration: 2400, buffering: false, cooling: false);
    final first = tick(1, 20)!;
    tracker.complete(first.token);
    expect(tick(2, 2.3), isNull);
    expect(tick(20, 12)?.position, 20);
  });

  test('automatic drift correction resumes after sustained progress', () {
    final tracker = PlayerPlaybackSeekTracker()
      ..markAligned(1)
      ..bufferingStarted();
    for (var i = 0; i <= 6; i++) {
      tracker.sampleProgress(Duration(seconds: i), buffering: false,
          now: Duration(seconds: i), rate: 1);
    }
    expect(
      tracker
          .next(
            operation: 1,
            target: target(15, playing: true),
            current: 6,
            duration: 100,
            buffering: false,
            cooling: false,
          )
          ?.position,
      15,
    );
  });

  test('fast playback recovers after five seconds of real playback', () {
    for (final rate in [0.5, 1.0, 1.5, 2.0, 3.0, 3.5, 4.0]) {
      final tracker = PlayerPlaybackSeekTracker()
        ..markAligned(1)
        ..bufferingStarted();
      for (var ms = 0; ms <= 5600; ms += 700) {
        final position = Duration(milliseconds: (ms * rate).round());
        final recovered = tracker.sampleProgress(position, buffering: false,
            now: Duration(milliseconds: ms), rate: rate);
        expect(recovered, ms == 5600);
        final action = tracker.next(
          operation: 1, target: target(60, playing: true),
          current: position.inMilliseconds / 1000, duration: 100,
          buffering: false, cooling: false,
        );
        expect(action?.position, ms < 5000 ? isNull : equals(60),
            reason: 'rate $rate after $ms ms');
      }
    }
  });

  test('seek jumps and suspended ticks cannot count as continuous playback', () {
    for (final gap in [false, true]) {
      final tracker = PlayerPlaybackSeekTracker()..bufferingStarted();
      for (var i = 0; i <= 9; i++) {
        final offset = i >= 5 ? 12 : 0;
        expect(tracker.sampleProgress(Duration(seconds: i + offset),
            buffering: false, now: Duration(seconds: i + (gap ? offset : 0)),
            rate: 1), isFalse);
      }
    }
  });

  test('media opens directly at the room offset without a second seek', () {
    expect(playbackStartOffset(0, live: false), Duration.zero);
    expect(
      playbackStartOffset(40.125, live: false),
      const Duration(milliseconds: 40125),
    );
    expect(playbackStartOffset(42, live: true), isNull);
    expect(playbackStartOffset(null, live: false), isNull);
    expect(playbackStartOffset(double.nan, live: false), Duration.zero);
    final tracker = PlayerPlaybackSeekTracker()..markAligned('initial');
    final snapshot = target(42, playing: true);
    expect(
      tracker.next(
        operation: 'initial',
        target: snapshot,
        current: 0,
        duration: 100,
        buffering: false,
        cooling: true,
      ),
      isNull,
    );
    expect(
      tracker
          .next(
            operation: 'user seek',
            target: snapshot,
            current: 0,
            duration: 100,
            buffering: false,
            cooling: true,
          )
          ?.position,
      42,
    );
  });

  test('buffer stall offers retry only after 15s without progress in the same playback', () {
    final watch = PlaybackStallWatch();
    bool tick(int sec, {int position = 0, bool waiting = true, int key = 1}) =>
        watch.update(
          key,
          Duration(seconds: sec),
          Duration(seconds: position),
          waiting,
        );
    expect(tick(0), isFalse);
    expect(tick(14), isFalse);
    expect(tick(15), isTrue);
    expect(tick(16, position: 1), isFalse);
    expect(tick(32, position: 1, key: 2), isFalse);
    expect(tick(48, position: 1, key: 2, waiting: false), isFalse);
    expect(tick(49, position: 1, key: 2), isFalse);
  });

  test('paused short seek applies once despite cooldown and stale buffering then rate-only state does not jump', () {
    final tracker = PlayerPlaybackSeekTracker();
    final first = tracker.next(
      operation: (1, 'seek'),
      target: target(3),
      current: 0,
      duration: 9,
      buffering: true,
      cooling: true,
    )!;
    expect(first.position, 3);
    expect(
      tracker.next(
        operation: (1, 'seek'),
        target: target(3),
        current: 0,
        duration: 9,
        buffering: true,
        cooling: true,
      ),
      isNull,
    );
    expect(tracker.complete(first.token), isTrue);
    expect(
      tracker.next(
        operation: (1, 'seek'),
        target: target(3),
        current: 0,
        duration: 9,
        buffering: false,
        cooling: true,
      ),
      isNull,
    );
    expect(
      tracker.next(
        operation: (2, 'rate'),
        target: target(3),
        current: 3,
        duration: 9,
        buffering: false,
        cooling: true,
      ),
      isNull,
    );
    expect(target(3).rate, 1.5);
    final next = tracker.next(
      operation: (3, 'short-seek'),
      target: target(3.25),
      current: 3,
      duration: 9,
      buffering: true,
      cooling: true,
    )!;
    expect(next.position, 3.25);
    tracker.reset();
    expect(tracker.complete(next.token), isFalse);
  });

  test('playing explicit seek follows under 3 seconds and waits for buffering to clear', () {
    final tracker = PlayerPlaybackSeekTracker();
    expect(
      tracker.next(
        operation: 1,
        target: target(.5, playing: true),
        current: 0,
        duration: 9,
        buffering: true,
        cooling: true,
      ),
      isNull,
    );
    final seek = tracker.next(
      operation: 1,
      target: target(.5, playing: true),
      current: 0,
      duration: 9,
      buffering: false,
      cooling: true,
    )!;
    expect(seek.position, .5);
    tracker.complete(seek.token);
    expect(
      tracker.next(
        operation: 1,
        target: target(.5, playing: true),
        current: .5,
        duration: 9,
        buffering: false,
        cooling: false,
      ),
      isNull,
    );
    expect(
      tracker.next(
        operation: 2,
        target: target(3, live: true),
        current: 0,
        duration: 9,
        buffering: false,
        cooling: false,
      ),
      isNull,
    );
  });

  test('new selectionVersion opens at server zero and same-version recovery uses local position', () async {
    final positions = <double>[];
    final now = DateTime(2026);
    final player = PlayerSourcePlayback(
      now: () => now,
      resolve: (_) async => {
        'success': true,
        'mode': 'authorized-direct',
        'url': 'https://synthetic.invalid/video',
        'expiresAt': now
            .add(const Duration(seconds: 120))
            .millisecondsSinceEpoch,
      },
      open: (_, _, position, _) async {
        positions.add(position);
        return true;
      },
      invalidate: () {},
      stop: () {},
    );
    Future<void> sync(int version, bool recover) => player.sync(
      scope: 'room',
      mediaId: 'same-file',
      selectionVersion: version,
      enabled: true,
      isLive: false,
      position: 0,
      recoveryPosition: 3,
      recover: recover,
    );
    await sync(1, false);
    await sync(1, true);
    await sync(2, true);
    expect(positions, [0, 3, 0]);
    player.dispose();
  });
}
