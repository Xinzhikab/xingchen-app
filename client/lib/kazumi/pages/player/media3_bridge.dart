import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mobx/mobx.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/watch_album.dart';

import 'controller/player_models.dart';
import 'subtitle/subtitle_models.dart';
import 'subtitle/subtitle_parser.dart';

typedef Media3Event = Map<Object?, Object?>;

/// A bounded technical snapshot. Channel maps and media URLs never enter it.
class Media3Telemetry {
  const Media3Telemetry._([this._values = const {}]);
  final Map<String, Object> _values;

  int? get width => _values['width'] as int?;
  int? get height => _values['height'] as int?;
  int? get positionMs => _values['positionMs'] as int?;
  int? get durationMs => _values['durationMs'] as int?;
  int? get bufferedMs => _values['bufferedMs'] as int?;
  int? get aheadMs => _values['totalBuffer'] as int?;
  int? get bytes => _values['bytes'] as int?;
  int? get frames => _values['frames'] as int?;
  int? get channels => _values['channels'] as int?;
  int? get sampleRate => _values['sampleRate'] as int?;
  double? get fps => _values['frameRate'] as double?;
  double? get speed => _values['speed'] as double?;
  bool? get playing => _values['playing'] as bool?;
  bool? get buffering => _values['buffering'] as bool?;
  String get videoMime => _values['videoMime'] as String? ?? '';
  String get videoCodecs => _values['videoCodecs'] as String? ?? '';
  String get audioMime => _values['audioMime'] as String? ?? '';
  String get audioCodecs => _values['audioCodecs'] as String? ?? '';
  String get videoDecoder => _values['videoDecoder'] as String? ?? '';
  String get audioDecoder => _values['audioDecoder'] as String? ?? '';
  String get decoderMode => _values['videoMode'] as String? ?? '';
  String get audioDecoderMode => _values['audioMode'] as String? ?? '';
  int? get videoDolbyVisionProfile => _values['dvProfile'] as int?;

  Media3Telemetry _update(Media3Event event) {
    final values = {..._values};
    void number(String target, Object? value, {bool decimal = false}) {
      if (value is! num || !value.isFinite || value < 0) return;
      values[target] = decimal ? value.toDouble() : value.toInt();
    }

    // Load events carry per-request bytes, so only accept snapshot counters.
    if (event['positionMs'] is int) {
      for (final key in [
        'positionMs',
        'durationMs',
        'bufferedMs',
        'totalBuffer',
        'bytes',
        'frames',
      ]) {
        number(key, event[key]);
      }
      if (event.containsKey('durationMs') && event['durationMs'] == null) {
        values.remove('durationMs');
      }
    }
    for (final key in ['width', 'height']) {
      if (event[key] is int && (event[key] as int) > 0) number(key, event[key]);
    }
    number('speed', event['speed'], decimal: true);
    for (final key in ['playing', 'buffering']) {
      if (event[key] is bool) values[key] = event[key] as bool;
    }
    final kind = event['kind'];
    final type = event['type'];
    if ((type == 'trackFormat' || type == 'track') &&
        event['selected'] == true &&
        (kind == 'video' || kind == 'audio') &&
        event['stage'] != 'error') {
      // Reuse the existing MIME and RFC 6381 allowlists at the input boundary.
      final diagnostic = VideoLog.media3Diagnostic({
        ...event,
        'type': 'trackFormat',
      })!;
      final mime = RegExp(r'mime=([^ ]+)').firstMatch(diagnostic)?.group(1);
      final codecs = RegExp(r'codecs=([^ ]+)').firstMatch(diagnostic)?.group(1);
      final prefix = kind as String;
      if (event['decoderMode'] == 'hardware' ||
          event['decoderMode'] == 'software' ||
          event['decoderMode'] == 'ffmpeg') {
        values['${prefix}Mode'] = event['decoderMode'] as String;
      }
      values.remove('${prefix}Mime');
      values.remove('${prefix}Codecs');
      if (mime != null && mime != '?') values['${prefix}Mime'] = mime;
      if (codecs != null && codecs != '?') values['${prefix}Codecs'] = codecs;
      if (kind == 'video') {
        final profile = event['dvProfile'];
        if (profile is int && profile >= 1 && profile <= 32) {
          values['dvProfile'] = profile;
        }
        values.remove('frameRate');
        number('width', event['trackWidth'] ?? event['width']);
        number('height', event['trackHeight'] ?? event['height']);
        final fps = event['frameRate'] ?? event['fps'];
        if (fps is num && fps > 0 && fps <= 1000) {
          number('frameRate', fps, decimal: true);
        }
      } else {
        values.remove('channels');
        values.remove('sampleRate');
        number('channels', event['channels']);
        number('sampleRate', event['sampleRate']);
      }
    }
    if (type == 'audioFormat') {
      number('channels', event['channels']);
      number('sampleRate', event['sampleRate']);
      if (event['flac'] == true) values['audioMime'] = 'audio/flac';
    }
    if (type == 'decoder' && (kind == 'video' || kind == 'audio')) {
      final prefix = kind as String;
      values['${prefix}Decoder'] = VideoLog.decoderName(event['decoder']);
      values['${prefix}Mode'] = switch (event['decoderMode']) {
        'hardware' => 'hardware',
        'software' => 'software',
        'ffmpeg' => 'ffmpeg',
        _ => '',
      };
    }
    return Media3Telemetry._(Map.unmodifiable(values));
  }
}

