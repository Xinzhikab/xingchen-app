import 'package:flutter/material.dart';

import '../app_theme_color.dart';
import '../app_visual_preferences.dart';
import '../theme.dart';

class FestivalPaletteSetting extends StatelessWidget {
  const FestivalPaletteSetting({super.key, this.preferences});
  final AppVisualPreferences? preferences;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AppThemeColor.revision,
    builder: (context, _, _) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('节日配色', style: T2.rowTitle),
          const SizedBox(height: 6),
          Text('仅在本机生效。选「跟随基础色」可恢复上方的主题颜色。', style: T2.caption),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final palette in FestivalPalette.values)
                ChoiceChip(
                  avatar: palette.seed == null
                      ? null
                      : CircleAvatar(backgroundColor: palette.seed, radius: 7),
                  label: Text(palette.label),
                  selected: AppThemeColor.festival == palette,
                  onSelected: (_) async {
                    try {
                      await (preferences ?? AppVisualPreferences.I).setFestival(
                        palette,
                      );
                    } catch (_) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('节日配色保存失败，请重试')),
                        );
                      }
                    }
                  },
                ),
            ],
          ),
        ],
      ),
    ),
  );
}
