import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:prism_ui/theme_data.dart' as prism;

import '../app_theme_color.dart';
import '../log.dart';
import '../subtitle_service.dart';
import '../theme.dart';
import '../widgets.dart';
import 'player_subtitle_sheets.dart';
import 'video_scale_mode.dart';

enum _PanelPage {
  main,
  episodes,
  audioTracks,
  subtitleSettings,
  danmakuSettings,
  syncOffset,
  onlineSubtitle,
}

/// 全屏播放器右侧设置面板（MD3 深色毛玻璃影院风格）
///
/// 从右侧滑入，支持原地切换选集、音轨、字幕样式、弹幕设置、音画微调与在线搜字幕子页面，
/// 点面板外区域关闭。
class PlayerSettingsPanel extends StatefulWidget {
  const PlayerSettingsPanel({
    super.key,
    required this.scaleMode,
    required this.onScaleMode,
    required this.qualityLabel,
    required this.onQuality,
    required this.rateLabel,
    required this.onRate,
    required this.danmakuOn,
    required this.onDanmakuToggle,
    required this.onDanmakuSettings,
    required this.onTrack,
    required this.onSubtitle,
    this.episodesSummary = '选择剧集',
    this.episodesBuilder,
    this.audioTracks = const [],
    this.currentAudioTrackId = '',
    this.onSelectAudioTrack,
    this.subtitleSettingsLabel = '样式 / 偏移',
    this.onSubtitleSettings,
    this.currentTitle = '',
    this.subtitleFileHint = '',
    this.onApplyOnlineSubtitle,
    this.subDelay = 0.0,
    this.audioDelay = 0.0,
    this.onSyncOffsets,
    required this.onInfo,
    required this.onScreenshot,
    required this.onClose,
    this.onPiP,
    this.skipLabel = '关闭',
    this.onSkipSettings,
    this.sleepTimerLabel = '关闭',
    this.onSleepTimer,
    this.abLoopLabel = '关闭',
    this.onAbLoop,
    this.syncOffsetLabel = '默认',
    this.onSyncOffset,
    this.lightsOff = false,
    this.onToggleLights,
    this.onForceSync,
    this.undoPlaybackLabel,
    this.onUndoPlayback,
    this.replayArchivedDanmaku = true,
    this.onToggleReplayArchive,
    this.isLive = false,
    this.onOpenLiveChannels,
    this.liveDanmakuOn = true,
    this.onToggleLiveDanmaku,
    this.liveDanmakuFlyOn = true,
    this.onToggleLiveDanmakuFly,
    this.liveShieldCount = 0,
    this.onOpenLiveShieldWords,
    this.audioOnly = false,
    this.onToggleAudioOnly,
    this.backgroundAudioOnly = false,
    this.onToggleBackgroundAudioOnly,
    this.backgroundPlay = true,
    this.onToggleBackgroundPlay,
    this.autoPip = true,
    this.onToggleAutoPip,
    this.locked = false,
  });

  final VideoScaleMode scaleMode;
  final ValueChanged<VideoScaleMode> onScaleMode;

  final String qualityLabel;
  final VoidCallback onQuality;

  final String rateLabel;
  final VoidCallback onRate;

  final bool danmakuOn;
  final VoidCallback onDanmakuToggle;
  final VoidCallback onDanmakuSettings;

  final VoidCallback onTrack;
  final VoidCallback onSubtitle;
  final String episodesSummary;
  final Widget Function(BuildContext ctx)? episodesBuilder;
  final List<({String id, String label})> audioTracks;
  final String currentAudioTrackId;
  final Future<void> Function(String trackId)? onSelectAudioTrack;
  final String subtitleSettingsLabel;
  final VoidCallback? onSubtitleSettings;
  final String currentTitle;
  final String subtitleFileHint;
  final Future<void> Function(SubtitleOption opt)? onApplyOnlineSubtitle;
  final double subDelay;
  final double audioDelay;
  final void Function({double? sub, double? audio})? onSyncOffsets;
  final VoidCallback onInfo;
  final VoidCallback onScreenshot;
  final VoidCallback onClose;
  final VoidCallback? onPiP;
  final String skipLabel;
  final VoidCallback? onSkipSettings;
  final String sleepTimerLabel;
  final VoidCallback? onSleepTimer;
  final String abLoopLabel;
  final VoidCallback? onAbLoop;
  final String syncOffsetLabel;
  final VoidCallback? onSyncOffset;
  final bool lightsOff;
  final VoidCallback? onToggleLights;
  final VoidCallback? onForceSync;
  final String? undoPlaybackLabel;
  final VoidCallback? onUndoPlayback;
  final bool replayArchivedDanmaku;
  final VoidCallback? onToggleReplayArchive;
  final bool isLive;
  final VoidCallback? onOpenLiveChannels;
  final bool liveDanmakuOn;
  final VoidCallback? onToggleLiveDanmaku;
  final bool liveDanmakuFlyOn;
  final VoidCallback? onToggleLiveDanmakuFly;
  final int liveShieldCount;
  final VoidCallback? onOpenLiveShieldWords;
  final bool audioOnly;
  final VoidCallback? onToggleAudioOnly;
  final bool backgroundAudioOnly;
  final VoidCallback? onToggleBackgroundAudioOnly;
  final bool backgroundPlay;
  final VoidCallback? onToggleBackgroundPlay;
  final bool autoPip;
  final VoidCallback? onToggleAutoPip;
  final bool locked;

