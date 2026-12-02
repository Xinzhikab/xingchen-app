import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';

import 'app_theme_color.dart';

/// SyncWe MD3 设计 token —— 基于 ColorScheme.fromSeed 的完整 Material 3 系统
class P {
  /// MD3 从主题色生成完整的色彩方案，包含 28 个角色色
  ///
  /// **必须缓存**：`ColorScheme.fromSeed` 内部要做一次 HCT 色彩空间
  /// 调和运算，不便宜。而 P.* 下面几乎所有 getter 都要走它，
  /// 一帧里被调用几十次（每个 Text/Container 都可能读 P.ink/P.line），
  /// 不缓存等于每帧重算几十遍主题色。
  ///
  /// 缓存键是 `AppThemeColor.revision.value`：换主题色时 revision 会 +1，
  /// 下一次读 scheme 自动重算，旧值不会残留。
  static ColorScheme? _schemeCache;
  static int _schemeRev = -1;
  static bool _schemeDark = false;

  static ColorScheme get scheme {
    final rev = AppThemeColor.revision.value;
    final dark = AppThemeColor.nightMode;
    if (_schemeCache == null || _schemeRev != rev || _schemeDark != dark) {
      _schemeRev = rev;
      _schemeDark = dark;
      _schemeCache = ColorScheme.fromSeed(
        seedColor: AppThemeColor.primary,
        brightness: dark ? Brightness.dark : Brightness.light,
      );
    }
    return _schemeCache!;
  }

  /// 当前是否夜间模式（快捷读法，避免各处 import app_theme_color）
  static bool get isNight => AppThemeColor.nightMode;

  // ---- 表面 ----
  static Color get bg => scheme.surface;
  static Color get surface => scheme.surfaceContainer;
  static Color get surfaceAlt => scheme.surfaceContainerLow;
  static Color get surfaceHigh => scheme.surfaceContainerHigh;
  static Color get surfaceHighest => scheme.surfaceContainerHighest;
  static Color get track => scheme.surfaceContainerHighest;

  // ---- 内容 ----
  static Color get ink => scheme.onSurface;
  static Color get ink2 => scheme.onSurfaceVariant;
  static Color get ink3 => scheme.outline;
  static Color get line => scheme.outlineVariant;
  static Color get danger => scheme.error;

  // ---- 主题 ----
  static Color get primary => scheme.primary;
  static Color get onPrimary => scheme.onPrimary;
  static Color get primaryContainer => scheme.primaryContainer;
  static Color get onPrimaryContainer => scheme.onPrimaryContainer;
  static Color get secondaryContainer => scheme.secondaryContainer;
  static Color get onSecondaryContainer => scheme.onSecondaryContainer;
  static Color get tertiaryContainer => scheme.tertiaryContainer;
  static Color get onTertiaryContainer => scheme.onTertiaryContainer;
  static Color get errorContainer => scheme.errorContainer;
  static Color get onErrorContainer => scheme.onErrorContainer;
  static Color get primaryDeep => Color.alphaBlend(
      const Color(0x66000000), scheme.primary);
  static Color get primarySoft => Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.12), scheme.surface);
  static Color get accent => scheme.secondaryContainer;
  static Color get accentSoft => Color.alphaBlend(
      scheme.primary.withValues(alpha: 0.08), scheme.surface);

  // ---- 圆角（MD3 标准）----
  static const rCard = 16.0;
  static const rCardLg = 20.0;
  static const rCta = 999.0;
  static const rTile = 12.0;
  static const rSheet = 28.0;
  static const rChip = 8.0;
  static const rField = 12.0;

  // ---- 间距 ----
  static const pageH = 16.0;
  static const gapXs = 4.0;
  static const gapSm = 8.0;
  static const gapMd = 12.0;
  static const gapLg = 16.0;
  static const gapXl = 24.0;
}

const kFont = 'subfont';
const kFallback = <String>[
  'Noto Color Emoji',
  'Apple Color Emoji',
  'Segoe UI Emoji',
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

/// 聊天/弹幕正文用的样式：和 t() 一样，但把 emoji 字体放在 fontFamily。
///
/// 为什么需要单独一个：subfont.ttf 自带 U+2764（❤）这类单色字形，
/// 用 t() 时主字体直接命中，Flutter 不会走 fontFamilyFallback，
/// 结果 ❤️ 被画成深色线条心——在深色气泡/圆底上等于看不见。
/// 只有把 emoji 字体设成 fontFamily 本身，才能强制彩色字形。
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
        // 中文/ASCII 落到 subfont，和全站字形保持一致
        kFont,
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      fontSize: size,
      fontWeight: w,
      color: color ?? P.ink,
      height: height,
      letterSpacing: ls,
    );

