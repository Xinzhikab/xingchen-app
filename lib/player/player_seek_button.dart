import 'package:flutter/material.dart';

import '../widgets.dart';

/// Seek chrome with the player's original padded touch target.
class PlayerSeekButton extends StatelessWidget {
  const PlayerSeekButton({
    super.key,
    required this.icon,
    required this.label,
    required this.size,
    required this.onTap,
    this.tooltip,
  });

  final IconData icon;
  final String label;
  final double size;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final btn = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: size + 8,
        height: size + 8,
        child: Center(
          child: AppGlassSurface(
            preset: AppGlassPreset.tinted,
            tintColor: const Color(0xFF101014),
            fallbackColor: const Color(0xFF101014),
            radius: size / 2,
            child: SizedBox(
              width: size,
              height: size,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: size * 0.48, color: Colors.white),
                  Text(
                    label,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: size >= 42 ? 9.5 : 8.5,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip, child: btn);
  }
}