  @override
  State<PlayerSettingsPanel> createState() => _PlayerSettingsPanelState();
}

class _PlayerSettingsPanelState extends State<PlayerSettingsPanel> {
  _PanelPage _page = _PanelPage.main;

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final pad = MediaQuery.of(context).viewInsets.bottom;
    final baseWidth = (w * (w < 700 ? 0.62 : 0.42)).clamp(280.0, 420.0);
    final subWidth = (w * (w < 700 ? 0.72 : 0.46)).clamp(320.0, 460.0);
    final panelWidth = _page == _PanelPage.main ? baseWidth : subWidth;
    final accent = AppThemeColor.primary;
    final playbackRows = <Widget>[
      if (widget.isLive && widget.onOpenLiveChannels != null)
        _row(
          icon: Icons.live_tv_rounded,
          label: '换台',
          value: '切换 B站 / 抖音直播间',
          onTap: widget.onOpenLiveChannels!,
        )
      else if (!widget.isLive && widget.episodesBuilder != null)
        _row(
          icon: Icons.playlist_play_rounded,
          label: '选集',
          value: widget.episodesSummary,
          onTap: () => setState(() => _page = _PanelPage.episodes),
        ),
      if (!widget.isLive)
        _row(
          icon: Icons.speed_rounded,
          label: '倍速',
          value: widget.rateLabel,
          highlight: widget.rateLabel != '1x' && widget.rateLabel != '1.0x',
          onTap: widget.onRate,
        ),
      if (widget.onSkipSettings != null)
        _row(
          icon: Icons.fast_forward_rounded,
          label: '跳过片头片尾',
          value: widget.skipLabel,
          highlight: widget.skipLabel != '关闭',
          onTap: widget.onSkipSettings!,
        ),
      if (widget.onSleepTimer != null)
        _row(
          icon: Icons.bedtime_outlined,
          label: '定时关闭',
          value: widget.sleepTimerLabel,
          highlight: widget.sleepTimerLabel != '关闭',
          onTap: widget.onSleepTimer!,
        ),
      if (widget.onAbLoop != null)
        _row(
          icon: Icons.repeat_rounded,
          label: 'A-B 区间循环',
          value: widget.abLoopLabel,
          highlight: widget.abLoopLabel != '关闭',
          onTap: widget.onAbLoop!,
        ),
      if (widget.onForceSync != null)
        _row(
          icon: Icons.sync_rounded,
          label: '强制同步全员进度',
          value: '对齐双方进度',
          onTap: widget.onForceSync!,
        ),
      if (widget.onUndoPlayback != null && widget.undoPlaybackLabel != null)
        _row(
          icon: Icons.undo_rounded,
          label: '撤回上次操作',
          value: widget.undoPlaybackLabel!,
          highlight: true,
          onTap: widget.onUndoPlayback!,
        ),
    ];

    final danmakuRows = <Widget>[
      _switchRow(
        icon: Icons.subtitles_outlined,
        label: '弹幕开关',
        value: widget.danmakuOn,
        onToggle: widget.onDanmakuToggle,
      ),
      if (widget.isLive && widget.onToggleLiveDanmaku != null)
        _switchRow(
          icon: Icons.forum_outlined,
          label: '直播间弹幕',
          value: widget.liveDanmakuOn,
          onToggle: widget.onToggleLiveDanmaku!,
        ),
      if (widget.isLive &&
          widget.liveDanmakuOn &&
          widget.onToggleLiveDanmakuFly != null)
        _switchRow(
          icon: Icons.air_rounded,
          label: '直播弹幕飘屏',
          value: widget.liveDanmakuFlyOn,
          onToggle: widget.onToggleLiveDanmakuFly!,
        ),
      if (widget.isLive && widget.onOpenLiveShieldWords != null)
        _row(
          icon: Icons.block_rounded,
          label: '直播屏蔽词',
          value: '${widget.liveShieldCount} 条',
          onTap: widget.onOpenLiveShieldWords!,
        ),
      _row(
        icon: Icons.tune_rounded,
        label: '弹幕设置',
        value: '透明度 / 字号 / 速度',
        onTap: () => setState(() => _page = _PanelPage.danmakuSettings),
      ),
      if (!widget.isLive && widget.onToggleReplayArchive != null)
        _switchRow(
          icon: Icons.history_rounded,
          label: '二刷回放归档弹幕',
          value: widget.replayArchivedDanmaku,
          onToggle: widget.onToggleReplayArchive!,
        ),
    ];

