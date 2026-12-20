import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:prism_ui/banner.dart' as prism;
import 'package:prism_ui/icons/icons.dart' as prism;
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/navigation_dock.dart' as prism;
import 'package:prism_ui/surface.dart' as prism;
import 'package:prism_ui/switch.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;

import 'app_theme_color.dart';
import 'theme.dart';

export 'app_visual_preferences.dart';

/// 四页壳层背景。子 Scaffold 使用透明背景，播放页保持独立纯黑画布。
class AppStarfieldBackground extends StatelessWidget {
  const AppStarfieldBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AppThemeColor.revision,
    builder: (context, _, _) {
      final cs = _appGlassScheme(context);
      final dark = cs.brightness == Brightness.dark;
      final quiet = MediaQuery.highContrastOf(context) ||
          (dark && AppThemeColor.pureBlack);
      return Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: _StarfieldPainter(
                      base: quiet && dark ? Colors.black : cs.surface,
                      dark: dark,
                      quiet: quiet,
                    ),
                  ),
                ),
              ),
            ),
          ),
          child,
        ],
      );
    },
  );
}

class _StarfieldPainter extends CustomPainter {
  const _StarfieldPainter({required this.base, required this.dark, required this.quiet});
  final Color base;
  final bool dark;
  final bool quiet;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = base);
    if (quiet || size.isEmpty) return;
    // 原稿 360×752 的光场比例随画布缩放；不是随时间变化的粒子层。
    canvas.drawRect(rect, Paint()..shader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: dark
          ? const [Color(0xFF101437), Color(0xFF151C46), Color(0xFF0B1029), Color(0xFF111530)]
          : const [Color(0xFFF1F5FF), Color(0xFFE5EEFF), Color(0xFFF8FBFF), Color(0xFFEBEEFA)],
      stops: const [0, 0.47, 0.73, 1],
    ).createShader(rect));
    for (final light in <(Offset, Size, Color)>[
      (Offset(size.width * 1.04, 0), Size(size.width, size.height * 0.46), Color(dark ? 0x897251B4 : 0x25A494E0)),
      (Offset(size.width * 0.06, size.height * 0.26), Size(size.width * 0.91, size.height * 0.47), Color(dark ? 0x9C24479C : 0x327AA8EA)),
      (Offset(size.width * 0.95, size.height * 0.97), Size(size.width * 0.94, size.height * 0.33), Color(dark ? 0x85433C89 : 0x258F87CC)),
    ]) {
      canvas.save();
      canvas.translate(light.$1.dx, light.$1.dy);
      canvas.scale(light.$2.width, light.$2.height);
      canvas.drawCircle(Offset.zero, 1, Paint()..shader = RadialGradient(
        colors: [light.$3, light.$3.withValues(alpha: 0)],
      ).createShader(const Rect.fromLTRB(-1, -1, 1, 1)));
      canvas.restore();
    }
    canvas.save();
    canvas.scale(size.width / 360, size.height / 752);
    // 斜向椭圆星轨穿过顶部光晕，保留两条疏朗细弧。
    canvas.translate(187, 130);
    canvas.rotate(-32 * math.pi / 180);
    for (final orbit in [
      const Rect.fromLTWH(-265, -70, 530, 140),
      const Rect.fromLTWH(-302, -89, 604, 178),
    ]) {
      canvas.drawOval(orbit, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = Color(dark ? 0x25ADBFFF : 0x208394C8));
    }
    canvas.restore();
    // 固定疏密分布，尺寸与亮度分级，少数四角星芒；没有 timer/动画。
    for (var i = 0; i < 113; i++) {
      final x = ((i * 73 + 19) % 359) / 360 * size.width;
      final y = ((i * i * 17 + i * 53 + 11) % 751) / 752 * size.height;
      final alpha = dark ? (i % 11 == 0 ? 0.72 : 0.18 + (i % 5) * 0.075) : 0.12;
      final star = Paint()..color = (dark ? const Color(0xFFDDE8FF) : const Color(0xFF667FB4))
          .withValues(alpha: alpha);
      canvas.drawCircle(Offset(x, y), i % 11 == 0 ? 1 : 0.45, star);
      if (i % 37 == 0) {
        final reach = 3.2 * math.min(size.width / 360, 1.5);
        canvas.drawLine(Offset(x - reach, y), Offset(x + reach, y), star..strokeWidth = 0.6);
        canvas.drawLine(Offset(x, y - reach), Offset(x, y + reach), star);
      }
    }
  }

  @override
  bool shouldRepaint(_StarfieldPainter oldDelegate) =>
      base != oldDelegate.base || dark != oldDelegate.dark || quiet != oldDelegate.quiet;
}

/// 暖粉只作用于调用方确认可见的情侣模块，避免将普通内容和播放画布染色。
class AppCoupleSurface extends StatelessWidget {
  const AppCoupleSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = P.rCard,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AppThemeColor.revision,
    builder: (context, _, _) {
      final cs = _appGlassScheme(context);
      final dark = cs.brightness == Brightness.dark;
      final mode = AppThemeColor.coupleAccentMode;
      final expanded = mode == AppCoupleAccentMode.expanded &&
          !MediaQuery.highContrastOf(context);
      final card = prism.SurfaceLevel.card.colorOf(cs);
      final pink = dark ? const Color(0xFFFFA5BC) : const Color(0xFFA52D56);
      return AppSquircleCard(
        radius: radius,
        padding: padding,
        color: expanded ? Color.alphaBlend(pink.withValues(alpha: dark ? 0.16 : 0.10), card) : card,
        border: BorderSide(
          color: mode == AppCoupleAccentMode.none
              ? cs.outlineVariant
              : Color.alphaBlend(pink.withValues(alpha: 0.4), card),
          width: MediaQuery.highContrastOf(context) ? 1.5 : 0.67,
        ),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: cs.onSurface),
          child: IconTheme.merge(data: IconThemeData(color: cs.onSurface), child: child),
        ),
      );
    },
  );
}

// ------------------------------------------------------------
//  液态玻璃原语（prism_ui GLSL 着色器 + 无玻璃模式优雅降级）
// ------------------------------------------------------------

/// 液态玻璃预设档位（1:1 对齐 prism_ui LiquidGlassStyle 预设）
enum AppGlassPreset {
  /// 常规玻璃（顶栏按钮、悬浮工具钮）
  regular,

  /// 胶囊玻璃（导航 Dock、悬浮胶囊）
  pill,

  /// 菜单玻璃（下拉菜单、浮层卡，偏厚，配 LiquidGlassRim.menu）
  menu,

