import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';

import 'package:xingchen/kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/settings/settings_list.dart';
import 'package:xingchen/kazumi/bean/widget/connected_tabs.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> showDanmakuSettingsSheet({
  required BuildContext context,
  required ValueNotifier<DanmakuOption> danmakuController,
  required ValueNotifier<bool> followSpeed,
}) async {
  await showAdaptiveBottomSheet<void>(
    context: context,
    builder: (context) => _DanmakuSettingsSheet(
      danmakuController: danmakuController,
      followSpeed: followSpeed,
    ),
  );
}

class _DanmakuSettingsSheet extends StatefulWidget {
  final ValueNotifier<DanmakuOption> danmakuController;
  final ValueNotifier<bool> followSpeed;

  const _DanmakuSettingsSheet({
    required this.danmakuController,
    required this.followSpeed,
  });

  @override
  State<_DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<_DanmakuSettingsSheet> {
  // The slider uses stored duration, before playback speed scales it.
  late double _duration;

  DanmakuOption get _option => widget.danmakuController.value;

  @override
  void initState() {
    super.initState();
    _duration = _option.duration;
  }

  Future<void> _save(String key, Object value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value is bool) {
      await prefs.setBool(key, value);
    } else {
      await prefs.setDouble(key, value as double);
    }
  }

  void _applyOption(DanmakuOption option) {
    setState(() => widget.danmakuController.value = option);
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          MaterialBottomSheetHeader(
            title: '弹幕设置',
            onClose: () => Navigator.of(context).pop(),
          ),
          const ConnectedTabs(
            padding: materialBottomSheetTabsPadding,
            labels: ['外观', '播放'],
          ),
          Expanded(
            child: TabBarView(
              children: [
                ListView(
                  key: const PageStorageKey('danmaku-appearance'),
                  padding: materialBottomSheetContentPadding,
                  children: [
                    ContentSection.group(
                      title: '显示效果',
                      children: [
                        SettingsSliderTile(
                          title: Text('字体大小'),
                          value: _option.fontSize,
                          min: 10,
                          max: 48,
                          valueLabel: '${_option.fontSize.floor()}',
                          onChanged: (value) {
                            final fontSize = value.floorToDouble();
                            _applyOption(_option.copyWith(fontSize: fontSize));
                            _save('danmakuFontSize', fontSize);
                          },
                        ),
                        SettingsSliderTile(
                          title: Text('不透明度'),
                          value: _option.opacity,
                          min: 0.1,
                          max: 1,
                          valueLabel: '${(_option.opacity * 100).round()}%',
                          onChanged: (value) {
                            _applyOption(_option.copyWith(opacity: value));
                            _save(
                              'danmakuOpacity',
                              double.parse(value.toStringAsFixed(2)),
                            );
                          },
                        ),
                        SettingsSliderTile(
                          title: Text('显示区域'),
                          value: _option.area,
                          min: 0,
                          max: 1,
                          divisions: 8,
                          valueLabel: '${(_option.area * 100).round()}%',
                          onChanged: (value) {
                            _applyOption(_option.copyWith(area: value));
                            _save('danmakuArea', value);
                          },
                        ),
                        SettingsSliderTile(
                          title: Text('行间距'),
                          value: _option.lineHeight,
                          min: 0,
                          max: 3,
                          divisions: 30,
                          valueLabel: _option.lineHeight.toStringAsFixed(1),
                          onChanged: (value) {
                            final lineHeight = double.parse(
                              value.toStringAsFixed(1),
                            );
                            _applyOption(
                              _option.copyWith(lineHeight: lineHeight),
                            );
                            _save('danmakuLineHeight', lineHeight);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ContentSection(
                      title: '弹幕类型',
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _typeChip('滚动', !_option.hideScroll, (show) {
                            _applyOption(_option.copyWith(hideScroll: !show));
                            _save('danmakuScroll', show);
                          }),
                          _typeChip('顶部', !_option.hideTop, (show) {
                            _applyOption(_option.copyWith(hideTop: !show));
                            _save('danmakuTop', show);
                          }),
                          _typeChip('底部', !_option.hideBottom, (show) {
                            _applyOption(_option.copyWith(hideBottom: !show));
                            _save('danmakuBottom', show);
                          }),
                        ],
                      ),
                    ),
                  ],
                ),
                ListView(
                  key: const PageStorageKey('danmaku-playback'),
                  padding: materialBottomSheetContentPadding,
                  children: [
                    ContentSection.group(
                      title: '速度',
                      children: [
                        SettingsSliderTile(
                          title: Text('停留时间'),
                          value: _duration,
                          min: 2,
                          max: 16,
                          divisions: 14,
                          valueLabel: '${_duration.round()} 秒',
                          onChanged: (value) {
                            final duration = value.roundToDouble();
                            setState(() => _duration = duration);
                            _save('danmakuDuration', duration);
                            _applyOption(_option.copyWith(duration: duration));
                          },
                        ),
                        SettingsTile.switchTile(
                          onToggle: (value) {
                            final follow = value ?? !widget.followSpeed.value;
                            setState(() => widget.followSpeed.value = follow);
                            _save('danmakuFollowSpeed', follow);
                          },
                          title: Text('跟随视频倍速'),
                          initialValue: widget.followSpeed.value,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _typeChip(String label, bool selected, ValueChanged<bool> onSelected) {
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onSelected,
    );
  }
}
