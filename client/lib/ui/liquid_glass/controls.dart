// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// Adapted from KyantLiquidToggle and KyantLiquidSlider in ghn-ui.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import 'shaders.dart';
import 'surfaces.dart';

class LiquidSwitchTile extends StatefulWidget {
  const LiquidSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
  });
  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;

  @override
  State<LiquidSwitchTile> createState() => _LiquidSwitchTileState();
}

class _LiquidSwitchTileState extends State<LiquidSwitchTile> {
  double? _drag;
  bool _held = false;
  void _release() => setState(() {
    _held = false;
    _drag = null;
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onChanged != null;
    final target = widget.value ? 1.0 : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: GlassSurface(
        radius: 20,
        tint: colors.surfaceContainer.withValues(alpha: .94),
        child: Material(
          type: MaterialType.transparency,
          child: MergeSemantics(
            child: Semantics(
              toggled: widget.value,
              enabled: enabled,
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                enabled: enabled,
                title: widget.title,
                subtitle: widget.subtitle,
                onTap: enabled
                    ? () => widget.onChanged?.call(!widget.value)
                    : null,
                trailing: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: enabled
                      ? (_) => setState(() => _held = true)
                      : null,
                  onPointerUp: (_) {
                    if (_drag == null) _release();
                  },
                  onPointerCancel: (_) => _release(),
                  child: GestureDetector(
                    excludeFromSemantics: true,
                    dragStartBehavior: DragStartBehavior.down,
                    onHorizontalDragUpdate: !enabled
                        ? null
                        : (d) => setState(
                            () => _drag = ((_drag ?? target) + d.delta.dx / 20)
                                .clamp(0, 1),
                          ),
                    onHorizontalDragCancel: _release,
                    onHorizontalDragEnd: !enabled
                        ? null
                        : (_) {
                            final next = (_drag ?? target) >= .5;
                            _release();
                            if (next != widget.value) {
                              widget.onChanged?.call(next);
                            }
                          },
                    child: SizedBox(
                      width: 64,
                      height: 48,
                      child: TweenAnimationBuilder<double>(
                        duration: reduce || _drag != null
                            ? Duration.zero
                            : const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        tween: Tween(end: _drag ?? target),
                        builder: (_, fraction, _) {
                          final pressed = _held && !reduce;
                          return Stack(
                            alignment: Alignment.center,
                            clipBehavior: Clip.none,
                            children: [
                              Container(
                                height: 28,
                                decoration: BoxDecoration(
                                  color: enabled
                                      ? Color.lerp(
                                          colors.outline,
                                          colors.primary,
                                          fraction,
                                        )
                                      : colors.outlineVariant,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              Positioned.fromRect(
                                rect: Rect.fromCenter(
                                  center: Offset(22 + 20 * fraction, 24),
                                  width: pressed ? 44 : 40,
                                  height: pressed ? 32 : 24,
                                ),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (pressed)
                                      const GlassFilter.lens(press: 1),
                                    GlassSurface(
                                      tint: Color.lerp(
                                        colors.surface,
                                        colors.onPrimary,
                                        fraction,
                                      )!.withValues(alpha: pressed ? .72 : .98),
                                      child: const SizedBox.expand(),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Read-only HUD. The player continues to own vertical drag and device volume.
class LiquidLevel extends StatelessWidget {
  const LiquidLevel({super.key, required this.value, required this.accent});
  final double value;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 40,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final width = constraints.maxWidth;
          final fill = width * value.clamp(0.0, 1.0);
          final center = width < 24 ? width / 2 : fill.clamp(12.0, width - 12);
          return Stack(
            alignment: Alignment.centerLeft,
            children: [
              Container(
                height: 10,
                decoration: BoxDecoration(
                  color: colors.outlineVariant,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              Container(
                height: 10,
                width: fill,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              Positioned.fromRect(
                rect: Rect.fromCenter(
                  center: Offset(center, 20),
                  width: 24,
                  height: 20,
                ),
                child: GlassSurface(
                  tint: accent.withValues(alpha: .88),
                  child: Center(
                    child: Container(
                      width: 10,
                      height: 4,
                      decoration: const BoxDecoration(
                        color: Colors.white70,
                        borderRadius: BorderRadius.all(Radius.circular(4)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