  /// 弹窗玻璃（Alert 弹窗，blur=16，配 LiquidGlassRim.alert）
  alert,

  /// 通知横幅玻璃（iOS 27 顶部通知条）
  banner,

  /// 染色玻璃（彩色强调玻璃按钮/胶囊）
  tinted,
}

prism.ColorScheme _appGlassScheme(BuildContext context) {
  final theme = prism.Theme.of(context);
  return context.findAncestorWidgetOfExactType<prism.Theme>() == null
      ? P.prismScheme
      : theme.colorScheme;
}

// prism 的染色预设会重设 alpha，先将低透明度叠色落到局部实色表面。
Color _appGlassTint(
  AppGlassPreset preset,
  prism.ColorScheme scheme,
  Color tint,
) => Color.alphaBlend(
  tint,
  preset == AppGlassPreset.banner
      ? prism.SurfaceLevel.card.colorOf(scheme)
      : scheme.chromeSurface,
);

/// 根据预设与当前色板解析对应的 prism_ui LiquidGlassStyle
prism.LiquidGlassStyle resolveAppGlassStyle(
  AppGlassPreset preset,
  prism.ColorScheme colorScheme, {
  Color? tintColor,
}) => switch (preset) {
  AppGlassPreset.regular => prism.LiquidGlassStyle.regular(colorScheme),
  AppGlassPreset.pill => prism.LiquidGlassStyle.pill(colorScheme),
  AppGlassPreset.menu => prism.LiquidGlassStyle.menu(colorScheme),
  AppGlassPreset.alert => prism.LiquidGlassStyle.alert(colorScheme),
  AppGlassPreset.banner => prism.LiquidGlassStyle.banner(
    colorScheme,
    fill: tintColor == null
        ? null
        : _appGlassTint(preset, colorScheme, tintColor),
  ),
  AppGlassPreset.tinted => prism.LiquidGlassStyle.tinted(
    colorScheme,
    _appGlassTint(preset, colorScheme, tintColor ?? colorScheme.primary),
  ),
};

/// 通用液态玻璃容器：
/// - 液态玻璃开启（`LiquidGlassScope.of(context) == true`）时走真 GLSL `prism.LiquidGlass`
///   （带可选 `LiquidGlassRim` 边缘高光与发丝线）
/// - 液态玻璃关闭（`AppLiquidGlassMode.none` 或无 Scope）时自动降级为 `chromeSurface` + 超椭圆发丝边框
class AppGlassSurface extends StatelessWidget {
  const AppGlassSurface({
    super.key,
    required this.child,
    this.preset = AppGlassPreset.regular,
    this.radius,
    this.tintColor,
    this.rim,
    this.shadows,
    this.padding,
    this.pressed = false,
    this.steadyFrost = false,
    this.fallbackColor,
    this.fallbackBorder,
  });

  final Widget child;
  final AppGlassPreset preset;

  /// 圆角半径；为 null 时在 pill/regular 下采用胶囊全圆角，在 menu/alert 下采用对应阶梯圆角
  final double? radius;

  /// 供 `tinted` 或 `banner` 预设使用的自定义染色
  final Color? tintColor;

  /// 菜单 / 弹窗边缘高光（`menu` / `alert` 预设推荐传入 `LiquidGlassRim.menu` / `.alert`）
  final prism.LiquidGlassRim? rim;

  final List<BoxShadow>? shadows;
  final EdgeInsetsGeometry? padding;
  final bool pressed;
  final bool steadyFrost;
  final Color? fallbackColor;
  final BorderSide? fallbackBorder;

  double get _effectiveRadius =>
      radius ??
      switch (preset) {
        AppGlassPreset.alert => P.rCardLg,
        AppGlassPreset.menu => P.rCard,
        AppGlassPreset.banner => P.rCard,
        AppGlassPreset.regular ||
        AppGlassPreset.pill ||
        AppGlassPreset.tinted => P.rCta,
      };

  @override
  Widget build(BuildContext context) {
    final cs = _appGlassScheme(context);
    final glassOn = prism.LiquidGlassScope.of(context) &&
        !MediaQuery.highContrastOf(context);
    final inner = padding != null
        ? Padding(padding: padding!, child: child)
        : child;
    final effectiveShadows =
        shadows ??
        switch (preset) {
          AppGlassPreset.menu || AppGlassPreset.alert => prism.menuShadows(cs),
          _ => const <BoxShadow>[],
        };

    if (!glassOn) {
      final r = _effectiveRadius;
      final defaultFallback = switch (preset) {
        AppGlassPreset.tinted => _appGlassTint(
          preset,
          cs,
          tintColor ?? cs.primary,
        ),
        AppGlassPreset.alert ||
        AppGlassPreset.menu => prism.SurfaceLevel.floatingOf(cs).colorOf(cs),
        AppGlassPreset.banner =>
          tintColor == null
              ? prism.SurfaceLevel.card.colorOf(cs)
              : _appGlassTint(preset, cs, tintColor!),
        AppGlassPreset.regular || AppGlassPreset.pill => cs.chromeSurface,
      };
      final border =
          fallbackBorder ??
          BorderSide(
            color: preset == AppGlassPreset.tinted
                ? Colors.transparent
                : cs.outlineVariant.withValues(
                    alpha: cs.brightness == Brightness.dark ? 0.45 : 0.7,
                  ),
            width: 0.67,
          );
      final shape = P.squircle(r, side: border);
      return DecoratedBox(
        decoration: ShapeDecoration(
          color: fallbackColor ?? defaultFallback,
          shape: shape,
          shadows: effectiveShadows,
        ),
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: shape),
          child: inner,
        ),
      );
    }

    final style = resolveAppGlassStyle(preset, cs, tintColor: tintColor);
    final effectiveRim =
        rim ??
        switch (preset) {
          AppGlassPreset.alert => prism.LiquidGlassRim.alert(cs),
          AppGlassPreset.menu => prism.LiquidGlassRim.menu(cs),
          _ => null,
        };

    if (effectiveRim != null) {
      final r = _effectiveRadius;
      return _RimGlassPane(
        style: style,
        rim: effectiveRim,
        radius: r,
        shadows: effectiveShadows,
        steadyFrost: steadyFrost,
        child: ClipPath(
          clipper: ShapeBorderClipper(shape: P.squircle(r)),
          child: inner,
        ),
      );
    }

    return prism.LiquidGlass(
      style: style,
      borderRadius: radius != null ? BorderRadius.circular(radius!) : null,
      shadows: effectiveShadows,
      pressed: pressed,
      steadyFrost: steadyFrost,
      child: inner,
    );
  }
}

