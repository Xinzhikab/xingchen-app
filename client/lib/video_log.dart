import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'auth_service.dart';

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
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      SchedulerBinding.instance.addPostFrameCallback((_) => notifyListeners());
    } else {
      notifyListeners();
    }
  }

  static String media3Issue(Map<Object?, Object?> event) {
    final http = event['http'];
    if (http is int && http >= 400 && http <= 599) return 'HTTP $http';
    final category = switch (event['category']) {
      'AUDIO' => '音频轨道不支持',
      'VIDEO' => '设备不支持该视频硬解',
      'RANGE' => '片源不支持此范围请求',
      'NOT_MEDIA' => '片源返回非媒体内容',
      'HTTPS' => '片源地址不安全',
      _ => '播放异常',
    };
    final code = event['code'];
    return code is int ? '$category · Media3 $code' : category;
  }

  static String _number(Object? value) =>
      value is int && value >= 0 ? '$value' : '?';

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
