import 'package:flutter/material.dart';
import 'package:prism_ui/color.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;

enum FestivalPalette {
  off('跟随基础色', null),
  spring('新春红', Color(0xffb93045)),
  winter('冬夜蓝', Color(0xff375fc4));

  const FestivalPalette(this.label, this.seed);
  final String label;
  final Color? seed;
}

enum AppCoupleAccentMode {
  none,
  accents,
  expanded;

  String get label => switch (this) {
    none => '关闭',
    accents => '点缀',
    expanded => '扩展',
  };

  static AppCoupleAccentMode fromName(String? value) =>
      values.where((mode) => mode.name == value).firstOrNull ?? accents;
}

/// 液态玻璃渲染档位（对齐 FlClash / prism_ui 规范，默认 standard）
enum AppLiquidGlassMode {
  none,
  standard,
  ultra;

  bool get enabled => this != AppLiquidGlassMode.none;

  prism.LiquidGlassQuality? get quality => switch (this) {
        AppLiquidGlassMode.none => null,
        AppLiquidGlassMode.standard => prism.LiquidGlassQuality.standard,
        AppLiquidGlassMode.ultra => prism.LiquidGlassQuality.ultra,
      };

  String get label => switch (this) {
        AppLiquidGlassMode.none => '关闭',
        AppLiquidGlassMode.standard => '标准',
        AppLiquidGlassMode.ultra => '极致',
      };

  static AppLiquidGlassMode fromName(String? raw) {
    for (final mode in values) {
      if (mode.name == raw) return mode;
    }
    return AppLiquidGlassMode.standard;
  }
}

/// 全局外观状态底盘：
///
/// - 8 个系统种子色，默认蓝色，已保存的主题选择继续沿用
/// - 托管 `colorStyle`（默认 vivid）、`pureBlack`（默认关）、`liquidGlassMode`（默认 standard）、`nightMode`
/// - 任何外观项变化都会递增 `revision`（夜间模式同时递增 `nightRevision` 兼容既有监听）
/// - 保留深色观影色板（`bg` / `card` / `line` / `text2` 等）供播放页 `D.*` 使用
class AppThemeColor {
  AppThemeColor._();

  /// 一期默认蓝色强调；暖粉通过情侣语义色小面积使用。
  static const int defaultIndex = 0;

  /// 8 个 iOS 系统种子色（按 macOS 强调色顺序）
  static const List<Color> palette = [
    Color(0xFF007AFF), // 蓝
    Color(0xFFCB30E0), // 紫
    Color(0xFFFF2D55), // 粉
    Color(0xFFFF383C), // 红
    Color(0xFFFF8D28), // 橙
    Color(0xFFFFCC00), // 黄
    Color(0xFF34C759), // 绿
    Color(0xFF8E8E93), // 灰
  ];

  /// 主题色中文名（设置页展示用）
  static const List<String> paletteNames = [
    '蓝',
    '紫',
    '粉',
    '红',
    '橙',
    '黄',
    '绿',
    '灰',
  ];

  /// 旧 10 色 SyncWe 调色板索引到新 8 色 iOS 调色板索引的一次性迁移映射：
  /// 0蓝→0、1紫→1、2绿→6、3橙→4、4玫红→2、5青→0、6靛蓝→0、7红→3、8黄→5、9天青→0
  static const List<int> legacyPaletteMap = [0, 1, 6, 4, 2, 0, 0, 3, 5, 0];

  static FestivalPalette _festival = FestivalPalette.off;
  static FestivalPalette get festival => _festival;
  static Color get _primary => _festival.seed ?? palette[_index];
  static void setFestival(FestivalPalette value) {
    if (_festival == value) return;
    _festival = value;
    _bumpRevision();
  }
  static int _index = defaultIndex;
  static prism.ColorStyle _colorStyle = prism.ColorStyle.vivid;
  static bool _pureBlack = false;
  static AppLiquidGlassMode _liquidGlassMode = AppLiquidGlassMode.standard;
  static AppCoupleAccentMode _coupleAccentMode = AppCoupleAccentMode.accents;

  /// 外观综合变更信号：主题色 / 配色风格 / 纯黑模式 / 液态玻璃档位变化均递增触发整树刷新
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// 夜间模式变更信号：触发整棵 UI 重建（保留兼容既有监听）
  static final ValueNotifier<int> nightRevision = ValueNotifier<int>(0);

