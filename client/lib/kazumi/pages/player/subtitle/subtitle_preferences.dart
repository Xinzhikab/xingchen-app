import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'subtitle_models.dart';

class SubtitlePreferences {
  const SubtitlePreferences();
  static const key = 'player.subtitle.style.v1';

  Future<SubtitleStyleSettings> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null) return const SubtitleStyleSettings();
      final data = jsonDecode(raw) as Map<String, dynamic>;
      return SubtitleStyleSettings(
        fontScale: (data['fontScale'] as num?)?.toDouble() ?? 1,
        bottomPaddingFraction:
            (data['bottomPaddingFraction'] as num?)?.toDouble() ?? 0.08,
        background: SubtitleBackgroundStyle.values.firstWhere(
          (e) => e.name == data['background'],
          orElse: () => SubtitleBackgroundStyle.translucent,
        ),
      );
    } catch (_) {
      return const SubtitleStyleSettings();
    }
  }

  Future<void> save(SubtitleStyleSettings style) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        key,
        jsonEncode({
          'fontScale': style.fontScale,
          'bottomPaddingFraction': style.bottomPaddingFraction,
          'background': style.background.name,
        }),
      );
    } catch (_) {
      /* A preference failure must never interrupt playback. */
    }
  }
}
