// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// OriginLiquidDock adapted to the current page index and Material tab semantics.
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'shaders.dart';

class OriginLiquidDock extends StatefulWidget {
  const OriginLiquidDock({
    super.key,
    required this.selected,
    required this.pages,
    required this.onSelect,
  });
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
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(40),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [colors.surfaceContainerLow, colors.surfaceContainerHigh],
        ),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .55)),
        boxShadow: [
          BoxShadow(
            color: colors.shadow.withValues(alpha: .12),
            blurRadius: 20,
            offset: const Offset(0, 7),
          ),
        ],
      ),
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
                                top: 3 - 3 * press,
                                bottom: 3 - 3 * press,
                                left: width * value + 2 - press * 2,
                                width: width - 4 + press * 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        colors.primaryContainer,
                                        Color.lerp(
                                          colors.primaryContainer,
                                          colors.primary,
                                          highContrast ? 0 : .12,
                                        )!,
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(36),
                                    border: Border.all(
                                      color: Colors.white.withValues(
                                        alpha: .32 + .3 * press,
                                      ),
                                    ),
                                  ),
                                  child: press > .004
                                      ? GlassFilter.lens(press: press)
                                      : null,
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
                                        scale: widget.selected == i ? 1.08 : 1,
                                        duration: duration,
                                        child: Icon(
                                          page.icon,
                                          color: colors.onSurface,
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
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                              color: colors.onSurface,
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