/// One immutable open attempt. Flutter owns the session, not the platform view.
class Media3Bridge {
  Media3Bridge({
    required this.ownerId,
    required this.generation,
    required this.params,
    required this.onEvent,
    required this.onFailure,
    required this.speed,
    this.audioUrl,
    this.subtitleStyle = const SubtitleStyleSettings(),
    bool? isLive,
    Map<String, String>? headers,
    this.external = false,
    this.initialLoudnessGainMb = 0,
    Stopwatch? diagnosticClock,
  }) : _liveOnOpen =
           isLive == true || params.isLive || _isFlvUrl(params.videoUrl),
       _headers = Map.unmodifiable({...params.httpHeaders, ...?headers}),
       wantsPlay = params.autoPlay,
       _clock = diagnosticClock ?? (Stopwatch()..start());

  static const methods = MethodChannel('xingchen/media3/methods');
  static const events = EventChannel('xingchen/media3/events');
  static final _stream = events.receiveBroadcastStream();
  static int _nextOwner = 0;
  static int newOwner() => ++_nextOwner;

  SubtitleStyleSettings subtitleStyle;
  final int ownerId;
  final int generation;
  final PlaybackInitParams params;
  final String? audioUrl;
  final bool _liveOnOpen;
  bool _nativeLive = false;
  bool get isLive => _liveOnOpen || _nativeLive;

  /// Allows safe headers on the explicit media origins for unlisted CDNs.
  final bool external;
  final int initialLoudnessGainMb;
  final Map<String, String> _headers;
  final void Function(Media3Event event) onEvent;
  final void Function(String reason) onFailure;
  Map<String, int> get identity => {
    'ownerId': ownerId,
    'generation': generation,
  };

  final _telemetry = Observable(const Media3Telemetry._());
  Media3Telemetry get telemetry => _telemetry.value;