/// MD3 Type Scale（2021 版），中文常用字号
class T2 {
  static TextStyle get wordmark => t(28, w: FontWeight.w700, ls: -0.5, height: 1.0);
  static TextStyle get displaySmall => t(36, w: FontWeight.w400, height: 1.12);
  static TextStyle get headlineLarge => t(32, w: FontWeight.w600, height: 1.25);
  static TextStyle get headlineMedium => t(28, w: FontWeight.w600, height: 1.29);
  static TextStyle get headlineSmall => t(24, w: FontWeight.w600, height: 1.33);
  static TextStyle get titleLarge => t(22, w: FontWeight.w600, height: 1.27);
  static TextStyle get titleMedium => t(16, w: FontWeight.w600, height: 1.5, ls: 0.15);
  static TextStyle get titleSmall => t(14, w: FontWeight.w600, height: 1.43, ls: 0.1);
  static TextStyle get bodyLarge => t(16, w: FontWeight.w400, height: 1.5, ls: 0.5);
  static TextStyle get bodyMedium => t(14, w: FontWeight.w400, height: 1.43, ls: 0.25);
  static TextStyle get bodySmall => t(12, w: FontWeight.w400, height: 1.33, ls: 0.4);
  static TextStyle get labelLarge => t(14, w: FontWeight.w500, height: 1.43, ls: 0.1);
  static TextStyle get labelMedium => t(12, w: FontWeight.w500, height: 1.33, ls: 0.5);
  static TextStyle get labelSmall => t(11, w: FontWeight.w500, height: 1.45, ls: 0.5);

  // 兼容旧名
  static TextStyle get pageTitle => headlineMedium;
  static TextStyle get sheetTitle => titleLarge;
  static TextStyle get section => titleLarge;
  static TextStyle get cardTitle => titleMedium;
  static TextStyle get rowTitle => titleSmall;
  static TextStyle get body => bodyMedium;
  static TextStyle get muted => bodyMedium.copyWith(color: P.ink2);
  static TextStyle get caption => bodySmall.copyWith(color: P.ink2);
  static TextStyle get chip => labelSmall;

  /// 等宽数字样式，防止倒计时/进度/统计数字跳动
  static TextStyle tabular(TextStyle base) =>
      base.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

ThemeData buildTheme() {
  // 直接复用 P.scheme：它已经带主题色 + 夜间模式的缓存，
  // 这里再调一次 fromSeed 会重复做一遍 HCT 调和运算。
  final scheme = P.scheme;

  return ThemeData(
    useMaterial3: true,
    scaffoldBackgroundColor: scheme.surface,
    fontFamily: kFont,
    fontFamilyFallback: kFallback,
    colorScheme: scheme,
    splashFactory: InkRipple.splashFactory,
    highlightColor: Colors.transparent,

    // ---- AppBar ----
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: scheme.surfaceTint,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: t(22, w: FontWeight.w600, color: scheme.onSurface),
    ),

    // ---- Card ----
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(P.rCard),
      ),
      margin: EdgeInsets.zero,
    ),

    // ---- 按钮 ----
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(P.rCta),
        ),
        textStyle: t(14, w: FontWeight.w500, ls: 0.1),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        side: BorderSide(color: scheme.outline),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(P.rCta),
        ),
        textStyle: t(14, w: FontWeight.w500, ls: 0.1),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(P.rCta),
        ),
        textStyle: t(14, w: FontWeight.w500, ls: 0.1),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: scheme.surfaceContainerLow,
        foregroundColor: scheme.primary,
        elevation: 1,
        minimumSize: const Size(48, 48),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(P.rCta),
        ),
        textStyle: t(14, w: FontWeight.w500, ls: 0.1),
      ),
    ),

    // ---- 输入框 ----
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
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
      hintStyle: t(14, w: FontWeight.w400, color: scheme.onSurfaceVariant),
      labelStyle: t(14, w: FontWeight.w500, color: scheme.onSurfaceVariant),
    ),

    // ---- 对话框 / 底部弹出 ----
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(P.rSheet),
      ),
      titleTextStyle: t(24, w: FontWeight.w600, color: scheme.onSurface),
      contentTextStyle: t(14, w: FontWeight.w400, color: scheme.onSurfaceVariant),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerLow,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(P.rSheet),
        ),
      ),
      showDragHandle: true,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      dragHandleSize: const Size(32, 4),
    ),

    // ---- 分割线 ----
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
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

    // ---- 开关 ----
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
        return scheme.outline;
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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(P.rTile),
      ),
      titleTextStyle: t(16, w: FontWeight.w500, color: scheme.onSurface),
      subtitleTextStyle: t(14, w: FontWeight.w400, color: scheme.onSurfaceVariant),
    ),

    // ---- 底部导航栏 ----
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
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
        return t(
          12,
          w: selected ? FontWeight.w600 : FontWeight.w500,
          color: selected ? scheme.onSurface : scheme.onSurfaceVariant,
          ls: 0.5,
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
        textStyle: WidgetStatePropertyAll(
          t(13, w: FontWeight.w600, ls: 0.1),
        ),
      ),
    ),

    // ---- 弹出菜单 ----
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
  );
}

/// 深色观影界面色板（保持不动，只在播放页用）
class D {
  static Color get bg => AppThemeColor.bg;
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
  //
  // 播放页的渐变遮罩（顶栏/底栏背后压一层黑，保证白字可读）。
  // 抽成常量统一维护：原来散着写 Colors.black87 / withValues(alpha:0.35)
  // 各处不一致，调整整体明暗时得逐个改。
  /// 顶部/底部渐变的实端
  static const Color scrim = Color(0xDD000000);
  /// 侧边悬浮钮的圆底
  static const Color scrimChip = Color(0x73000000);
  /// 面板/弹层的背景压暗
  static const Color scrimDim = Color(0x59000000);
}