    final soundSubRows = <Widget>[
      _row(
        icon: Icons.audiotrack_rounded,
        label: '音轨',
        value: widget.audioTracks.isEmpty
            ? '切换配音'
            : '${widget.audioTracks.length} 条可选',
        onTap: widget.audioTracks.isNotEmpty && widget.onSelectAudioTrack != null
            ? () => setState(() => _page = _PanelPage.audioTracks)
            : widget.onTrack,
      ),
      _row(
        icon: Icons.closed_caption_outlined,
        label: '字幕',
        value: '选轨 / 本地 / 网址',
        onTap: widget.onSubtitle,
      ),
      if (widget.onApplyOnlineSubtitle != null)
        _row(
          icon: Icons.travel_explore_rounded,
          label: '在线搜字幕',
          value: '下载缓存即用',
          onTap: () => setState(() => _page = _PanelPage.onlineSubtitle),
        ),
      if (widget.onSubtitleSettings != null || widget.onSyncOffsets != null)
        _row(
          icon: Icons.text_fields_rounded,
          label: '字幕样式与设置',
          value: widget.subtitleSettingsLabel,
          onTap: () => setState(() => _page = _PanelPage.subtitleSettings),
        ),
      if (widget.onSyncOffset != null || widget.onSyncOffsets != null)
        _row(
          icon: Icons.av_timer_rounded,
          label: '字幕与音频微调',
          value: widget.syncOffsetLabel,
          highlight: widget.syncOffsetLabel != '默认',
          onTap: () => setState(() => _page = _PanelPage.syncOffset),
        ),
    ];

    final toolRows = <Widget>[
      if (widget.onToggleAudioOnly != null)
        _switchRow(
          icon: Icons.headphones_rounded,
          label: '仅听声音',
          value: widget.audioOnly,
          onToggle: widget.onToggleAudioOnly!,
        ),
      if (widget.onToggleBackgroundAudioOnly != null)
        _switchRow(
          icon: Icons.hearing_rounded,
          label: '听视频后台音频',
          value: widget.backgroundAudioOnly,
          onToggle: widget.onToggleBackgroundAudioOnly!,
        ),
      if (widget.onToggleBackgroundPlay != null)
        _switchRow(
          icon: Icons.play_circle_outline_rounded,
          label: '后台继续播放',
          value: widget.backgroundPlay,
          onToggle: widget.onToggleBackgroundPlay!,
        ),
      if (widget.onToggleAutoPip != null)
        _switchRow(
          icon: Icons.picture_in_picture_alt_rounded,
          label: '退出前台自动小窗',
          value: widget.autoPip,
          onToggle: widget.onToggleAutoPip!,
        ),
      if (widget.onToggleLights != null)
        _switchRow(
          icon: Icons.nights_stay_outlined,
          label: '影院关灯模式',
          value: widget.lightsOff,
          onToggle: widget.onToggleLights!,
        ),
      if (widget.onPiP != null)
        _row(
          icon: Icons.picture_in_picture_alt_rounded,
          label: '画中画小窗',
          value: '悬浮播放',
          onTap: widget.onPiP!,
        ),
      _row(
        icon: Icons.info_outline_rounded,
        label: '画面信息',
        value: '分辨率 / 码率 / 缓冲',
        onTap: widget.onInfo,
      ),
      _row(
        icon: Icons.photo_camera_outlined,
        label: '截图',
        value: '保存当前画面',
        onTap: widget.onScreenshot,
      ),
    ];

