import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:prism_ui/color.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/surface.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;

import 'app_theme_color.dart';

double _cssBlur(double cssBlur) =>
    cssBlur <= 1 ? 0.0 : (cssBlur / 2 - 0.5) / 0.57735;

/// 将 prism_ui 的独立 ColorScheme 桥接为 Flutter Material ColorScheme
ColorScheme _bridgeColorScheme(prism.ColorScheme s) => ColorScheme(
      brightness: s.brightness,
      primary: s.primary,
      onPrimary: s.onPrimary,
      primaryContainer: s.primaryContainer,
      onPrimaryContainer: s.onPrimaryContainer,
      primaryFixed: s.primaryFixed,
      primaryFixedDim: s.primaryFixedDim,
      onPrimaryFixed: s.onPrimaryFixed,
      onPrimaryFixedVariant: s.onPrimaryFixedVariant,
      secondary: s.secondary,
      onSecondary: s.onSecondary,
      secondaryContainer: s.secondaryContainer,
      onSecondaryContainer: s.onSecondaryContainer,
      secondaryFixed: s.secondaryFixed,
      secondaryFixedDim: s.secondaryFixedDim,
      onSecondaryFixed: s.onSecondaryFixed,
      onSecondaryFixedVariant: s.onSecondaryFixedVariant,
      tertiary: s.tertiary,
      onTertiary: s.onTertiary,
      tertiaryContainer: s.tertiaryContainer,
      onTertiaryContainer: s.onTertiaryContainer,
      tertiaryFixed: s.tertiaryFixed,
      tertiaryFixedDim: s.tertiaryFixedDim,
      onTertiaryFixed: s.onTertiaryFixed,
      onTertiaryFixedVariant: s.onTertiaryFixedVariant,
      error: s.error,
      onError: s.onError,
      errorContainer: s.errorContainer,
      onErrorContainer: s.onErrorContainer,
      surface: s.surface,
      onSurface: s.onSurface,
      surfaceDim: s.surfaceDim,
      surfaceBright: s.surfaceBright,
      surfaceContainerLowest: s.surfaceContainerLowest,
      surfaceContainerLow: s.surfaceContainerLow,
      surfaceContainer: s.surfaceContainer,
      surfaceContainerHigh: s.surfaceContainerHigh,
      surfaceContainerHighest: s.surfaceContainerHighest,
      onSurfaceVariant: s.onSurfaceVariant,
      outline: s.outline,
      outlineVariant: s.outlineVariant,
      shadow: s.shadow,
      scrim: s.scrim,
      inverseSurface: s.inverseSurface,
      onInverseSurface: s.onInverseSurface,
      inversePrimary: s.inversePrimary,
      surfaceTint: s.surfaceTint,
    );

prism.ColorScheme _generatePrismScheme({
  required Color seedColor,
  required bool dark,
  required prism.ColorStyle style,
  required bool pureBlack,
}) {
  final base = prism.seededColorScheme(
    seedColor: seedColor,
    brightness: dark ? Brightness.dark : Brightness.light,
    style: style,
  );
  // 鲜明风格承载一期固定表面，其他风格继续使用各自的染色/柔和/单色规则。
  if (style != prism.ColorStyle.vivid) return base.toPureBlack(pureBlack);
  final surfaces = dark
      ? base.copyWith(
          surface: const Color(0xFF101437),
          surfaceDim: const Color(0xFF0B1029),
          surfaceBright: const Color(0xFF3A426A),
          surfaceContainerLowest: const Color(0xFF0B1029),
          surfaceContainerLow: const Color(0xFF1C2449),
          surfaceContainer: const Color(0xFF283158),
          surfaceContainerHigh: const Color(0xFF303961),
          surfaceContainerHighest: const Color(0xFF3B446F),
          onSurface: const Color(0xFFF3F5FF),
          onSurfaceVariant: const Color(0xFFC3CBE9),
          outline: const Color(0xFF939DBF),
          outlineVariant: const Color(0xFF4B547A),
        )
      : base.copyWith(
          surface: const Color(0xFFF8FBFF),
          surfaceDim: const Color(0xFFDDE6F2),
          surfaceBright: const Color(0xFFFFFFFF),
          surfaceContainerLowest: const Color(0xFFFFFFFF),
          surfaceContainerLow: const Color(0xFFF2F7FE),
          surfaceContainer: const Color(0xFFEBF2FC),
          surfaceContainerHigh: const Color(0xFFE3ECF8),
          surfaceContainerHighest: const Color(0xFFDAE5F4),
        );
  return surfaces.toPureBlack(pureBlack);
}

