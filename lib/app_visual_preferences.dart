import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme_color.dart';

enum AvatarFrame { none, stars, moon }

/// 独立外观偏好，与会话、账号及房间状态分开持久化。
class AppVisualPreferences {
  AppVisualPreferences._();
  static final I = AppVisualPreferences._();

  @visibleForTesting
  AppVisualPreferences.forTesting();

  static const _coupleKey = 'couple_accent_mode';
  static const _frameKey = 'avatar_frame';
  static const _festivalKey = 'festival_palette';
  static const _watermarkKey = 'screenshot_watermark';
  final watermark = ValueNotifier(false);
  bool _watermarkEdited = false;
  bool _festivalEdited = false;
  final frame = ValueNotifier(AvatarFrame.none);
  bool _frameEdited = false;
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _edited = false;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (!_watermarkEdited) watermark.value = prefs.get(_watermarkKey) == true;
    if (!_festivalEdited) {
      final name = prefs.get(_festivalKey);
      AppThemeColor.setFestival(
        FestivalPalette.values.where((v) => v.name == name).firstOrNull ??
            FestivalPalette.off,
      );
    }
    if (!_frameEdited) {
      final name = prefs.get(_frameKey);
      frame.value =
          AvatarFrame.values.where((v) => v.name == name).firstOrNull ??
          AvatarFrame.none;
    }
    if (!_edited) {
      AppThemeColor.setCoupleAccentMode(
        AppCoupleAccentMode.fromName(prefs.getString(_coupleKey)),
      );
    }
  }

  Future<void> setWatermark(bool enabled) {
    _watermarkEdited = true;
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(_watermarkKey, enabled)) {
        throw StateError('截图水印保存失败');
      }
      watermark.value = enabled;
    });
    return _writes;
  }

  Future<void> setFestival(FestivalPalette value) {
    _festivalEdited = true;
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_festivalKey, value.name)) {
        throw StateError('节日配色保存失败');
      }
      AppThemeColor.setFestival(value);
    });
    return _writes;
  }

  Future<void> setFrame(AvatarFrame value) {
    _frameEdited = true;
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_frameKey, value.name)) {
        throw StateError('头像框保存失败');
      }
      frame.value = value;
    });
    return _writes;
  }

  /// 同步刷新可见状态，串行写入以保持快速连点时最后一次选择。
  Future<void> setCoupleAccentMode(AppCoupleAccentMode mode) {
    _edited = true;
    AppThemeColor.setCoupleAccentMode(mode);
    _writes = _writes.catchError((Object _) {}).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setString(_coupleKey, mode.name)) {
        throw StateError('外观偏好保存失败');
      }
    });
    return _writes;
  }
}
