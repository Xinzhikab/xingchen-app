// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// ghn-ui GlassBlurPopupMenu, MochiMetaballGlass and Ios26GlassDialog.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'shaders.dart';

class GlassSurface extends StatefulWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.radius = 24,
    this.tint,
    this.progress = 1,
    this.fromBottom = false,
  });
  final Widget child;
  final double radius;
  final Color? tint;
  final double progress;
  final bool fromBottom;

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  ui.FragmentShader? _shader;
  void _load() {
    try {
      _shader = GlassShader.mochi.program.value?.fragmentShader();
    } catch (_) {
      _shader = null;
    }
  }

  void _refresh() {
    _shader?.dispose();
    setState(_load);
  }

  @override
  void initState() {
    super.initState();
    GlassShader.mochi.program.addListener(_refresh);
    _load();
  }

  @override
  void dispose() {
    GlassShader.mochi.program.removeListener(_refresh);
    _shader?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final tint =
        widget.tint ?? colors.surfaceContainerHigh.withValues(alpha: .96);
    return CustomPaint(
      painter: _MochiPainter(
        _shader,
        MediaQuery.highContrastOf(context) ? tint.withValues(alpha: 1) : tint,
        widget.radius,
        widget.progress,
        widget.fromBottom,
      ),
      child: widget.child,
    );
  }
}

class _MochiPainter extends CustomPainter {
  const _MochiPainter(
    this.shader,
    this.tint,
    this.radius,
    this.progress,
    this.fromBottom,
  );
  final ui.FragmentShader? shader;
  final Color tint;
  final double radius, progress;
  final bool fromBottom;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final limit = size.shortestSide / 2;
    final r = math.min(22.0, limit);
    final start = Offset(size.width - r, fromBottom ? size.height - r : r);
    final end = size.center(Offset.zero);
    final t = progress.clamp(0.0, 1.0);
    final card = Rect.lerp(
      Rect.fromCircle(center: start, radius: r),
      bounds,
      t,
    )!.shift(Offset(-1, fromBottom ? -1 : 1) * (14 * math.sin(math.pi * t)));
    final corner = ui.lerpDouble(r, math.min(radius, limit), t)!;
    final drop = Offset.lerp(start, end, t * t * t * .45)!;
    final droplet = r * (1 - .4 * t);
    final shape = RRect.fromRectAndRadius(card, Radius.circular(corner));
    final path = Path()..addRRect(shape);
    if (t < 1) path.addOval(Rect.fromCircle(center: drop, radius: droplet));
    canvas.drawShadow(path, const Color(0x55071837), 5, true);
    final effect = shader;
    if (effect != null) {
      try {
        final floats = <double>[
          card.center.dx,
          card.center.dy,
          card.width / 2,
          card.height / 2,
          corner,
          drop.dx,
          drop.dy,
          droplet,
          droplet,
          droplet,
          14,
          t < 1 ? 1 : 0,
          1,
          tint.r,
          tint.g,
          tint.b,
          tint.a,
        ];
        for (var i = 0; i < floats.length; i++) {
          effect.setFloat(i, floats[i]);
        }
        canvas.drawRect(bounds, Paint()..shader = effect);
        return;
      } catch (_) {
        // Keep the same shape when a runtime effect cannot be created or bound.
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color.alphaBlend(Colors.white.withValues(alpha: .09), tint),
            tint,
          ],
        ).createShader(bounds),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .9
        ..color = Colors.white.withValues(alpha: .38),
    );
  }

  @override
  bool shouldRepaint(_MochiPainter old) =>
      old.shader != shader ||
      old.tint != tint ||
      old.radius != radius ||
      old.progress != progress ||
      old.fromBottom != fromBottom;
}

// Damped motion from ghn-ui. Flutter owns the overlay, focus, dismissal and scroll.
double _spring(double stiffness, double ratio, double t) {
  if (t <= 0.0) return 0.0;
  final w = math.sqrt(stiffness);
  final zw = ratio * w;
  final wd = w * math.sqrt(1.0 - ratio * ratio);
  return 1.0 -
      math.exp(-zw * t) * (math.cos(wd * t) + (zw / wd) * math.sin(wd * t));
}

class GlassPopup extends StatelessWidget {
  const GlassPopup({super.key, required this.child, this.fromBottom = false});
  final Widget child;
  final bool fromBottom;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: reduce ? Duration.zero : const Duration(milliseconds: 380),
      child: Material(type: MaterialType.transparency, child: child),
      builder: (_, value, content) {
        final p = value == 1 ? 1.0 : _spring(310, .76, value * .38);
        return Transform.scale(
          scale: math.max(1, p),
          alignment: fromBottom ? Alignment.bottomRight : Alignment.topRight,
          child: GlassSurface(
            progress: p,
            fromBottom: fromBottom,
            child: IgnorePointer(
              ignoring: p < .68,
              child: Opacity(
                opacity: ((p - .68) / .32).clamp(0, 1),
                child: content,
              ),
            ),
          ),
        );
      },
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
  final spring = SpringSimulation(
    const SpringDescription(mass: 1, stiffness: 210, damping: 18),
    0,
    1,
    1.5,
  );
  return showGeneralDialog<bool>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black45,
    transitionDuration: reduce
        ? Duration.zero
        : const Duration(milliseconds: 400),
    transitionBuilder: (_, animation, _, child) {
      final t = animation.value;
      final s = t == 1 || reduce ? 1.0 : spring.x(t * .4);
      return Opacity(
        opacity: (t * 3).clamp(0, 1),
        child: Transform.scale(
          scale: (.28 + .72 * s).clamp(.22, 1.08),
          child: child,
        ),
      );
    },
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
