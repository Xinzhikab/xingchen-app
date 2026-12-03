import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android 原生画中画（PiP）小窗 & 通知栏媒体控制器管理
class PipService {
  PipService._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') {
        final active = call.arguments == true;
        if (inPip.value != active) {
          inPip.value = active;
        }
      } else if (call.method == 'mediaAction') {
        final map = call.arguments is Map ? call.arguments as Map : null;
        final action = map?['action']?.toString() ?? '';
        final pos = (map?['positionMs'] as num?)?.toInt();
        if (action.isNotEmpty) {
          onMediaAction?.call(action, pos);
        }
      }
      return null;
    });
  }

  static final PipService I = PipService._();
  static const _ch = MethodChannel('top.syncwe.sw_app/pip');

  /// 当前是否处于画中画小窗状态
  final ValueNotifier<bool> inPip = ValueNotifier<bool>(false);

  /// 通知栏 / 锁屏 / 蓝牙耳机媒体控制回调（toggle / play / pause / prev / next / seek / close）
  void Function(String action, int? positionMs)? onMediaAction;

  Future<bool> isSupported() async {
    try {
      return await _ch.invokeMethod<bool>('isSupported') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> enter({double aspectRatio = 16 / 9}) async {
    try {
      final safe = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16 / 9;
      return await _ch.invokeMethod<bool>('enter', {
            'w': (safe * 1000).round(),
            'h': 1000,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 配置退出前台自动进入画中画（Android 12+ 使用 setAutoEnterEnabled，低版本走 onUserLeaveHint）
  Future<void> setAutoPip({
    required bool enabled,
    double aspectRatio = 16 / 9,
  }) async {
    try {
      final safe = aspectRatio.isFinite && aspectRatio > 0 ? aspectRatio : 16 / 9;
      await _ch.invokeMethod<bool>('setAutoPip', {
        'enabled': enabled,
        'w': (safe * 1000).round(),
        'h': 1000,
      });
    } catch (_) {}
  }

  /// 启动音乐播放器同款后台媒体前台服务（MediaSession + MediaStyle 通知栏控制）
  Future<void> startBgAudio(
    String title, {
    String subtitle = '',
    bool isPlaying = true,
    bool isLive = false,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    try {
      await _ch.invokeMethod<bool>('startBgAudio', {
        'title': title,
        'subtitle': subtitle,
        'isPlaying': isPlaying,
        'isLive': isLive,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  /// 更新已启动的通知栏媒体控制状态（播放/暂停、标题、进度、直播态）
  Future<void> updateBgAudio(
    String title, {
    String subtitle = '',
    bool isPlaying = true,
    bool isLive = false,
    int positionMs = 0,
    int durationMs = 0,
  }) async {
    try {
      await _ch.invokeMethod<bool>('updateBgAudio', {
        'title': title,
        'subtitle': subtitle,
        'isPlaying': isPlaying,
        'isLive': isLive,
        'positionMs': positionMs,
        'durationMs': durationMs,
      });
    } catch (_) {}
  }

  /// 停止后台媒体前台服务并移除通知栏控制器
  Future<void> stopBgAudio() async {
    try {
      await _ch.invokeMethod<bool>('stopBgAudio');
    } catch (_) {}
  }
}
