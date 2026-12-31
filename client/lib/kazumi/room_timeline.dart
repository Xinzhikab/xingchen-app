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
  RoomTimeline(this.link, {Stopwatch? clock, this.isBackgroundPaused})
    : _clock = clock ?? (Stopwatch()..start());
  final RoomInterface link;
  final bool Function()? isBackgroundPaused;
  bool get backgroundPaused => isBackgroundPaused?.call() ?? false;
  Object? _realignment;
  bool get needsRealignment => _realignment != null;

  // Keep the request through recovery, gesture completion and unavailable
  // seek maps. An older in-flight seek cannot consume a newer rejection.
  void forceRealign() {
    resetLocalIntent();
    _realignment = Object();
  }

  final Stopwatch _clock;
  _PlaybackStamp? _anchor;
  int _anchorAt = 0;
  int? _anchorPosition, _anchorServerTime, _revisionJumpMs;
  double _anchorRate = 0;
  Object? _openingRevision, _dispatchedSeekRevision;
  ({Object token, Object? revision})? _inFlightSeek;
  bool _pendingSeek = false;

  // A users-list or queue update can reuse the same playback snapshot. Do not
  // rewind a running video to its last server sample when an overlay changes.
  void observePlayback(Map playback) {
    final stamp = _stamp(playback);
    // A following pause or speed update can replace the snapshot before sync.
    if (_lastCommand != null && _explicitSeek(playback)) _pendingSeek = true;
    if (_anchor == stamp) return;
    final now = _clock.elapsedMilliseconds;
    final seconds = playback['currentTime'];
    final milliseconds = seconds is num ? seconds * 1000 : null;
    final position =
        milliseconds != null && milliseconds.isFinite && milliseconds >= 0
        ? milliseconds.round()
        : null;
    final serverTime = playback['serverTime'];
    final serverMs = serverTime is int ? serverTime : null;
    // Compare at the new sample's timestamp, before replacing the old clock.
    // Keep the jump across same-revision ticks until the timeline is seekable.
    if (_anchor?.revision != stamp.revision) {
      final elapsed =
          serverMs != null &&
              _anchorServerTime != null &&
              serverMs >= _anchorServerTime!
          ? serverMs - _anchorServerTime!
          : now - _anchorAt;
      _revisionJumpMs = position == null || _anchorPosition == null
          ? null
          : position - _anchorPosition! - (elapsed * _anchorRate).round();
    }
    _anchor = stamp;
    _anchorAt = now;
    _anchorPosition = position;
    _anchorServerTime = serverMs;
    _anchorRate = (playback['isPlaying'] ?? playback['playing']) == true
        ? _rate(playback)
        : 0;
  }

  int _age(Room room) => _anchor == _stamp(room.playback)
      ? _clock.elapsedMilliseconds - _anchorAt
      : 0;

  (Object?, bool, double) _command(Room room) =>
      (room.playback['revision'], room.isPlaying, _rate(room.playback));

  static double _rate(Map playback) {
    final rate = playback['playbackRate'];
    return rate is num && rate.isFinite && rate > 0 ? rate.toDouble() : 1;
  }

  (Object?, bool, double)? _startupCommand;
  int? _startupAt;
  int _startupPosition = 0;
  bool _pendingStartup = false;

  int media3StartPosition(Room room) {
    invalidate();
    observePlayback(room.playback);
    final start = link.targetPositionMs(room, elapsedMs: _age(room));
    _lastCommand = _command(room);
    _openingRevision = room.playback['revision'];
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
      (!_startupCommand!.$2 ||
          (_clock.elapsedMilliseconds - _startupAt! >= 2500 &&
              position.inMilliseconds > _startupPosition));

  int _generation = 0;
  void invalidate() {
    _lastCommand = null;
    _realignment = null;
    _openingRevision = _dispatchedSeekRevision = null;
    _inFlightSeek = null;
    _pendingSeek = false;
    _revisionJumpMs = null;
    _hardSeekAt = _lastHardSeekReadyAt = null;
    _rebufferCount = 0;
    _rebuffering = false;
    _recoveredAt = null;
    _seekEstimateMs = 750;
    _manualRateCommands = 0;
    _manualRateScope = null;
    resetLocalIntent();
  }

  void resetLocalIntent() {
    _generation++;
    _pendingStartup = false;
    _appliedPlayback = null;
    _startupCommand = null;
    _startupAt = null;
    _softDirection = 0;
  }

  int _manualRateCommands = 0;
  Object? _manualRateScope;

  Future<void> duringManualRate(Future<void> Function() action) async {
    final scope = _manualRateScope ??= Object();
    _manualRateCommands++;
    resetLocalIntent();
    try {
      await action();
    } finally {
      if (identical(scope, _manualRateScope)) _manualRateCommands--;
    }
  }

  // Distances for a running room are measured in seconds of room playback.
  static const _softStartMs = 1200, _softStopMs = 450, _hardThresholdMs = 8000;
  static const _hardCooldownMs = 8000;
  static const _seekReadyTimeoutMs = 10000;
  (Object?, bool, double)? _lastCommand;
  // Periodic clock samples may advance currentTime without a new command.
  bool hasNewMedia3Target(Room room) {
    final revision = room.playback['revision'];
    final seconds = room.playback['currentTime'];
    return _lastCommand != null &&
        revision != null &&
        revision != _dispatchedSeekRevision &&
        (_pendingSeek ||
            revision != _lastCommand!.$1 ||
            _explicitSeek(room.playback)) &&
        seconds is num &&
        seconds.isFinite &&
        seconds >= 0;
  }

  bool _explicitSeek(Map playback) {
    final revision = playback['revision'];
    return revision != null &&
        revision != _openingRevision &&
        revision != _dispatchedSeekRevision &&
        playback['action'] == 'seek';
  }

  _PlaybackStamp? _appliedPlayback;
  int _softDirection = 0;
  int? _hardSeekAt, _lastHardSeekReadyAt;
  int _rebufferCount = 0;
  bool _rebuffering = false;
  int? _recoveredAt;
  double _seekEstimateMs = 750;

  // The channel acknowledges seekTo before ExoPlayer finishes buffering.
  void media3Ready({Duration? position}) {
    final now = _clock.elapsedMilliseconds;
    if (_startupAt == null) {
      _startupAt = now;
      _startupPosition = position?.inMilliseconds ?? _startupPosition;
    }
    if (_hardSeekAt case final int dispatched) {
      _hardSeekAt = null;
      _lastHardSeekReadyAt = now;
      final sample = (now - dispatched).clamp(0, 2500);
      _seekEstimateMs = _seekEstimateMs * 0.4 + sample * 0.6;
    }
  }

  double _softRate(double baseSpeed, double gapMs) {
    final direction = gapMs.sign.toInt();
    final gap = gapMs.abs();
    if (gap <= _softStopMs ||
        (direction != _softDirection && gap <= _softStartMs)) {
      _softDirection = 0;
      return baseSpeed;
    }
    _softDirection = direction;
    // Quantize the multiplier to avoid a native rate change on every sample.
    final step = ((gap - _softStopMs) / 600).floor().clamp(0, 11);
    final multiplier = direction > 0
        ? (1.08 + step * 0.025).clamp(1.08, 1.35)
        : (0.92 - step * 0.01).clamp(0.85, 0.92);
    return baseSpeed * multiplier;
  }

  Future<void> apply(Player media, Future<void> Function(double) rate) async {
    final ticket = ++_generation;
    if (backgroundPaused) {
      if (media.state.playing) await media.pause();
      return;
    }
    if (link.service.recovering.value) return;
    final room = link.current(), playback = room.playback;
    bool active() =>
        ticket == _generation &&
        !backgroundPaused &&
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
      final rollback = _realignment;
      if (rollback != null ||
          ((!room.isPlaying || !state.buffering) &&
              (state.position - target).inMilliseconds.abs() >
                  (room.isPlaying ? 1200 : 150))) {
        await media.seek(target);
        if (identical(rollback, _realignment)) _realignment = null;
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
    int rebufferCount = 0,
    bool starting = false,
    bool completed = false,
    bool speedHeld = false,
    bool protectLocalIntent = false,
    Duration duration = Duration.zero,
    bool Function()? isCurrent,
    int? elapsedMs,
    required double currentRate,
    required double currentBaseRate,
    required Future<bool> Function(Duration) seek,
    required Future<void> Function(double, double) rate,
    required Future<void> Function() play,
    required Future<void> Function() pause,
  }) async {
    if (backgroundPaused) {
      if (wantsPlay) await pause();
      return;
    }
    if (link.service.recovering.value) return;
    final room = link.current(), playback = room.playback;
    // Start the grace period on recovery, even if no room update arrived
    // while the player was buffering. Repeated READY samples don't renew it.
    if (!starting && buffering) _rebuffering = true;
    if (!buffering && (_rebuffering || rebufferCount != _rebufferCount)) {
      _recoveredAt = _clock.elapsedMilliseconds;
      _rebufferCount = rebufferCount;
      _rebuffering = false;
    }
    // A manual rate change invalidates play/pause intent, not a pending seek.
    final pending = _inFlightSeek;
    if (pending != null && pending.revision == playback['revision']) return;
    final ticket = ++_generation;
    bool active() =>
        ticket == _generation &&
        !backgroundPaused &&
        (isCurrent?.call() ?? true) &&
        !link.service.recovering.value &&
        identical(room, link.service.room.value);
    final live =
        playback['isLive'] == true || room.currentFile?['isLive'] == true;
    final allowRateWrite = _manualRateCommands == 0;
    final rollback = _realignment;
    if (rollback == null &&
        protectLocalIntent &&
        (live || !_explicitSeek(playback))) {
      // Keep the room rate current while deferring automatic correction.
      final baseSpeed = _rate(playback);
      if (!live && allowRateWrite && currentBaseRate != baseSpeed) {
        await rate(baseSpeed, baseSpeed);
      }
      return;
    }
    final seconds = playback['currentTime'];
    final stamp = _stamp(playback);
    // A users-list update after EOF can still carry the pre-EOF clock sample.
    if (completed &&
        ((_appliedPlayback == stamp && rollback == null) ||
            live ||
            !seekable ||
            buffering ||
            seconds is! num ||
            !seconds.isFinite ||
            seconds < 0)) {
      return;
    }
    if (!live) {
      observePlayback(playback);
      final command = _command(room);
      final changedIntent = _lastCommand != command;
      final baseSpeed = command.$3;
      final changed = hasNewMedia3Target(room);
      // Missing and empty member lists are inconclusive. Recheck on every
      // sample so joins restore sync and departures restore the base speed.
      final members = room.members;
      final solo =
          members.length == 1 &&
          members.single['username'] is String &&
          members.single['username'] != '' &&
          members.single['username'] == link.service.username &&
          link.service.canControl(room);
      // Older snapshots can lack the action. Only infer a discontinuity from
      // a large clock jump across revisions, never from startup lag alone.
      final inferSeek = !solo || playback['action'] == null;
      final newTarget =
          rollback != null ||
          changed &&
              (_pendingSeek ||
                  (inferSeek &&
                      (_revisionJumpMs?.abs() ?? 0) >
                          _hardThresholdMs * baseSpeed));
      if (newTarget) {
        _pendingSeek = true;
      } else if (changed && starting && !completed) {
        _pendingStartup = true;
        _startupCommand = room.isPlaying ? command : null;
      }
      if (completed ||
          newTarget ||
          _startupCommand != command ||
          ((!_pendingStartup || !starting) && startupDue(position))) {
        _startupCommand = null;
        _pendingStartup = false;
      }
      final target = link.targetPositionMs(
        room,
        elapsedMs: rollback != null ? 0 : elapsedMs ?? _age(room),
      );
      final end = duration > Duration.zero ? duration : position;
      if (completed && target >= end.inMilliseconds) return;
      final gap = target - position.inMilliseconds;
      final runningGap = gap / baseSpeed;
      final now = _clock.elapsedMilliseconds;
      final awaiting =
          _hardSeekAt != null && now - _hardSeekAt! < _seekReadyTimeoutMs;
      final sinceSeek = _lastHardSeekReadyAt ?? _hardSeekAt;
      final cooling = sinceSeek != null && now - sinceSeek < _hardCooldownMs;
      final justRecovered =
          _recoveredAt != null && now - _recoveredAt! < _hardCooldownMs;
      final canCorrect =
          !solo &&
          !protectLocalIntent &&
          allowRateWrite &&
          seekable &&
          !starting &&
          !buffering &&
          _startupCommand == null;
      // READY cooldown bounds repeat jumps even if playback never converges.
      // No latch survives the cooldown or requires an aligned sample to rearm.
      final autoSeek =
          canCorrect &&
          !justRecovered &&
          !speedHeld &&
          !awaiting &&
          !cooling &&
          room.isPlaying &&
          runningGap.abs() > _hardThresholdMs;
      final pauseSeek =
          canCorrect &&
          !room.isPlaying &&
          gap.abs() > 150 &&
          (changedIntent || (!awaiting && !cooling));
      final seekNow =
          seekable && (newTarget || completed || autoSeek || pauseSeek);
      var effectiveSpeed = baseSpeed;
      if (!speedHeld &&
          !seekNow &&
          canCorrect &&
          !awaiting &&
          room.isPlaying &&
          wantsPlay &&
          !newTarget) {
        effectiveSpeed = _softRate(baseSpeed, runningGap);
      } else {
        _softDirection = 0;
      }
      final rateChange =
          allowRateWrite &&
              (currentBaseRate != baseSpeed ||
                  (!speedHeld && (currentRate - effectiveSpeed).abs() > 0.001))
          ? rate(baseSpeed, effectiveSpeed)
          : null;
      if (seekNow) {
        _lastHardSeekReadyAt = null;
        _hardSeekAt = now;
        var destination = target;
        if (!newTarget && !completed && room.isPlaying) {
          destination += (_seekEstimateMs * baseSpeed).round();
        }
        if (duration.inMilliseconds > 0) {
          destination = destination.clamp(0, duration.inMilliseconds - 1);
        }
        final reason = completed
            ? '重播'
            : newTarget
            ? '新指令'
            : '时间纠偏';
        VideoLog.instance.add(
          'Media3 同步跳转 · $reason · ${position.inMilliseconds}→$destination ms',
        );
        final attempt = (token: Object(), revision: command.$1);
        _inFlightSeek = attempt;
        try {
          final (accepted, _) = await (
            seek(Duration(milliseconds: destination)),
            rateChange ?? Future<void>.value(),
          ).wait;
          if (_inFlightSeek != attempt) return;
          if (accepted) {
            if (identical(rollback, _realignment)) _realignment = null;
            _lastCommand = command;
            if (newTarget) _dispatchedSeekRevision = command.$1;
            _pendingSeek = false;
            _appliedPlayback = stamp;
          } else {
            _hardSeekAt = null;
            if (completed) return;
          }
        } finally {
          if (_inFlightSeek == attempt) _inFlightSeek = null;
        }
      } else {
        if (!newTarget) {
          _lastCommand = command;
          _appliedPlayback = stamp;
        }
        await rateChange;
      }
    }
    if (!protectLocalIntent &&
        active() &&
        (room.isPlaying != wantsPlay || (completed && room.isPlaying))) {
      await (room.isPlaying ? play() : pause());
    }
  }
}

/// One automatic reopen per stall. Growing buffers get a bounded grace period.
class RoomProgress {
  // Allow an Android MPV network read (30 s) to complete before timing out.
  static const softwareTimeout = Duration(seconds: 35);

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

  bool sample(
    PlayerState state, {
    required bool playing,
    bool software = false,
  }) => sampleMedia3(
    position: state.position,
    buffer: state.buffer,
    completed: state.completed,
    playing: playing,
    retryingLoad:
        software &&
        state.buffering &&
        unchanged + 1 < softwareTimeout.inSeconds,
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
