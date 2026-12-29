// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// OriginLiquidDock adapted to the current page index and Material tab semantics.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'shaders.dart';
import 'surfaces.dart';

class OriginLiquidDock extends StatefulWidget {
  const OriginLiquidDock({
    super.key,
    required this.selected,
    required this.pages,
    required this.onSelect,
  });
  static const double height = 64;

  final int selected;
  final List<({String title, IconData icon})> pages;
  final ValueChanged<int> onSelect;

  @override
  State<OriginLiquidDock> createState() => _OriginLiquidDockState();
}

class _OriginLiquidDockState extends State<OriginLiquidDock> {
  double? _touch;
  bool _dragging = false;

  void _release() => setState(() {
    _dragging = false;
    _touch = null;
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final duration = reduce ? Duration.zero : const Duration(milliseconds: 240);
    final count = widget.pages.length;
    final highContrast = MediaQuery.highContrastOf(context);
    final dark = colors.brightness == Brightness.dark;
    final inactiveColor = highContrast
        ? colors.onSurface
        : colors.onSurfaceVariant.withValues(alpha: .72);
    return GlassSurface(
      radius: 32,
      blurSigma: 26,
      child: Material(
        type: MaterialType.transparency,
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = math.max(1.0, constraints.maxWidth / count);
              double position(Offset local) =>
                  (local.dx / width - .5).clamp(0.0, count - 1.0);
              return Listener(
                onPointerDown: (event) =>
                    setState(() => _touch = position(event.localPosition)),
                onPointerCancel: (_) => _release(),
                onPointerUp: (_) {
                  if (!_dragging) _release();
                },
                child: GestureDetector(
                  excludeFromSemantics: true,
                  onHorizontalDragStart: (details) => setState(() {
                    _dragging = true;
                    _touch = position(details.localPosition);
                  }),
                  onHorizontalDragUpdate: (details) =>
                      setState(() => _touch = position(details.localPosition)),
                  onHorizontalDragCancel: _release,
                  onHorizontalDragEnd: (_) {
                    final index = _touch?.round();
                    _release();
                    if (index != null) widget.onSelect(index);
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TweenAnimationBuilder<double>(
                        tween: Tween(end: _touch ?? widget.selected.toDouble()),
                        duration: _dragging ? Duration.zero : duration,
                        curve: Curves.easeOutCubic,
                        builder: (_, value, _) => TweenAnimationBuilder<double>(
                          tween: Tween(end: _touch == null || reduce ? 0 : 1),
                          duration: reduce
                              ? Duration.zero
                              : const Duration(milliseconds: 135),
                          curve: Curves.easeOutCubic,
                          builder: (_, press, _) => Stack(
                            children: [
                              Positioned(
                                top: 2 - 2 * press,
                                bottom: 2 - 2 * press,
                                left: width * value + 2 - press * 2,
                                width: width - 4 + press * 4,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (press > .004 && !highContrast)
                                      GlassFilter.lens(press: press),
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(28),
                                        gradient: LinearGradient(
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                          colors: highContrast
                                              ? [colors.surface, colors.surface]
                                              : dark
                                              ? [
                                                  Colors.white.withValues(
                                                    alpha: .17 + .04 * press,
                                                  ),
                                                  Colors.white.withValues(
                                                    alpha: .11 + .03 * press,
                                                  ),
                                                ]
                                              : [
                                                  Colors.white.withValues(
                                                    alpha: .76 + .1 * press,
                                                  ),
                                                  Color.lerp(
                                                    Colors.white,
                                                    colors.primary,
                                                    .09,
                                                  )!.withValues(alpha: .53),
                                                ],
                                        ),
                                        border: Border.all(
                                          color: highContrast
                                              ? colors.primary
                                              : Colors.white.withValues(
                                                  alpha: dark ? .20 : .78,
                                                ),
                                          width: highContrast ? 1 : .75,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          for (final (i, page) in widget.pages.indexed)
                            Expanded(
                              child: Semantics(
                                button: true,
                                selected: widget.selected == i,
                                child: InkWell(
                                  customBorder: const StadiumBorder(),
                                  onTap: () => widget.onSelect(i),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      AnimatedScale(
                                        scale: widget.selected == i && !reduce
                                            ? 1.06
                                            : 1,
                                        duration: duration,
                                        child: Icon(
                                          page.icon,
                                          color: widget.selected == i
                                              ? colors.primary
                                              : inactiveColor,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Flexible(
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          child: Text(
                                            page.title,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: widget.selected == i
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                              color: widget.selected == i
                                                  ? colors.primary
                                                  : inactiveColor,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
