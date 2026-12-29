// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
import 'package:material_ui/material_ui.dart';

import 'shaders.dart';
import 'surfaces.dart';

class PlayerGlassEdges extends StatelessWidget {
  const PlayerGlassEdges({
    super.key,
    required this.visibility,
    required this.nativeSurface,
  });
  final Animation<double> visibility;
  final bool nativeSurface;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: AnimatedBuilder(
      animation: visibility,
      builder: (_, _) {
        final amount = Curves.easeInOut.transform(visibility.value);
        if (amount == 0) return const SizedBox.shrink();
        return Stack(
          children: [
            for (final bottom in [false, true])
              Positioned(
                top: bottom ? null : 0,
                bottom: bottom ? 0 : null,
                left: 0,
                right: 0,
                height: (bottom ? 108 : 72) * amount,
                child: DecoratedBox(
                  position: DecorationPosition.foreground,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: bottom
                          ? Alignment.bottomCenter
                          : Alignment.topCenter,
                      end: bottom
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      colors: [
                        const Color(0xff060a15).withValues(alpha: .8 * amount),
                        const Color(0xff090e1a).withValues(alpha: .48 * amount),
                        const Color(0x00090e1a),
                      ],
                      stops: const [0, .42, 1],
                    ),
                  ),
                  // Hybrid-composition SurfaceView isn't part of Flutter's framebuffer.
                  child: nativeSurface
                      ? null
                      : GlassFilter.edge(bottom: bottom),
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// Paint only behind the original button. Its hit area and semantics stay intact.
class PlayerGlassButton extends StatelessWidget {
  const PlayerGlassButton({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Stack(
    alignment: Alignment.center,
    children: [
      const Positioned.fill(
        left: 4,
        right: 4,
        top: 5,
        bottom: 5,
        child: IgnorePointer(
          child: GlassSurface(
            tint: Color(0x9e111929),
            child: SizedBox.expand(),
          ),
        ),
      ),
      child,
    ],
  );
}