/// 带 LiquidGlassRim 的玻璃面板（用于 menu / alert 预设，复用 prism_ui LiquidGlassPane）
class _RimGlassPane extends SingleChildRenderObjectWidget {
  const _RimGlassPane({
    required this.style,
    required this.rim,
    required this.radius,
    required this.shadows,
    required this.steadyFrost,
    super.child,
  });

  final prism.LiquidGlassStyle style;
  final prism.LiquidGlassRim rim;
  final double radius;
  final List<BoxShadow> shadows;
  final bool steadyFrost;

  @override
  _RenderRimGlassPane createRenderObject(BuildContext context) =>
      _RenderRimGlassPane(
        style,
        rim,
        radius,
        shadows,
        steadyFrost,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderRimGlassPane renderObject,
  ) {
    renderObject
      ..style = style
      ..rim = rim
      ..radius = radius
      ..shadows = shadows
      ..steadyFrost = steadyFrost;
  }
}

class _RenderRimGlassPane extends RenderProxyBox {
  _RenderRimGlassPane(
    this._style,
    this._rim,
    this._radius,
    this._shadows,
    this._steadyFrost,
  );

  late final _pane = prism.LiquidGlassPane(markNeedsPaint);

  prism.LiquidGlassStyle _style;
  set style(prism.LiquidGlassStyle value) {
    if (value == _style) return;
    _style = value;
    markNeedsPaint();
  }

  prism.LiquidGlassRim _rim;
  set rim(prism.LiquidGlassRim value) {
    if (value == _rim) return;
    _rim = value;
    markNeedsPaint();
  }

  double _radius;
  set radius(double value) {
    if (value == _radius) return;
    _radius = value;
    markNeedsPaint();
  }

  List<BoxShadow> _shadows;
  set shadows(List<BoxShadow> value) {
    if (listEquals(value, _shadows)) return;
    _shadows = value;
    markNeedsPaint();
  }

  bool _steadyFrost;
  set steadyFrost(bool value) {
    if (value == _steadyFrost) return;
    _steadyFrost = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void dispose() {
    _pane.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) {
      _pane.clear();
    } else {
      final rect = offset & size;
      _pane.paint(
        context,
        rect,
        shape: prism.LiquidGlassCorners.circular(_radius),
        style: _style,
        shadows: _shadows,
        steadyFrost: _steadyFrost,
        rim: _rim,
      );
      _rim.paintLine(context.canvas, rect, _radius);
    }
    super.paint(context, offset);
  }
}

/// 液态玻璃交互按钮（顶栏按钮、悬浮操作钮、胶囊操作键）
///
/// 按压时触发弹簧缩放与 `LiquidGlass` 中心辉光（无玻璃模式同步提供顺滑按压反馈）。
class AppGlassButton extends StatefulWidget {
  const AppGlassButton({
    super.key,
    this.onTap,
    this.onLongPress,
    this.icon,
    this.label,
    this.child,
    this.size = 44,
    this.iconSize = 20,
    this.radius,
    this.preset = AppGlassPreset.regular,
    this.tintColor,
    this.foregroundColor,
    this.padding,
    this.tooltip,
  }) : assert(
         icon != null || label != null || child != null,
         'AppGlassButton requires icon, label, or child',
       );

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final IconData? icon;
  final String? label;
  final Widget? child;
  final double size;
  final double iconSize;
  final double? radius;
  final AppGlassPreset preset;
  final Color? tintColor;
  final Color? foregroundColor;
  final EdgeInsetsGeometry? padding;
  final String? tooltip;

  @override
  State<AppGlassButton> createState() => _AppGlassButtonState();
}

class _AppGlassButtonState extends State<AppGlassButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    final cs = _appGlassScheme(context);
    final tint = widget.tintColor;
    final solidTint = _appGlassTint(widget.preset, cs, tint ?? cs.primary);
    final tintedBackground = prism.LiquidGlassScope.of(context) &&
            !MediaQuery.highContrastOf(context)
        ? Color.alphaBlend(solidTint.withValues(alpha: 0.82), cs.chromeSurface)
        : solidTint;
    final fg = widget.foregroundColor ?? switch (widget.preset) {
      AppGlassPreset.tinted when tint == null => cs.onPrimary,
      AppGlassPreset.tinted => tintedBackground.computeLuminance() > 0.179
          ? Colors.black
          : Colors.white,
      _ => cs.onSurface,
    };
    final isIconOnly = widget.child == null && widget.label == null;

    final Widget body =
        widget.child ??
        Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.icon != null)
              Icon(widget.icon, size: widget.iconSize, color: fg),
            if (widget.icon != null && widget.label != null)
              const SizedBox(width: 6),
            if (widget.label != null)
              Text(
                widget.label!,
                style: T2.footnote.copyWith(
                  fontWeight: FontWeight.w600,
                  color: fg,
                ),
              ),
          ],
        );

    final effectivePadding =
        widget.padding ??
        (isIconOnly
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 14));

    Widget glass = AppGlassSurface(
      preset: widget.preset,
      radius: widget.radius,
      tintColor: widget.tintColor,
      pressed: _pressed,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minWidth: widget.size,
          minHeight: widget.size,
        ),
        child: Padding(
          padding: effectivePadding,
          child: Center(widthFactor: 1, heightFactor: 1, child: body),
        ),
      ),
    );

    if (!enabled) {
      glass = Opacity(opacity: 0.45, child: glass);
    }

    Widget button = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
      onTapCancel: enabled ? () => setState(() => _pressed = false) : null,
      child: AnimatedScale(
        scale: _pressed ? 0.94 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: glass,
      ),
    );

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      button = Tooltip(message: widget.tooltip!, child: button);
    }
    return button;
  }
}

/// 液态玻璃胶囊标签 / 悬浮状态条
class AppGlassPill extends StatefulWidget {
  const AppGlassPill({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.preset = AppGlassPreset.pill,
    this.tintColor,
    this.shadows,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final AppGlassPreset preset;
  final Color? tintColor;
  final List<BoxShadow>? shadows;

  @override
  State<AppGlassPill> createState() => _AppGlassPillState();
}

class _AppGlassPillState extends State<AppGlassPill> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final surface = AppGlassSurface(
      preset: widget.preset,
      tintColor: widget.tintColor,
      shadows: widget.shadows,
      padding: widget.padding,
      pressed: _pressed,
      child: widget.child,
    );
    if (widget.onTap == null) return surface;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: surface,
      ),
    );
  }
}

