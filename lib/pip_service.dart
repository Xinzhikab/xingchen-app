import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Android 原生画中画（PiP）小窗管理
class PipService {
  PipService._() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'pipChanged') {
        final active = call.arguments == true;
        if (inPip.value != active) {
          inPip.value = active;
        }
      }
      return null;
    });
  }

  static final PipService I = PipService._();
  static const _ch = MethodChannel('top.syncwe.sw_app/pip');

  /// 当前是否处于画中画小窗状态
  final ValueNotifier<bool> inPip = ValueNotifier<bool>(false);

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

  /// 启动后台音频保活前台服务（仅听声音 / 后台播放期间保持音频通路不被系统杀掉）
  Future<void> startBgAudio(String title) async {
    try {
      await _ch.invokeMethod<bool>('startBgAudio', {'title': title});
    } catch (_) {}
  }

  /// 停止后台音频保活前台服务
  Future<void> stopBgAudio() async {
    try {
      await _ch.invokeMethod<bool>('stopBgAudio');
    } catch (_) {}
  }
}
