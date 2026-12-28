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
  bool wantsPlay;
  double speed;
  double _volume = 1;
  Timer? _watchdog;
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
    if (_opened) {
      ready = false;
      firstFrame = false;
      _watchdog?.cancel();
      _watchdog = null;
      _awaitFrame();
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
    _awaitFrame();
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

  void _awaitFrame() {
    // Allow for the read timeout and the finite HTTP retry schedule.
    if (suspended || firstFrame || _audioOnly || !active) return;
    _watchdog ??= Timer(const Duration(seconds: 100), () => _fail('首帧等待超时'));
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
    _sequence = seq;
    final type = data['type'];
    if (type == 'error') {
      _fail(VideoLog.media3Issue(data));
      return;
    }
    if (suspended) return;
    if (type == 'firstFrame') {
      if (data['viewId'] != _view) return;
      firstFrame = true;
      _watchdog?.cancel();
    }
    if (data['ready'] is bool) {
      ready = data['ready'] == true;
    } else if (type == 'ready') {
      ready = true;
    }
    if (ready || data['completed'] == true) prepared = true;
    if (ready && (type == 'ready' || type == 'snapshot')) {
      _audioOnly = data['hasVideo'] == false;
      _watchdog?.cancel();
      _watchdog = null;
      if (!firstFrame && data['hasVideo'] == true) {
        _watchdog = Timer(const Duration(seconds: 20), () => _fail('首帧等待超时'));
      }
    }
    if (data['seekable'] is bool) seekable = data['seekable'] == true;
    if (data['interrupted'] is bool) interrupted = data['interrupted'] == true;
    if (data['suppressed'] is bool) suppressed = data['suppressed'] == true;
    if (data['playWhenReady'] is bool) {
      wantsPlay = data['playWhenReady'] == true;
    }
    onEvent(data);
  }

  void surfaceFailed() => _fail('画面挂载失败');

  void _fail(String reason) {
    if (!active) return;
    _failed = true;
    _watchdog?.cancel();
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
    } else if (_opened) {
      _awaitFrame();
    } else {
      expectSurface();
    }
    await _invoke(value ? 'suspend' : 'resume');
  }

  Future<void> dispose() => _release ??= _dispose();

  Future<void> _dispose() async {
    _disposed = true;
    _watchdog?.cancel();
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