  /// 当前是否夜间模式（持久化归属 AppSession，启动与切换时同步到此）
  static bool nightMode = false;

  static Color get primary => _primary;
  static int get index => _index;
  static prism.ColorStyle get colorStyle => _colorStyle;
  static bool get pureBlack => _pureBlack;
  static AppLiquidGlassMode get liquidGlassMode => _liquidGlassMode;
  static AppCoupleAccentMode get coupleAccentMode => _coupleAccentMode;

  static void setCoupleAccentMode(AppCoupleAccentMode mode) {
    if (_coupleAccentMode == mode) return;
    _coupleAccentMode = mode;
    _bumpRevision();
  }
  static bool get liquidGlassEnabled => _liquidGlassMode.enabled;
  static prism.LiquidGlassQuality? get liquidGlassQuality =>
      _liquidGlassMode.quality;

  static void _bumpRevision() {
    revision.value = revision.value + 1;
  }

  /// 将旧版 10 色索引安全映射到新版 8 色索引
  static int mapLegacyIndex(int saved) {
    if (saved >= 0 && saved < legacyPaletteMap.length) {
      return legacyPaletteMap[saved];
    }
    return defaultIndex;
  }

  /// 根据是否已迁移安全选中主题色并返回落定的新索引
  static int selectLegacyOrIndex(int saved, {required bool migrated}) {
    final target = migrated
        ? (saved >= 0 && saved < palette.length ? saved : defaultIndex)
        : mapLegacyIndex(saved);
    select(target);
    return target;
  }

  static void select(int i) {
    if (i < 0 || i >= palette.length) return;
    _index = i;
    _bumpRevision();
  }

  static void setColorStyle(prism.ColorStyle style) {
    if (_colorStyle == style) return;
    _colorStyle = style;
    _bumpRevision();
  }

  static void setPureBlack(bool value) {
    if (_pureBlack == value) return;
    _pureBlack = value;
    _bumpRevision();
  }

  static void setLiquidGlassMode(AppLiquidGlassMode mode) {
    if (_liquidGlassMode == mode) return;
    _liquidGlassMode = mode;
    _bumpRevision();
  }

  static void setNightMode(bool value) {
    if (nightMode == value) return;
    nightMode = value;
    nightRevision.value = nightRevision.value + 1;
  }

  static prism.ColorStyle parseColorStyle(String? raw) {
    for (final style in prism.ColorStyle.values) {
      if (style.name == raw) return style;
    }
    return prism.ColorStyle.vivid;
  }

  static String colorStyleLabel(prism.ColorStyle style) => switch (style) {
        prism.ColorStyle.vivid => '鲜明',
        prism.ColorStyle.tinted => '渲染',
        prism.ColorStyle.soft => '柔和',
        prism.ColorStyle.monochrome => '单色',
      };

  // ---------- 由主题色派生的深色观影表面（供播放页 D.* 使用，保持暗场画质不变） ----------
  static const Color _neutral = Color(0xFF0E0E0E);
  static const Color _neutralCard = Color(0xFF1A1A1A);

  static Color get bg =>
      Color.alphaBlend(_primary.withValues(alpha: 0.045), _neutral);
  static Color get bgSoft =>
      Color.alphaBlend(_primary.withValues(alpha: 0.09), _neutral);
  static Color get card =>
      Color.alphaBlend(_primary.withValues(alpha: 0.10), _neutralCard);
  static Color get card2 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.16), _neutralCard);
  static Color get line => Color.alphaBlend(
      _primary.withValues(alpha: 0.12), const Color(0xFF2A2A2A));

  /// 主题色的暗调（气泡、图标底）
  static Color get accentDim =>
      Color.alphaBlend(_primary.withValues(alpha: 0.22), _neutralCard);

  /// 主题色上的文字/图标颜色（深色，保证对比度）
  static Color get onAccent {
    final l = _primary.computeLuminance();
    return l > 0.55 ? const Color(0xFF141212) : const Color(0xFF12070A);
  }

  static const Color text = Color(0xFFFFFFFF);

  static Color get text2 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.06), _text2Base);

  static Color get text3 =>
      Color.alphaBlend(_primary.withValues(alpha: 0.08), _text3Base);

  static const Color _text2Base = Color(0xFFB0ACAC);
  static const Color _text3Base = Color(0xFF7A7676);
}