    Widget currentBody;
    switch (_page) {
      case _PanelPage.main:
        currentBody = Column(
          key: const ValueKey('panel_main'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _header(context, accent),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 24),
                children: [
                  _section('画面尺寸'),
                  _groupCard([_scaleGrid(context, accent)]),
                  const SizedBox(height: 14),
                  _section('播放控制'),
                  _groupCard(playbackRows),
                  const SizedBox(height: 14),
                  _section('弹幕'),
                  _groupCard(danmakuRows),
                  const SizedBox(height: 14),
                  _section('声音与字幕'),
                  _groupCard(soundSubRows),
                  const SizedBox(height: 14),
                  _section('影院与工具'),
                  _groupCard(toolRows),
                ],
              ),
            ),
          ],
        );
      case _PanelPage.episodes:
        currentBody = Column(
          key: const ValueKey('panel_episodes'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            buildPlayerPanelHeader(
              title: '选集',
              subtitle: widget.episodesSummary,
              onBack: () => setState(() => _page = _PanelPage.main),
              actions: [
                AppGlassButton(
                  onTap: widget.onClose,
                  icon: Icons.close_rounded,
                  size: 34,
                  iconSize: 18,
                  preset: AppGlassPreset.tinted,
                  tintColor: const Color(0x24FFFFFF),
                  foregroundColor: Colors.white70,
                  tooltip: '关闭',
                ),
              ],
            ),
            Expanded(
              child: widget.episodesBuilder?.call(context) ??
                  const SizedBox.shrink(),
            ),
          ],
        );
      case _PanelPage.audioTracks:
        currentBody = Column(
          key: const ValueKey('panel_audio_tracks'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            buildPlayerPanelHeader(
              title: '音轨',
              subtitle: '共 ${widget.audioTracks.length} 条可用音轨',
              onBack: () => setState(() => _page = _PanelPage.main),
              actions: [
                AppGlassButton(
                  onTap: widget.onClose,
                  icon: Icons.close_rounded,
                  size: 34,
                  iconSize: 18,
                  preset: AppGlassPreset.tinted,
                  tintColor: const Color(0x24FFFFFF),
                  foregroundColor: Colors.white70,
                  tooltip: '关闭',
                ),
              ],
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                itemCount: widget.audioTracks.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (_, i) {
                  final tr = widget.audioTracks[i];
                  final active = tr.id == widget.currentAudioTrackId;
                  return AppSquircleCard(
                    radius: P.rBlock,
                    color: active
                        ? accent.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.06),
                    border: BorderSide(
                      color: active
                          ? accent.withValues(alpha: 0.45)
                          : Colors.white.withValues(alpha: 0.09),
                      width: 0.67,
                    ),
                    onTap: () => widget.onSelectAudioTrack?.call(tr.id),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        Icon(Icons.audiotrack_rounded,
                            size: 18,
                            color: active ? accent : Colors.white70),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            tr.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t(13.5,
                                w: active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: active ? accent : Colors.white),
                          ),
                        ),
                        if (active)
                          Icon(Icons.check_rounded,
                              size: 18, color: accent),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      case _PanelPage.subtitleSettings:
        currentBody = SubtitleSettingsView(
          key: const ValueKey('panel_sub_settings'),
          initialDelay: widget.subDelay,
          onDelayChanged: (sec) => widget.onSyncOffsets?.call(sub: sec),
          onBack: () => setState(() => _page = _PanelPage.main),
          onClose: widget.onClose,
        );
      case _PanelPage.danmakuSettings:
        currentBody = DanmakuSettingsView(
          key: const ValueKey('panel_dm_settings'),
          onBack: () => setState(() => _page = _PanelPage.main),
          onClose: widget.onClose,
        );
      case _PanelPage.syncOffset:
        currentBody = SyncOffsetView(
          key: const ValueKey('panel_sync_offset'),
          subDelay: widget.subDelay,
          audioDelay: widget.audioDelay,
          onChanged: ({sub, audio}) =>
              widget.onSyncOffsets?.call(sub: sub, audio: audio),
          onBack: () => setState(() => _page = _PanelPage.main),
          onClose: widget.onClose,
        );
      case _PanelPage.onlineSubtitle:
        currentBody = OnlineSubtitleView(
          key: const ValueKey('panel_online_sub'),
          initialQuery: widget.currentTitle,
          fileHint: widget.subtitleFileHint,
          onBack: () => setState(() => _page = _PanelPage.main),
          onClose: widget.onClose,
          onPicked: (opt) async {
            await widget.onApplyOnlineSubtitle?.call(opt);
            if (mounted) setState(() => _page = _PanelPage.main);
          },
        );
    }

    final drawerShape = RoundedSuperellipseBorder(
      borderRadius: const BorderRadius.horizontal(
        left: Radius.circular(P.rSheet),
      ),
      side: BorderSide(
        color: Colors.white.withValues(alpha: 0.12),
        width: 0.67,
      ),
    );

    return prism.Theme(
      data: buildPrismTheme(dark: true),
      child: Stack(
        children: [
          // 遮罩：点一下关闭
          Positioned.fill(
            child: GestureDetector(
              onTap: widget.onClose,
              behavior: HitTestBehavior.opaque,
              child: Container(color: Colors.black54),
            ),
          ),
          AnimatedPositioned(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            top: 0,
            right: 0,
            bottom: pad,
            width: panelWidth,
            child: ClipPath(
              clipper: ShapeBorderClipper(shape: drawerShape),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: const Color(0xDC121216),
                    shape: drawerShape,
                  ),
                  child: SafeArea(
                    left: false,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOutCubic,
                      switchOutCurve: Curves.easeInCubic,
                      child: currentBody,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(BuildContext context, Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: ShapeDecoration(
              color: accent.withValues(alpha: 0.18),
              shape: P.squircle(11),
            ),
            child: Icon(Icons.tune_rounded, size: 17, color: accent),
          ),
          const SizedBox(width: 10),
          Text('播放设置',
              style: t(16, w: FontWeight.w800, color: Colors.white)),
          const Spacer(),
          AppGlassButton(
            onTap: widget.onClose,
            icon: Icons.close_rounded,
            size: 34,
            iconSize: 18,
            preset: AppGlassPreset.tinted,
            tintColor: const Color(0x24FFFFFF),
            foregroundColor: Colors.white70,
            tooltip: '关闭',
          ),
        ],
      ),
    );
  }

  Widget _section(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 7),
      child: Text(
        title,
        style: t(11.5,
            w: FontWeight.w700,
            color: Colors.white.withValues(alpha: 0.54),
            ls: 0.4),
      ),
    );
  }

  Widget _groupCard(List<Widget> children) {
    return AppSquircleCard(
      radius: P.rCard,
      color: Colors.white.withValues(alpha: 0.06),
      border: BorderSide(
        color: Colors.white.withValues(alpha: 0.09),
        width: 0.67,
      ),
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 0.67,
                thickness: 0.67,
                indent: 44,
                endIndent: 12,
                color: Colors.white.withValues(alpha: 0.08),
              ),
            children[i],
          ],
        ],
      ),
    );
  }

  /// 画面尺寸：五档超椭圆胶囊按钮 + 当前档说明
  Widget _scaleGrid(BuildContext context, Color accent) {
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in VideoScaleMode.values)
                GestureDetector(
                  onTap: () {
                    Log.i('player', 'scaleMode → ${m.name}(${m.label})');
                    widget.onScaleMode(m);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 13, vertical: 7),
                    decoration: ShapeDecoration(
                      color: widget.scaleMode == m
                          ? accent
                          : Colors.white.withValues(alpha: 0.08),
                      shape: P.squircle(
                        P.rCta,
                        side: BorderSide(
                          color: widget.scaleMode == m
                              ? accent
                              : Colors.white.withValues(alpha: 0.14),
                          width: 0.8,
                        ),
                      ),
                      shadows: widget.scaleMode == m
                          ? [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.36),
                                blurRadius: 10,
                                spreadRadius: 0,
                              ),
                            ]
                          : null,
                    ),
                    child: Text(
                      m.label,
                      style: t(12,
                          w: FontWeight.w700,
                          color: widget.scaleMode == m
                              ? Colors.white
                              : Colors.white70),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.scaleMode.hint,
            style: t(11,
                w: FontWeight.w500,
                color: Colors.white.withValues(alpha: 0.48)),
          ),
        ],
      ),
    );
  }

  Widget _row({
    required IconData icon,
    required String label,
    required String value,
    required VoidCallback onTap,
    bool highlight = false,
  }) {
    final accent = AppThemeColor.primary;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
        child: Row(
          children: [
            Icon(icon,
                size: 18,
                color: highlight ? accent : Colors.white70),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  style: t(13, w: FontWeight.w600, color: Colors.white)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: highlight
                    ? accent.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                value,
                style: t(11,
                    w: FontWeight.w600,
                    color: highlight ? accent : Colors.white60),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                size: 17, color: Colors.white.withValues(alpha: 0.35)),
          ],
        ),
      ),
    );
  }

  Widget _switchRow({
    required IconData icon,
    required String label,
    required bool value,
    required VoidCallback onToggle,
  }) {
    final accent = AppThemeColor.primary;
    return InkWell(
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
        child: Row(
          children: [
            Icon(icon, size: 18, color: value ? accent : Colors.white70),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  style: t(13, w: FontWeight.w600, color: Colors.white)),
            ),
            AppSwitch(
              value: value,
              onChanged: (_) => onToggle(),
              semanticLabel: label,
            ),
          ],
        ),
      ),
    );
  }
}
