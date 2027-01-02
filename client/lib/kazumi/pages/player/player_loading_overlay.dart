import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:flutter_mobx/flutter_mobx.dart';

import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

import 'controller/player_playback_controller.dart';

/// Opaque until a frame exists; rebuffering leaves the current picture visible.
class PlayerLoadingOverlay extends StatelessWidget {
  const PlayerLoadingOverlay({
    super.key,
    required this.playback,
    required this.pageLoading,
  });

  final PlayerPlaybackController playback;
  final bool pageLoading;

  @override
  Widget build(BuildContext context) => Observer(builder: _buildOverlay);

  Widget _buildOverlay(BuildContext context) {
    final beforeFirstFrame =
        playback.loading ||
        pageLoading ||
        (playback.media3 != null && !playback.media3FirstFrame);
    final showLoading =
        playback.loading ||
        pageLoading ||
        playback.showBuffering ||
        (playback.media3 != null && !playback.media3!.frameReady);
    final child = showLoading
        ? Center(
            child: ThemePackPlayerLoading(
              fallback: LoadingIndicator(
                color: Theme.of(context).colorScheme.tertiaryContainer,
              ),
            ),
          )
        : const SizedBox.shrink();
    return IgnorePointer(
      child: beforeFirstFrame
          ? ColoredBox(color: Colors.black, child: child)
          : child,
    );
  }
}
