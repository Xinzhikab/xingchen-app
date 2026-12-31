import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme_pack/theme_pack_widgets.dart';
import 'decoration_controller.dart';
import 'decoration_models.dart';

const _grayscale = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0, //
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
]);

DecorationItem? _resolve(
  BuildContext context,
  String? id,
  DecorationCategory category,
) {
  final item = DecorationScope.resolve(context, id);
  return item != null && item.category == category ? item : null;
}

/// 已缓存素材；未缓存时顺带触发下载（幂等，带失败冷却），完成后自动重建。
File? _assetFor(BuildContext context, DecorationItem item) {
  if (!item.hasAsset) return null;
  final controller = DecorationScope.maybeOf(context);
  if (controller == null) return null;
  final file = controller.cachedAssetFile(item);
  if (file == null) controller.ensureAssetCached(item);
  return file;
}

/// 包裹任意圆形头像的头像框。
///
/// 优先渲染独立装备的头像框（已缓存 PNG 或矢量兜底），否则按
/// [fallbackToTheme] 回退主题包的 `avatar_frame`。框体向外延伸 10%，
/// 不裁切、不改变布局尺寸（仍为 `radius * 2`）。
///
/// * 自己的头像：保持默认 [useOwnEquipped] 即读取本人佩戴的头像框；
/// * 同房好友：传 `frameIdOverride: member.frameId` 并设 `useOwnEquipped: false`，
///   好友未佩戴时不会误用自己的装扮。
class DecoratedAvatarFrame extends StatelessWidget {
  const DecoratedAvatarFrame({
    super.key,
    required this.radius,
    required this.child,
    this.frameIdOverride,
    this.useOwnEquipped = true,
    this.fallbackToTheme = true,
    this.offline = false,
  });

  final double radius;
  final Widget child;
  final String? frameIdOverride;
  final bool useOwnEquipped, fallbackToTheme, offline;

  @override
  Widget build(BuildContext context) {
    final size = radius * 2;
    final id =
        frameIdOverride ??
        (useOwnEquipped
            ? DecorationScope.maybeOf(context)?.equipped.avatarFrame
            : null);
    final item = _resolve(context, id, DecorationCategory.avatarFrame);
    Widget result;
    if (item == null) {
      result = fallbackToTheme
          ? ThemePackAvatarFrame(size: size, child: child)
          : SizedBox.square(dimension: size, child: child);
    } else {
      final file = _assetFor(context, item);
      final brightness = Theme.of(context).brightness;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
      final vector = CustomPaint(
        painter: _FrameVectorPainter(item.style.resolve(brightness)),
      );
      result = SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            child,
            Positioned.fill(
              left: -size * .1,
              top: -size * .1,
              right: -size * .1,
              bottom: -size * .1,
              child: IgnorePointer(
                child: file == null
                    ? vector
                    : Image(
                        key: ValueKey(file.path),
                        image: ResizeImage(
                          FileImage(file),
                          width: (size * 1.2 * dpr).round().clamp(96, 512),
                        ),
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        excludeFromSemantics: true,
                        errorBuilder: (_, _, _) => vector,
                      ),
              ),
            ),
          ],
        ),
      );
    }
    if (!offline) return result;
    return Opacity(
      opacity: .72,
      child: ColorFiltered(colorFilter: _grayscale, child: result),
    );
  }
}

/// 矢量头像框：叠在直径为画布 1/1.2 的头像外，与 PNG 素材（360 画布、头像半径 150）同比例。
class _FrameVectorPainter extends CustomPainter {
  const _FrameVectorPainter(this.style);
  final DecorationStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide / 360;
    final center = size.center(Offset.zero);
    final colors = style.gradient.isEmpty
        ? const [Color(0xFFF6C85F), Color(0xFFF29BC5), Color(0xFFF6C85F)]
        : style.gradient;
    final motif = style.motif;
    final width = switch (motif) {
      'prism' => 9.0,
      'film' => 6.0,
      'petals' => 4.5,
      _ => 5.5,
    };
    final radius = 155.5 * unit;
    final rect = Rect.fromCircle(center: center, radius: radius);
    final sweep = SweepGradient(
      colors: colors.length == 1 ? [colors.first, colors.first] : colors,
      transform: const GradientRotation(-math.pi / 2),
    ).createShader(rect);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width * unit
      ..shader = sweep;

