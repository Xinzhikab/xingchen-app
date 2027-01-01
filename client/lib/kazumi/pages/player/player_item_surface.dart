import 'package:xingchen/theme_pack/theme_pack_widgets.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_video_surface.dart';

class PlayerItemSurface extends StatefulWidget {
  const PlayerItemSurface({super.key, required this.playerController});

  final PlayerController playerController;

  @override
  State<PlayerItemSurface> createState() => _PlayerItemSurfaceState();
}

class _PlayerItemSurfaceState extends State<PlayerItemSurface> {
  @override
  Widget build(BuildContext context) {
    final playerController = widget.playerController;
    return Observer(
      builder: (context) {
        final native = playerController.playback.media3;
        if (playerController.playback.loading ||
            (native == null &&
                playerController.playback.videoController == null)) {
          return Container(
            color: Colors.black,
            child: Center(
              child: ThemePackPlayerLoading(
                fallback: LoadingIndicator(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                ),
              ),
            ),
          );
        }

        final aspectRatioMode = playerController.panel.aspectRatioMode;
        final video = native != null
            ? Media3VideoSurface(
                key: ObjectKey(native),
                bridge: native,
                fit: aspectRatioMode.fit,
              )
            : Video(
                key: ObjectKey(playerController.playback.videoController),
                controller: playerController.playback.videoController!,
                controls: NoVideoControls,
                pauseUponEnteringBackgroundMode: false,
                fit: aspectRatioMode.fit,
                subtitleViewConfiguration: SubtitleViewConfiguration(
                  style: TextStyle(
                    color: Colors.pink,
                    fontSize: 48.0,
                    background: Paint()..color = Colors.transparent,
                    decoration: TextDecoration.none,
                    fontWeight: FontWeight.bold,
                    shadows: const [
                      Shadow(
                        offset: Offset(1.0, 1.0),
                        blurRadius: 3.0,
                        color: Color.fromARGB(255, 255, 255, 255),
                      ),
                      Shadow(
                        offset: Offset(-1.0, -1.0),
                        blurRadius: 3.0,
                        color: Color.fromARGB(125, 255, 255, 255),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                  padding: const EdgeInsets.all(24.0),
                ),
              );

        final frameAspectRatio = aspectRatioMode.frameAspectRatio;
        if (frameAspectRatio == null) {
          return video;
        }
        return AspectRatio(aspectRatio: frameAspectRatio, child: video);
      },
    );
  }
}
