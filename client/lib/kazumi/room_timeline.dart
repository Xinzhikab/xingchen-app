import 'package:media_kit/media_kit.dart';

import '../room.dart';
import '../video_log.dart';
import 'room_interface.dart';

// A reconnect may deserialize the same clock sample into a fresh map.
typedef _PlaybackStamp = ({Object? revision, Object? sample});

_PlaybackStamp _stamp(Map playback) => (
  revision: playback['revision'],
  sample:
      playback['serverTime'] ??
      (
        playback['currentTime'],
        playback['isPlaying'] ?? playback['playing'],
        playback['playbackRate'] ?? 1,
      ),
);

/// Keeps clock corrections out of native buffering and invalidates old seeks.
class RoomTimeline {
  RoomTimeline(this.link, {Stopwatch? clock})
    : _clock = clock ?? (Stopwatch()..start());
  final RoomInterface link;
  final Stopwatch _clock;
  _PlaybackStamp? _anchor;
  int _anchorAt = 0;

  // A users-list or queue update can reuse the same playback snapshot. Do not
  // rewind a running video to its last server sample when an overlay changes.
  void observePlayback(Map playback) {
    final stamp = _stamp(playback);
    if (_anchor == stamp) return;
    _anchor = stamp;
    _anchorAt = _clock.elapsedMilliseconds;
  }

  int _age(Room room) => _anchor == _stamp(room.playback)
      ? _clock.elapsedMilliseconds - _anchorAt
      : 0;

  (Object?, bool, double) _command(Room room) => (
    room.playback['revision'],
    room.isPlaying,
    (room.playback['playbackRate'] as num?)?.toDouble() ?? 1,
  );

  (Object?, bool, double)? _startupCommand;
  int? _startupAt;
  int _startupPosition = 0;

  int media3StartPosition(Room room) {
    observePlayback(room.playback);
    final start = link.targetPositionMs(room, elapsedMs: _age(room));
    _lastCommand = _command(room);
    _appliedPlayback = _stamp(room.playback);
    _startupCommand = room.isPlaying ? _lastCommand : null;
    _startupPosition = start;
    _startupAt = null;
    return start;
  }

  // Recheck even when the server sends no new samples during startup.
  bool startupDue(Duration position) =>
      _startupCommand != null &&
      _startupAt != null &&
      _clock.elapsedMilliseconds - _startupAt! >= 2500 &&
      position.inMilliseconds > _startupPosition;

  int _generation = 0;
  void invalidate() {
    _generation++;
    _appliedPlayback = null;
    _startupCommand = null;
    _startupAt = null;
    _resetCorrections();
  }

  static const _cooldownMs = 5000;
  static const _maxCorrections = 2;
  (Object?, bool, double)? _lastCommand;
  // Periodic clock samples may advance currentTime without a new command.
  bool hasNewMedia3Target(Room room) {
    final revision = room.playback['revision'];
    final seconds = room.playback['currentTime'];
    return _lastCommand != null &&
        revision != null &&
        revision != _lastCommand!.$1 &&
        seconds is num &&
        seconds.isFinite &&
        seconds >= 0;
  }

  _PlaybackStamp? _appliedPlayback;
  int _corrections = 0;
  int? _correctedAt;
  bool _awaitingReady = false;

  void _resetCorrections() {
    _corrections = 0;
    _correctedAt = null;
    _awaitingReady = false;
  }

  // MethodChannel acknowledges seekTo before ExoPlayer has finished buffering.
  void media3Ready({Duration? position}) {
    if (_startupCommand != null && _startupAt == null) {
      _startupAt = _clock.elapsedMilliseconds;
      _startupPosition = position?.inMilliseconds ?? _startupPosition;
    }
    if (!_awaitingReady) return;
    _awaitingReady = false;
    _correctedAt = _clock.elapsedMilliseconds;
  }

  Future<void> apply(Player media, Future<void> Function(double) rate) async {
    final ticket = ++_generation;
    if (link.service.recovering.value) return;
    final room = link.current(), playback = room.playback;
    bool active() =>
        ticket == _generation &&
        !link.service.recovering.value &&
        identical(room, link.service.room.value);
    if (playback['isLive'] != true && room.currentFile?['isLive'] != true) {
      final milliseconds =
          (((playback['currentTime'] as num?) ?? 0) * 1000).round() +
          link.delayMs;
      final target = Duration(
        milliseconds: milliseconds < 0 ? 0 : milliseconds,
      );
      final state = media.state;
      if ((!room.isPlaying || !state.buffering) &&
          (state.position - target).inMilliseconds.abs() >
              (room.isPlaying ? 1200 : 150)) {
        await media.seek(target);
      }
      if (!active()) return;
      final speed = (playback['playbackRate'] as num?)?.toDouble() ?? 1;
      if (media.state.rate != speed) await rate(speed);
    }
    if (active() && room.isPlaying != media.state.playing) {
      await (room.isPlaying ? media.play() : media.pause());
    }
  }

