import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';

import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/widget/side_panel_transition.dart';
import 'package:xingchen/kazumi/pages/my/my_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/settings/settings_list.dart';
import 'package:xingchen/kazumi/bean/widget/connected_tabs.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_ch_convert_tile.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_shield_settings_sheet.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_time_offset_sheet.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum _DanmakuSettingsDestination { timeOffset, shield }

Future<void> showDanmakuSettingsSheet({
  required BuildContext context,
  required DanmakuController danmakuController,
  required VoidCallback onUpdateDanmakuSpeed,
  required bool useSidePanel,
  bool disableAnimations = false,
  KazumiDialogHandle<void>? sidePanelHandle,
  MyController? shieldController,
  VoidCallback? onTimelineOffsetChanged,
}) async {
  Widget buildSettings({
    required VoidCallback onClose,
    required ValueChanged<_DanmakuSettingsDestination> onSelect,
  }) => _DanmakuSettingsSheet(
    danmakuController: danmakuController,
    onUpdateDanmakuSpeed: onUpdateDanmakuSpeed,
    onClose: onClose,
    onSelect: onSelect,
  );

  Widget buildDestination(
    _DanmakuSettingsDestination destination, {
    VoidCallback? onBack,
    required VoidCallback onClose,
  }) => switch (destination) {
    _DanmakuSettingsDestination.shield => DanmakuShieldSettingsSheet(
      controller: shieldController,
      onBack: onBack,
      onClose: onClose,
    ),
    _DanmakuSettingsDestination.timeOffset => DanmakuTimeOffsetSheet(
      onTimelineOffsetChanged: onTimelineOffsetChanged,
      onBack: onBack,
      onClose: onClose,
    ),
  };

  if (useSidePanel) {
    await KazumiDialog.show<void>(
      context: context,
      handle: sidePanelHandle,
      useSafeArea: false,
      clickMaskDismiss: false,
      transitionDuration:
          disableAnimations || MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : SidePanelTransition.duration,
      transitionBuilder: (context, animation, _, child) => Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: Navigator.of(context).pop,
          ),
          Align(
            alignment: Alignment.centerRight,
            child: SidePanelTransition(animation: animation, child: child),
          ),
        ],
      ),
      builder: (context) => LayoutBuilder(
        builder: (context, constraints) => VideoSidePanelSurface(
          width: constraints.maxWidth,
          child: _DanmakuSettingsSidePanel(
            buildSettings: buildSettings,
            buildDestination: buildDestination,
          ),
        ),
      ),
    );
    return;
  }

  final destination = await PlayerSheet.danmakuSettings
      .show<_DanmakuSettingsDestination>(
        context,
        useSidePanel: false,
        builder: (context) => buildSettings(
          onClose: Navigator.of(context).pop,
          onSelect: Navigator.of(context).pop,
        ),
      );
  if (!context.mounted || destination == null) return;
  await PlayerSheet.danmakuSettings.show<void>(
    context,
    useSidePanel: false,
    builder: (context) =>
        buildDestination(destination, onClose: Navigator.of(context).pop),
  );
}

class _DanmakuSettingsSidePanel extends StatefulWidget {
  const _DanmakuSettingsSidePanel({
    required this.buildSettings,
    required this.buildDestination,
  });

  final Widget Function({
    required VoidCallback onClose,
    required ValueChanged<_DanmakuSettingsDestination> onSelect,
  })
  buildSettings;
  final Widget Function(
    _DanmakuSettingsDestination destination, {
    VoidCallback? onBack,
    required VoidCallback onClose,
  })
  buildDestination;

  @override
  State<_DanmakuSettingsSidePanel> createState() =>
      _DanmakuSettingsSidePanelState();
}

class _DanmakuSettingsSidePanelState extends State<_DanmakuSettingsSidePanel> {
  _DanmakuSettingsDestination? _destination;

  void _back() {
    FocusScope.of(context).unfocus();
    setState(() => _destination = null);
  }

