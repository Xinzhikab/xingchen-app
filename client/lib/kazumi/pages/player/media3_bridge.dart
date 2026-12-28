import 'dart:async';

import 'package:flutter/services.dart';
import 'package:xingchen/video_log.dart';

import 'controller/player_models.dart';

typedef Media3Event = Map<Object?, Object?>;

/// One immutable open attempt. Flutter owns the session, not the platform view.
class Media3Bridge {
  Media3Bridge({
    required this.ownerId,
    required this.generation,
    required this.params,
    required this.onEvent,
    required this.onFailure,
    required this.speed,
  }) : wantsPlay = params.autoPlay;

  static const methods = MethodChannel('xingchen/media3/methods');
  static const events = EventChannel('xingchen/media3/events');
  static final _stream = events.receiveBroadcastStream();
  static int _nextOwner = 0;
  static int newOwner() => ++_nextOwner;

  final int ownerId;
  final int generation;
  final PlaybackInitParams params;
  final void Function(Media3Event event) onEvent;
  final void Function(String reason) onFailure;
  Map<String, int> get identity => {
    'ownerId': ownerId,
    'generation': generation,
  };

  int _sequence = 0;
  int? _view;
  bool _opened = false, _disposed = false, _failed = false;
  bool ready = false, firstFrame = false, suspended = false;
  // Remains true during rebuffering and at EOF for manual seeks and stall checks.
  bool prepared = false;
  bool interrupted = false, suppressed = false, seekable = false;
  bool _audioOnly = false;
  bool _ended = false;
  bool get frameReady => firstFrame || _audioOnly;
  Duration position = Duration.zero;
  int seekSerial = 0;
  int _surfaceEpoch = 0;
  bool _surfaceValid = true;
  bool _surfaceExpected = true;
  bool retryingLoad = false;
  Media3Event _lastSample = const {};
  final _sampleAge = Stopwatch();
  final _reported = <String, String>{};
  bool wantsPlay;
  double speed;
  double _volume = 1;
  Timer? _watchdog;
  Timer? _frameTimer;
  StreamSubscription<dynamic>? _subscription;
  Future<void>? _release;
  bool get active => !_disposed && !_failed;
  bool get blocked => !active || suspended || interrupted || suppressed;

  void expectSurface() {
    if (!_opened && active && !suspended) {
      _watchdog ??= Timer(const Duration(seconds: 15), () => _fail('画面挂载超时'));
    }
  }

  Future<void> attach(int viewId, String fit) async {
    if (!active || _view == viewId) return;
    _view = viewId;
    _surfaceEpoch = 0;
    _surfaceValid = true;
    if (_opened) {
      ready = false;
      firstFrame = false;
      _frameTimer?.cancel();
      _frameTimer = null;
      _guardStartup();
      await _invoke('attach', {'viewId': viewId});
      if (viewId == _view) await setFit(fit);
      return;
    }
    _subscription = _stream.listen(
      _receive,
      onError: (Object _) => _fail('事件通道异常'),
    );
    _opened = true;
    _watchdog?.cancel();
    _watchdog = null;
    _guardStartup();
    await _invoke('open', {
      'viewId': viewId,
      'url': params.videoUrl,
      'headers': params.httpHeaders,
      'trustedOrigin': params.pageUrl,
      'startPositionMs': params.startPositionMs ?? params.offset * 1000,
      'isLive': params.isLive,
      'autoPlay': wantsPlay && !suspended,
      'speed': speed,
      'volume': _volume,
      'fit': fit,
    });
    if (suspended) await _invoke('suspend');
  }

  // Background audio can continue without an Android surface. Only the frame
  // deadline depends on visibility. READY remains independently guarded.
  void expectVideoOutput(bool visible) {
    _surfaceExpected = visible;
    if (_opened) _guardStartup();
  }

  void _guardStartup() {
    if (suspended || !active) return;
    // A decoded frame can arrive while the audio renderer is still buffering.
    if (!prepared) {
      _watchdog ??= Timer(const Duration(seconds: 100), () => _fail('播放就绪超时'));
      return;
    }
    _watchdog?.cancel();
    _watchdog = null;
    if (!_ended && _surfaceExpected && !frameReady) {
      _frameTimer ??= Timer(const Duration(seconds: 20), () => _fail('首帧等待超时'));
    } else {
      _frameTimer?.cancel();
      _frameTimer = null;
    }
  }