  int _sequence = 0;
  int? _view;
  bool _opened = false, _disposed = false, _failed = false;
  bool ready = false, suspended = false;
  // Observable at the source: attach and suspend can reset before native events.
  final _firstFrame = Observable(false);
  bool get firstFrame => _firstFrame.value;
  set firstFrame(bool value) => runInAction(() => _firstFrame.value = value);
  int _suspensionEpoch = 0;
  int get suspensionEpoch => _suspensionEpoch;
  // Remains true during rebuffering and at EOF for manual seeks and stall checks.
  bool prepared = false;
  bool interrupted = false, suppressed = false, seekable = false;
  bool _audioOnly = false;
  bool _ended = false;
  bool get frameReady => firstFrame || _audioOnly;
  // Rebinding the view does not turn later rebuffering into first startup.
  bool startupComplete = false;
  // Room sync can miss the entire stall between two READY callbacks.
  int rebufferCount = 0;
  Duration position = Duration.zero;
  int seekSerial = 0;
  // seekBaseline advances seekSerial before a position snapshot arrives.
  int positionSeekSerial = 0;
  int _surfaceEpoch = 0;
  bool _surfaceValid = true;
  bool _surfaceExpected = true;
  bool retryingLoad = false;
  Media3Event _lastSample = const {};
  final Stopwatch _clock;
  int? _sampleAt;
  final _reported = <String, String>{};
  bool? _selectedVideoDolbyVision, _failedVideoDolbyVision;
  bool? _selectedVideoProfile5, _failedVideoProfile5;
  bool _unselectedDolbyVision = false;
  bool _unselectedProfile5 = false;
  static final _dolbyVisionCodec = RegExp(
    r'^(?:dvhe|dvh1|dvav|dva1|dav1|dvc1)\.',
    caseSensitive: false,
  );
  static final _dolbyVisionProfileCodec = RegExp(
    r'^(?:dvhe|dvh1|dvav|dva1|dav1|dvc1)\.(\d{2})(?:\.|$)',
    caseSensitive: false,
  );
  final ValueNotifier<List<PlayerAudioTrack>> audioTracks =
      ValueNotifier<List<PlayerAudioTrack>>(const []);

  /// Renderer failure takes priority over selected tracks and alternatives.
  /// Only a mode is retained; raw channel fields never enter hints or logs.
  MpvFallbackMode get mpvFallbackMode =>
      (_failedVideoDolbyVision ??
          _selectedVideoDolbyVision ??
          _unselectedDolbyVision)
      ? ((_failedVideoProfile5 ??
                    _selectedVideoProfile5 ??
                    _unselectedProfile5) ==
                true
            ? MpvFallbackMode.dolbyVisionProfile5
            : MpvFallbackMode.dolbyVision)
      : MpvFallbackMode.software;

  int? get dolbyVisionProfile =>
      mpvFallbackMode == MpvFallbackMode.dolbyVisionProfile5 ? 5 : null;

  static Iterable<String> _codecTokens(String? codecs) {
    if (codecs == null || codecs.length > 64) return const [];
    return codecs.split(',').map((part) => part.trim());
  }

  static bool isDolbyVisionCodec(String? codecs) =>
      _codecTokens(codecs).any(_dolbyVisionCodec.hasMatch);

  static int? _profileFromCodecs(String? codecs) {
    for (final token in _codecTokens(codecs)) {
      final match = _dolbyVisionProfileCodec.firstMatch(token);
      if (match != null) return int.tryParse(match.group(1)!);
    }
    return null;
  }

  static bool isDolbyVisionProfile5Codec(String? codecs) =>
      _profileFromCodecs(codecs) == 5;

  static int? _profileFromEvent(Media3Event data) {
    final profile = data['dvProfile'];
    if (profile is int && profile >= 1 && profile <= 32) return profile;
    final codecs = data['codecs'];
    return codecs is String ? _profileFromCodecs(codecs) : null;
  }

  void _observeVideoFormat(Media3Event data) {
    if (data['type'] != 'trackFormat' || data['kind'] != 'video') return;
    final codecs = data['codecs'];
    final profile = _profileFromEvent(data);
    final dolbyVision =
        data['mimeType'] == 'video/dolby-vision' ||
        data['colorInfo'] == 'DolbyVision' ||
        profile != null ||
        (codecs is String && isDolbyVisionCodec(codecs));
    final profile5 =
        profile == 5 ||
        (codecs is String && isDolbyVisionProfile5Codec(codecs));
    if (data['stage'] == 'error' && data['selected'] == null) {
      _failedVideoDolbyVision = dolbyVision;
      _failedVideoProfile5 = profile5;
    } else if (data['selected'] == true) {
      _selectedVideoDolbyVision = dolbyVision;
      _selectedVideoProfile5 = profile5;
    } else if (data['selected'] == false) {
      _unselectedDolbyVision |= dolbyVision;
      _unselectedProfile5 |= profile5;
    }
  }