/// iOS 27 液态玻璃弹窗/菜单表面容器（34dp Alert 超椭圆 + LiquidGlassRim + menuShadows）
class AppGlassDialogSurface extends StatelessWidget {
  const AppGlassDialogSurface({
    super.key,
    required this.child,
    this.radius = P.rCardLg,
    this.padding = const EdgeInsets.all(22),
    this.preset = AppGlassPreset.alert,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final AppGlassPreset preset;

  @override
  Widget build(BuildContext context) {
    final cs = _appGlassScheme(context);
    final rim = preset == AppGlassPreset.menu
        ? prism.LiquidGlassRim.menu(cs)
        : prism.LiquidGlassRim.alert(cs);
    return AppGlassSurface(
      preset: preset,
      radius: radius,
      rim: rim,
      shadows: prism.menuShadows(cs),
      padding: padding,
      steadyFrost: true,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: cs.onSurface),
        child: IconTheme.merge(
          data: IconThemeData(color: cs.onSurface),
          child: child,
        ),
      ),
    );
  }
}

/// 实色超椭圆卡片（严格遵循规范：玻璃仅用于 chrome 层，内容卡片一律实色 SurfaceLevel.card）
class AppSquircleCard extends StatefulWidget {
  const AppSquircleCard({
    super.key,
    required this.child,
    this.radius = P.rCard,
    this.color,
    this.padding,
    this.margin,
    this.elevated = false,
    this.shadows,
    this.border,
    this.onTap,
    this.onLongPress,
  });

  final Widget child;
  final double radius;
  final Color? color;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// 开启后附带 FlClash 仪表盘 e1 柔和三层阴影
  final bool elevated;
  final List<BoxShadow>? shadows;
  final BorderSide? border;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  State<AppSquircleCard> createState() => _AppSquircleCardState();
}

class _AppSquircleCardState extends State<AppSquircleCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final interactive = widget.onTap != null || widget.onLongPress != null;
    final cs = _appGlassScheme(context);
    final dark = cs.brightness == Brightness.dark;
    final contrast = MediaQuery.highContrastOf(context);
    final atmospheric = dark && !AppThemeColor.pureBlack && !contrast && widget.color == null;
    final shape = P.squircle(widget.radius, side: widget.border ?? BorderSide(
      color: contrast ? cs.outline : dark ? const Color(0x42DCE5FF) : const Color(0xB8FFFFFF),
      width: contrast ? 1.5 : 0.7,
    ));
    final effectiveShadows =
        widget.shadows ?? (widget.elevated ? P.cardShadowsE1 : const <BoxShadow>[]);

    Widget content = widget.padding != null
        ? Padding(padding: widget.padding!, child: widget.child)
        : widget.child;

    if (interactive) {
      content = Material(
        color: Colors.transparent,
        child: InkWell(
          customBorder: shape,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          child: content,
        ),
      );
    }

    Widget card = DecoratedBox(
      decoration: ShapeDecoration(
        color: atmospheric ? null : widget.color ?? prism.SurfaceLevel.card.colorOf(cs),
        gradient: atmospheric ? const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF333E69), Color(0xFF242D51), Color(0xFF2B3156)],
          stops: [0, 0.56, 1],
        ) : null,
        shape: shape,
        shadows: effectiveShadows,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape),
        child: content,
      ),
    );

    if (interactive) {
      card = AnimatedScale(
        scale: _pressed ? 0.985 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: card,
      );
    }

    if (widget.margin != null) {
      card = Padding(padding: widget.margin!, child: card);
    }
    return card;
  }
}

/// iOS 27 大圆角（26dp）分组列表容器，内置细分割线与可选分组标题/脚注
class AppGroupedSection extends StatelessWidget {
  const AppGroupedSection({
    super.key,
    required this.children,
    this.title,
    this.footer,
    this.radius = P.rCard,
    this.dividerIndent = 16.0,
    this.dividerEndIndent = 0.0,
    this.margin,
    this.elevated = false,
    this.color,
  });

  final List<Widget> children;
  final String? title;
  final String? footer;
  final double radius;
  final double dividerIndent;
  final double dividerEndIndent;
  final EdgeInsetsGeometry? margin;
  final bool elevated;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      rows.add(children[i]);
      if (i < children.length - 1) {
        rows.add(
          Divider(
            height: 0.67,
            thickness: 0.67,
            indent: dividerIndent,
            endIndent: dividerEndIndent,
            color: P.line.withValues(alpha: P.isNight ? 0.65 : 0.85),
          ),
        );
      }
    }

    Widget section = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (title != null && title!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, bottom: 8),
            child: Text(
              title!,
              style: T2.footnote.copyWith(
                fontWeight: FontWeight.w600,
                color: P.ink2,
              ),
            ),
          ),
        AppSquircleCard(
          radius: radius,
          color: color ?? P.surface,
          elevated: elevated,
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
        if (footer != null && footer!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 16, right: 16, top: 8),
            child: Text(
              footer!,
              style: T2.caption1.copyWith(color: P.ink3),
            ),
          ),
      ],
    );

    if (margin != null) {
      section = Padding(padding: margin!, child: section);
    }
    return section;
  }
}

/// iOS 27 液态玻璃开关（封装 prism.Switch：52×32 轨道 + 34×22 拉伸 + 玻璃开启时 40dp 折射透镜 thumb）
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    return prism.Switch(
      value: value,
      onChanged: onChanged,
      semanticLabel: semanticLabel,
    );
  }
}

/// 公共线性图标入口，与 Dock 的矢量轮廓对应。
abstract final class AppIcons {
  static const watchTogether = Icons.monitor_outlined;
  static const library = Icons.video_library_outlined;
  static const source = Icons.explore_outlined;
  static const profile = Icons.person_outline;
  static const settings = Icons.settings_outlined;
  static const couple = Icons.favorite_border;
}

/// 4 个星辰专属 24×24 矢量 Glyph（供 prism.NavigationDock 自动完成空心→实心折射形变）
abstract final class AppGlyphs {
  /// 一起看：圆角放映荧幕 + 播放三角镂空 + 底座线
  static const watchTogether = prism.Glyph([
    prism.GlyphBox(2.8, 4.2, 21.2, 16.4, 3.4, role: prism.GlyphRole.line),
    prism.GlyphPath(
      'M10.2 7.8L15.4 10.3L10.2 12.8Z',
      role: prism.GlyphRole.line,
    ),
    prism.GlyphPolyline(
      [prism.GlyphVertex(8.5, 19.6), prism.GlyphVertex(15.5, 19.6)],
      role: prism.GlyphRole.line,
    ),
  ]);

