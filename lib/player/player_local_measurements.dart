import 'dart:math' as math;

/// The cached web backend signals canplaythrough, not a rendered video frame.
bool hasVerifiedPlayerFrameSignal({required bool web, required bool android}) =>
    !web && android;

/// Opt-in, in-memory bench data. Only aggregate timings leave this object.
class PlayerLocalMeasurements {
  PlayerLocalMeasurements({Duration Function()? elapsed, this.capacity = 128})
    : assert(capacity > 0),
      _elapsed = elapsed ?? _monotonicClock();

  final Duration Function() _elapsed;
  final int capacity;
  final Map<String, _Measurement> _samples = {};
  int _nextTicket = 0;

  void begin(String operationId, Object roomRun) {
    if (operationId.isEmpty || _samples.containsKey(operationId)) return;
    if (_samples.length == capacity) _samples.remove(_samples.keys.first);
    _samples[operationId] = _Measurement(++_nextTicket, roomRun, _elapsed());
  }

  int? peerState(String operationId, Object roomRun) {
    final sample = _samples[operationId];
    if (sample == null || sample.roomRun != roomRun || sample.failed) {
      return null;
    }
    sample.state ??= _elapsed() - sample.started;
    return sample.ticket;
  }

  void failed(String operationId) {
    final sample = _samples[operationId];
    if (sample != null) sample.failed = true;
  }

  void expirePending(Duration timeout) {
    for (final sample in _samples.values) {
      if (sample.state == null && _elapsed() - sample.started >= timeout) {
        sample.failed = true;
      }
    }
  }

  Future<void> firstRenderedFrame(
    int ticket,
    Future<void> rendered,
    bool Function() current,
  ) async {
    try {
      await rendered;
      if (!current()) return;
      for (final sample in _samples.values) {
        if (sample.ticket == ticket && !sample.failed && sample.state != null) {
          sample.frame ??= _elapsed() - sample.started;
          return;
        }
      }
    } catch (_) {
      // A disposed or unsupported renderer provides no first-frame sample.
    }
  }

  Map<String, Object?> snapshot() {
    final states =
        _samples.values
            .where((s) => !s.failed && s.state != null)
            .map((s) => s.state!.inMicroseconds / 1000)
            .toList()
          ..sort();
    final frames =
        _samples.values
            .where((s) => !s.failed && s.frame != null)
            .map((s) => s.frame!.inMicroseconds / 1000)
            .toList()
          ..sort();
    double? percentile(List<double> values, double fraction) => values.isEmpty
        ? null
        : values[math.max(0, (values.length * fraction).ceil() - 1)];
    return {
      'samples': _samples.length,
      'failed': _samples.values.where((s) => s.failed).length,
      'failureRate': _samples.isEmpty
          ? null
          : _samples.values.where((s) => s.failed).length / _samples.length,
      'peerStateSamples': states.length,
      'renderedFrameSamples': frames.length,
      'missingFrameSamples': _samples.values
          .where((s) => !s.failed && s.frame == null)
          .length,
      'peerStateP50Ms': percentile(states, .5),
      'peerStateP95Ms': percentile(states, .95),
      'renderedFrameP50Ms': percentile(frames, .5),
      'renderedFrameP95Ms': percentile(frames, .95),
    };
  }
}

class _Measurement {
  _Measurement(this.ticket, this.roomRun, this.started);
  final int ticket;
  final Object roomRun;
  final Duration started;
  Duration? state;
  Duration? frame;
  bool failed = false;
}

Duration Function() _monotonicClock() {
  final watch = Stopwatch()..start();
  return () => watch.elapsed;
}
