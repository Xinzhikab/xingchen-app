import 'package:flutter/material.dart';

/// 主题系统：对照 SyncWe 的「主题模式 + 主题颜色」设置页逆向。
///
/// - 10 个主题色取自 Material 500 调色板（与 SyncWe 完全一致）
/// - 深色背景不是纯黑，而是主题色按比例混入中性底：
///   页面底 6%、卡片 10%、次级卡片 14%
/// - 这样换主题色时整页氛围跟着变（粉色主题的底是 #22191A 这种偏红的深色）
class AppThemeColor {
  AppThemeColor._();

  /// SyncWe 的 10 个可选主题色
  static const List<Color> palette = [
    Color(0xFF2196F3), // 蓝
    Color(0xFF9C27B0), // 紫
    Color(0xFF4CAF50), // 绿
    Color(0xFFFF9800), // 橙
    Color(0xFFE91E63), // 玫红（默认选中）
    Color(0xFF009688), // 青
    Color(0xFF3F51B5), // 靛蓝
    Color(0xFFF44336), // 红
    Color(0xFFFFEB3B), // 黄
    Color(0xFF00BCD4), // 天青
  ];

  /// 主题色中文名（设置页展示用）
  static const List<String> paletteNames = [
    '蓝', '紫', '绿', '橙', '玫红', '青', '靛蓝', '红', '黄', '天青',
  ];

  static Color _primary = palette[4];
  static int _index = 4;

  /// 主题色变更信号：全局页面监听它重建（浅色页 P.* 与深色页 D.* 都跟着变）
  static final ValueNotifier<int> revision = ValueNotifier<int>(4);

  /// 夜间模式变更信号：触发整棵 UI 重建
  static final ValueNotifier<int> nightRevision = ValueNotifier<int>(0);

  /// 当前是否夜间模式。
  ///
  /// 为什么放在这里而不是 AppSession：`theme.dart` 的 `P.scheme` 要读它，
  /// 而 theme.dart 不能 import session.dart（session 已经 import 了 theme，
  /// 反过来就成循环依赖，Dart 编译不过）。这个类本来就是「全局主题状态」
  /// 的归属地，放这里最自然。
  ///
  /// 真正的持久化仍在 AppSession（SharedPreferences 的 night_mode 键），
  /// `setNightMode` 会把值同步过来。
  static bool nightMode = false;

  static Color get primary => _primary;
  static int get index => _index;

  static void select(int i) {
    if (i < 0 || i >= palette.length) return;
    _index = i;
    _primary = palette[i];
    revision.value = i;
  }

  // ---------- 由主题色派生的深色表面 ----------
  static const Color _neutral = Color(0xFF0E0E0E);
  static const Color _neutralCard = Color(0xFF1A1A1A);

  static Color get bg => Color.alphaBlend(_primary.withValues(alpha: 0.045), _neutral);
  static Color get bgSoft =>
      Color.alphaBlend(_primary.withValues(alpha: 0.09), _neutral);
  static Color get card =>
      Color.alphaBlend(_primary.withValues(alpha: 0.10), _neutralCard);
  static Color get card2 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.16), _neutralCard);
  static Color get line =>
      Color.alphaBlend(_primary.withValues(alpha: 0.12), const Color(0xFF2A2A2A));

  /// 主题色的暗调（气泡、图标底）
  static Color get accentDim =>
      Color.alphaBlend(_primary.withValues(alpha: 0.22), _neutralCard);

  /// 主题色上的文字/图标颜色（深色，保证对比度）
  static Color get onAccent {
    final l = _primary.computeLuminance();
    return l > 0.55 ? const Color(0xFF141212) : const Color(0xFF12070A);
  }

  static const Color text = Color(0xFFFFFFFF);

  /// 次级文字色。
  ///
  /// 原来是写死的 0xFFB0A8A9 —— 一个**偏玫红**的灰（因为默认主题是玫红）。
  /// 换成蓝/绿主题时，背景已经是蓝调/绿调，灰字却还偏红，整体发脏。
  /// 现在改为「中性灰 + 6% 当前主题色」，色温始终跟背景同源。
  ///
  /// 亮度保持在 0.55 以上（对比度够，次级文字也看得清）。
  static Color get text2 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.06), _text2Base);

  /// 三级文字色（更暗，用于时间戳/说明文字）
  static Color get text3 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.08), _text3Base);

  /// text2/text3 的中性底（纯灰，不带色温）
  static const Color _text2Base = Color(0xFFB0ACAC);
  static const Color _text3Base = Color(0xFF7A7676);

  // ---------- 浅色主题的对应色（夜间模式关掉时给 P.* 用）----------
  //
  // MD3 的 light scheme 已经自带 onSurface/onSurfaceVariant，
  // P.ink/ink2/ink3 直接取它，所以这里不需要额外定义浅色基准。
}