  /// 片库：堆叠影碟片盒 + 播放标镂空
  static const library = prism.Glyph([
    prism.GlyphBox(3.5, 6.4, 20.5, 19.6, 3.2, role: prism.GlyphRole.line),
    prism.GlyphPath(
      'M10.4 10.4L15.0 13.0L10.4 15.6Z',
      role: prism.GlyphRole.line,
    ),
    prism.GlyphPolyline(
      [prism.GlyphVertex(6.8, 3.4), prism.GlyphVertex(17.2, 3.4)],
      role: prism.GlyphRole.line,
    ),
  ]);

  /// 片源：发现指南针（外圆填充 + 菱形指针镂空）
  static const source = prism.Glyph([
    prism.GlyphCircle(12, 12, 8.6, role: prism.GlyphRole.line),
    prism.GlyphPath(
      'M15.4 8.6L13.3 13.3L8.6 15.4L10.7 10.7Z',
      role: prism.GlyphRole.line,
    ),
  ]);

  /// 我的：圆润头像 + 肩膀轮廓
  static const profile = prism.Glyph([
    prism.GlyphCircle(12, 7.6, 3.6, role: prism.GlyphRole.line),
    prism.GlyphPath(
      'M4.6 19.2C4.6 15.6 7.8 13.6 12 13.6C16.2 13.6 19.4 15.6 19.4 19.2'
      'C19.4 20.0 18.8 20.6 18.0 20.6H6.0C5.2 20.6 4.6 20.0 4.6 19.2Z',
      role: prism.GlyphRole.line,
    ),
  ]);
}

// ------------------------------------------------------------
//  既有公共组件（全面升级超椭圆与 iOS Dynamic Type，保持构造签名兼容）
// ------------------------------------------------------------

/// 按压缩放 —— 轻量弹簧反馈
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = 0.96,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onTap != null || widget.onLongPress != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      onLongPress: widget.onLongPress,
      onTapDown: enabled ? (_) => setState(() => _down = true) : null,
      onTapUp: enabled ? (_) => setState(() => _down = false) : null,
      onTapCancel: enabled ? () => setState(() => _down = false) : null,
      child: AnimatedScale(
        scale: _down ? widget.scale : 1,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class Wordmark extends StatelessWidget {
  const Wordmark({super.key, this.size = 28});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text('Zrx', style: T2.wordmark.copyWith(fontSize: size, color: P.ink)),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: size * 0.08),
          child: Text(
            'with',
            style: T2.wordmark.copyWith(
              fontSize: size * 0.46,
              color: P.ink2,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Text(
          'Yc',
          style: T2.wordmark.copyWith(fontSize: size, color: P.primary),
        ),
      ],
    );
  }
}

enum PillKind { primary, soft, outline, ghost }

class PillButton extends StatefulWidget {
  const PillButton({
    super.key,
    required this.label,
    this.onTap,
    this.kind = PillKind.primary,
    this.height = 48,
    this.icon,
    this.fontSize = 14,
    this.expand = false,
    this.loading = false,
  });

  final String label;
  final VoidCallback? onTap;
  final PillKind kind;
  final double height;
  final IconData? icon;
  final double fontSize;
  final bool expand;
  final bool loading;

  @override
  State<PillButton> createState() => _PillButtonState();
}

