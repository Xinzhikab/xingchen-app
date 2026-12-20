import 'package:flutter/material.dart';

import '../app_theme_color.dart';
import '../session.dart';
import '../theme.dart';

class GlassIntensitySetting extends StatefulWidget {
  const GlassIntensitySetting({super.key});
  @override
  State<GlassIntensitySetting> createState() => _GlassIntensitySettingState();
}

class _GlassIntensitySettingState extends State<GlassIntensitySetting> {
  bool _saving = false;
  String? _error;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AppSession.I,
    builder: (context, _) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('液态玻璃强度', style: T2.rowTitle),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in AppLiquidGlassMode.values)
                ChoiceChip(
                  label: Text(mode.label),
                  selected: AppSession.I.liquidGlassMode == mode,
                  onSelected: _saving
                      ? null
                      : (_) async {
                          setState(() {
                            _saving = true;
                            _error = null;
                          });
                          try {
                            await AppSession.I.setLiquidGlassMode(mode);
                          } catch (_) {
                            if (mounted) {
                              setState(() => _error = '玻璃偏好保存失败，请重试');
                            }
                          } finally {
                            if (mounted) setState(() => _saving = false);
                          }
                        },
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(switch (AppSession.I.liquidGlassMode) {
            AppLiquidGlassMode.none => '实色表面，保留所有入口',
            AppLiquidGlassMode.standard => '轻磨砂与折射',
            AppLiquidGlassMode.ultra => '增加色散效果',
          }, style: T2.caption),
          if (_error != null) Text(_error!, style: T2.caption),
        ],
      ),
    ),
  );
}
