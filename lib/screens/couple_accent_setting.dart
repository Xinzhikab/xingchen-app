import 'package:flutter/material.dart';

import '../app_theme_color.dart';
import '../app_visual_preferences.dart';
import '../theme.dart';

class CoupleAccentSetting extends StatefulWidget {
  const CoupleAccentSetting({super.key, this.save});
  final Future<void> Function(AppCoupleAccentMode)? save;
  @override
  State<CoupleAccentSetting> createState() => _CoupleAccentSettingState();
}

class _CoupleAccentSettingState extends State<CoupleAccentSetting> {
  bool _saving = false;
  String? _error;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
    valueListenable: AppThemeColor.revision,
    builder: (context, _, _) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('情侣暖粉范围', style: T2.rowTitle),
          const SizedBox(height: 6),
          Text('仅影响有权限的情侣模块', style: T2.caption),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in AppCoupleAccentMode.values)
                ChoiceChip(
                  label: Text(mode.label),
                  selected: AppThemeColor.coupleAccentMode == mode,
                  onSelected: _saving
                      ? null
                      : (_) async {
                          setState(() {
                            _saving = true;
                            _error = null;
                          });
                          try {
                            await (widget.save ??
                                AppVisualPreferences.I.setCoupleAccentMode)(
                              mode,
                            );
                          } catch (_) {
                            if (mounted) {
                              setState(() => _error = '外观偏好保存失败，请重试');
                            }
                          } finally {
                            if (mounted) setState(() => _saving = false);
                          }
                        },
                ),
            ],
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(_error!, style: T2.caption),
            ),
        ],
      ),
    ),
  );
}
