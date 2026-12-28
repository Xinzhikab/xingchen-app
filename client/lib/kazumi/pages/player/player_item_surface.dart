import 'package:material_ui/material_ui.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/player/chromium_video_player.dart';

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
        final webPlayback = playerController.playback.webVideoEnabled;
        if (playerController.playback.loading ||
            (!webPlayback &&
                playerController.playback.videoController == null) ||
            (webPlayback && playerController.playback.webVideoKey == null)) {
          return Container(
            color: Colors.black,
            child: const Center(child: CircularProgressIndicator()),
          );
        }

        final aspectRatioMode = playerController.panel.aspectRatioMode;
        final webGeneration = playerController.playback.webVideoGeneration;
        final video = webPlayback
            ? ChromiumVideoPlayer(
                key: playerController.playback.webVideoKey,
                url: playerController.playback.webVideoUrl!,
                pageUrl: playerController.playback.webVideoPageUrl,
                generation: webGeneration,
                offset: playerController.playback.webVideoOffset,
                initialRate: playerController.playback.playerSpeed,
                autoPlay: playerController.playback.autoPlay,
                onState: (state) => playerController.playback.onWebVideoState(
                  state,
                  generation: webGeneration,
                ),
                onReady: () =>
                    playerController.playback.onWebVideoReady(webGeneration),
              )
            : Video(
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