/// 星辰液态玻璃设计令牌（FlClash / prism_ui HCT 配色 + iOS 27 超椭圆 + 表面层级）
class P {
  static prism.ColorScheme? _prismSchemeCache;
  static ColorScheme? _schemeCache;

  static void _ensureSchemeCache() {
    final ps = buildPrismTheme(dark: AppThemeColor.nightMode).colorScheme;
    if (!identical(_prismSchemeCache, ps) || _schemeCache == null) {
      _prismSchemeCache = ps;
      _schemeCache = _bridgeColorScheme(ps);
    }
  }

  /// 当前生效的 prism_ui 原生 ColorScheme（带完整缓存）
  static prism.ColorScheme get prismScheme {
    _ensureSchemeCache();
    return _prismSchemeCache!;
  }

  /// 桥接给 Flutter Material 生态的 ColorScheme（与 prismScheme 1:1 同源）
  static ColorScheme get scheme {
    _ensureSchemeCache();
    return _schemeCache!;
  }

  /// 当前是否夜间模式（快捷读法，避免各处 import app_theme_color）
  static bool get isNight => AppThemeColor.nightMode;

  /// 按 prism_ui SurfaceLevel 取表面色
  static Color surfaceLevel(prism.SurfaceLevel level) =>
      level.colorOf(prismScheme);

  /// 控件/Chrome 无玻璃回退底色（浅 surfaceContainerHighest / 深 surfaceContainerLow）
  static Color get chromeSurface => prismScheme.chromeSurface;

  // ---- 表面层级（严格对齐 prism_ui SurfaceLevel） ----
  /// page 档：浅 surfaceContainer / 深 surface
  static Color get bg => surfaceLevel(prism.SurfaceLevel.page);

  /// card 档：浅 surfaceBright / 深 surfaceContainer（tone 15）
  static Color get surface => surfaceLevel(prism.SurfaceLevel.card);

  /// 次级低层表面
  static Color get surfaceAlt => scheme.surfaceContainerLow;

  /// block 档：浅 surfaceContainer / 深 surfaceContainerHigh（tone 21）
  static Color get surfaceHigh => surfaceLevel(prism.SurfaceLevel.block);

  /// inset 档：surfaceContainerHighest（深色 tone 27）
  static Color get surfaceHighest => surfaceLevel(prism.SurfaceLevel.inset);

  static Color get track => scheme.surfaceContainerHighest;

  // ---- 内容 ----
  static Color get ink => scheme.onSurface;
  static Color get ink2 => scheme.onSurfaceVariant;
  static Color get ink3 => scheme.outline;
  static Color get line => scheme.outlineVariant;
  static Color get danger => scheme.error;

  // ---- 状态语义色（来自 prism_ui ColorSchemeExtension） ----
  static Color get success => prismScheme.success;
  static Color get onSuccess => prismScheme.onSuccess;
  static Color get successContainer => prismScheme.successContainer;
  static Color get onSuccessContainer => prismScheme.onSuccessContainer;

  static Color get warning => prismScheme.warning;
  static Color get onWarning => prismScheme.onWarning;
  static Color get warningContainer => prismScheme.warningContainer;
  static Color get onWarningContainer => prismScheme.onWarningContainer;

  /// iOS 27 systemRed（浅 `#FF383C` / 深 `#FF4245`）
  static Color get destructive => prismScheme.destructive;

  /// 弹窗 / 底部 Sheet 遮罩（浅 α0.2 / 深 α0.48）
  static Color get modalScrim => prismScheme.modalScrim;