    final glowColor = style.glowColor;
    if (glowColor != null && glowColor.a > 0) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * unit
          ..color = glowColor
          ..maskFilter = MaskFilter.blur(
            BlurStyle.normal,
            math.max(1, style.glowRadius * .6) * unit,
          ),
      );
    }

    switch (motif) {
      case 'film':
        _film(canvas, center, unit, colors);
      case 'prism':
        canvas.drawCircle(
          center,
          167 * unit,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2 * unit
            ..shader = SweepGradient(
              colors: [for (final c in colors) c.withValues(alpha: .45)],
              transform: const GradientRotation(math.pi / 3),
            ).createShader(rect),
        );
    }
    canvas.drawCircle(center, radius, ring);
    final accent = style.accentColor ?? const Color(0xFFFFFFFF);
    switch (motif) {
      case 'stars':
        _stars(canvas, center, unit, accent);
      case 'petals':
        _petals(canvas, center, unit, colors);
      case 'prism':
        _prism(canvas, center, unit, colors);
    }
  }

  Offset _at(Offset c, double r, double deg) =>
      c + Offset.fromDirection(deg * math.pi / 180, r);

  void _sparkle(Canvas canvas, Offset c, double r, Paint paint) {
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final rr = i.isEven ? r : r * .2;
      final p = c + Offset.fromDirection(i * math.pi / 4, rr);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(path..close(), paint);
  }

  void _stars(Canvas canvas, Offset c, double u, Color accent) {
    final paint = Paint()..color = accent;
    final glow = Paint()
      ..color = accent.withValues(alpha: .55)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, 3 * u);
    for (final (deg, r, s) in const [
      (-48.0, 166.0, 17.0),
      (196.0, 164.0, 10.0),
      (104.0, 163.0, 8.0),
    ]) {
      _sparkle(canvas, _at(c, r * u, deg), s * u, glow);
      _sparkle(canvas, _at(c, r * u, deg), s * u, paint);
    }
    for (final (deg, r, s) in const [
      (-24.0, 172.0, 2.4),
      (160.0, 171.0, 2.0),
      (60.0, 169.0, 2.2),
    ]) {
      canvas.drawCircle(_at(c, r * u, deg), s * u, paint);
    }
  }

  Path _teardrop(Offset root, double length, double width, double deg) {
    final path = Path();
    final forward = Offset.fromDirection(deg * math.pi / 180);
    final side = Offset(-forward.dy, forward.dx);
    final tip = root + forward * length;
    path.moveTo(root.dx, root.dy);
    path.quadraticBezierTo(
      (root + forward * length * .35 + side * width * .85).dx,
      (root + forward * length * .35 + side * width * .85).dy,
      tip.dx,
      tip.dy,
    );
    path.quadraticBezierTo(
      (root + forward * length * .35 - side * width * .85).dx,
      (root + forward * length * .35 - side * width * .85).dy,
      root.dx,
      root.dy,
    );
    return path;
  }

  void _petals(Canvas canvas, Offset c, double u, List<Color> colors) {
    final rnd = math.Random(7);
    final pink = colors.first;
    final deep = colors.length > 2 ? colors[2] : colors.last;
    for (var i = 0; i < 14; i++) {
      final deg = i < 10 ? 196 + i * 14.5 : 18 + (i - 10) * 17.0;
      final root = _at(c, (160 + rnd.nextDouble() * 4) * u, deg);
      final tilt = deg + 90 + (rnd.nextDouble() - .5) * 70;
      final length =
          (i < 10 ? 26 + rnd.nextDouble() * 8 : 20 + rnd.nextDouble() * 8) * u;
      final width = length * .5;
      final color = Color.lerp(pink, deep, rnd.nextDouble())!;
      canvas.drawPath(
        _teardrop(root, length, width / 2, tilt),
        Paint()..color = color.withValues(alpha: .92),
      );
      canvas.drawPath(
        _teardrop(root, length * .6, width * .18, tilt),
        Paint()..color = const Color(0x78FFFFFF),
      );
    }
  }

  void _prism(Canvas canvas, Offset c, double u, List<Color> colors) {
    final specs = [
      (-42.0, colors.first),
      (150.0, colors[colors.length > 3 ? 3 : 0]),
      (248.0, colors[colors.length > 1 ? 1 : 0]),
    ];
    for (final (deg, color) in specs) {
      final p = _at(c, 172 * u, deg);
      final forward = Offset.fromDirection((deg + 90) * math.pi / 180);
      final side = Offset(-forward.dy, forward.dx);
      final path = Path()
        ..moveTo((p - forward * 19 * u).dx, (p - forward * 19 * u).dy)
        ..lineTo((p + side * 9 * u).dx, (p + side * 9 * u).dy)
        ..lineTo((p + forward * 11 * u).dx, (p + forward * 11 * u).dy)
        ..lineTo((p - side * 9 * u).dx, (p - side * 9 * u).dy)
        ..close();
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .85));
      canvas.drawCircle(
        p - forward * 4 * u,
        2.2 * u,
        Paint()..color = const Color(0xBEFFFFFF),
      );
    }
  }

  void _film(Canvas canvas, Offset c, double u, List<Color> colors) {
    canvas.drawCircle(
      c,
      168.2 * u,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 14.5 * u
        ..color = const Color(0x69B07A2A),
    );
    final hole = Paint()..color = const Color(0xB3FFF3C4);
    for (var i = 0; i < 48; i++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(i * 7.5 * math.pi / 180);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(168.3 * u, 0),
            width: 8.4 * u,
            height: 5.4 * u,
          ),
          Radius.circular(1 * u),
        ),
        hole,
      );
      canvas.restore();
    }
    final edge = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 * u
      ..color = colors.first.withValues(alpha: .9);
    canvas.drawCircle(c, 161 * u, edge);
    canvas.drawCircle(c, 175.3 * u, edge);
  }

  @override
  bool shouldRepaint(_FrameVectorPainter old) => old.style != style;
}

