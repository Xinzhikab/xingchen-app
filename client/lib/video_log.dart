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