  // ---- 主题 ----
  static Color get primary => scheme.primary;
  static Color get onPrimary => scheme.onPrimary;
  /// 情侣专用的小面积暖粉强调，独立于用户选择的全局种子色。
  static Color get couple => AppThemeColor.coupleAccentMode == AppCoupleAccentMode.none
      ? primary
      : isNight
      ? const Color(0xFFFFA5BC)
      : const Color(0xFFA52D56);
  static Color get onCouple => AppThemeColor.coupleAccentMode == AppCoupleAccentMode.none
      ? onPrimary
      : isNight
      ? const Color(0xFF481126)
      : Colors.white;
  static Color get coupleContainer => AppThemeColor.coupleAccentMode == AppCoupleAccentMode.none
      ? surface
      : isNight
      ? const Color(0xFF3B2033)
      : const Color(0xFFFFE8EF);
  static Color get onCoupleContainer => AppThemeColor.coupleAccentMode == AppCoupleAccentMode.none
      ? ink
      : isNight
      ? const Color(0xFFFFD9E4)
      : const Color(0xFF651B38);
  static Color get primaryContainer => scheme.primaryContainer;
  static Color get onPrimaryContainer => scheme.onPrimaryContainer;
  static Color get secondaryContainer => scheme.secondaryContainer;
  static Color get onSecondaryContainer => scheme.onSecondaryContainer;
  static Color get tertiaryContainer => scheme.tertiaryContainer;
  static Color get onTertiaryContainer => scheme.onTertiaryContainer;
  static Color get errorContainer => scheme.errorContainer;
  static Color get onErrorContainer => scheme.onErrorContainer;
  static Color get primaryDeep =>
      Color.alphaBlend(const Color(0x66000000), scheme.primary);
  static Color get primarySoft =>
      Color.alphaBlend(scheme.primary.withValues(alpha: 0.12), bg);
  static Color get accent => scheme.secondaryContainer;
  static Color get accentSoft =>
      Color.alphaBlend(scheme.primary.withValues(alpha: 0.08), bg);

  // ---- 超椭圆圆角阶梯（对齐 prism_ui AppCorner / FlClash Dashboard） ----
  /// 常规卡片 / iOS 27 分组列表（AppCorner.listGroup）
  static const double rCard = 26.0;

  /// 仪表盘大卡 / iOS 27 弹窗（AppCorner.alert）
  static const double rCardLg = 34.0;

  /// 卡片内嵌套块（Dashboard 移动 block）
  static const double rBlock = 22.0;

  /// 列表行 / 小卡片（AppCorner.md）
  static const double rTile = 16.0;

  /// 输入框（AppCorner.md）
  static const double rField = 16.0;

  /// 底部 Sheet（AppCorner.xxl）
  static const double rSheet = 28.0;

  /// 标签 / 徽章
  static const double rChip = 12.0;

  /// 胶囊按钮（AppCorner.full）
  static const double rCta = 1000.0;

  /// 连续曲率超椭圆形状（全局默认，替代普通 RoundedRectangleBorder）
  static RoundedSuperellipseBorder squircle(
    double r, {
    BorderSide side = BorderSide.none,
  }) =>
      RoundedSuperellipseBorder(
        borderRadius: BorderRadius.circular(r),
        side: side,
      );

  /// 顶部圆角超椭圆形状（用于 BottomSheet 等）
  static RoundedSuperellipseBorder squircleTop(
    double r, {
    BorderSide side = BorderSide.none,
  }) =>
      RoundedSuperellipseBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(r)),
        side: side,
      );

  // ---- 阴影阶梯（严格按 tokens.md §2.4 换算） ----
  static final List<BoxShadow> _lightCardShadowsE1 = [
    BoxShadow(
      color: const Color(0x0D000000),
      offset: const Offset(0, 0.5),
      blurRadius: _cssBlur(1),
    ),
    BoxShadow(
      color: const Color(0x0A000000),
      offset: const Offset(0, 2),
      blurRadius: _cssBlur(6),
    ),
    BoxShadow(
      color: const Color(0x17000000),
      offset: const Offset(0, 12),
      blurRadius: _cssBlur(32),
      spreadRadius: -6,
    ),
  ];

  static final List<BoxShadow> _darkCardShadowsE1 = [
    BoxShadow(
      color: const Color(0x80000000),
      offset: const Offset(0, 1),
      blurRadius: _cssBlur(2),
    ),
    BoxShadow(
      color: const Color(0x8C000000),
      offset: const Offset(0, 10),
      blurRadius: _cssBlur(28),
      spreadRadius: -6,
    ),
  ];

  static final List<BoxShadow> _lightCardShadowsE2 = [
    BoxShadow(
      color: const Color(0x0F000000),
      offset: const Offset(0, 1),
      blurRadius: _cssBlur(3),
    ),
    BoxShadow(
      color: const Color(0x14000000),
      offset: const Offset(0, 10),
      blurRadius: _cssBlur(24),
    ),
    BoxShadow(
      color: const Color(0x38000000),
      offset: const Offset(0, 32),
      blurRadius: _cssBlur(64),
      spreadRadius: -12,
    ),
  ];

  static final List<BoxShadow> _darkCardShadowsE2 = [
    BoxShadow(
      color: const Color(0x80000000),
      offset: const Offset(0, 2),
      blurRadius: _cssBlur(6),
    ),
    BoxShadow(
      color: const Color(0xB3000000),
      offset: const Offset(0, 32),
      blurRadius: _cssBlur(64),
      spreadRadius: -12,
    ),
  ];

  /// 仪表盘卡片阴影 e1（常规悬浮卡）
  static List<BoxShadow> get cardShadowsE1 =>
      isNight ? _darkCardShadowsE1 : _lightCardShadowsE1;

  /// 仪表盘卡片阴影 e2（强调/浮层卡）
  static List<BoxShadow> get cardShadowsE2 =>
      isNight ? _darkCardShadowsE2 : _lightCardShadowsE2;

  /// 菜单与 Alert 弹窗单层广域阴影（与 prism_ui menuShadows 一致）
  static List<BoxShadow> get menuShadows => prism.menuShadows(prismScheme);

  // ---- 间距 ----
  static const pageH = 16.0;
  static const gapXs = 4.0;
  static const gapSm = 8.0;
  static const gapMd = 12.0;
  static const gapLg = 16.0;
  static const gapXl = 24.0;
}

