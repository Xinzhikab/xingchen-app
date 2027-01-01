import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'auth_service.dart';
import 'diagnostic_error.dart';

// Only controlled messages and numeric telemetry may enter the copyable log.
class VideoLog extends ChangeNotifier {
  VideoLog._();
  static final instance = VideoLog._();
  final _entries = <NetworkLogEntry>[];
  List<NetworkLogEntry> get entries => List.unmodifiable(_entries);
  void clear() {
    _entries.clear();
    notifyListeners();
  }

  void add(String message, {NetworkLogLevel level = NetworkLogLevel.info}) {
    _entries.add(NetworkLogEntry(message, level));
    if (_entries.length > 120) _entries.removeAt(0);
    // Unit tests and background callers can log before a binding is installed.
    SchedulerBinding? binding;
    try {
      binding = SchedulerBinding.instance;
    } catch (_) {
      // There is no widget tree to protect from synchronous notification.
    }
    if (binding?.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      binding!.addPostFrameCallback((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }

  void addFailure(String operation, Object error) {
    add(
      '$operation 失败 · ${diagnosticError(error)}',
      level: NetworkLogLevel.warning,
    );
  }

  static String media3Issue(Map<Object?, Object?> event) {
    final http = event['http'];
    if (http is int && http >= 400 && http <= 599) return 'HTTP $http';
    final code = event['code'];
    final category = switch (event['category']) {
      'AUDIO' => '未能选用该音频轨道',
      'VIDEO' => '未能选用该视频轨道',
      'AUDIO_UNSUPPORTED' => '设备没有支持该音频格式的解码器',
      'VIDEO_UNSUPPORTED' => '设备没有支持该视频格式的解码器',
      'AUDIO_CAPABILITIES' => '音频格式超出解码能力',
      'VIDEO_CAPABILITIES' => '视频格式超出解码能力',
      'DRM' => '设备不支持该轨道的内容保护方式',
      'RANGE' => '片源不支持此范围请求',
      'UNVERIFIED_RESUME' => '片源中断且无法验证续传，请刷新片源',
      'NOT_MEDIA' => '片源返回非媒体内容',
      'HTTPS' => '片源地址不安全',
      _ when code == 4004 => '媒体格式超出解码能力',
      _ when code == 4005 => '媒体轨道格式不受支持',
      _ => '播放异常',
    };
    return code is int ? '$category · Media3 $code' : category;
  }

  static String _number(Object? value) =>
      value is int && value >= 0 ? '$value' : '?';

  static String _frameRate(Object? value) =>
      value is num && value.isFinite && value > 0 && value <= 1000
      ? value.toStringAsFixed(2)
      : '?';

  static const _trackMimes = {
    'video/avc',
    'video/hevc',
    'video/dolby-vision',
    'video/av01',
    'video/x-vnd.on2.vp9',
    'video/x-vnd.on2.vp8',
    'video/wvc1',
    'video/mpeg2',
    'video/mpeg',
    'video/mp4v-es',
    'video/3gpp',
    'video/mjpeg',
    'video/apv',
    'video/mv-hevc',
    'video/x-unknown',
    'audio/mp4a-latm',
    'audio/flac',
    'audio/opus',
    'audio/vorbis',
    'audio/mpeg',
    'audio/ac3',
    'audio/eac3',
    'audio/eac3-joc',
    'audio/ac4',
    'audio/true-hd',
    'audio/vnd.dts',
    'audio/vnd.dts.hd',
    'audio/raw',
    'audio/alac',
    'audio/x-unknown',
  };

  static final _trackCodecs = RegExp(
    r'^(?:avc[1-4]\.[0-9a-f]{6}|(?:hev1|hvc1|hev2|hvc2)\.[abc]?[0-9]{1,2}\.[0-9a-f]{1,8}\.[lh][0-9]{1,3}(?:\.[0-9a-f]{2}){0,6}|(?:dvav|dva1|dvhe|dvh1|dav1|dvc1)\.[0-9]{2}\.[0-9]{2}|(?:av01|vp08|vp09)(?:\.[0-9]{1,3}[mh]?){0,9}|mp4a\.[0-9a-f]{2}(?:\.[0-9]{1,3})?|vc-1|wvc1|mp2v|mp2a|flac|opus|vorbis|ac-3|ec-3|ac-4|alac|mlpa|dtsc|dtsh|dtsl|dtse)$',
    caseSensitive: false,
  );

  static String _trackCodec(Object? value) =>
      value is String &&
          value.length <= 64 &&
          _trackCodecs.matchAsPrefix(value)?.end == value.length
      ? value
      : '?';

  static String decoderMode(Object? value) => switch (value) {
    'hardware' => '硬解',
    'software' => '系统软解',
    'ffmpeg' => 'FFmpeg 软解',
    _ => '未确认',
  };

  static String media3Sample(Map<Object?, Object?> e) =>
      'pos=${_number(e['positionMs'])} buffered=${_number(e['bufferedMs'])} '
      'ahead=${_number(e['totalBuffer'])} ms bytes=${_number(e['bytes'])} frames=${_number(e['frames'])}';

  static String media3StartupSample(
    int seconds,
    Map<Object?, Object?> e, {
    required int? bytesDelta,
    required int? kbps,
    required int? sampleAgeMs,
    int? networkKbps,
  }) {
    String n(String key) => _number(e[key]);
    String b(String key) => switch (e[key]) {
      true => 'true',
      false => 'false',
      _ => '?',
    };
    const modes = {
      'probe',
      'first-range',
      '4x1M',
      '2x1M',
      '1x1M',
      'single',
      'single-small',
      'single-range',
      'single-unknown',
      'single-limit',
      'single-version',
    };
    final mode = e['prefetch'];
    final prefetch = mode is String && modes.contains(mode) ? mode : '?';
    return 'Media3 首缓冲 $seconds 秒 · pos=${n('positionMs')} buffered=${n('bufferedMs')} '
        'ahead=${n('totalBuffer')} ms bytesDelta=${_number(bytesDelta)} kbps=${_number(kbps)} '
        'videoReady=${b('videoReady')} audioReady=${b('audioReady')} audioTrackInit=${b('audioTrackInit')} '
        'frames=${n('frames')} seekSerial=${n('seekSerial')} loading=${b('loading')} '
        'prefetch=$prefetch netKbps=${_number(networkKbps)} '
        'retrying=${b('retrying')} sampleAgeMs=${_number(sampleAgeMs)}';
  }

  // Never stringify arbitrary channel data, format objects or exceptions.
  static String? media3Diagnostic(Map<Object?, Object?> e) {
    String n(String field) => _number(e[field]);
    String choice(String field, Set<String> allowed) {
      final value = e[field];
      return value is String && allowed.contains(value) ? value : '?';
    }

    if (e['type'] == 'trackFormat') {
      final kind = choice('kind', const {'audio', 'video'});
      final stage = choice('stage', const {'selection', 'error'});
      final support = switch (e['support']) {
        4 => 'handled',
        3 => 'exceeds-capabilities',
        2 => 'unsupported-drm',
        1 => 'unsupported-subtype',
        0 => 'unsupported-type',
        _ => '?',
      };
      final selected = switch (e['selected']) {
        true => '已选中',
        false => '未选中',
        _ => '?',
      };
      final detail = switch (kind) {
        'video' =>
          '${n('trackWidth')}×${n('trackHeight')} · fps=${_frameRate(e['frameRate'])} · '
              '${choice('colorInfo', const {'SDR', 'HDR10', 'PQ', 'HLG', 'DolbyVision'})}',
        'audio' => '${n('channels')}ch · ${n('sampleRate')} Hz',
        _ => '?',
      };
      return '轨道 $kind · $stage/$selected · mime=${choice('mimeType', _trackMimes)} · '
          'codecs=${_trackCodec(e['codecs'])} · $detail · support=$support · ${decoderMode(e['decoderMode'])}';
    }

    final state = switch (e['state']) {
      1 => 'IDLE',
      2 => 'BUFFERING',
      3 => 'READY',
      4 => 'ENDED',
      _ => null,
    };
    if (state != null) {
      return '$state · playWhenReady=${e['playWhenReady'] == true} playing=${e['playing'] == true} '
          'loading=${e['loading'] == true} suppression=${n('suppression')}';
    }
    return switch (e['type']) {
      'surfaceReset' =>
        'Surface · ${e['valid'] == true ? '已创建' : '等待创建'} · ${n('viewId')}/${n('surfaceEpoch')}',
      'surface' =>
        '${choice('surfaceType', const {'surfaceView', 'textureView'})} · 视图 ${n('viewW')}×${n('viewH')} px · 输出 ${n('surfaceW')}×${n('surfaceH')} px · valid=${e['valid'] == true}',
      'videoFormat' =>
        '${choice('codec', const {'AVC', 'HEVC', 'AV1', 'DV', 'other'})} · profile=${n('profile')} level=${n('level')} · '
            '${choice('space', const {'BT709', 'BT601', 'BT2020'})}/${choice('transfer', const {'SDR', 'PQ', 'HLG'})} · Y/C=${n('depth')}/${n('chroma')} bit',
      'audioFormat' =>
        '${e['flac'] == true ? 'FLAC ${n('sourceBits')}bit' : '音频'} · ${n('channels')}ch · ${n('sampleRate')} Hz · 输入 PCM=${n('pcm')}',
      'audioTrack' =>
        'AudioTrack 初始化 · ${n('sampleRate')} Hz · 输出 PCM=${n('pcm')} mask=${n('mask')}',
      'audioTrackReleased' => 'AudioTrack 释放',
      'audioAdvancing' => '音频时钟开始推进',
      'flacFallback' => 'FLAC 扩展异常 · 切换系统音频解码器',
      'renderer' =>
        '${choice('kind', const {'audio', 'video'})} rendererReady=${e['rendererReady'] == true} index=${n('index')}',
      'seekTime' => '跳转就绪 · ${n('ms')} ms',
      'range' =>
        'Range · offset=${n('offset')} · HTTP ${n('http')} · 响应 ${n('ms')} ms',
      'loadStart' => '读取开始 · offset=${n('offset')}',
      'loadCancel' => '读取取消 · offset=${n('offset')} · bytes=${n('bytes')}',
      'firstByte' => '读取首字节 · offset=${n('offset')} · ${n('ms')} ms',
      'loadError' =>
        '读取异常 · offset=${n('offset')} · ${n('ms')} ms · retry=${e['retrying'] == true} · '
            '${choice('category', const {'RESPONSE', 'HTTP', 'PARSE', 'TIMEOUT', 'DNS', 'TLS', 'EOF', 'SOCKET', 'IO'})}',
      'sinkError' => '音频输出异常',
      'audioError' => '音频解码异常',
      'videoError' => '视频解码异常',
      'underrun' => '音频缓冲耗尽',
      _ => null,
    };
  }

  static String decoderName(Object? value) {
    if (value is String && RegExp(r'^[a-zA-Z0-9._+-]{1,96}$').hasMatch(value)) {
      return value;
    }
    return 'unknown';
  }

  static String issue(Object? error) {
    if (error is SourceFailure) {
      return switch (error.code) {
        'OPENLIST_DIRECT_UNVERIFIED' => '网盘直链校验未通过',
        'OPENLIST_DIRECT_UNAVAILABLE' => '网盘直链不可用',
        'SOURCE_UPSTREAM_FAILED' => '上游片源请求失败',
        'STALE_SELECTION' => '选片已变更',
        'FORBIDDEN' => '无播放权限',
        _ => '服务端未返回可用片源',
      };
    }
    // Classify message fields only; FormatException.source may contain secrets.
    // Return controlled labels rather than copying arbitrary Chinese text.
    if (error is FormatException || error is StateError) {
      final message = error is FormatException
          ? error.message
          : (error as StateError).message;
      if (message.contains('内网') ||
          message.contains('非公共 IP') ||
          message.contains('非公网') ||
          message.contains('非公共IP')) {
        return '域名解析为非公网地址';
      }
      for (final reason in const [
        '不在播放列表',
        '已变化',
        '已变更',
        '地址格式无效',
        '登录状态已失效',
        '播放页已关闭',
        '无播放权限',
        '影片不可用',
        '缺少剧集信息',
        '没有该片源的选集信息',
      ]) {
        if (message.contains(reason)) return reason;
      }
      return error is FormatException ? '地址格式无效' : '播放状态无效';
    }
    final originalText = error.toString();
    final text = originalText.toLowerCase();
    final netCode = RegExp(
      r'\bnet::err_[a-z0-9_]+\b',
      caseSensitive: false,
    ).firstMatch(originalText)?.group(0);
    if (netCode != null)
      return netCode.toUpperCase().replaceFirst('NET::', 'net::');
    final jsCode = RegExp(r'\b(?:js\s+)?mediaerror\.code\s*[=: ]+([1-4])\b')
        .firstMatch(text)
        ?.group(1);
    if (jsCode != null) return 'JS MediaError.code=$jsCode';
    final code = RegExp(
      r'\b(?:http(?:/\d(?:\.\d)?)?(?: error)?|response code|status code)[: =]+([45]\d\d)\b',
    ).firstMatch(text)?.group(1);
    if (code != null) return 'HTTP $code';
    if (text.contains('timeout') || text.contains('timed out')) return '请求超时';
    if (text.contains('decoder') || text.contains('codec')) return '解码异常';
    if (text.contains('certificate')) return '证书校验失败';
    if (text.contains('resolve host') || text.contains('failed host lookup')) {
      return '域名解析失败';
    }
    if (text.contains('source error')) return '视频数据读取失败';
    return '未提供具体错误码';
  }
}