  void _receive(dynamic data) {
    if (!active ||
        data is! Media3Event ||
        data['ownerId'] != ownerId ||
        data['generation'] != generation) {
      return;
    }
    final seq = data['seq'];
    if (seq is! int || seq <= _sequence) return;
    if (data['viewId'] != null &&
        data['viewId'] != _view &&
        data['type'] != 'error') {
      return;
    }
    final type = data['type'];
    final epoch = data['surfaceEpoch'];
    if (type != 'error' && epoch is int && epoch < _surfaceEpoch) return;
    _sequence = seq;
    if (type == 'error') {
      _fail(VideoLog.media3Issue(data));
      return;
    }
    if (type == 'surfaceReset') {
      if (data['viewId'] != _view) return;
      if (epoch is int) _surfaceEpoch = epoch;
      _surfaceValid = data['valid'] == true;
      firstFrame = false;
    }
    if (suspended) return;
    if (type == 'flacFallback') {
      firstFrame = ready = prepared = false;
      _frameTimer?.cancel();
      _frameTimer = null;
    }
    if (type == 'firstFrame') {
      if (data['viewId'] != _view || !_surfaceValid) return;
      firstFrame = true;
    }
    if (data['ready'] is bool) {
      ready = data['ready'] == true;
    } else if (type == 'ready') {
      ready = true;
    }
    if (type == 'completed' || data['completed'] == true) {
      _ended = true;
      ready = false;
    } else if (_ended &&
        (ready || type == 'buffering' || data['buffering'] == true)) {
      // A replay can buffer before it reaches READY and produces its first frame.
      _ended = false;
      prepared = false;
    }
    if (ready || _ended) prepared = true;
    if (ready && data['hasVideo'] is bool) {
      _audioOnly = data['hasVideo'] == false;
    }
    _guardStartup();
    if (data['positionMs'] case final int ms) {
      if (data['seekSerial'] case final int serial) seekSerial = serial;
      position = Duration(milliseconds: ms);
      _lastSample = data;
      _sampleAge
        ..reset()
        ..start();
    }
    if (data['retrying'] is bool) retryingLoad = data['retrying'] == true;
    if (type != 'position') _diagnose(data);
    if (data['seekable'] is bool) seekable = data['seekable'] == true;
    if (data['interrupted'] is bool) interrupted = data['interrupted'] == true;
    if (data['suppressed'] is bool) suppressed = data['suppressed'] == true;
    if (data['playWhenReady'] is bool) {
      wantsPlay = data['playWhenReady'] == true;
    }
    onEvent(data);
  }

  void surfaceFailed() => _fail('画面挂载失败');
  void stallFailed() => _fail('自动重试后仍无播放进度');

  void logStall(int seconds) => VideoLog.instance.add(
    'Media3 停滞 $seconds 秒 · ${VideoLog.media3Sample(_lastSample)} · 采样距今 ${_sampleAge.elapsedMilliseconds} ms',
  );

  void _diagnose(Media3Event data) {
    final line = VideoLog.media3Diagnostic(data);
    if (line == null) return;
    final state = data['state'] is int;
    final key = state
        ? 'state'
        : data['type'] == 'renderer'
        ? (data['kind'] == 'audio' ? 'audioReady' : 'videoReady')
        : data['type'] as String;
    if (_reported[key] == line && key != 'seekTime') return;
    _reported[key] = line;
    VideoLog.instance.add(
      'Media3 $line${state ? ' · ${VideoLog.media3Sample(data)}' : ''}',
    );
  }

  void _fail(String reason) {
    if (!active) return;
    _failed = true;
    _watchdog?.cancel();
    _frameTimer?.cancel();
    onFailure(reason);
  }

  Future<void> _invoke(
    String method, [
    Map<String, Object?> fields = const {},
  ]) async {
    if (!_opened || !active) return;
    try {
      await methods.invokeMethod<void>(method, {...identity, ...fields});
    } catch (_) {
      _fail('原生播放通道异常');
    }
  }

  Future<void> play() {
    wantsPlay = true;
    interrupted = false;
    return _invoke('play');
  }

  Future<void> pause() {
    wantsPlay = false;
    return _invoke('pause');
  }

  Future<void> clearInterruption() async {
    if (!active || suspended || !interrupted) return;
    interrupted = false;
    await _invoke('clearInterruption');
  }

  Future<void> seek(Duration position) =>
      _invoke('seek', {'positionMs': position.inMilliseconds});
  Future<void> setSpeed(double value) =>
      _invoke('setSpeed', {'speed': speed = value});
  Future<void> setVolume(double gain) =>
      _invoke('setVolume', {'volume': _volume = gain.clamp(0.0, 1.0)});
  Future<void> setFit(String fit) => _invoke('fit', {'fit': fit});

  Future<void> setSuspended(bool value) async {
    if (!active || suspended == value) return;
    suspended = value;
    if (value) {
      prepared = ready = false;
      firstFrame = false;
      _watchdog?.cancel();
      _watchdog = null;
      _frameTimer?.cancel();
      _frameTimer = null;
    } else if (_opened) {
      _guardStartup();
    } else {
      expectSurface();
    }
    await _invoke(value ? 'suspend' : 'resume');
  }

  Future<void> dispose() => _release ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _watchdog?.cancel();
    _frameTimer?.cancel();
    final cancel = _subscription?.cancel();
    try {
      if (_opened) await methods.invokeMethod<void>('dispose', identity);
    } on MissingPluginException {
      // The engine has already detached and released all of its sessions.
    } on PlatformException {
      VideoLog.instance.add('Media3 资源释放异常');
    } finally {
      await cancel;
    }
  }
}
