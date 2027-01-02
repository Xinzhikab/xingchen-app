// SPDX-License-Identifier: LicenseRef-MITNC-1.0-GHN
import 'package:material_ui/material_ui.dart';

/// A shared scrim below the danmaku and controls. No framebuffer sampling is
/// needed for either a Flutter texture or a platform video surface.
class PlayerGlassEdges extends StatelessWidget {
  const PlayerGlassEdges({super.key, required this.visibility});

  final Animation<double> visibility;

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
                height: bottom ? 108 : 74,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: bottom
                          ? Alignment.bottomCenter
                          : Alignment.topCenter,
                      end: bottom
                          ? Alignment.topCenter
                          : Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(
                          alpha: (bottom ? .78 : .70) * amount,
                        ),
                        Colors.black.withValues(alpha: .49 * amount),
                        Colors.black.withValues(alpha: .19 * amount),
                        Colors.transparent,
                      ],
                      stops: const [0, .32, .70, 1],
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

/// Keep the controls transparent at rest and use white ink for feedback.
const playerControlStyle = ButtonStyle(
  backgroundColor: WidgetStatePropertyAll(Colors.transparent),
  foregroundColor: WidgetStatePropertyAll(Colors.white),
  overlayColor: WidgetStatePropertyAll(Color(0x26FFFFFF)),
);
