// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
// Adapted from KyantLiquidToggle and KyantLiquidSlider in ghn-ui.
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../motion.dart';
import 'surfaces.dart';

const _glassShape = RoundedRectangleBorder(
  borderRadius: BorderRadius.all(Radius.circular(24)),
);

/// A thin inner highlight and a second coat keep text legible over bright
/// artwork without changing the player's lower-opacity glass.
class GlassPanelTint extends StatelessWidget {
  const GlassPanelTint({super.key, required this.child, this.radius = 24});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: dark ? const Color(0x52121B2D) : const Color(0x52F6FAFF),
        border: Border.all(
          color: Colors.white.withValues(alpha: dark ? .09 : .24),
        ),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Keep the native sheet's drag, dismissal and keyboard semantics. The handle
/// belongs inside the clipped surface, not on the transparent route.
Future<T?> showGlassSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  backgroundColor: Colors.transparent,
  elevation: 0,
  showDragHandle: false,
  sheetAnimationStyle: AnimationStyle(
    duration: XingchenMotion.duration(context, XingchenMotion.emphasized),
    reverseDuration: XingchenMotion.duration(
      context,
      XingchenMotion.emphasized,
    ),
    curve: GlassMorphSpring.expand.curve,
    reverseCurve: GlassMorphSpring.returnSpring.curve,
  ),
  clipBehavior: Clip.none,
  shape: const RoundedRectangleBorder(),
  builder: (context) => SafeArea(
    top: false,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        12,
        0,
        12,
        12 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: GlassSurface(
        child: GlassPanelTint(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 12),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: .28),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Flexible(child: Builder(builder: builder)),
            ],
          ),
        ),
      ),
    ),
  ),
);

Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool hasGlassSurface = false,
}) {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: const Color(0x66071328),
    transitionDuration: XingchenMotion.duration(
      context,
      XingchenMotion.emphasized,
    ),
    transitionBuilder: (context, animation, _, child) =>
        XingchenMotion.fadeScale(context, animation, child),
    pageBuilder: (context, _, _) => themes.wrap(
      _GlassDialogFocusScope(
        child: SafeArea(
          child: hasGlassSurface
              ? Builder(builder: builder)
              : GlassDialogFrame(child: Builder(builder: builder)),
        ),
      ),
    ),
  );
}

class _GlassDialogFocusScope extends StatefulWidget {
  const _GlassDialogFocusScope({required this.child});
  final Widget child;
  @override
  State<_GlassDialogFocusScope> createState() => _GlassDialogFocusScopeState();
}

class _GlassDialogFocusScopeState extends State<_GlassDialogFocusScope> {
  final _node = FocusScopeNode(
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _node, child: widget.child);
}

/// Also usable inside a managed DialogRoute (e.g. the admin session).
/// An embedded AlertDialog provides content and actions only.
class GlassDialogFrame extends StatelessWidget {
  const GlassDialogFrame({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide(color: colors.outline.withValues(alpha: .36)),
    );
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      constraints: const BoxConstraints(maxWidth: 420),
      shape: _glassShape,
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      child: GlassSurface(
        child: GlassPanelTint(
          child: Theme(
            data: theme.copyWith(
              dialogTheme: theme.dialogTheme.copyWith(
                elevation: 0,
                insetPadding: EdgeInsets.zero,
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                shape: _glassShape,
                titleTextStyle: theme.textTheme.titleLarge?.copyWith(
                  color: colors.onSurface,
                  fontWeight: FontWeight.w700,
                ),
                contentTextStyle: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurface,
                  height: 1.5,
                ),
              ),
              inputDecorationTheme: theme.inputDecorationTheme.copyWith(
                filled: true,
                fillColor: colors.surface.withValues(alpha: .56),
                enabledBorder: border,
                focusedBorder: border.copyWith(
                  borderSide: BorderSide(color: colors.primary, width: 1.5),
                ),
              ),
            ),
            child: SingleChildScrollView(child: child),
          ),
        ),
      ),
    );
  }
}

/// An anchored, scrollable menu that stays within the safe area even on
/// short screens. Anchor coordinates are relative to the root overlay.
Future<T?> showGlassPopupMenu<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double width = 330,
}) {
  final anchor = context.findRenderObject()! as RenderBox;
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  final overlay = navigator.overlay!.context.findRenderObject()! as RenderBox;
  final corner = anchor.localToGlobal(
    anchor.size.bottomRight(Offset.zero),
    ancestor: overlay,
  );
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).menuDismissLabel,
    barrierColor: Colors.black26,
    transitionDuration: XingchenMotion.duration(
      context,
      XingchenMotion.emphasized,
    ),
    transitionBuilder: (context, animation, _, child) {
      final size = MediaQuery.sizeOf(context);
      final safe = MediaQuery.paddingOf(context);
      final top =
          safe.top + (corner.dy - safe.top + 4).clamp(0, size.height * .30);
      final right =
          safe.right + (size.width - corner.dx - safe.right).clamp(12, 32);
      return XingchenMotion.fadeScale(
        context,
        animation,
        child,
        openSpring: GlassMorphSpring.popupOpen,
        closeSpring: GlassMorphSpring.popupClose,
        alignment: Alignment(
          1 - 2 * right / size.width,
          2 * top / size.height - 1,
        ),
      );
    },
    pageBuilder: (context, _, _) {
      final size = MediaQuery.sizeOf(context);
      final safe = MediaQuery.paddingOf(context);
      return themes.wrap(
        SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                12,
                (corner.dy - safe.top + 4).clamp(0, size.height * .30),
                (size.width - corner.dx - safe.right).clamp(12, 32),
                12,
              ),
              child: SizedBox(
                width: width,
                child: GlassPopup(
                  animateEntrance: false,
                  child: GlassPanelTint(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Builder(builder: builder),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}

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