class _PillButtonState extends State<PillButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;

    Color fill;
    Color fg;
    BorderSide side = BorderSide.none;
    switch (widget.kind) {
      case PillKind.primary:
        fill = scheme.primary;
        fg = scheme.onPrimary;
        break;
      case PillKind.soft:
        fill = scheme.secondaryContainer;
        fg = scheme.onSecondaryContainer;
        break;
      case PillKind.outline:
        fill = Colors.transparent;
        fg = scheme.onSurface;
        side = BorderSide(color: scheme.outlineVariant, width: 1);
        break;
      case PillKind.ghost:
        fill = Colors.transparent;
        fg = scheme.primary;
        break;
    }

    final enabled = widget.onTap != null && !widget.loading;
    final shape = P.squircle(P.rCta, side: side);
    return AnimatedScale(
      scale: _down ? 0.965 : 1.0,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOutBack,
      child: Material(
        color: fill,
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: shape,
          onTap: enabled ? widget.onTap : null,
          onTapDown: enabled ? (_) => setState(() => _down = true) : null,
          onTapUp: enabled ? (_) => setState(() => _down = false) : null,
          onTapCancel: enabled ? () => setState(() => _down = false) : null,
          child: Container(
            height: widget.height,
            width: widget.expand ? double.infinity : null,
            padding: EdgeInsets.symmetric(horizontal: widget.expand ? 24 : 20),
            alignment: Alignment.center,
            child: widget.loading
                ? SizedBox(
                    width: widget.height * 0.38,
                    height: widget.height * 0.38,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: fg,
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.icon != null) ...[
                        Icon(widget.icon, size: widget.fontSize + 4, color: fg),
                        const SizedBox(width: 8),
                      ],
                      Text(
                        widget.label,
                        style: t(
                          widget.fontSize,
                          w: FontWeight.w600,
                          color: fg,
                          ls: 0,
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.onTrailing,
  });
  final String title;
  final String? trailing;
  final VoidCallback? onTrailing;

  @override
  Widget build(BuildContext context) {
    final hasTrailing = (trailing ?? '').isNotEmpty;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(title, style: T2.title3.copyWith(fontWeight: FontWeight.w600)),
        const Spacer(),
        if (hasTrailing && onTrailing != null)
          Material(
            color: P.primarySoft,
            shape: P.squircle(P.rCta),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              customBorder: P.squircle(P.rCta),
              onTap: onTrailing,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                child: Text(
                  trailing!,
                  style: T2.footnote.copyWith(
                    fontWeight: FontWeight.w600,
                    color: P.primary,
                  ),
                ),
              ),
            ),
          )
        else if (hasTrailing)
          DecoratedBox(
            decoration: ShapeDecoration(
              color: P.surfaceHigh,
              shape: P.squircle(P.rCta),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                trailing!,
                style: T2.caption1.copyWith(
                  fontWeight: FontWeight.w500,
                  color: P.ink2,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class SourceChip extends StatelessWidget {
  const SourceChip({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: scheme.secondaryContainer,
        shape: P.squircle(P.rChip),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          label,
          style: T2.caption2.copyWith(
            fontWeight: FontWeight.w600,
            color: scheme.onSecondaryContainer,
          ),
        ),
      ),
    );
  }
}

/// 无海报时的占位配色（按主题色派生并按 revision 缓存）
List<Color> _posterColorsFor(Color primary) {
  final hsl = HSLColor.fromColor(primary);
  const lights = <double>[0.90, 0.86, 0.13, 0.84, 0.10, 0.92];
  const sats = <double>[0.26, 0.30, 0.22, 0.32, 0.20, 0.24];
  return List<Color>.generate(lights.length, (i) {
    return hsl
        .withLightness(lights[i].clamp(0.0, 1.0))
        .withSaturation(sats[i])
        .toColor();
  });
}

class PosterBlock extends StatelessWidget {
  const PosterBlock({
    super.key,
    this.seed = 0,
    this.width = 96,
    this.height = 108,
    this.title,
    this.radius = 0,
  });

  final int seed;
  final double width;
  final double height;
  final String? title;
  final double radius;

  static int _cachedRev = -1;
  static List<Color>? _cachedColors;

  @override
  Widget build(BuildContext context) {
    if (_cachedRev != AppThemeColor.revision.value || _cachedColors == null) {
      _cachedRev = AppThemeColor.revision.value;
      _cachedColors = _posterColorsFor(AppThemeColor.primary);
    }
    final palette = _cachedColors!;
    final color = palette[seed % palette.length];
    final onColor =
        color.computeLuminance() < 0.4 ? Colors.white70 : P.primaryDeep;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: SizedBox(
        width: width,
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [color, Color.lerp(color, Colors.black, 0.12)!],
                ),
              ),
            ),
            Center(
              child: Icon(
                Icons.movie_creation_outlined,
                size: width * 0.34,
                color: onColor.withValues(alpha: 0.26),
              ),
            ),
            if (title != null)
              Positioned(
                left: 9,
                right: 9,
                bottom: 9,
                child: Text(
                  title!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      t(12.5, w: FontWeight.w600, color: onColor, height: 1.2),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 房间卡片：实色 SurfaceLevel.card + 超椭圆圆角 + 柔和阴影
class TicketCard extends StatelessWidget {
  const TicketCard({
    super.key,
    required this.title,
    required this.tag,
    this.meta,
    this.time,
    this.onTap,
    this.onContinue,
    this.onMenu,
    this.seed = 0,
    this.coverUrl,
    this.coverHeaders,
  });

  final String title;
  final String tag;
  final String? meta;
  final String? time;
  final VoidCallback? onTap;
  final VoidCallback? onContinue;
  final VoidCallback? onMenu;
  final int seed;
  final String? coverUrl;
  final Map<String, String>? coverHeaders;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    final cover = (coverUrl ?? '').trim();
    final hasCover = cover.isNotEmpty;

    return AppSquircleCard(
      radius: P.rCard,
      elevated: true,
      onTap: onTap,
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 88,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasCover)
                    CachedNetworkImage(
                      imageUrl: cover,
                      httpHeaders: coverHeaders,
                      fit: BoxFit.cover,
                      memCacheWidth: 264,
                      maxHeightDiskCache: 400,
                      fadeInDuration: const Duration(milliseconds: 150),
                      errorWidget: (_, _, _) => PosterBlock(
                        seed: seed,
                        width: 88,
                        height: 120,
                        title: title,
                      ),
                      placeholder: (_, _) => PosterBlock(
                        seed: seed,
                        width: 88,
                        height: 120,
                        title: title,
                      ),
                    )
                  else
                    PosterBlock(
                      seed: seed,
                      width: 88,
                      height: 120,
                      title: title,
                    ),
                  if (hasCover)
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [Color(0x00000000), Color(0x66000000)],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: T2.headline,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          tag,
                          style: T2.caption2.copyWith(
                            color: scheme.onSurfaceVariant,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    if (meta != null || (time ?? '').isNotEmpty)
                      Text(
                        [
                          ?meta,
                          if ((time ?? '').isNotEmpty) time!,
                        ].join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.footnote.copyWith(color: P.ink2),
                      ),
                    const Spacer(),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (onContinue != null)
                          PillButton(
                            label: '继续看',
                            height: 28,
                            fontSize: 11.5,
                            onTap: onContinue,
                          ),
                        if (onMenu != null) ...[
                          const SizedBox(width: 2),
                          SizedBox(
                            width: 44,
                            height: 44,
                            child: IconButton(
                              onPressed: onMenu,
                              icon: Icon(
                                Icons.more_horiz,
                                size: 18,
                                color: P.ink2,
                              ),
                              padding: EdgeInsets.zero,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 悬浮液态玻璃胶囊底部导航（升级为真 `prism.NavigationDock`：果冻弹簧 + 透镜折射选中态）
class _DockChromePainter extends CustomPainter {
  const _DockChromePainter({
    required this.dark,
    required this.quiet,
    this.outline = false,
    required this.height,
  });
  final bool dark;
  final bool quiet;
  final bool outline;
  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    if (!dark || quiet || size.width <= 42) return;
    final width = math.min(size.width - 42, 360.0);
    final rect = Rect.fromLTWH((size.width - width) / 2, 8, width, height);
    final pill = RRect.fromRectAndRadius(rect, const Radius.circular(1000));
    if (!outline) {
      canvas.drawRRect(pill, Paint()..shader = const LinearGradient(
        begin: Alignment.topLeft, end: Alignment.bottomRight,
        colors: [Color(0xAA535C87), Color(0xCD292E51), Color(0xCC41436A)],
      ).createShader(rect));
      return;
    }
    // 浮层边沿光与低饱和月蓝选中光，只绘制装饰，不拦截 prism 的命中/拖动。
    canvas.drawRRect(pill, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..shader = const LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0x81F7FCFF), Color(0x30DAE3FF)],
      ).createShader(rect));
    // 选中透镜完全由 prism.NavigationDock 的真实文字/弹簧布局绘制。
    // 这里不再叠加四等分胶囊，否则与原生透镜重叠时会露出黑月牙。
  }

  @override
  bool shouldRepaint(_DockChromePainter oldDelegate) =>
      dark != oldDelegate.dark || quiet != oldDelegate.quiet ||
      outline != oldDelegate.outline || height != oldDelegate.height;
}

class CapsuleTabBar extends StatelessWidget {
  const CapsuleTabBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.showProfileDot = false,
    this.showSource=true,
  });

  final int index;
  final ValueChanged<int> onChanged;
  final bool showProfileDot;
  final bool showSource;

  /// 兼容保留的图标列表
  static const items = <(IconData, String)>[
    (AppIcons.watchTogether, '一起看'),
    (AppIcons.library, '片库'),
    (AppIcons.source, '片源'),
    (AppIcons.profile, '我的'),
  ];

  static const filledItems = <IconData>[
    Icons.monitor,
    Icons.video_library,
    Icons.explore,
    Icons.person,
  ];

  /// 供 prism.NavigationDock 使用的 4 项矢量 Glyph 目的地
  static const destinations = <prism.NavigationDockDestination>[
    prism.NavigationDockDestination(
      glyph: AppGlyphs.watchTogether,
      label: '一起看',
    ),
    prism.NavigationDockDestination(
      glyph: AppGlyphs.library,
      label: '片库',
    ),
    prism.NavigationDockDestination(
      glyph: AppGlyphs.source,
      label: '片源',
    ),
    prism.NavigationDockDestination(
      glyph: AppGlyphs.profile,
      label: '我的',
    ),
  ];

  /// 各 Tab 页列表底部应预留的悬浮 Dock 安全留白（Dock 高度 + 底部安全区 + 余量）
  static double floatingBottomSpace(
    BuildContext context, {
    double extra = 16,
  }) =>
      prism.NavigationDock.insetOf(context) + extra;

  @override
  Widget build(BuildContext context) {
    final visible = showSource ? destinations : [destinations[0],destinations[1],destinations[3]];
    final selected = (!showSource && index==3 ? 2 : index).clamp(0,visible.length-1);
    final cs = _appGlassScheme(context);
    final dark = cs.brightness == Brightness.dark;
    final contrast = MediaQuery.highContrastOf(context);
    final quiet = contrast || (dark && AppThemeColor.pureBlack);
    // 仅 Dock 使用月蓝/冷白，不把导航选中态的冷光写回用户种子色。
    final dockScheme = dark && !quiet ? cs.copyWith(
      primary: const Color(0xFFF1F6FF),
      onSurface: const Color(0xFFF3F6FF),
      onSurfaceVariant: const Color(0xFFC5CBE7),
      secondary: const Color(0xFFA7BCF0),
      surfaceContainerLow: const Color(0xFF252B4A),
      surfaceContainerHigh: const Color(0xFF303756),
      surfaceContainerHighest: const Color(0xFF414C73),
    ) : cs;
    Widget dock = prism.NavigationDock(
      destinations: visible,
      selectedIndex: selected,
      onSelected: (i)=>onChanged(!showSource && i==2 ? 3 : i),
    );
    if (contrast) {
      dock = prism.LiquidGlassScope(enabled: false, child: dock);
    }
    dock = prism.Theme(
      data: prism.Theme.of(context).copyWith(colorScheme: dockScheme),
      child: CustomPaint(
        painter: _DockChromePainter(
          dark: dark, quiet: quiet, height: prism.NavigationDock.heightOf(context),
        ),
        foregroundPainter: _DockChromePainter(
          dark: dark, quiet: quiet, outline: true,
          height: prism.NavigationDock.heightOf(context),
        ),
        child: dock,
      ),
    );

    if (!showProfileDot) return dock;

    // 在第 4 项（「我的」）右上角优雅叠加红点提示，使用 IgnorePointer 不干扰 Dock 拖动/点击
    return Stack(
      clipBehavior: Clip.none,
      children: [
        dock,
        Positioned.fill(
          child: IgnorePointer(
            child: LayoutBuilder(
              builder: (ctx, constraints) {
                const edgeMargin = 21.0;
                const shadowRoom = 8.0;
                final maxDockWidth = visible.length * 86.0 + 16.0;
                final barWidth = math.min(
                  math.max(0.0, constraints.maxWidth - edgeMargin * 2),
                  maxDockWidth,
                );
                final barLeft = (constraints.maxWidth - barWidth) / 2;
                final cellWidth = barWidth / visible.length;
                final dotLeft = barLeft + cellWidth * (visible.length - .5) + 10;
                return Stack(
                  children: [
                    Positioned(
                      left: dotLeft,
                      top: shadowRoom + 11,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: P.destructive,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: P.surface,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// 超椭圆风格输入框（AppCorner.md 16）
class TicketField extends StatelessWidget {
  const TicketField({
    super.key,
    required this.controller,
    required this.hint,
    this.label,
    this.obscure = false,
    this.keyboard,
    this.icon,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final String? label;
  final bool obscure;
  final TextInputType? keyboard;
  final IconData? icon;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (label != null) ...[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              label!,
              style: T2.footnote.copyWith(
                fontWeight: FontWeight.w500,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
        TextField(
          controller: controller,
          obscureText: obscure,
          keyboardType: keyboard,
          onSubmitted: onSubmitted,
          style: T2.callout,
          cursorColor: scheme.primary,
          decoration: InputDecoration(
            hintText: hint,
            prefixIcon: icon != null
                ? Icon(icon, size: 22, color: scheme.onSurfaceVariant)
                : null,
            filled: true,
            fillColor: P.surfaceHighest,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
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
            hintStyle: T2.callout.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

/// 用户头像
class UserAvatar extends StatelessWidget {
  const UserAvatar({
    super.key,
    required this.displayName,
    this.avatarUrl,
    this.size = 40,
    this.fontScale = 0.42,
    this.background,
    this.foreground,
  });

  final String displayName;
  final String? avatarUrl;
  final double size;
  final double fontScale;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final scheme = P.scheme;
    final url = (avatarUrl ?? '').trim();
    final name = displayName.trim();
    final letter = name.isNotEmpty ? name.characters.first.toUpperCase() : '?';
    final bg = background ?? scheme.primary;
    final fg = foreground ?? scheme.onPrimary;

    final fallback = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        letter,
        style: t(size * fontScale, w: FontWeight.w600, color: fg),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    if (url.isEmpty) return fallback;
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          errorBuilder: (_, _, _) => fallback,
          loadingBuilder: (ctx, child, progress) => progress == null
              ? child
              : Container(
                  width: size,
                  height: size,
                  alignment: Alignment.center,
                  color: bg,
                  child: Text(
                    letter,
                    style: t(size * fontScale, w: FontWeight.w600, color: fg),
                  ),
                ),
        ),
      ),
    );
  }
}

/// 聊天气泡外观（纯视觉，不含业务逻辑）
class ChatBubble extends StatelessWidget {
  const ChatBubble({
    super.key,
    required this.child,
    this.isMine = false,
    this.maxWidthFactor = 0.68,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
  });

  final Widget child;
  final bool isMine;
  final double maxWidthFactor;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final Color fill = isMine ? D.greenDim : D.card;
    const r = Radius.circular(18);
    const rTail = Radius.circular(6);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      padding: padding,
      constraints: BoxConstraints(
        maxWidth: MediaQuery.of(context).size.width * maxWidthFactor,
      ),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.only(
          topLeft: r,
          topRight: r,
          bottomLeft: isMine ? r : rTail,
          bottomRight: isMine ? rTail : r,
        ),
      ),
      child: child,
    );
  }
}

/// 统一的加载圈
class LoadingDot extends StatelessWidget {
  const LoadingDot({super.key, this.color, this.size = 28, this.stroke = 2.4});

  final Color? color;
  final double size;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CircularProgressIndicator(
        strokeWidth: stroke,
        color: color ?? P.primary,
      ),
    );
  }
}

/// 加载圈 + 一行说明文字，用于整页/整块的首次加载
class LoadingBlock extends StatelessWidget {
  const LoadingBlock({
    super.key,
    this.label = '加载中…',
    this.color,
    this.size = 28,
  });

  final String label;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LoadingDot(color: color, size: size),
          if (label.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(label, style: T2.caption.copyWith(color: color ?? P.ink2)),
          ],
        ],
      ),
    );
  }
}

/// 通知横幅级别（映射到 prism.BannerLevel）
enum AppToastLevel { info, success, warning, error }

/// 全局通知横幅：
/// - 在 `SyncWatchApp` 内自动走 `prism.BannerHost`（iOS 27 `LiquidGlassStyle.banner` 液态玻璃顶部横幅，
///   支持 `none` 模式优雅降级与上滑关闭）
/// - 在无 `BannerHost` 的独立子树/单测内回退至 `ScaffoldMessenger` 玻璃样式浮层
void showToast(
  BuildContext context,
  String text, {
  AppToastLevel level = AppToastLevel.info,
  VoidCallback? onTap,
}) {
  if (text.isEmpty) return;
  final bannerHost = prism.BannerHost.maybeOf(context);
  if (bannerHost != null) {
    final bannerLevel = switch (level) {
      AppToastLevel.info => prism.BannerLevel.info,
      AppToastLevel.success => prism.BannerLevel.success,
      AppToastLevel.warning => prism.BannerLevel.warning,
      AppToastLevel.error => prism.BannerLevel.error,
    };
    bannerHost.show(text, level: bannerLevel, onTap: onTap);
    return;
  }

  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  final Color? fill = switch (level) {
    AppToastLevel.info => null,
    AppToastLevel.success => P.successContainer,
    AppToastLevel.warning => P.warningContainer,
    AppToastLevel.error => P.errorContainer,
  };
  final Color fg = switch (level) {
    AppToastLevel.info => P.ink,
    AppToastLevel.success => P.onSuccessContainer,
    AppToastLevel.warning => P.onWarningContainer,
    AppToastLevel.error => P.onErrorContainer,
  };
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 92),
        padding: EdgeInsets.zero,
        duration: const Duration(milliseconds: 2000),
        content: AppGlassSurface(
          preset: AppGlassPreset.banner,
          radius: P.rCard,
          tintColor: fill,
          shadows: P.menuShadows,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          child: Text(
            text,
            style: T2.subheadline.copyWith(
              fontWeight: FontWeight.w500,
              color: fg,
            ),
          ),
        ),
      ),
    );
}

// ------------------------------------------------------------
//  海报（全项目统一入口）
// ------------------------------------------------------------

/// 图片请求 UA（兼容豆瓣、夸克图床、Bangumi 等防盗链）
const String kImageUserAgent =
    'Mozilla/5.0 (Linux; Android 13; V2527A) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 豆瓣图床防盗链请求头
const Map<String, String> kDoubanImgHeaders = {
  'Referer': 'https://www.douban.com/',
  'User-Agent': kImageUserAgent,
};

/// 海报是否来自豆瓣图床（需要带 Referer）
bool needsDoubanHeaders(String url) =>
    url.contains('doubanio.com') || url.contains('douban.com');

/// 按图床域名返回兼容的请求头（豆瓣 / 夸克 / Bangumi / 通用 http）
Map<String, String>? posterHeadersFor(String url) {
  final u = url.trim();
  if (needsDoubanHeaders(u)) return kDoubanImgHeaders;
  if (u.contains('quark.cn') || u.contains('uc.cn')) {
    return const {
      'Referer': 'https://pan.quark.cn/',
      'User-Agent': kImageUserAgent,
    };
  }
  if (u.contains('bgm.tv')) {
    return const {
      'Referer': 'https://bgm.tv/',
      'User-Agent': kImageUserAgent,
    };
  }
  if (u.startsWith('http://') || u.startsWith('https://')) {
    return const {'User-Agent': kImageUserAgent};
  }
  return null;
}

/// 统一海报组件：磁盘缓存优先，命中缓存时不发网络请求
class NetPoster extends StatelessWidget {
  const NetPoster({
    super.key,
    required this.url,
    this.fallbackText = '',
    this.fallbackSize = 26,
    this.memCacheWidth = 300,
    this.outline = true,
  });

  final String url;
  final String fallbackText;
  final double fallbackSize;
  final int memCacheWidth;
  final bool outline;

  @override
  Widget build(BuildContext context) {
    final u = url.trim();
    final content = u.isEmpty
        ? _fallback()
        : CachedNetworkImage(
            imageUrl: u,
            fit: BoxFit.cover,
            httpHeaders: posterHeadersFor(u),
            cacheKey: u,
            memCacheWidth: memCacheWidth,
            maxHeightDiskCache: 800,
            fadeInDuration: const Duration(milliseconds: 150),
            placeholder: (_, _) => ColoredBox(color: P.surfaceAlt),
            errorWidget: (_, _, _) => _fallback(),
          );
    if (!outline) return content;
    final edgeColor = P.isNight
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    return Stack(
      fit: StackFit.expand,
      children: [
        content,
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: edgeColor, width: 1),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fallback() => SizedBox.expand(
        child: ColoredBox(
          color: P.surfaceAlt,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.image_not_supported_outlined,
                size: fallbackSize * 0.72,
                color: P.ink3,
              ),
              const SizedBox(height: 4),
              Text(
                '无海报',
                style:
                    t(fallbackSize * 0.42, w: FontWeight.w600, color: P.ink3),
              ),
            ],
          ),
        ),
      );
}