/// 聊天气泡。
///
/// [bubbleId] 为 null 或无法识别时保持调用方的默认样式：使用 [defaultDecoration]
/// 与 [defaultTextColor]（均可空）。[isMine] 决定小尾角在右下还是左下。
class DecoratedChatBubble extends StatelessWidget {
  const DecoratedChatBubble({
    super.key,
    required this.child,
    this.bubbleId,
    this.isMine = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.defaultDecoration,
    this.defaultTextColor,
  });

  final Widget child;
  final String? bubbleId;
  final bool isMine;
  final EdgeInsetsGeometry padding;
  final Decoration? defaultDecoration;
  final Color? defaultTextColor;

  /// 当前明暗下气泡文字色，未佩戴时为 null。
  static Color? textColorOf(BuildContext context, String? bubbleId) => _resolve(
    context,
    bubbleId,
    DecorationCategory.chatBubble,
  )?.style.resolve(Theme.of(context).brightness).textColor;

  @override
  Widget build(BuildContext context) {
    final item = _resolve(context, bubbleId, DecorationCategory.chatBubble);
    if (item == null) {
      Widget content = Padding(padding: padding, child: child);
      if (defaultTextColor != null) {
        content = _textTheme(content, defaultTextColor!);
      }
      return defaultDecoration == null
          ? content
          : DecoratedBox(decoration: defaultDecoration!, child: content);
    }
    final style = item.style.resolve(Theme.of(context).brightness);
    final radius = style.cornerRadius;
    const tail = 5.0;
    final borderRadius = BorderRadius.only(
      topLeft: Radius.circular(radius),
      topRight: Radius.circular(radius),
      bottomLeft: Radius.circular(isMine ? radius : math.min(tail, radius)),
      bottomRight: Radius.circular(isMine ? math.min(tail, radius) : radius),
    );
    final file = _assetFor(context, item);
    final gradient = style.linearGradient(Brightness.light);
    final glow = style.glowColor;
    final decoration = BoxDecoration(
      gradient: gradient,
      borderRadius: borderRadius,
      border: style.borderColor != null && style.borderThickness > 0
          ? Border.all(color: style.borderColor!, width: style.borderThickness)
          : null,
      image: file == null
          ? null
          : DecorationImage(
              image: ResizeImage(FileImage(file), width: 512),
              fit: BoxFit.cover,
            ),
      boxShadow: glow != null && glow.a > 0 && style.glowRadius > 0
          ? [
              BoxShadow(
                color: glow,
                blurRadius: style.glowRadius,
                offset: const Offset(0, 2),
              ),
            ]
          : null,
    );
    return DecoratedBox(
      decoration: decoration,
      child: _textTheme(
        Padding(padding: padding, child: child),
        style.textColor ?? defaultTextColor,
      ),
    );
  }

