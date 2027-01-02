import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';

Future<void> showPlayerAudioSheet({
  required BuildContext context,
  required PlayerPlaybackController controller,
  bool? useSidePanel,
  bool disableAnimations = false,
  KazumiDialogHandle<void>? handle,
}) => PlayerSheet.audioTracks.show<void>(
  context,
  useSidePanel: useSidePanel,
  disableAnimations: disableAnimations,
  handle: handle,
  builder: (context) => PlayerAudioSheet(controller: controller),
);

class PlayerAudioSheet extends StatelessWidget {
  const PlayerAudioSheet({super.key, required this.controller});

  final PlayerPlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
        child: ValueListenableBuilder<List<PlayerAudioTrack>>(
          valueListenable: controller.audioTracks,
          builder: (context, tracks, _) => ListView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            shrinkWrap: true,
            children: [
              Text('音轨与人声', style: theme.textTheme.titleLarge),
              const SizedBox(height: 16),
              Text('内封音轨', style: theme.textTheme.titleSmall),
              if (tracks.isEmpty)
                const ListTile(
                  dense: true,
                  leading: Icon(Icons.music_off_outlined),
                  title: Text('暂无可切换音轨'),
                )
              else
                for (final track in tracks)
                  RadioListTile<PlayerAudioTrack>(
                    value: track,
                    groupValue: tracks.firstWhere(
                      (item) => item.selected,
                      orElse: () => track,
                    ),
                    onChanged: track.supported
                        ? (value) {
                            if (value != null) {
                              controller.selectAudioTrack(value);
                            }
                          }
                        : null,
                    title: Text(
                      track.displayLabel,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              const SizedBox(height: 12),
              Text('人声对白增强', style: theme.textTheme.titleSmall),
              for (final preset in AudioLoudnessPreset.values)
                RadioListTile<AudioLoudnessPreset>(
                  value: preset,
                  groupValue: controller.audioLoudnessPreset,
                  onChanged: (value) {
                    if (value != null) controller.setAudioLoudness(value);
                  },
                  title: Text(preset.label),
                  subtitle: preset == AudioLoudnessPreset.off
                      ? null
                      : Text('${preset.gainMb ~/ 100} dB'),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