  @override
  Widget build(BuildContext context) {
    final destination = _destination;
    void close() => Navigator.of(context).pop();

    return PopScope(
      canPop: destination == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _destination != null) _back();
      },
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 180),
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: IndexedStack(
          sizing: StackFit.expand,
          index: destination == null ? 0 : 1,
          children: [
            widget.buildSettings(
              onClose: close,
              onSelect: (value) => setState(() => _destination = value),
            ),
            if (destination != null)
              widget.buildDestination(
                destination,
                onBack: _back,
                onClose: close,
              ),
          ],
        ),
      ),
    );
  }
}

class _DanmakuSettingsSheet extends StatefulWidget {
  final DanmakuController danmakuController;
  final VoidCallback onUpdateDanmakuSpeed;
  final VoidCallback onClose;
  final ValueChanged<_DanmakuSettingsDestination> onSelect;

  const _DanmakuSettingsSheet({
    required this.danmakuController,
    required this.onUpdateDanmakuSpeed,
    required this.onClose,
    required this.onSelect,
  });

  @override
  State<_DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<_DanmakuSettingsSheet> {
  // The slider uses stored duration, before playback speed scales it.
  late double _duration;

  DanmakuOption get _option => widget.danmakuController.option;

  @override
  void initState() {
    super.initState();
    _duration = GStorage.getSetting(SettingsKeys.danmakuDuration);
  }

  void _applyOption(DanmakuOption option) {
    setState(() => widget.danmakuController.updateOption(option));
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Column(
        children: [
          MaterialBottomSheetHeader(title: '弹幕设置', onClose: widget.onClose),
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
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuFontSize,
                              fontSize,
                            );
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
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuOpacity,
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
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuArea,
                              value,
                            );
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
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuLineHeight,
                              lineHeight,
                            );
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
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuScroll,
                              show,
                            );
                          }),
                          _typeChip('顶部', !_option.hideTop, (show) {
                            _applyOption(_option.copyWith(hideTop: !show));
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuTop,
                              show,
                            );
                          }),
                          _typeChip('底部', !_option.hideBottom, (show) {
                            _applyOption(_option.copyWith(hideBottom: !show));
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuBottom,
                              show,
                            );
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
                            GStorage.putSetting<double>(
                              SettingsKeys.danmakuDuration,
                              duration,
                            );
                            widget.onUpdateDanmakuSpeed();
                          },
                        ),
                        SettingsTile.switchTile(
                          onToggle: (value) {
                            bool followSpeed =
                                value ??
                                !GStorage.getSetting<bool>(
                                  SettingsKeys.danmakuFollowSpeed,
                                );
                            GStorage.putSetting<bool>(
                              SettingsKeys.danmakuFollowSpeed,
                              followSpeed,
                            );
                            AuthService.instance.danmakuFollowSpeed.value =
                                followSpeed;
                            SharedPreferences.getInstance().then(
                              (prefs) => prefs.setBool(
                                'danmakuFollowSpeed',
                                followSpeed,
                              ),
                            );
                            widget.onUpdateDanmakuSpeed();
                            setState(() {});
                          },
                          title: Text('跟随视频倍速'),
                          initialValue: GStorage.getSetting<bool>(
                            SettingsKeys.danmakuFollowSpeed,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 24),
                    ContentSection.group(
                      title: '校准与过滤',
                      children: [
                        const DanmakuChConvertTile(),
                        SettingsTile(
                          leading: Icons.sync_rounded,
                          title: const Text('时间校准'),
                          description: Text(
                            formatDanmakuTimeOffset(
                              normalizeDanmakuTimeOffset(
                                GStorage.getSetting<double>(
                                  SettingsKeys.danmakuTimeOffset,
                                ),
                              ),
                            ),
                          ),
                          onPressed: (_) => widget.onSelect(
                            _DanmakuSettingsDestination.timeOffset,
                          ),
                        ),
                        SettingsTile(
                          leading: Icons.filter_alt_outlined,
                          title: const Text('屏蔽规则'),
                          description: const Text('关键词与正则表达式'),
                          onPressed: (_) => widget.onSelect(
                            _DanmakuSettingsDestination.shield,
                          ),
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
