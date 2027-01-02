import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

import 'player_subtitle_controller.dart';
import 'subtitle_models.dart';
import 'subtitle_parser.dart';

class PlayerSubtitleOverlay extends StatelessWidget {
  const PlayerSubtitleOverlay({
    super.key,
    required this.cues,
    required this.positionMs,
    this.delayOffsetMs = 0,
    this.active = true,
    this.style = const SubtitleStyleSettings(),
  });

  final List<SubtitleCue> cues;
  final int positionMs, delayOffsetMs;
  final bool active;
  final SubtitleStyleSettings style;

  static Widget observed({
    required PlayerSubtitleController subtitles,
    required int Function() positionMs,
  }) => Observer(
    builder: (_) => PlayerSubtitleOverlay(
      cues: subtitles.externalSubtitleCues,
      positionMs: positionMs(),
      delayOffsetMs: subtitles.subtitleDelayMs,
      active: subtitles.externalActive,
      style: subtitles.subtitleStyle,
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!active) return const SizedBox.shrink();
    final activeCues = activeCuesAt(cues, positionMs + delayOffsetMs);
    if (activeCues.isEmpty) return const SizedBox.shrink();
    return IgnorePointer(
      child: ExcludeSemantics(
        child: LayoutBuilder(
          builder: (context, box) {
            final size =
                (box.maxWidth * .035).clamp(14.0, 32.0) * style.fontScale;
            return Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  12,
                  0,
                  12,
                  box.maxHeight * style.bottomPaddingFraction,
                ),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(
                      alpha: style.background.opacity,
                    ),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    activeCues.map((e) => e.text).join('\n'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: size,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                      shadows: const [
                        Shadow(
                          color: Colors.black,
                          blurRadius: 3,
                          offset: Offset(1, 1),
                        ),
                        Shadow(
                          color: Colors.black,
                          blurRadius: 3,
                          offset: Offset(-1, -1),
                        ),
                        Shadow(
                          color: Colors.black,
                          blurRadius: 3,
                          offset: Offset(1, -1),
                        ),
                        Shadow(
                          color: Colors.black,
                          blurRadius: 3,
                          offset: Offset(-1, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