/// 应用自带思源黑体，保证桌面预览和离线环境也能正确显示中文。
const String kFont = 'SourceHanSansTC';
const kFallback = <String>[
  'Noto Color Emoji',
  'Apple Color Emoji',
  'Segoe UI Emoji',
  'SourceHanSansTC',
  'Noto Sans CJK SC',
  'Source Han Sans SC',
  'HarmonyOS Sans SC',
  'PingFang SC',
  'sans-serif',
];

TextStyle t(
  double size, {
  FontWeight w = FontWeight.w400,
  Color? color,
  double? height,
  double? ls,
}) =>
    TextStyle(
      fontFamily: kFont,
      fontFamilyFallback: kFallback,
      fontSize: size,
      fontWeight: w,
      color: color ?? P.ink,
      height: height,
      letterSpacing: ls,
    );

/// 聊天/弹幕保留彩色 emoji 优先，中文和 ASCII 使用系统字体回退。
TextStyle tEmoji(
  double size, {
  FontWeight w = FontWeight.w400,
  Color? color,
  double? height,
  double? ls,
}) =>
    TextStyle(
      fontFamily: 'Noto Color Emoji',
      fontFamilyFallback: const [
        'Apple Color Emoji',
        'Segoe UI Emoji',
        'SourceHanSansTC',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      fontSize: size,
      fontWeight: w,
      color: color ?? P.ink,
      height: height,
      letterSpacing: ls,
    );

/// iOS Dynamic Type 字阶（对齐 prism_ui AppTextStyle，字距全 0，保留全部既有别名兼容）
class T2 {
  // ---- 标准 iOS Dynamic Type 13 档 ----
  static TextStyle get display =>
      t(40, w: FontWeight.w700, height: 44 / 40, ls: 0);
  static TextStyle get largeTitle =>
      t(34, w: FontWeight.w700, height: 41 / 34, ls: 0);
  static TextStyle get title1 =>
      t(28, w: FontWeight.w700, height: 34 / 28, ls: 0);
  static TextStyle get pageTitle =>
      t(24, w: FontWeight.w600, height: 30 / 24, ls: 0);
  static TextStyle get title2 =>
      t(22, w: FontWeight.w600, height: 28 / 22, ls: 0);
  static TextStyle get title3 =>
      t(20, w: FontWeight.w400, height: 25 / 20, ls: 0);
  static TextStyle get headline =>
      t(17, w: FontWeight.w600, height: 22 / 17, ls: 0);
  static TextStyle get body =>
      t(17, w: FontWeight.w400, height: 22 / 17, ls: 0);
  static TextStyle get callout =>
      t(16, w: FontWeight.w400, height: 21 / 16, ls: 0);
  static TextStyle get subheadline =>
      t(15, w: FontWeight.w400, height: 20 / 15, ls: 0);
  static TextStyle get footnote =>
      t(13, w: FontWeight.w400, height: 18 / 13, ls: 0);
  static TextStyle get caption1 =>
      t(12, w: FontWeight.w400, height: 16 / 12, ls: 0);
  static TextStyle get caption2 =>
      t(11, w: FontWeight.w400, height: 13 / 11, ls: 0);

  // ---- 兼容全项目既有调用名 ----
  static TextStyle get wordmark =>
      t(28, w: FontWeight.w700, ls: -0.4, height: 1.0);
  static TextStyle get displaySmall => largeTitle;
  static TextStyle get headlineLarge => largeTitle;
  static TextStyle get headlineMedium => title1;
  static TextStyle get headlineSmall => pageTitle;
  static TextStyle get titleLarge => title2;
  static TextStyle get titleMedium => headline;
  static TextStyle get titleSmall =>
      subheadline.copyWith(fontWeight: FontWeight.w600);
  static TextStyle get bodyLarge => callout;
  static TextStyle get bodyMedium => subheadline;
  static TextStyle get bodySmall => footnote;
  static TextStyle get labelLarge =>
      subheadline.copyWith(fontWeight: FontWeight.w500);
  static TextStyle get labelMedium =>
      caption1.copyWith(fontWeight: FontWeight.w500);
  static TextStyle get labelSmall =>
      caption2.copyWith(fontWeight: FontWeight.w500);

  static TextStyle get sheetTitle => title2;
  static TextStyle get section => title3.copyWith(fontWeight: FontWeight.w600);
  static TextStyle get cardTitle => headline;
  static TextStyle get rowTitle =>
      subheadline.copyWith(fontWeight: FontWeight.w600);
  static TextStyle get muted => subheadline.copyWith(color: P.ink2);
  static TextStyle get caption => footnote.copyWith(color: P.ink2);
  static TextStyle get chip => caption2.copyWith(fontWeight: FontWeight.w500);

  /// 等宽数字样式，防止倒计时/进度/统计数字跳动
  static TextStyle tabular(TextStyle base) =>
      base.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

// 仅保留当前外观的浅、深两份主题，播放器与全局交错读取时也复用 HCT/elevated。
(Color, prism.ColorStyle, bool, TargetPlatform)? _prismThemeAppearance;
final _prismThemes = <bool, prism.ThemeData>{};

/// 构建供 prism.Theme 使用的主题对象（深色自动挂载 elevatedColorScheme）
prism.ThemeData buildPrismTheme({required bool dark}) {
  final appearance = (
    AppThemeColor.primary,
    AppThemeColor.colorStyle,
    AppThemeColor.pureBlack,
    defaultTargetPlatform,
  );
  if (_prismThemeAppearance != appearance) {
    _prismThemeAppearance = appearance;
    _prismThemes.clear();
  }
  return _prismThemes.putIfAbsent(dark, () {
    final ps = _generatePrismScheme(
      seedColor: appearance.$1,
      dark: dark,
      style: appearance.$2,
      pureBlack: appearance.$3,
    );
    return prism.ThemeData(
      colorScheme: ps,
      fontFamily: kFont,
      fontFamilyFallback: kFallback,
      scaffoldBackgroundColor: prism.SurfaceLevel.page.colorOf(ps),
      elevatedColorScheme: dark ? ps.elevated : null,
    );
  });
}

ThemeData buildTheme() {
  final scheme = P.scheme;

  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: P.bg,
    fontFamily: kFont,
    fontFamilyFallback: kFallback,
    colorScheme: scheme,
    splashFactory: InkRipple.splashFactory,
    highlightColor: Colors.transparent,

    // ---- AppBar ----
    appBarTheme: AppBarTheme(
      backgroundColor: P.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: T2.pageTitle.copyWith(color: scheme.onSurface),
    ),

    // ---- Card（超椭圆 26 + 实色 card 档表面） ----
    cardTheme: CardThemeData(
      color: P.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: P.squircle(P.rCard),
      margin: EdgeInsets.zero,
    ),

    // ---- 按钮（超椭圆胶囊） ----
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: P.squircle(P.rCta),
        textStyle: T2.subheadline.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        side: BorderSide(color: scheme.outlineVariant),
        shape: P.squircle(P.rCta),
        textStyle: T2.subheadline.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: P.squircle(P.rCta),
        textStyle: T2.subheadline.copyWith(fontWeight: FontWeight.w600),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: P.surface,
        foregroundColor: scheme.primary,
        elevation: 0,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: P.squircle(P.rCta),
        textStyle: T2.subheadline.copyWith(fontWeight: FontWeight.w600),
      ),
    ),

    // ---- 输入框（AppCorner.md 16） ----
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: P.surfaceHighest,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.rField),
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.rField),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.rField),
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.rField),
        borderSide: BorderSide(color: scheme.error),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(P.rField),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
      hintStyle: T2.subheadline.copyWith(color: scheme.onSurfaceVariant),
      labelStyle: T2.footnote.copyWith(
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
      ),
    ),

    // ---- 对话框 / 底部弹出（超椭圆 34 / 28） ----
    dialogTheme: DialogThemeData(
      backgroundColor: P.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: P.squircle(P.rCardLg),
      titleTextStyle: T2.title2.copyWith(color: scheme.onSurface),
      contentTextStyle: T2.subheadline.copyWith(color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: P.surface,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: P.modalScrim,
      elevation: 0,
      shape: P.squircleTop(P.rSheet),
      showDragHandle: true,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.36),
      dragHandleSize: const Size(36, 4),
    ),

    // ---- 分割线 ----
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 0.67,
      space: 0.67,
    ),

    // ---- 滑块 ----
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: 0.12),
      trackHeight: 4,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 20),
    ),

    // ---- 开关（推荐全站使用 AppSwitch；此 Theme 兜底原生 Switch） ----
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return scheme.onPrimary;
        return scheme.outline;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return scheme.primary;
        return scheme.surfaceContainerHighest;
      }),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.transparent;
        return scheme.outlineVariant;
      }),
    ),

    // ---- 进度条 ----
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: scheme.surfaceContainerHighest,
    ),

    // ---- 文本选中 ----
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: scheme.primary,
      selectionColor: scheme.primary.withValues(alpha: 0.24),
      selectionHandleColor: scheme.primary,
    ),

    // ---- 列表 ----
    listTileTheme: ListTileThemeData(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      shape: P.squircle(P.rTile),
      titleTextStyle: T2.callout.copyWith(
        fontWeight: FontWeight.w500,
        color: scheme.onSurface,
      ),
      subtitleTextStyle: T2.footnote.copyWith(color: scheme.onSurfaceVariant),
    ),

    // ---- 底部导航栏 ----
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: P.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 76,
      indicatorColor: scheme.secondaryContainer,
      indicatorShape: const StadiumBorder(),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 24,
          color: selected
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return T2.caption1.copyWith(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
        );
      }),
    ),

    // ---- 分段按钮 ----
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.secondaryContainer;
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.onSecondaryContainer;
          }
          return scheme.onSurfaceVariant;
        }),
        side: WidgetStatePropertyAll(
          BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.7)),
        ),
        shape: WidgetStatePropertyAll(P.squircle(P.rCta)),
        textStyle: WidgetStatePropertyAll(
          T2.footnote.copyWith(fontWeight: FontWeight.w600),
        ),
      ),
    ),

    // ---- 弹出菜单（超椭圆 16） ----
    popupMenuTheme: PopupMenuThemeData(
      color: P.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: P.squircle(P.rTile),
    ),
  );
}

/// 深色观影界面色板；画布纯黑，控制面板继续使用暗色层级。
class D {
  static const Color bg = Colors.black;
  static Color get bgSoft => AppThemeColor.bgSoft;
  static Color get card => AppThemeColor.card;
  static Color get card2 => AppThemeColor.card2;
  static Color get line => AppThemeColor.line;
  static Color get green => AppThemeColor.primary;
  static Color get greenDeep => AppThemeColor.primary;
  static Color get greenDim => AppThemeColor.accentDim;
  static Color get onAccent => AppThemeColor.onAccent;
  static const Color text = Color(0xFFFFFFFF);
  static Color get text2 => AppThemeColor.text2;
  static Color get text3 => AppThemeColor.text3;

  // ---- 遮罩 ----
  /// 顶部/底部渐变的实端
  static const Color scrim = Color(0xDD000000);

  /// 侧边悬浮钮的圆底
  static const Color scrimChip = Color(0x73000000);

  /// 面板/弹层的背景压暗
  static const Color scrimDim = Color(0x59000000);
}