  bool wantsPlay;
  double speed;
  double _volume = 1;
  Timer? _watchdog;
  Timer? _frameTimer;
  Timer? _surfaceLog;
  bool? _loggedValid;
  void _resetSurfaceLog() {
    _surfaceLog?.cancel();
    _loggedValid = null;
    _reported.remove('surface');
  }

  Timer? _startupSampleTimer;
  static const _startupMilestones = [5, 12, 20];
  int _nextMilestone = 0;
  int? _samplingSince;
  int _sampledFor = 0;
  bool _initialBuffering = false, _startupSampleDone = false;
  bool _pausePending = false;
  int? _baselineAt, _baselineBytes, _baselineNetwork;
  int _baselineSeek = 0;
  StreamSubscription<dynamic>? _subscription;
  Future<void>? _release;
  bool get active => !_disposed && !_failed;
  bool get blocked => !active || suspended || interrupted || suppressed;

  static bool _isFlvUrl(String url) {
    final segments = Uri.tryParse(url)?.pathSegments;
    if (segments == null || segments.isEmpty) return false;
    return segments.last.toLowerCase().endsWith('.flv');
  }

  void expectSurface() {
    if (!_opened && active && !suspended) {
      _watchdog ??= Timer(const Duration(seconds: 15), () => _fail('画面挂载超时'));
    }
  }

