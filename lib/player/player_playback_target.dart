/// A server snapshot projected onto the device's current playback clock.
class PlayerPlaybackTarget {
  PlayerPlaybackTarget.fromSnapshot(
    Map<String, dynamic> snapshot,
    DateTime now, {
    Duration? sinceReceived,
  }) {
    playing = snapshot['isPlaying'] == true;
    live = snapshot['isLive'] == true;
    final rawRate = (snapshot['playbackRate'] as num?)?.toDouble() ?? 1;
    rate = rawRate.isFinite && rawRate > 0 ? rawRate : 1;
    final rawPosition = (snapshot['currentTime'] as num?)?.toDouble() ?? 0;
    position = rawPosition.isFinite ? rawPosition.clamp(0, double.infinity) : 0;
    final serverTime = snapshot['serverTime'];
    final updatedAt = snapshot['updatedAt'];
    if (playing && !live) {
      final elapsed = serverTime is num && serverTime.isFinite && serverTime > 0
          ? (sinceReceived ?? Duration.zero).inMicroseconds / 1000000
          : updatedAt is num && updatedAt.isFinite
          ? (now.millisecondsSinceEpoch - updatedAt) / 1000
          : 0.0;
      if (elapsed > 0) position += elapsed * rate;
    }
  }

  late final bool playing;
  late final bool live;
  late final double rate;
  late double position;

  // A room can keep advancing while everyone is offline. Seeking to the
  // clamped endpoint can cause the native player to restart from zero.
  bool pastEnd(double duration) =>
      !live && duration.isFinite && duration > 0 &&
      (position > duration || (playing && position == duration));

  double? seekPosition({
    required double current,
    required double duration,
    required bool buffering,
    required bool cooling,
    bool force = false,
    bool explicitOperation = false,
  }) {
    if (live || pastEnd(duration) ||
        (buffering && !(explicitOperation && !playing)) ||
        (cooling && !explicitOperation)) {
      return null;
    }
    final target = duration > 0
        ? position.clamp(0.0, duration).toDouble()
        : position;
    final tolerance = explicitOperation || !playing ? .08 : (force ? .8 : 3);
    return (target - current).abs() > tolerance ? target : null;
  }
}

/// Consume each accepted operation once, with one asynchronous seek in flight.
class PlayerPlaybackSeekTracker {
  Object? _aligned;
  int _serial = 0;
  int? _inFlight;
  Duration? _lastSample;
  Duration? _lastSampleAt;
  Duration? _recoveryProgress;
  bool _awaitingAlignment = false;

  // A seek flushes the fresh buffer. Only resume automatic drift corrections
  // after continuous playback. A new room operation always takes precedence.
  void bufferingStarted() {
    _lastSample = null;
    _lastSampleAt = null;
    _recoveryProgress = Duration.zero;
  }

  bool sampleProgress(Duration position, {required bool buffering,
      required Duration now, required double rate}) {
    if (buffering) {
      bufferingStarted();
      return false;
    }
    final progress = _recoveryProgress;
    if (progress == null) return false;
    final previous = _lastSample;
    final previousAt = _lastSampleAt;
    _lastSample = position;
    _lastSampleAt = now;
    if (previous == null || previousAt == null) return false;
    final delta = position - previous;
    final elapsed = now - previousAt;
    // Measure continuous playback in real time. At 4x a normal 700 ms tick
    // advances 2.8 media seconds. Reject discontinuities and suspended timers.
    if (elapsed <= Duration.zero || elapsed > const Duration(seconds: 2) ||
        !rate.isFinite || rate <= 0 || delta <= Duration.zero ||
        delta > elapsed * rate + const Duration(milliseconds: 500)) {
      _recoveryProgress = Duration.zero;
      return false;
    }
    final advanced = progress + elapsed;
    _recoveryProgress = advanced >= const Duration(seconds: 5)
        ? null
        : advanced;
    return _recoveryProgress == null;
  }

  void markAligned(Object operation) {
    _aligned = operation;
    _awaitingAlignment = false;
  }

  void reset() {
    _serial++;
    _inFlight = null;
    _aligned = null;
    _awaitingAlignment = false;
    _lastSample = null;
    _lastSampleAt = null;
    _recoveryProgress = null;
  }