  Widget _textTheme(Widget child, Color? color) => color == null
      ? child
      : DefaultTextStyle.merge(
          style: TextStyle(color: color),
          child: IconTheme.merge(
            data: IconThemeData(color: color),
            child: child,
          ),
        );
}

/// 108dp 个人卡面层，用于覆盖「我的」页方案 A 封面。
///
/// PNG 封面加载前（或无素材、断网时）由样式表的柔光渐变与矢量图案兜底，
/// 不会出现空白或闪烁。[cardId] 为 null 时返回 [fallback]（默认不占位）。
class DecoratedProfileCardCanvas extends StatelessWidget {
  const DecoratedProfileCardCanvas({
    super.key,
    this.cardId,
    this.height = 108,
    this.borderRadius,
    this.fallback,
    this.child,
  });

  final String? cardId;
  final double height;
  final BorderRadius? borderRadius;
  final Widget? fallback, child;

  /// 当前明暗下卡面建议文字色，未佩戴时为 null。
  static Color? textColorOf(BuildContext context, String? cardId) => _resolve(
    context,
    cardId,
    DecorationCategory.profileCard,
  )?.style.resolve(Theme.of(context).brightness).textColor;

  @override
  Widget build(BuildContext context) {
    final item = _resolve(context, cardId, DecorationCategory.profileCard);
    if (item == null) return fallback ?? const SizedBox.shrink();
    final brightness = Theme.of(context).brightness;
    final style = item.style.resolve(brightness);
    final file = _assetFor(context, item);
    final radius = borderRadius ?? BorderRadius.circular(style.cornerRadius);
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final gradient = style.linearGradient(Brightness.light);
    final borderWidth = style.borderThickness;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: ClipRRect(
        borderRadius: radius,
        child: LayoutBuilder(
          builder: (context, box) {
            final width = box.hasBoundedWidth
                ? box.maxWidth
                : MediaQuery.sizeOf(context).width;
            return Stack(
              fit: StackFit.expand,
              children: [
                DecoratedBox(decoration: BoxDecoration(gradient: gradient)),
                if (file == null)
                  CustomPaint(painter: _CardMotifPainter(style))
                else
                  Image(
                    key: ValueKey(file.path),
                    image: ResizeImage(
                      FileImage(file),
                      width: (width * dpr).round().clamp(240, 1440),
                    ),
                    fit: BoxFit.cover,
                    alignment: Alignment.centerLeft,
                    gaplessPlayback: true,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        CustomPaint(painter: _CardMotifPainter(style)),
                  ),
                if (style.borderColor != null && borderWidth > 0)
                  IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: radius,
                        border: Border.all(
                          color: style.borderColor!,
                          width: borderWidth,
                        ),
                      ),
                    ),
                  ),
                ?child,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// 卡面矢量兜底图案，随机种子固定，重绘稳定。
class _CardMotifPainter extends CustomPainter {
  const _CardMotifPainter(this.style);
  final DecorationStyle style;

  @override
  void paint(Canvas canvas, Size size) {
    final accent = style.accentColor ?? const Color(0xFFFFFFFF);
    final rnd = math.Random(11);
    void star(Offset c, double r, Paint paint) {
      final path = Path();
      for (var i = 0; i < 8; i++) {
        final rr = i.isEven ? r : r * .2;
        final p = c + Offset.fromDirection(i * math.pi / 4, rr);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path..close(), paint);
    }

    void dust(int count, Color color, double maxRadius) {
      for (var i = 0; i < count; i++) {
        canvas.drawCircle(
          Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height),
          (.5 + rnd.nextDouble()) * maxRadius,
          Paint()..color = color.withValues(alpha: .35 + rnd.nextDouble() * .5),
        );
      }
    }

    void glow(Offset c, double r, Color color) => canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.radial(c, r, [
          color,
          color.withValues(alpha: 0),
        ]),
    );

    switch (style.motif) {
      case 'cinema':
        dust(60, const Color(0xFFFFFFFF), 1.1);
        glow(
          Offset(size.width * .9, size.height * .6),
          size.height * 1.2,
          const Color(0x40FFC48C),
        );
        for (var i = 0; i < 3; i++) {
          star(
            Offset(
              size.width * (.6 + rnd.nextDouble() * .35),
              size.height * (.15 + rnd.nextDouble() * .7),
            ),
            3 + rnd.nextDouble() * 3,
            Paint()..color = accent,
          );
        }
      case 'pearl':
        glow(
          Offset(size.width * .72, size.height * .1),
          size.height * 1.4,
          const Color(0x66FFF4FA),
        );
        glow(
          Offset(size.width * .95, size.height * .8),
          size.height * 1.2,
          const Color(0x55E0CDFF),
        );
        for (var i = 0; i < 6; i++) {
          star(
            Offset(
              size.width * (.55 + rnd.nextDouble() * .4),
              size.height * (.1 + rnd.nextDouble() * .8),
            ),
            2.5 + rnd.nextDouble() * 3,
            Paint()..color = accent.withValues(alpha: .8),
          );
        }
      case 'aurora':
        dust(40, const Color(0xFFFFFFFF), 1);
        for (final (cy, hue, phase) in const [
          (.42, Color(0x668FFFD9), 1.0),
          (.6, Color(0x5559C9FF), 2.0),
          (.72, Color(0x44C792FF), 3.0),
        ]) {
          final path = Path();
          for (var x = 0.0; x <= size.width; x += 6) {
            final y =
                size.height * cy +
                math.sin(x / size.width * 5.2 + phase) * size.height * .14;
            x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
          }
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = size.height * .34
              ..color = hue
              ..maskFilter = MaskFilter.blur(
                BlurStyle.normal,
                size.height * .16,
              ),
          );
        }
      case 'velvet':
        final band = Paint()..color = const Color(0x2EFFFFFF);
        canvas.drawPath(
          Path()
            ..moveTo(size.width * .52, 0)
            ..lineTo(size.width * .66, 0)
            ..lineTo(size.width * .46, size.height)
            ..lineTo(size.width * .32, size.height)
            ..close(),
          band..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
        );
    }
  }

  @override
  bool shouldRepaint(_CardMotifPainter old) => old.style != style;
}

/// 商店与装扮中心使用的统一预览：头像框叠在示例头像上、卡面铺满、气泡成对展示。
class DecorationPreview extends StatelessWidget {
  const DecorationPreview({super.key, required this.item, this.size = 72});

  final DecorationItem item;

  /// 头像框预览的头像直径；卡面与气泡按宽度自适应。
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return switch (item.category) {
      DecorationCategory.avatarFrame => Center(
        child: DecoratedAvatarFrame(
          radius: size / 2,
          frameIdOverride: item.id,
          useOwnEquipped: false,
          fallbackToTheme: false,
          child: CircleAvatar(
            backgroundColor: scheme.primaryContainer,
            child: Icon(
              Icons.person,
              size: size * .5,
              color: scheme.onPrimaryContainer,
            ),
          ),
        ),
      ),
      DecorationCategory.profileCard => DecoratedProfileCardCanvas(
        cardId: item.id,
        height: size * 1.5,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              item.name,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: DecoratedProfileCardCanvas.textColorOf(context, item.id),
              ),
            ),
          ),
        ),
      ),
      DecorationCategory.chatBubble => Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: DecoratedChatBubble(
              bubbleId: item.id,
              isMine: false,
              child: const Text('今晚一起看？'),
            ),
          ),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerRight,
            child: DecoratedChatBubble(
              bubbleId: item.id,
              child: const Text('好呀，准备开播'),
            ),
          ),
        ],
      ),
    };
  }
}