  Future<void> applyMedia3({
    required Duration position,
    required bool wantsPlay,
    required bool buffering,
    required bool seekable,
    bool completed = false,
    Duration duration = Duration.zero,
    bool Function()? isCurrent,
    int? elapsedMs,
    required double currentRate,
    required Future<void> Function(Duration) seek,
    required Future<void> Function(double) rate,
    required Future<void> Function() play,
    required Future<void> Function() pause,
  }) async {
    final ticket = ++_generation;
    if (link.service.recovering.value) return;
    final room = link.current(), playback = room.playback;
    bool active() =>
        ticket == _generation &&
        (isCurrent?.call() ?? true) &&
        !link.service.recovering.value &&
        identical(room, link.service.room.value);
    final live =
        playback['isLive'] == true || room.currentFile?['isLive'] == true;
    final seconds = playback['currentTime'];
    final stamp = _stamp(playback);
    // A users-list update after EOF can still carry the pre-EOF clock sample.
    if (completed &&
        (_appliedPlayback == stamp ||
            live ||
            !seekable ||
            buffering ||
            seconds is! num ||
            !seconds.isFinite ||
            seconds < 0)) {
      return;
    }
    if (!live) {
      final expectedRate = (playback['playbackRate'] as num?)?.toDouble() ?? 1;
      // Periodic clock samples share a revision. A new command takes priority
      // even if it arrived during the previous seek's buffering interval.
      final command = _command(room);
      final newTarget = hasNewMedia3Target(room);
      if (_lastCommand != command) _resetCorrections();
      if (_startupCommand != command || completed || startupDue(position)) {
        _startupCommand = null;
      }
      final target = Duration(
        milliseconds: link.targetPositionMs(
          room,
          elapsedMs: elapsedMs ?? _age(room),
        ),
      );
      final end = duration > Duration.zero ? duration : position;
      if (completed && target >= end) return;
      final drift = (position - target).inMilliseconds.abs();
      final needsSeek =
          completed ||
          (buffering && newTarget) ||
          drift > (room.isPlaying ? 1200 : 150);
      final now = _clock.elapsedMilliseconds;
      final cooling = _correctedAt != null && now - _correctedAt! < _cooldownMs;
      if (!buffering && !needsSeek && !cooling && !_awaitingReady) {
        _resetCorrections();
      }
      if (seekable &&
          (!buffering || newTarget) &&
          needsSeek &&
          _startupCommand == null &&
          !_awaitingReady &&
          (completed || (!cooling && _corrections < _maxCorrections))) {
        _corrections++;
        _awaitingReady = true;
        _correctedAt = now; // Also cover seeks that stay READY throughout.
        final reason = completed
            ? '重播'
            : newTarget
            ? '新指令'
            : '时间纠偏';
        VideoLog.instance.add(
          'Media3 同步跳转 · $reason · ${position.inMilliseconds}→${target.inMilliseconds} ms',
        );
        // Consume on dispatch, before another sample can enqueue the same seek.
        final pending = seek(target);
        _lastCommand = command;
        _appliedPlayback = stamp;
        await pending;
      } else if (!buffering && !needsSeek) {
        _lastCommand = command;
        _appliedPlayback = stamp;
      }
      if (!active()) return;
      if ((currentRate - expectedRate).abs() > 0.01) await rate(expectedRate);
    }
    if (active() &&
        (room.isPlaying != wantsPlay || (completed && room.isPlaying))) {
      await (room.isPlaying ? play() : pause());
    }
  }
}

/// One automatic reopen per stall. Growing buffers get a bounded grace period.
class RoomProgress {
  int stalled = 0, unchanged = 0;
  bool retried = false;
  bool exhausted = false;
  int _seekSerial = 0;
  Duration? position, buffer;

  void resetSamples() {
    // Switching engines is not playback progress. Preserve the retry budget.
    exhausted = false;
    stalled = unchanged = 0;
    position = buffer = null;
  }

  bool sample(PlayerState state, {required bool playing}) => sampleMedia3(
    position: state.position,
    buffer: state.buffer,
    completed: state.completed,
    playing: playing,
  );

  bool sampleMedia3({
    required Duration position,
    required Duration buffer,
    required bool completed,
    required bool playing,
    int seekSerial = 0,
    bool advancing = true,
    bool retryingLoad = false,
  }) {
    exhausted = false;
    if (seekSerial != _seekSerial) {
      _seekSerial = seekSerial;
      resetSamples();
    }
    if (!playing ||
        completed ||
        (this.position != null && position != this.position)) {
      stalled = unchanged = 0;
      if (advancing &&
          playing &&
          this.position != null &&
          position > this.position!) {
        retried = false;
      }
    } else {
      stalled++;
      unchanged = this.buffer != null && buffer > this.buffer!
          ? 0
          : unchanged + 1;
    }
    this.position = position;
    this.buffer = buffer;
    if ((unchanged < 24 || retryingLoad) && stalled < 90) return false;
    if (retried) {
      exhausted = true;
      return false;
    }
    retried = true;
    // The caller starts a new attempt and resets samples after logging.
    return true;
  }
}