  ({double position, int token})? next({
    required Object operation,
    required PlayerPlaybackTarget target,
    required double current,
    required double duration,
    required bool buffering,
    required bool cooling,
    bool force = false,
  }) {
    if (_inFlight != null) return null;
    final fresh = operation != _aligned;
    if (buffering) bufferingStarted();
    // mpv acknowledges the command before the new position is observable.
    // Buffer recovery alone is not proof that the previous correction landed.
    if (fresh || force || !target.playing) _awaitingAlignment = false;
    if (_awaitingAlignment) {
      if (buffering || (target.position - current).abs() > 3) return null;
      _awaitingAlignment = false;
    }
    if (!fresh && !force && target.playing && _recoveryProgress != null) {
      return null;
    }
    final position = target.seekPosition(
      current: current,
      duration: duration,
      buffering: buffering,
      cooling: cooling,
      force: force,
      explicitOperation: fresh,
    );
    if (position == null) {
      if (!buffering && !target.live) _aligned = operation;
      return null;
    }
    final token = ++_serial;
    _inFlight = token;
    _aligned = operation;
    _awaitingAlignment = !fresh && target.playing;
    return (position: position, token: token);
  }

  bool complete(int token) {
    if (_inFlight != token) return false;
    _inFlight = null;
    return true;
  }
}

bool shouldResetExpiredStart(double requestedSeconds, Duration duration,
    Duration current, {required bool completed}) {
  if (duration <= Duration.zero || !requestedSeconds.isFinite ||
      requestedSeconds <= duration.inMicroseconds / 1000000) {
    return false;
  }
  return completed || (current > Duration.zero &&
      duration - current <= const Duration(milliseconds: 500));
}

/// Pass the offset to media_kit before opening, including zero on a reused player.
Duration? playbackStartOffset(double? seconds, {required bool live}) {
  if (live || seconds == null) return null;
  if (!seconds.isFinite || seconds <= 0) return Duration.zero;
  return Duration(milliseconds: (seconds * 1000).round());
}

class PlaybackStallWatch {
  Object? _retriedScope;

  bool takeAutomaticRetry(Object scope) {
    if (scope == _retriedScope) return false;
    _retriedScope = scope;
    return true;
  }

  Object? _key;
  Duration? _since;
  Duration? _position;
  Duration? _lastTick;
  bool _waiting = false;
  final _waits = <({Duration start, Duration end})>[];
  Duration? _retryAfter;
  Duration? get retryAfter => _retryAfter;

  bool update(Object key, Duration now, Duration position, bool waiting,
      {bool active = true}) {
    _retryAfter = null;
    waiting = waiting && active;
    final last = _lastTick;
    _lastTick = now;
    if (!active || key != _key || last == null || now < last ||
        now - last > const Duration(seconds: 3) ||
        position < _position! || position - _position! > const Duration(seconds: 3)) {
      _waits.clear();
      _waiting = false;
    }
    final cutoff = now - const Duration(seconds: 30);
    _waits.removeWhere((span) => span.end <= cutoff);
    if (_waits.isNotEmpty && _waits.first.start < cutoff) {
      _waits.first = (start: cutoff, end: _waits.first.end);
    }
    // The falling edge is the exact end of the wait, even between two ticks.
    if (_waiting || waiting) {
      final start = _waiting && _waits.isNotEmpty ? _waits.removeLast().start : now;
      if (waiting || now - start >= const Duration(seconds: 1)) {
        _waits.add((start: start < cutoff ? cutoff : start, end: now));
      }
    }
    _waiting = waiting;
    if (!waiting || key != _key || _position != position) {
      _key = key;
      _since = null;
      _position = position;
    }
    if (!waiting) return false;
    _since ??= now;
    if (now - _since! >= const Duration(seconds: 15)) return true;
    // Ignore one-tick transitions. A brief return to playback must not erase
    // the preceding starvation when the next cache miss follows immediately.
    var count = 0;
    var total = Duration.zero;
    for (final span in _waits.take(_waits.length - 1)) {
      final length = span.end - span.start;
      if (length >= const Duration(seconds: 1)) {
        count++;
        total += length;
      }
    }
    if (count < 2) return false;
    final remaining = const Duration(seconds: 12) - total;
    final minimum = remaining < const Duration(seconds: 1)
        ? const Duration(seconds: 1) : remaining;
    final delay = minimum - (now - _waits.last.start);
    if (delay <= Duration.zero) return true;
    _retryAfter = delay;
    return false;
  }
}
