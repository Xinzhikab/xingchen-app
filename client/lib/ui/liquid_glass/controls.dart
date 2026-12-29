// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// Adapted from KyantLiquidToggle and KyantLiquidSlider in ghn-ui.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

class LiquidSwitchTile extends StatelessWidget {
  const LiquidSwitchTile({
    super.key,
    required this.value,
    required this.onChanged,
    required this.title,
    this.subtitle,
    this.leading,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Widget title;
  final Widget? subtitle;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    final onChanged = this.onChanged;
    return MergeSemantics(
      child: Semantics(
        toggled: value,
        enabled: onChanged != null,
        child: ListTile(
          enabled: onChanged != null,
          leading: leading,
          title: title,
          subtitle: subtitle,
          onTap: onChanged == null ? null : () => onChanged(!value),
          trailing: _LiquidSwitch(value: value, onChanged: onChanged),
        ),
      ),
    );
  }
}

class _LiquidSwitch extends StatefulWidget {
  const _LiquidSwitch({required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  State<_LiquidSwitch> createState() => _LiquidSwitchState();
}

class _LiquidSwitchState extends State<_LiquidSwitch> {
  static const double _travel = 20;
  double? _drag;
  bool _held = false;

  void _release() {
    if (!_held && _drag == null) return;
    setState(() {
      _held = false;
      _drag = null;
    });
  }

  @override
  void didUpdateWidget(covariant _LiquidSwitch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.onChanged == null) {
      _held = false;
      _drag = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    final highContrast = MediaQuery.highContrastOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final enabled = widget.onChanged != null;
    final target = widget.value ? 1.0 : 0.0;
    final motion = reduce ? Duration.zero : const Duration(milliseconds: 170);
    final idleColor = highContrast
        ? colors.outline
        : colors.onSurface.withValues(alpha: .24);
    final activeColor = colors.primary;

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: enabled ? (_) => setState(() => _held = true) : null,
      onPointerUp: (_) {
        if (_drag == null) _release();
      },
      onPointerCancel: (_) => _release(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        dragStartBehavior: DragStartBehavior.down,
        onHorizontalDragUpdate: !enabled
            ? null
            : (d) => setState(() {
                final delta = rtl ? -d.delta.dx : d.delta.dx;
                _drag = ((_drag ?? target) + delta / _travel).clamp(0, 1);
              }),
        onHorizontalDragCancel: enabled ? _release : null,
        onHorizontalDragEnd: !enabled
            ? null
            : (_) {
                final next = (_drag ?? target) >= .5;
                _release();
                if (next != widget.value) widget.onChanged?.call(next);
              },
        child: SizedBox(
          width: 50,
          height: 48,
          child: TweenAnimationBuilder<double>(
            duration: _drag == null ? motion : Duration.zero,
            curve: Curves.easeOutCubic,
            tween: Tween(end: _drag ?? target),
            builder: (_, fraction, _) => TweenAnimationBuilder<double>(
              duration: motion,
              curve: Curves.easeOutCubic,
              tween: Tween(end: _held && !reduce ? 1 : 0),
              builder: (_, press, _) {
                final width = 24 + 5 * press;
                final position = rtl ? 1 - fraction : fraction;
                final travel = _travel - 5 * press;
                return Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      key: const ValueKey('liquid-switch-track'),
                      width: 50,
                      height: 30,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: enabled
                              ? Color.lerp(idleColor, activeColor, fraction)
                              : colors.onSurface.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(15),
                          border: highContrast
                              ? Border.all(color: colors.outline)
                              : null,
                        ),
                      ),
                    ),
                    Positioned(
                      left: 3 + travel * position,
                      top: 12,
                      width: width,
                      height: 24,
                      child: DecoratedBox(
                        key: const ValueKey('liquid-switch-thumb'),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white,
                              Color.lerp(
                                Colors.white,
                                const Color(0xffdce7f4),
                                .55 * press,
                              )!,
                            ],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: .60 * press),
                            width: .65,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x32000000),
                              blurRadius: 4,
                              offset: Offset(0, 1.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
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
  Widget build(BuildContext context) => SizedBox(
    height: 12,
    child: LayoutBuilder(
      builder: (_, constraints) {
        final width = constraints.maxWidth;
        final fraction = value.clamp(0.0, 1.0);
        final diameter = width.clamp(0.0, 12.0);
        final center = diameter / 2 + (width - diameter) * fraction;
        return Stack(
          alignment: Alignment.centerLeft,
          children: [
            Container(
              key: const ValueKey('liquid-level-track'),
              height: 5,
              decoration: BoxDecoration(
                color: const Color(0x38FFFFFF),
                borderRadius: BorderRadius.circular(2.5),
              ),
            ),
            if (fraction > 0)
              Container(
                height: 5,
                width: center,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(2.5),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: .45),
                      blurRadius: 6,
                    ),
                  ],
                ),
              ),
            Positioned(
              left: center - diameter / 2,
              width: diameter,
              height: diameter,
              child: DecoratedBox(
                key: const ValueKey('liquid-level-thumb'),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    center: const Alignment(-.35, -.4),
                    radius: .85,
                    colors: [Colors.white, accent],
                  ),
                  border: Border.all(color: Colors.white54, width: .6),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: .45),
                      blurRadius: 5,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
