// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// Menu and dialog motion adapted from ghn-ui.
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'shaders.dart';

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 24,
    this.useBackdropBlur = true,
    this.blurSigma = 24,
    this.background,
    this.backgroundOpacity,
    this.borderColor,
  });

  final Widget child;
  final double radius;

  /// Disable on surfaces shown over video. See flutter/flutter#185506.
  final bool useBackdropBlur;
  final double blurSigma;
  final Widget? background;
  final double? backgroundOpacity;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final video = !useBackdropBlur;
    final borderRadius = BorderRadius.circular(radius);
    final tint = video
        ? const Color(0xA80E1420)
        : dark
        ? const Color(0xA8131926)
        : const Color(0xB8F8FAFF);
    final decoration = BoxDecoration(
      color: highContrast
          ? (video ? tint.withValues(alpha: 1) : colors.surface)
          : (video ? null : tint),
      gradient: video && !highContrast
          ? const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xA81A202B), Color(0xA80E1420)],
            )
          : null,
    );
    final foreground = CustomPaint(
      foregroundPainter: _GlassRim(
        radius: radius,
        width: video ? .6 : .75,
        top:
            borderColor ??
            (highContrast
                ? (video ? Colors.white70 : colors.outline)
                : Colors.white.withValues(
                    alpha: video
                        ? .16
                        : dark
                        ? .22
                        : .78,
                  )),
        bottom:
            borderColor ??
            (highContrast
                ? (video ? Colors.white70 : colors.outline)
                : Colors.white.withValues(
                    alpha: video
                        ? .04
                        : dark
                        ? .06
                        : .24,
                  )),
      ),
      child: child,
    );
    final body = background == null && backgroundOpacity == null
        ? DecoratedBox(decoration: decoration, child: foreground)
        : Stack(
            fit: StackFit.passthrough,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: backgroundOpacity ?? 1,
                    child: DecoratedBox(
                      decoration: backgroundOpacity == null
                          ? decoration
                          : BoxDecoration(color: colors.surface),
                      child: background,
                    ),
                  ),
                ),
              ),
              foreground,
            ],
          );

    return CustomPaint(
      painter: _GlassShadow(
        radius: radius,
        shadow: BoxShadow(
          color: Colors.black.withValues(
            alpha: video
                ? .18
                : dark
                ? .32
                : .08,
          ),
          blurRadius: video
              ? 12
              : dark
              ? 26
              : 24,
          offset: Offset(0, video ? 3 : 6),
        ),
      ),
      child: ClipRRect(
        borderRadius: borderRadius,
        child: useBackdropBlur && !highContrast
            ? BackdropFilter(
                enabled: GlassShader.backdropEnabled,
                filter: ui.ImageFilter.blur(
                  sigmaX: blurSigma,
                  sigmaY: blurSigma,
                ),
                child: body,
              )
            : body,
      ),
    );
  }
}

class _GlassShadow extends CustomPainter {
  const _GlassShadow({required this.radius, required this.shadow});

  final double radius;
  final BoxShadow shadow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final shape = RRect.fromRectAndRadius(bounds, Radius.circular(radius));
    // Leave the center clear so the shadow cannot darken the backdrop.
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds.inflate(shadow.blurRadius * 2 + shadow.offset.distance))
      ..addRRect(shape);
    canvas.save();
    canvas.clipPath(outside);
    canvas.drawRRect(shape.shift(shadow.offset), shadow.toPaint());
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GlassShadow old) =>
      old.radius != radius || old.shadow != shadow;
}

class _GlassRim extends CustomPainter {
  const _GlassRim({
    required this.radius,
    required this.width,
    required this.top,
    required this.bottom,
  });

  final double radius, width;
  final Color top, bottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide <= width) return;
    final bounds = Offset.zero & size;
    final rim = RRect.fromRectAndRadius(
      bounds,
      Radius.circular(radius),
    ).deflate(width / 2);
    canvas.drawRRect(
      rim,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ).createShader(bounds),
    );
  }

  @override
  bool shouldRepaint(_GlassRim old) =>
      old.radius != radius ||
      old.width != width ||
      old.top != top ||
      old.bottom != bottom;
}

const _glassTransition = Duration(milliseconds: 320);
final _glassSpring = SpringSimulation(
  const SpringDescription(mass: 1, stiffness: 290, damping: 32),
  0,
  1,
  0,
);

double _springProgress(double t) =>
    t >= 1 ? 1 : _glassSpring.x(t * .42).clamp(0.0, 1.0);

class GlassPopup extends StatelessWidget {
  const GlassPopup({
    super.key,
    required this.child,
    this.fromBottom = false,
    this.useBackdropBlur = true,
  });

  final Widget child;
  final bool fromBottom;
  final bool useBackdropBlur;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reduce ? Duration.zero : _glassTransition,
      child: Material(type: MaterialType.transparency, child: child),
      builder: (_, value, content) => Transform.scale(
        scale: .95 + .05 * _springProgress(value),
        alignment: fromBottom ? Alignment.bottomRight : Alignment.topRight,
        child: GlassSurface(
          useBackdropBlur: useBackdropBlur,
          child: Opacity(
            opacity: Curves.easeOut.transform(value),
            child: content,
          ),
        ),
      ),
    );
  }
}

Future<bool?> showGlassConfirmation(
  BuildContext context, {
  required String title,
  required String message,
  required String? confirm,
  String cancel = '取消',
  bool destructive = false,
}) {
  final reduce = MediaQuery.disableAnimationsOf(context);
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black38,
    transitionDuration: reduce ? Duration.zero : _glassTransition,
    transitionBuilder: (_, animation, _, child) => Transform.scale(
      scale: reduce ? 1 : .94 + .06 * _springProgress(animation.value),
      child: child,
    ),
    pageBuilder: (context, _, _) {
      final colors = Theme.of(context).colorScheme;
      return SafeArea(
        child: Dialog(
          elevation: 0,
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 20,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: GlassSurface(
              radius: 28,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        color: colors.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      message,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: colors.onSurfaceVariant,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context, false),
                          child: Text(cancel),
                        ),
                        if (confirm != null)
                          FilledButton(
                            style: destructive
                                ? FilledButton.styleFrom(
                                    backgroundColor: colors.error,
                                    foregroundColor: colors.onError,
                                  )
                                : null,
                            onPressed: () => Navigator.pop(context, true),
                            child: Text(confirm),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