  Future<void> attach(int viewId, String fit) async {
    if (!active || _view == viewId) return;
    _resetSurfaceLog();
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
      if (audioUrl != null) 'audioUrl': audioUrl,
      'headers': _headers,
      'trustedOrigin': _trustedOrigin(params, external),
      if (!_liveOnOpen)
        'startPositionMs': params.startPositionMs ?? params.offset * 1000,
      'isLive': _liveOnOpen,
      if (params.videoSourceFormat == VideoSourceFormat.hls) 'hls': true,
      if (external) 'external': true,
      'autoPlay': wantsPlay && !suspended,
      'speed': speed,
      'volume': _volume,
      'fit': fit,
      'subtitleFontScale': subtitleStyle.fontScale,
      'subtitleBottomPadding': subtitleStyle.bottomPaddingFraction,
      'subtitleBackgroundOpacity': subtitleStyle.background.opacity,
    });
    if (initialLoudnessGainMb > 0) {
      await setLoudnessGain(initialLoudnessGainMb);
    }
    if (suspended) await _invoke('suspend');
  }

  // Background audio can continue without an Android surface. Only the frame
  // deadline depends on visibility. READY remains independently guarded.
  void expectVideoOutput(bool visible) {
    _surfaceExpected = visible;
    _updateStartupSampling();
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
    _observeVideoFormat(data);
    if (type == 'error') {
      _fail(
        data['category'] == 'INCOMPATIBLE_TRACKS'
            ? _incompatibleTracks
            : VideoLog.media3Issue(data),
        nativeStopped: true,
      );
      return;
    }
    if (type == 'surfaceReset') {
      if (data['viewId'] != _view) return;
      _surfaceLog?.cancel();
      if (epoch is int) _surfaceEpoch = epoch;
      _surfaceValid = data['valid'] == true;
      firstFrame = false;
    }
    if (type == 'subtitleTracks') {
      runInAction(() => onEvent(data));
      return;
    }
    if (type == 'audioTracks') {
      final parsed = <PlayerAudioTrack>[];
      final raw = data['tracks'];
      if (raw is List) {
        for (final item in raw) {
          if (item is! Map ||
              item['groupIndex'] is! int ||
              item['trackIndex'] is! int) {
            continue;
          }
          String text(String key) =>
              item[key] is String ? (item[key] as String).trim() : '';
          int? positive(String key) {
            final value = item[key];
            return value is int && value > 0 && value <= 384000 ? value : null;
          }

          parsed.add(
            PlayerAudioTrack(
              groupIndex: item['groupIndex'] as int,
              trackIndex: item['trackIndex'] as int,
              label: text('label'),
              language: text('language'),
              mimeType: text('mimeType'),
              channels: positive('channels'),
              sampleRate: positive('sampleRate'),
              selected: item['selected'] == true,
              supported: item['supported'] != false,
            ),
          );
          if (parsed.length >= 64) break;
        }
      }
      audioTracks.value = List.unmodifiable(parsed);
      runInAction(() => onEvent(data));
      return;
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
    if (startupComplete && ready && data['buffering'] == true) rebufferCount++;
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
    if (prepared) _finishStartupSampling();
    if (ready && data['hasVideo'] is bool) {
      _audioOnly = data['hasVideo'] == false;
    }
    if (prepared && !_ended && frameReady) startupComplete = true;
    _guardStartup();
    final now = _clock.elapsedMilliseconds;
    if (data['seekSerial'] case final int serial) {
      seekSerial = serial;
      if (serial != _baselineSeek) _setBaseline(data, now);
    }
    if (data['positionMs'] case final int ms) {
      position = Duration(milliseconds: ms);
      positionSeekSerial = seekSerial;
      _lastSample = data;
      _sampleAt = now;
    }
    if (data['retrying'] is bool) retryingLoad = data['retrying'] == true;
    if (type != 'position') _diagnose(data);
    if (data['isLive'] case final bool live) _nativeLive = live;
    if (data['seekable'] is bool) {
      seekable = !isLive && data['seekable'] == true;
    } else if (isLive) {
      seekable = false;
    }
    if (data['interrupted'] is bool) interrupted = data['interrupted'] == true;
    if (data['suppressed'] is bool) suppressed = data['suppressed'] == true;
    if (data['playWhenReady'] is bool) {
      wantsPlay = data['playWhenReady'] == true;
      if (!wantsPlay) _pausePending = false;
    }
    if (data['buffering'] case final bool value) _initialBuffering = value;
    if (type == 'buffering') _initialBuffering = true;
    _updateStartupSampling();
    runInAction(() {
      _telemetry.value = telemetry._update(data);
      onEvent(data);
    });
  }

  void surfaceFailed() => _fail('画面挂载失败');
  void stallFailed() => _fail('自动重试后仍无播放进度');

  void logStall(int seconds) => VideoLog.instance.add(
    'Media3 停滞 $seconds 秒 · ${VideoLog.media3Sample(_lastSample)} · 采样距今 ${_sampleAgeMs ?? 0} ms',
  );

  int? get _sampleAgeMs =>
      _sampleAt == null ? null : _clock.elapsedMilliseconds - _sampleAt!;

  bool get _canSampleStartup =>
      _initialBuffering &&
      !_startupSampleDone &&
      !blocked &&
      _surfaceExpected &&
      wantsPlay &&
      !_pausePending &&
      _nextMilestone < _startupMilestones.length;

  void _setBaseline(Media3Event data, int? at) {
    _baselineSeek = seekSerial;
    _baselineAt = at;
    int? baseline(String key) =>
        data['seekSerial'] == seekSerial && data[key] is int
        ? data[key] as int
        : null;
    _baselineBytes = baseline('bytes');
    _baselineNetwork = baseline('networkBytes');
  }

  void _stopStartupSampling() {
    _startupSampleTimer?.cancel();
    _startupSampleTimer = null;
    if (_samplingSince case final int since) {
      // Pause and background time do not count as time spent startup buffering.
      _sampledFor += _clock.elapsedMilliseconds - since;
      _samplingSince = null;
    }
    _baselineAt = _baselineBytes = _baselineNetwork = null;
  }

  void _finishStartupSampling() {
    _startupSampleDone = true;
    _stopStartupSampling();
  }

  void _updateStartupSampling() {
    if (!_canSampleStartup) {
      _stopStartupSampling();
    } else if (_startupSampleTimer == null) {
      _samplingSince ??= _clock.elapsedMilliseconds;
      _setBaseline(_lastSample, _sampleAt);
      _scheduleStartupSamples();
    }
  }

  void _scheduleStartupSamples() {
    final milestone = _startupMilestones[_nextMilestone];
    final elapsed = _sampledFor + _clock.elapsedMilliseconds - _samplingSince!;
    final remaining = milestone * 1000 - elapsed;
    _startupSampleTimer = Timer(
      Duration(milliseconds: remaining > 0 ? remaining : 0),
      () {
        _startupSampleTimer = null;
        if (!_canSampleStartup) return;
        final dt = _sampleAt != null && _baselineAt != null
            ? _sampleAt! - _baselineAt!
            : 0;
        int? delta(String key, int? baseline) {
          final value = _lastSample[key];
          return _lastSample['seekSerial'] == _baselineSeek &&
                  value is int &&
                  baseline != null &&
                  value >= baseline
              ? value - baseline
              : null;
        }

        int? rate(int? bytes) =>
            bytes != null && dt > 0 ? (bytes * 8 / dt).round() : null;
        final served = delta('bytes', _baselineBytes);
        VideoLog.instance.add(
          VideoLog.media3StartupSample(
            milestone,
            _lastSample,
            bytesDelta: served,
            kbps: rate(served),
            networkKbps: rate(delta('networkBytes', _baselineNetwork)),
            sampleAgeMs: _sampleAgeMs,
          ),
        );
        if (dt > 0) _setBaseline(_lastSample, _sampleAt);
        _nextMilestone++;
        if (_canSampleStartup) {
          _scheduleStartupSamples();
        } else {
          _finishStartupSampling();
        }
      },
    );
  }

  void _diagnose(Media3Event data) {
    final line = VideoLog.media3Diagnostic(data);
    if (line == null) return;
    if (data['type'] == 'surface' && data['surfaceType'] == 'surfaceView') {
      final valid = data['valid'] == true;
      _surfaceLog?.cancel();
      if (_reported['surface'] == line) return;
      void record() {
        if (!active || suspended) return;
        _reported['surface'] = line;
        _loggedValid = valid;
        VideoLog.instance.add('Media3 $line');
      }

      if (valid != _loggedValid) {
        record();
      } else {
        _surfaceLog = Timer(const Duration(milliseconds: 300), record);
      }
      return;
    }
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

  static const _incompatibleTracks = '音视频分轨需要可跳转的点播片源';

  void _fail(String reason, {bool nativeStopped = false}) {
    if (!active) return;
    _resetSurfaceLog();
    _failed = true;
    _stopStartupSampling();
    _watchdog?.cancel();
    _frameTimer?.cancel();
    // Send before the callback can start a replacement generation.
    if (_opened && !nativeStopped) unawaited(_abortNative());
    onFailure(reason);
  }

  Future<void> _abortNative() async {
    try {
      await methods.invokeMethod<void>('abort', identity);
    } catch (_) {
      VideoLog.instance.add('Media3 停止加载异常');
    }
  }

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?> fields = const {},
  ]) async {
    if (!_opened || !active) return null;
    try {
      return await methods.invokeMethod<T>(method, {...identity, ...fields});
    } catch (error) {
      final incompatible =
          method == 'open' &&
          error is PlatformException &&
          error.code == 'MEDIA3_TRACKS_INCOMPATIBLE';
      _fail(
        incompatible ? _incompatibleTracks : '原生播放通道异常',
        nativeStopped: incompatible,
      );
      return null;
    }
  }

  Future<void> selectSubtitleTrack({
    required bool enabled,
    int? groupIndex,
    int? trackIndex,
  }) => _subtitleCommand('selectSubtitleTrack', {
    'enabled': enabled,
    'groupIndex': ?groupIndex,
    'trackIndex': ?trackIndex,
  });

  Future<void> selectAudioTrack({
    required int groupIndex,
    required int trackIndex,
  }) => _audioCommand('selectAudioTrack', {
    'groupIndex': groupIndex,
    'trackIndex': trackIndex,
  });

  Future<void> setLoudnessGain(int gainMb) =>
      _audioCommand('setLoudnessGain', {'gainMb': gainMb.clamp(0, 1500)});

  Future<void> _audioCommand(String method, Map<String, Object?> fields) async {
    if (!_opened || !active) return;
    try {
      await methods.invokeMethod<void>(method, {...identity, ...fields});
    } catch (_) {
      // Audio controls are optional across Media3 versions.
    }
  }

  Future<void> setSubtitleStyle(SubtitleStyleSettings style) {
    subtitleStyle = style;
    return _subtitleCommand('setSubtitleStyle', {
      'fontScale': style.fontScale,
      'bottomPaddingFraction': style.bottomPaddingFraction,
      'backgroundOpacity': style.background.opacity,
    });
  }

  Future<void> _subtitleCommand(
    String method,
    Map<String, Object?> fields,
  ) async {
    if (!_opened || !active) return;
    try {
      await methods.invokeMethod<void>(method, {...identity, ...fields});
    } on MissingPluginException {
      throw const SubtitleException('当前播放内核暂不支持字幕设置');
    } on PlatformException {
      throw const SubtitleException('字幕设置失败，请重试');
    }
  }

  Future<void> play() {
    wantsPlay = true;
    _pausePending = false;
    interrupted = false;
    return _invoke('play');
  }

  Future<void> pause() {
    wantsPlay = false;
    _pausePending = true;
    _stopStartupSampling();
    return _invoke('pause');
  }

  Future<void> clearInterruption() async {
    if (!active || suspended || !interrupted) return;
    interrupted = false;
    await _invoke('clearInterruption');
  }

  Future<Map<Object?, Object?>?> captureFrame() async {
    if (!_opened || !active || suspended || !firstFrame || !_surfaceValid) {
      return null;
    }
    final view = _view, epoch = _surfaceEpoch, suspension = suspensionEpoch;
    final frame = await methods.invokeMapMethod<Object?, Object?>(
      'captureFrame',
      identity,
    );
    if (!active ||
        suspended ||
        !firstFrame ||
        !_surfaceValid ||
        view != _view ||
        epoch != _surfaceEpoch ||
        suspension != suspensionEpoch) {
      if (frame?['path'] case final String path) {
        await WatchAlbumPlatform.deleteFrame(path);
      }
      return null;
    }
    return frame;
  }

  Future<bool> seek(Duration position) async {
    if (suspended || isLive) return false;
    final epoch = suspensionEpoch;
    final accepted = await _invoke<bool>('seek', {
      'positionMs': position.inMilliseconds,
    });
    return accepted == true && active && epoch == suspensionEpoch;
  }

  Future<void> setSpeed(double value) {
    if (active) {
      runInAction(() => _telemetry.value = telemetry._update({'speed': value}));
    }
    return _invoke('setSpeed', {'speed': speed = value});
  }

  Future<void> setVolume(double gain) =>
      _invoke('setVolume', {'volume': _volume = gain.clamp(0.0, 1.0)});
  Future<void> setFit(String fit) => _invoke('fit', {'fit': fit});

  Future<void> setSuspended(bool value) async {
    if (!active || suspended == value) return;
    suspended = value;
    if (value) {
      _resetSurfaceLog();
      _suspensionEpoch++;
      _initialBuffering = false;
      _stopStartupSampling();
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
    _resetSurfaceLog();
    _disposed = true;
    firstFrame = false;
    runInAction(() => _telemetry.value = const Media3Telemetry._());
    _stopStartupSampling();
    _watchdog?.cancel();
    _frameTimer?.cancel();
    final cancel = _subscription?.cancel();
    audioTracks.value = const [];
    try {
      if (_opened) await methods.invokeMethod<void>('dispose', identity);
    } on MissingPluginException {
      // The engine has already detached and released all of its sessions.
    } on PlatformException {
      VideoLog.instance.add('Media3 资源释放异常');
    } finally {
      await cancel;
      audioTracks.dispose();
    }
  }
}

