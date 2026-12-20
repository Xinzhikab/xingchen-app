import 'package:flutter/material.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;

/// Dark chrome shared by player drawers and bottom sheets.
/// The enclosing Scope and Host own glass enablement and rendering quality.
class PlayerPanelSurface extends StatelessWidget {
  const PlayerPanelSurface({
    super.key,
    required this.shape,
    required this.child,
  });

  final RoundedSuperellipseBorder shape;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final clipper = ShapeBorderClipper(shape: shape);
    final glassOn = prism.LiquidGlassScope.of(context);
    return Stack(
      fit: StackFit.passthrough,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: glassOn
                ? prism.LiquidGlass(
                    style: prism.LiquidGlassStyle.menu(
                      prism.Theme.of(context).colorScheme,
                    ),
                    clipper: clipper,
                    child: const SizedBox.expand(),
                  )
                : DecoratedBox(
                    decoration: ShapeDecoration(
                      color: const Color(0xFF121216),
                      shape: shape,
                    ),
                  ),
          ),
        ),
        // Keep content at the same element position when the background changes.
        ClipPath(clipper: clipper, child: child),
      ],
    );
  }
}
