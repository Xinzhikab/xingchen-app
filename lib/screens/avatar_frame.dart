import 'package:flutter/material.dart';

import '../app_visual_preferences.dart';
import '../theme.dart';

class FramedAvatar extends StatelessWidget {
  const FramedAvatar({super.key, required this.child, this.preferences});
  final Widget child;
  final AppVisualPreferences? preferences;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<AvatarFrame>(
    valueListenable: (preferences ?? AppVisualPreferences.I).frame,
    child: child,
    builder: (context, frame, avatar) {
      if (frame == AvatarFrame.none) return avatar!;
      final stars = frame == AvatarFrame.stars;
      final color = stars ? const Color(0xff7162dc) : const Color(0xff147c88);
      return Stack(
        clipBehavior: Clip.none,
        children: [
          avatar!,
          Positioned.fill(
            left: -4,
            right: -4,
            top: -4,
            bottom: -4,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: color, width: 2.5),
                ),
              ),
            ),
          ),
          Positioned(
            right: -3,
            bottom: -3,
            child: IgnorePointer(
              child: ExcludeSemantics(
                child: CircleAvatar(
                  backgroundColor: color,
                  radius: 11,
                  child: Icon(
                    stars ? Icons.auto_awesome : Icons.nightlight_round,
                    size: 14,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}

class AvatarFrameSetting extends StatelessWidget {
  const AvatarFrameSetting({super.key, this.preferences});
  final AppVisualPreferences? preferences;

  @override
  Widget build(BuildContext context) {
    final prefs = preferences ?? AppVisualPreferences.I;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text('头像框', style: T2.rowTitle)),
              FramedAvatar(
                preferences: prefs,
                child: const CircleAvatar(child: Icon(Icons.person_outline)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('本机所有账号共用，仅在「我的」和本人资料中显示。', style: T2.caption),
          const SizedBox(height: 12),
          ValueListenableBuilder<AvatarFrame>(
            valueListenable: prefs.frame,
            builder: (context, current, _) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final frame in AvatarFrame.values)
                  ChoiceChip(
                    label: Text(switch (frame) {
                      AvatarFrame.none => '无框',
                      AvatarFrame.stars => '星芒',
                      AvatarFrame.moon => '月影',
                    }),
                    selected: current == frame,
                    onSelected: (_) async {
                      try {
                        await prefs.setFrame(frame);
                      } catch (_) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('头像框保存失败，请重试')),
                          );
                        }
                      }
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