String? _trustedOrigin(PlaybackInitParams params, bool external) {
  if (external) return null;
  final server = AuthService.instance.adminPage;
  final page = Uri.tryParse(params.pageUrl);
  if (server == null ||
      page == null ||
      page.scheme != 'https' ||
      page.host.isEmpty ||
      page.userInfo.isNotEmpty ||
      page.origin != server.origin) {
    return null;
  }
  return server.origin;
}

/// One MPV open owns exactly one native handle. Never expose the path to diagnostics.
final class MpvProxyBridge {
  MpvProxyBridge._(this._id, this.url);

  final int _id;
  final String url;
  StreamSubscription<dynamic>? _events;
  bool _closed = false;

  static Future<MpvProxyBridge?> open({
    required PlaybackInitParams params,
    required int owner,
    required int generation,
    required bool isAndroid,
    required bool Function() isCurrent,
  }) async {
    if (!isAndroid ||
        params.isLocalPlayback ||
        params.isLive ||
        params.videoSourceFormat == VideoSourceFormat.hls ||
        !isCurrent()) {
      return null;
    }
    final uri = Uri.tryParse(params.videoUrl);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty ||
        uri.host == 'localhost' ||
        uri.host == '::1' ||
        uri.host.startsWith('127.') ||
        RegExp(
          r'\.(m3u8?|mpd|flv)$',
          caseSensitive: false,
        ).hasMatch(uri.path)) {
      return null;
    }
    int? unclaimed;
    try {
      final pending = Media3Bridge.methods.invokeMapMethod<Object?, Object?>(
        'openMpvProxy',
        {
          'owner': owner,
          'generation': generation,
          'url': params.videoUrl,
          'headers': params.httpHeaders,
          'external': params.external,
          'trustedOrigin': _trustedOrigin(params, params.external),
        },
      );
      final result = await pending.timeout(
        const Duration(seconds: 1),
        onTimeout: () {
          // A late native reply must still be paired with a close.
          unawaited(
            pending.then<void>((lateResult) async {
              if (lateResult?['id'] case final int id) await _release(id);
            }, onError: (Object _) {}),
          );
          return null;
        },
      );
      final id = result?['id'];
      if (id is! int) return null;
      unclaimed = id;
      final url = result?['url'];
      if (!isCurrent() ||
          url is! String ||
          !RegExp(r'^http://127\.0\.0\.1:[0-9]{1,5}/[a-f0-9]{32}/media$')
              .hasMatch(url)) {
        return null;
      }
      final proxy = MpvProxyBridge._(id, url);
      proxy._events = Media3Bridge._stream.listen((event) {
        if (proxy._closed ||
            !isCurrent() ||
            event is! Media3Event ||
            event['type'] != 'mpvFirstByte' ||
            event['ownerId'] != owner ||
            event['generation'] != generation ||
            event['id'] != id) {
          return;
        }
        if (event['ms'] case final int ms when ms >= 0) {
          VideoLog.instance.add('MPV 代理首字节 · $ms ms');
        }
      }, onError: (Object _) {});
      unclaimed = null;
      return proxy;
    } catch (_) {
      return null;
    } finally {
      if (unclaimed != null) unawaited(_release(unclaimed));
    }
  }

  Future<void> setSuspended(bool value) async {
    if (_closed) return;
    try {
      await Media3Bridge.methods.invokeMethod<void>('setMpvProxySuspended', {
        'id': _id,
        'suspended': value,
      });
    } catch (_) {
      /* Engine detached. */
    }
  }

  static Future<void> _release(int id) async {
    try {
      await Media3Bridge.methods.invokeMethod<void>('closeMpvProxy', {
        'id': id,
      });
    } catch (_) {
      /* Engine detached. */
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final release = _release(_id);
    await _events?.cancel();
    await release;
  }
}
