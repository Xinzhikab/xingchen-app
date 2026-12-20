import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:prism_ui/theme_data.dart' as prism;

import '../../player/player_gesture_detector.dart';
import '../../player/player_interaction_surface.dart';
import '../../player/player_seek_button.dart';
import '../../player/video_scale_mode.dart';
import '../../theme.dart';
import '../../player/player_tuning.dart';
import '../../app_theme_color.dart';
import '../../widgets.dart';

/// 播放页（MD3 三层架构）
///
/// 按 Material Design 3 播放器规范：
///  · 第 1 层 背景层：视频渲染，铺满，只负责画面
///  · 第 2 层 控制面板层（三个槽位）：
///      TopControls    返回 / 标题 / 同步 / 聊天
///      CenterControls 快退 15s / 播放暂停 / 快进 15s
///      BottomControls ProgressSlider + 时间文本 + 全屏 + 功能开关
///  · 第 3 层 状态提示层：缓冲 / 错误 / 手势 HUD，不干扰播放
///
/// 视觉：影院黑 #0A0A0A、品牌粉 #E91E63、半透明黑控件底（32%）
class PlayerPage extends StatelessWidget {
  const PlayerPage({
    super.key,
    required this.controller,
    required this.aspectRatio,
    required this.initialized,
    required this.height,
    required this.playing,
    required this.buffering,
    this.roomPaused = false,
    required this.controlsVisible,
    this.lockedChipsVisible = true,
    required this.locked,
    required this.danmakuOn,
    required this.muted,
    required this.brightness,
    required this.positionText,
    required this.durationText,
    required this.rateLabel,
    required this.title,
    required this.subtitle,
    required this.progress,
    required this.maxProgress,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.onTap,
    required this.onDoubleTap,
    required this.onLongPressStart,
    required this.onLongPressEnd,
    required this.onPlayPause,
    required this.onSeekBackward,
    required this.onSeekForward,
    required this.onNext,
    required this.onToggleFullscreen,
    required this.onToggleLock,
    required this.onToggleMute,
    required this.onCycleRate,
    this.onQualityTap,
    this.qualityLabel = '原画',
    this.scaleMode = VideoScaleMode.contain,
    this.subtitleConfig = const SubtitleViewConfiguration(),
    this.settingsPanel,
    required this.onDanmakuToggle,
    required this.onDanmakuSettings,
    this.onDanmakuSend,
    this.danmakuComposer,
    required this.onBack,
    required this.onSync,
    this.onChangeDecoder,
    this.softwareDecoder = false,
    required this.onChat,
    required this.onPiP,
    required this.onSettings,
    required this.onSelect,
    required this.onTrack,
    required this.onSubtitle,
    this.onInfo,
    this.onScreenshot,
    this.onFlag,
    this.onJumpFlag,
    this.fullscreen = false,
    this.isLive = false,
    this.onRefreshLive,
    this.liveDanmakuOn = true,
    this.onToggleLiveDanmaku,
    this.audioOnly = false,
    this.onToggleAudioOnly,
    this.danmakuLayer,
    this.hudLayer,
    this.lockLayer,
    this.errorText,
    this.mediaInfo = '',
    this.statusBadges = const [],
    this.interactionOptions,
    this.playbackRate = 1,
    this.onSeekBy,
    this.onInteractionRate,
    this.onBrightnessDelta,
    this.onVolumeDelta,
    this.onZoom,
    this.videoZoom = 1,
    this.expand = false,
    this.onGestureSeekStart,
    this.onGestureSeekUpdate,
    this.onGestureSeekEnd,
    this.onTemporaryRateStart,
    this.onTemporaryRateEnd,
  });

  final VideoController? controller;
  final PlayerInteractionOptions? interactionOptions;
  final double playbackRate;
  final ValueChanged<double>? onSeekBy;
  final ValueChanged<double>? onInteractionRate;
  final ValueChanged<double>? onBrightnessDelta;
  final ValueChanged<double>? onVolumeDelta;
  final ValueChanged<double>? onZoom;
  final double videoZoom;
  final bool expand;
  final VoidCallback? onGestureSeekStart;
  final ValueChanged<double>? onGestureSeekUpdate;
  final ValueChanged<bool>? onGestureSeekEnd;
  final ValueChanged<double>? onTemporaryRateStart;
  final VoidCallback? onTemporaryRateEnd;
  final double aspectRatio;
  final bool initialized;
  final double height;

  final bool playing;
  final bool buffering;
  final bool roomPaused;
  final bool controlsVisible;

  /// 锁定状态下左侧「解锁」和右侧「截图」两个悬浮钮是否显示。
  /// 锁定时整套控件不出现，只有这两个钮留着；点画面可以收起/唤出它们。
  final bool lockedChipsVisible;
  final bool locked;
  final bool danmakuOn;
  final bool muted;
  final double brightness;

  final String positionText;
  final String durationText;
  final String rateLabel;
  final String title;
  final String subtitle;
  final String mediaInfo;
  final String? errorText;
  final List<String> statusBadges;

  final double progress;
  final double maxProgress;

  final VoidCallback onSeekStart;
  final void Function(double) onSeekUpdate;
  final void Function(double) onSeekEnd;

  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback onLongPressStart;
  final VoidCallback onLongPressEnd;

  final VoidCallback onPlayPause;
  final VoidCallback onSeekBackward;
  final VoidCallback onSeekForward;
  final VoidCallback onNext;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onToggleLock;
  final VoidCallback onToggleMute;
  final VoidCallback onCycleRate;
  /// 清晰度按钮：为 null 时不显示
  final VoidCallback? onQualityTap;
  /// 清晰度按钮文案（原画 / 1080p / 720p / 360p）
  final String qualityLabel;

  /// 画面尺寸模式
  final VideoScaleMode scaleMode;

  /// 外挂/内嵌字幕样式与位置配置
  final SubtitleViewConfiguration subtitleConfig;

  /// 右侧设置面板（由外部注入，非空时覆盖在画面之上）
  final Widget? settingsPanel;
  final VoidCallback onDanmakuToggle;
  final VoidCallback onDanmakuSettings;
  /// 全屏底部常驻弹幕输入：点击后由外部弹出输入面板
  final VoidCallback? onDanmakuSend;
  /// 全屏时贴底的弹幕输入条（由外部注入，含颜色选择）
  final Widget? danmakuComposer;
  final VoidCallback onBack;
  final VoidCallback onSync;
  final VoidCallback? onChangeDecoder;
  final bool softwareDecoder;
  final VoidCallback onChat;
  final VoidCallback onPiP;
  final VoidCallback onSettings;
  final VoidCallback onSelect;
  final VoidCallback onTrack;
  final VoidCallback onSubtitle;
  final VoidCallback? onInfo;
  final VoidCallback? onScreenshot;
  final VoidCallback? onFlag;
  final VoidCallback? onJumpFlag;
  final bool fullscreen;
  final bool isLive;
  final VoidCallback? onRefreshLive;
  final bool liveDanmakuOn;
  final VoidCallback? onToggleLiveDanmaku;
  final bool audioOnly;
  final VoidCallback? onToggleAudioOnly;

  final Widget? danmakuLayer;
  final Widget? hudLayer;
  final Widget? lockLayer;

  Color get _pink => AppThemeColor.primary;

  @override
  Widget build(BuildContext context) {
    final showUi = controlsVisible && !locked;
    final inner = prism.Theme(
      data: buildPrismTheme(dark: true),
      child: _buildStack(context, showUi),
    );
    if (fullscreen) {
      // 全屏时系统返回 = 退出全屏，而不是退出房间
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) onToggleFullscreen();
        },
        child: SizedBox.expand(child: inner),
      );
    }
    return expand ? SizedBox.expand(child: inner) : SizedBox(height: height, child: inner);
  }

  String _clockNowText() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  Widget _buildStack(BuildContext context, bool showUi) {
    final portraitFullscreen = usesPortraitFullscreenLayout(fullscreen, MediaQuery.sizeOf(context).width);
    final sideVisible = fullscreen &&
        settingsPanel == null &&
        (locked ? lockedChipsVisible : controlsVisible);
    final pad = MediaQuery.of(context).padding;
    final leftChip = (fullscreen ? pad.left : 0.0) + 12.0;
    final rightChip = (fullscreen ? pad.right : 0.0) + 12.0;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // ═══════ 第 1 层：背景层（视频）═══════
          _mediaLayer(),

          // 仅听声音遮罩层（关闭视频解码省电省流，保留触控手势与一键恢复画面）
          if (audioOnly)
            Positioned.fill(
              child: Container(
                color: const Color(0xFF0E0E13),
                alignment: Alignment.center,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: _pink.withValues(alpha: 0.16),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _pink.withValues(alpha: 0.55),
                        ),
                      ),
                      child: Icon(
                        Icons.headphones_rounded,
                        size: 30,
                        color: _pink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      '仅听声音中',
                      style: t(14, w: FontWeight.w700, color: Colors.white),
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(11.5, color: Colors.white60),
                      ),
                    ),
                    if (onToggleAudioOnly != null) ...[
                      const SizedBox(height: 12),
                      GestureDetector(
                        onTap: onToggleAudioOnly,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 7),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Text(
                            '恢复画面',
                            style:
                                t(12, w: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

          // 弹幕（属于画面内容，但在控件之下）
          if (danmakuLayer != null && danmakuOn) danmakuLayer!,

          // ═══════ 第 2 层：控制面板（平滑淡入淡出）═══════
          Positioned.fill(
            child: IgnorePointer(
              ignoring: !showUi,
              child: AnimatedOpacity(
                opacity: showUi ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (portraitFullscreen) _topControls() else _compactTopControls(),
                    if (portraitFullscreen && initialized && controller != null) _centerControls(),
                    if (portraitFullscreen) _bottomControls(context) else _compactBottomControls(),
                  ],
                ),
              ),
            ),
          ),
          if (locked && lockLayer != null) lockLayer!,

          // 右侧设置面板：盖住控件，独立关闭
          if (settingsPanel != null) settingsPanel!,

          // ═══════ 第 3 层：状态提示与侧边悬浮钮 ═══════
          // 全屏左侧锁屏钮：贴合横屏安全区避开挖孔摄像头
          if (fullscreen)
            Positioned(
              left: leftChip,
              top: 0,
              bottom: 0,
              width: 40,
              child: IgnorePointer(
                ignoring: !sideVisible,
                child: AnimatedOpacity(
                  opacity: sideVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _pBtn(
                      icon: locked ? Icons.lock_open_rounded : Icons.lock_outline_rounded,
                      onTap: onToggleLock,
                      tooltip: locked ? '解锁' : '锁屏',
                      foreground: locked ? _pink : Colors.white,
                      extent: 36,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          // 全屏右侧截图钮：与左侧锁屏钮对称并避开右安全区（直播换台统一收拢在底栏右侧与右侧滑出抽屉，避免与右边缘手势冲突）
          if (fullscreen && onScreenshot != null)
            Positioned(
              right: rightChip,
              top: 0,
              bottom: 0,
              width: 40,
              child: IgnorePointer(
                ignoring: !sideVisible,
                child: AnimatedOpacity(
                  opacity: sideVisible ? 1.0 : 0.0,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: _pBtn(
                      icon: Icons.photo_camera_outlined,
                      onTap: onScreenshot!,
                      tooltip: '截图',
                      extent: 36,
                      size: 18,
                    ),
                  ),
                ),
              ),
            ),
          if (roomPaused && !playing && !locked && !audioOnly &&
              !(portraitFullscreen && showUi && initialized && controller != null) &&
              (errorText?.isEmpty ?? true))
            Center(
              child: IconButton.filled(
                tooltip: '播放房间视频',
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
                icon: const Icon(Icons.play_arrow_rounded, size: 38, color: Colors.white),
                onPressed: onPlayPause,
              ),
            ),
          // 缓冲提示胶囊：仅在控制栏隐藏时居中显示，控制栏显示时改为中心按钮光环+底栏提示，互不遮挡
          if (buffering && !locked && !showUi && (errorText?.isEmpty ?? true))
            IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xB3121216),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                        color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.3,
                          color: _pink,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Text(
                        '缓冲中…',
                        style: t(12, w: FontWeight.w600, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          // 错误提示
          if (errorText != null && errorText!.isNotEmpty)
            Positioned(
              left: 16,
              right: 16,
              top: 0,
              bottom: 0,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1C1B1F).withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: const Color(0xFFF2B8B5).withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 18, color: Color(0xFFF2B8B5)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          errorText!,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: t(12,
                              w: FontWeight.w500,
                              color: const Color(0xFFF2B8B5)),
                        ),
                      ),
                      if (!locked)
                        TextButton(
                          onPressed: onSync,
                          style: TextButton.styleFrom(foregroundColor: Colors.white),
                          child: const Text('重试'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          // 手势 HUD（音量/亮度/快进）
          if (hudLayer != null && !locked) hudLayer!,
        ],
      ),
    );
  }

  // ══════════════════════════════════════════
  //  第 1 层：视频
  // ══════════════════════════════════════════
  Widget _mediaLayer() {
    if (!initialized || controller == null) {
      if (roomPaused || errorText?.isNotEmpty == true) return const SizedBox.shrink();
      return Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0x99121216),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.3,
                  color: _pink,
                ),
              ),
              const SizedBox(width: 10),
              Text('加载视频…',
                  style: t(12.5, w: FontWeight.w600, color: Colors.white70)),
            ],
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: interactionOptions == null ? onTap : null,
      onDoubleTap: locked || interactionOptions != null ? null : onDoubleTap,
      onLongPressStart: locked || interactionOptions != null ? null : (_) => onLongPressStart(),
      onLongPressEnd: locked || interactionOptions != null ? null : (_) => onLongPressEnd(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: ClipRect(child: Transform.scale(
              scale: videoZoom,
              child: Video(
              controller: controller!,
              controls: NoVideoControls,
              // 后台播放/听视频的生命周期由 RoomScreen.didChangeAppLifecycleState 统一接管，
              // 必须关闭 media_kit_video 默认的后台自动暂停，否则直播/点播开启听视频回桌面会被强行 pause。
              pauseUponEnteringBackgroundMode: false,
              fit: scaleMode.boxFit,
              aspectRatio: scaleMode.forcedAspectRatio ??
                  (aspectRatio > 0 ? aspectRatio : 16 / 9),
              fill: Colors.black,
              subtitleViewConfiguration: subtitleConfig,
              ),
            )),
          ),
          if (brightness < 1)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: 1 - brightness),
                ),
              ),
            ),
          if (!locked)
            Positioned.fill(
              child: interactionOptions != null
                  ? PlayerInteractionSurface(
                      options: interactionOptions!,
                      playbackRate: playbackRate,
                      zoom: videoZoom,
                      temporaryRateEnabled: onInteractionRate != null ||
                          (onTemporaryRateStart != null && onTemporaryRateEnd != null),
                      onHoldStart: onTemporaryRateStart,
                      onHoldEnd: onTemporaryRateEnd,
                      portrait: !fullscreen,
                      isLive: isLive,
                      onTap: onTap,
                      onSeekStart: onGestureSeekStart ?? onSeekStart,
                      onSeekUpdate: onGestureSeekUpdate ?? onSeekUpdate,
                      onSeekEnd: onGestureSeekEnd ?? (cancelled) {
                        if (!cancelled) onSeekEnd(progress);
                      },
                      onSeekBy: (seconds) => onSeekBy?.call(seconds),
                      onRate: (rate) => onInteractionRate?.call(rate),
                      onBrightness: (delta) => onBrightnessDelta?.call(delta),
                      onVolume: (delta) => onVolumeDelta?.call(delta),
                      onFullscreen: onToggleFullscreen,
                      onZoom: (scale) => onZoom?.call(scale),
                      child: const SizedBox.expand(),
                    )
                  : PlayerGestureDetector(
                onSeekStart: onSeekStart,
                onSeekUpdate: (delta, cancelPending) {
                  if (!cancelPending) onSeekUpdate(delta);
                },
                onSeekEnd: (_) => onSeekEnd(progress),
                onVerticalDragEnd: (_) {},
                onVerticalDragCancel: () {},
              ),
            ),
        ],
      ),
    );
  }

  // ══════════════════════════════════════════
  //  第 2 层 TopControls
  // ══════════════════════════════════════════
  Widget _compactTopControls() => Positioned(
    left: 4, right: 4, top: 0,
    child: SafeArea(top: fullscreen, bottom: false, child: Row(children: [
      IconButton(tooltip: '返回', onPressed: onBack,
          icon: const Icon(Icons.chevron_left, color: Colors.white)),
      Expanded(child: Text(title, textAlign: TextAlign.center, maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700))),
      PopupMenuButton<String>(
        tooltip: '播放工具',
        icon: const Icon(Icons.more_horiz, color: Colors.white),
        onSelected: (value) {
          switch (value) {
            case 'settings': onSettings();
            case 'rate': onCycleRate();
            case 'audio': onToggleAudioOnly?.call();
            case 'pip': onPiP();
            case 'subtitle': onSubtitle();
            case 'track': onTrack();
            case 'danmaku': onDanmakuToggle();
            case 'next': onNext();
            case 'mute': onToggleMute();
            case 'sync': onSync();
            case 'decoder': onChangeDecoder?.call();
            case 'select': onSelect();
            case 'backward': onSeekBackward();
            case 'forward': onSeekForward();
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'settings', child: Text('播放设置')),
          if (onChangeDecoder != null)
            PopupMenuItem(value: 'decoder',
              child: Text(softwareDecoder ? '恢复硬解' : '黑屏时切换软解')),
          PopupMenuItem(value: 'rate', child: Text('倍速 $rateLabel')),
          const PopupMenuItem(value: 'audio', child: Text('仅听声音 / 恢复画面')),
          const PopupMenuItem(value: 'pip', child: Text('画中画')),
          const PopupMenuItem(value: 'subtitle', child: Text('字幕')),
          const PopupMenuItem(value: 'track', child: Text('音轨')),
          const PopupMenuItem(value: 'danmaku', child: Text('弹幕开关')),
          PopupMenuItem(value: 'mute', child: Text(muted ? '开启声音' : '静音')),
          const PopupMenuItem(value: 'sync', child: Text('同步播放')),
          const PopupMenuItem(value: 'select', child: Text('选集 / 换片')),
          if (!isLive && initialized && controller != null) ...[
            const PopupMenuItem(value: 'backward', child: Text('快退')),
            const PopupMenuItem(value: 'forward', child: Text('快进')),
          ],
          if (!isLive) const PopupMenuItem(value: 'next', child: Text('下一集')),
        ],
      ),
    ])),
  );

  Widget _compactBottomControls() => Positioned(
    left: 4, right: 4, bottom: 0,
    child: Container(
      decoration: const BoxDecoration(gradient: LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Colors.transparent, Color(0xDD000000)])),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        if (fullscreen && onDanmakuSend != null)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 48, vertical: 2),
            child: AppGlassPill(onTap: onDanmakuSend,
              preset: AppGlassPreset.tinted, tintColor: const Color(0xFF171925),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: const SizedBox(width: double.infinity,
                child: Text('发条弹幕一起聊…', style: TextStyle(color: Color(0xFFB1B4CA), fontSize: 12))))),
      Row(children: [
        IconButton(tooltip: playing ? '暂停' : '播放', onPressed: onPlayPause,
          icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 23)),
        Text(isLive ? 'LIVE' : positionText, style: const TextStyle(color: Colors.white, fontSize: 11)),
        Expanded(child: isLive ? const SizedBox() : SliderTheme(
          data: const SliderThemeData(trackHeight: 2, thumbShape: RoundSliderThumbShape(enabledThumbRadius: 4),
              activeTrackColor: Color(0xFFBECBF4), inactiveTrackColor: Colors.white24, thumbColor: Colors.white),
          child: Slider(value: maxProgress <= 0 ? 0 : progress.clamp(0, maxProgress),
            max: maxProgress <= 0 ? 1 : maxProgress,
            onChangeStart: (_) => onSeekStart(), onChanged: onSeekUpdate, onChangeEnd: onSeekEnd))),
        if (!isLive) Text(durationText, style: const TextStyle(color: Colors.white, fontSize: 11)),
        if (isLive && onRefreshLive != null) IconButton(tooltip: '重连最新流', onPressed: onRefreshLive,
            icon: const Icon(Icons.refresh, color: Colors.white, size: 20)),
        IconButton(tooltip: '全屏', onPressed: onToggleFullscreen,
            icon: const Icon(Icons.fullscreen, color: Colors.white, size: 22)),
      ]),
      ]),
    ),
  );

  Widget _topControls() {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xE0000000), Color(0x66000000), Color(0x00000000)],
            stops: [0.0, 0.52, 1.0],
          ),
        ),
        child: SafeArea(
          left: fullscreen,
          right: fullscreen,
          top: fullscreen,
          bottom: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              fullscreen ? 10 : 6,
              fullscreen ? 8 : 6,
              fullscreen ? 12 : 8,
              24,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _pBtn(
                  icon: Icons.arrow_back_ios_new_rounded,
                  onTap: onBack,
                  tooltip: '返回',
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(
                            fullscreen
                                ? PlayerTuning.I.titleSize
                                : (PlayerTuning.I.titleSize - 1.5),
                            w: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t(PlayerTuning.I.subtitleSize,
                              w: FontWeight.w500, color: Colors.white60),
                        ),
                        if (fullscreen && statusBadges.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            children: [
                              for (final b in statusBadges)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0x66000000),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: _pink.withValues(alpha: 0.5)),
                                  ),
                                  child: Text(
                                    b,
                                    style: t(10,
                                        w: FontWeight.w700,
                                        color: Colors.white),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (fullscreen) ...[
                  const SizedBox(width: 8),
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: AppGlassPill(
                      preset: AppGlassPreset.tinted,
                      tintColor: const Color(0xFF121216),
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                      child: Text(
                        _clockNowText(),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.85),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  if (onFlag != null) ...[
                    const SizedBox(width: 2),
                    _pBtn(
                      icon: Icons.flag_outlined,
                      onTap: onFlag!,
                      tooltip: '打标',
                      size: 18,
                    ),
                  ],
                  if (onJumpFlag != null)
                    _pBtn(
                      icon: Icons.bookmark_outline,
                      onTap: onJumpFlag!,
                      tooltip: '标记列表',
                      size: 18,
                    ),
                ],
                const SizedBox(width: 2),
                if (onToggleAudioOnly != null)
                  _pBtn(
                    icon: audioOnly
                        ? Icons.headphones_rounded
                        : Icons.headphones_outlined,
                    onTap: onToggleAudioOnly!,
                    tooltip: audioOnly ? '恢复画面' : '仅听声音',
                    size: 19,
                  ),
                _pBtn(
                  icon: Icons.picture_in_picture_alt_rounded,
                  onTap: onPiP,
                  tooltip: '画中画',
                  size: 19,
                ),
                if (fullscreen)
                  _pBtn(
                    icon: Icons.tune_rounded,
                    onTap: onSettings,
                    tooltip: '播放设置',
                    size: 19,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ══════════════════════════════════════════
  //  第 2 层 CenterControls（响应式比例：快退 / 播放 / 快进）
  // ══════════════════════════════════════════
  Widget _centerControls() {
    final playSize = fullscreen
        ? (PlayerTuning.I.centerPlaySize + 6).clamp(52.0, 58.0)
        : PlayerTuning.I.centerPlaySize.clamp(44.0, 50.0);
    final seekSize = fullscreen ? 44.0 : 38.0;
    final gap = fullscreen ? 40.0 : 28.0;
    return Center(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!isLive) ...[
            PlayerSeekButton(
              icon: Icons.fast_rewind_rounded,
              label: '${interactionOptions?.doubleTapSeconds.toStringAsFixed(0) ?? "15"}s',
              size: seekSize,
              onTap: onSeekBackward,
              tooltip: '快退 ${interactionOptions?.doubleTapSeconds.toStringAsFixed(0) ?? "15"} 秒',
            ),
            SizedBox(width: gap),
          ],
          GestureDetector(
            onTap: onPlayPause,
            behavior: HitTestBehavior.opaque,
            child: SizedBox(
              width: playSize + 16,
              height: playSize + 16,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (buffering)
                    SizedBox(
                      width: playSize + 10,
                      height: playSize + 10,
                      child: const CircularProgressIndicator(
                        strokeWidth: 2.6,
                        color: Colors.white,
                      ),
                    ),
                  Container(
                    width: playSize,
                    height: playSize,
                    decoration: BoxDecoration(
                      color: _pink,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                          width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: _pink.withValues(alpha: 0.42),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 150),
                      child: Icon(
                        playing
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey(playing),
                        size: fullscreen ? 34 : PlayerTuning.I.centerPlayIcon,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (!isLive) ...[
            SizedBox(width: gap),
            PlayerSeekButton(
              icon: Icons.fast_forward_rounded,
              label: '${interactionOptions?.doubleTapSeconds.toStringAsFixed(0) ?? "15"}s',
              size: seekSize,
              onTap: onSeekForward,
              tooltip: '快进 ${interactionOptions?.doubleTapSeconds.toStringAsFixed(0) ?? "15"} 秒',
            ),
          ],
        ],
      ),
    );
  }

  /// 判断当前全屏是否处于窄屏竖屏全屏（如红果 9:16 短剧全屏）：
  /// 窄屏下把弹幕输入条拆为独立紧凑行，避免被右侧胶囊挤到 0 宽度或发生水平溢出。
  @visibleForTesting
  static bool usesPortraitFullscreenLayout(bool fullscreen, double width) =>
      fullscreen && width < 540;

  // ══════════════════════════════════════════
  //  第 2 层 BottomControls（双行：两侧时间+进度条 / 精简操作栏）
  // ══════════════════════════════════════════
  Widget _bottomControls(BuildContext context) {
    final screenW = MediaQuery.of(context).size.width;
    final portraitFullscreen = usesPortraitFullscreenLayout(fullscreen, screenW);
    final showTrackPill = fullscreen && screenW >= 760;
    final isRateCustom = rateLabel != '1x' && rateLabel != '1.0x';
    final timeFont = fullscreen ? 12.5 : 11.5;

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), Color(0x70000000), Color(0xEB000000)],
            stops: [0.0, 0.45, 1.0],
          ),
        ),
        child: SafeArea(
          left: fullscreen,
          right: fullscreen,
          top: false,
          bottom: fullscreen,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              fullscreen ? 16 : 12,
              PlayerTuning.I.bottomPadTop,
              fullscreen ? 16 : 12,
              fullscreen ? 10 : 8,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (mediaInfo.isNotEmpty || buffering)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(2, 0, 2, 4),
                    child: Row(
                      children: [
                        if (mediaInfo.isNotEmpty)
                          Expanded(
                            child: Text(
                              mediaInfo,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.62),
                                fontSize: PlayerTuning.I.timeSize * 0.80,
                                fontWeight: FontWeight.w500,
                                fontFeatures: const [
                                  FontFeature.tabularFigures()
                                ],
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        if (buffering) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: const Color(0x66000000),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: _pink,
                                  ),
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  '缓冲中…',
                                  style: t(9.5,
                                      w: FontWeight.w600,
                                      color: Colors.white70),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                // 第 1 行：点播显示进度条，直播显示实时 LIVE 状态条 + 重连
                if (isLive)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: _pink.withValues(alpha: 0.22),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                                color: _pink.withValues(alpha: 0.55)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: _pink,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'LIVE · 实时直播中',
                                style: t(10.5,
                                    w: FontWeight.w700, color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        if (onRefreshLive != null)
                          _textPill('重连最新流', onTap: onRefreshLive!),
                      ],
                    ),
                  )
                else
                  SizedBox(
                    height: 26,
                    child: Row(
                      children: [
                        Text(
                          positionText,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: timeFont,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Expanded(
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              activeTrackColor: _pink,
                              inactiveTrackColor: Colors.white24,
                              trackShape: const RoundedRectSliderTrackShape(),
                              thumbColor: Colors.white,
                              overlayColor: _pink.withValues(alpha: 0.24),
                              trackHeight: 4.0,
                              thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6.5),
                              overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 15.0),
                            ),
                            child: Slider(
                              value: maxProgress <= 0
                                  ? 0
                                  : progress.clamp(0, maxProgress),
                              max: maxProgress <= 0 ? 1 : maxProgress,
                              onChangeStart: (_) => onSeekStart(),
                              onChanged: onSeekUpdate,
                              onChangeEnd: onSeekEnd,
                            ),
                          ),
                        ),
                        Text(
                          durationText,
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: timeFont,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                if (portraitFullscreen) ...[
                  // 竖屏全屏（红果短剧等 9:16 全屏）独立弹幕输入行：
                  // 避免与选集/倍速/字幕胶囊挤在同一行导致输入条被压缩为 0 宽。
                  if (onDanmakuSend != null) ...[
                    SizedBox(
                      height: 36,
                      child: Row(
                        children: [
                          GestureDetector(
                            onLongPress: onDanmakuSettings,
                            child: _miniBtn(
                              icon: danmakuOn
                                  ? Icons.subtitles_rounded
                                  : Icons.subtitles_off_rounded,
                              onTap: onDanmakuToggle,
                              tooltip: danmakuOn ? '关闭弹幕' : '开启弹幕',
                              active: danmakuOn,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: _danmakuInputBar()),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        _miniBtn(
                          icon: playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          onTap: onPlayPause,
                          tooltip: playing ? '暂停' : '播放',
                        ),
                        if (!isLive) ...[
                          const SizedBox(width: 4),
                          _miniBtn(
                            icon: Icons.skip_next_rounded,
                            onTap: onNext,
                            tooltip: '下一集',
                          ),
                        ],
                        if (onDanmakuSend == null) ...[
                          const SizedBox(width: 4),
                          GestureDetector(
                            onLongPress: onDanmakuSettings,
                            child: _miniBtn(
                              icon: danmakuOn
                                  ? Icons.subtitles_rounded
                                  : Icons.subtitles_off_rounded,
                              onTap: onDanmakuToggle,
                              tooltip: danmakuOn ? '关闭弹幕' : '开启弹幕',
                              active: danmakuOn,
                            ),
                          ),
                        ],
                        const Spacer(),
                        if (isLive) ...[
                          if (onToggleLiveDanmaku != null) ...[
                            _textPill(
                              screenW < 360 ? '弹幕' : '直播弹幕',
                              active: liveDanmakuOn,
                              compact: true,
                              onTap: onToggleLiveDanmaku!,
                            ),
                            const SizedBox(width: 5),
                          ],
                          _textPill('换台', compact: true, onTap: onSelect),
                          const SizedBox(width: 5),
                          if (onQualityTap != null) ...[
                            _textPill(
                              qualityLabel,
                              active: qualityLabel != '画质',
                              compact: true,
                              onTap: onQualityTap!,
                            ),
                            const SizedBox(width: 5),
                          ],
                        ] else ...[
                          _textPill('选集', compact: true, onTap: onSelect),
                          const SizedBox(width: 5),
                          _textPill(
                            rateLabel,
                            active: isRateCustom,
                            compact: true,
                            onTap: onCycleRate,
                          ),
                          if (screenW >= 340) ...[
                            const SizedBox(width: 5),
                            _textPill('字幕', compact: true, onTap: onSubtitle),
                          ],
                          const SizedBox(width: 5),
                        ],
                        _miniBtn(
                          icon: muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          onTap: onToggleMute,
                          tooltip: muted ? '取消静音' : '静音',
                        ),
                        const SizedBox(width: 4),
                        _miniBtn(
                          icon: Icons.fullscreen_exit_rounded,
                          onTap: onToggleFullscreen,
                          tooltip: '退出全屏',
                        ),
                      ],
                    ),
                  ),
                ] else
                  // 第 2 行：左侧播放控制 + 中间弹幕输入/留白 + 右侧可读胶囊与全屏钮
                  SizedBox(
                    height: 38,
                    child: Row(
                      children: [
                        _miniBtn(
                          icon: playing
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          onTap: onPlayPause,
                          tooltip: playing ? '暂停' : '播放',
                        ),
                        if (!isLive) ...[
                          const SizedBox(width: 4),
                          _miniBtn(
                            icon: Icons.skip_next_rounded,
                            onTap: onNext,
                            tooltip: '下一集',
                          ),
                        ],
                        const SizedBox(width: 4),
                        GestureDetector(
                          onLongPress: onDanmakuSettings,
                          child: _miniBtn(
                            icon: danmakuOn
                                ? Icons.subtitles_rounded
                                : Icons.subtitles_off_rounded,
                            onTap: onDanmakuToggle,
                            tooltip: danmakuOn ? '关闭弹幕' : '开启弹幕',
                            active: danmakuOn,
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (fullscreen && onDanmakuSend != null)
                          Expanded(child: _danmakuInputBar())
                        else ...[
                          if (onDanmakuSend != null)
                            _miniBtn(
                              icon: Icons.add_comment_outlined,
                              onTap: onDanmakuSend!,
                              tooltip: '发弹幕 / 表情包',
                            ),
                          const Spacer(),
                        ],
                        const SizedBox(width: 8),
                        if (isLive) ...[
                          if (fullscreen) ...[
                            if (onToggleLiveDanmaku != null) ...[
                              _textPill('直播弹幕',
                                  active: liveDanmakuOn,
                                  onTap: onToggleLiveDanmaku!),
                              const SizedBox(width: 6),
                            ],
                            _textPill('换台', onTap: onSelect),
                            const SizedBox(width: 6),
                          ],
                          if (onQualityTap != null) ...[
                            _textPill(qualityLabel,
                                active: qualityLabel != '画质',
                                onTap: onQualityTap!),
                            const SizedBox(width: 6),
                          ],
                          if (!fullscreen && onRefreshLive != null) ...[
                            _textPill('刷新', onTap: onRefreshLive!),
                            const SizedBox(width: 4),
                          ],
                        ] else if (fullscreen) ...[
                          _textPill('选集', onTap: onSelect),
                          const SizedBox(width: 6),
                          _textPill(rateLabel,
                              active: isRateCustom, onTap: onCycleRate),
                          const SizedBox(width: 6),
                          _textPill('字幕', onTap: onSubtitle),
                          if (showTrackPill) ...[
                            const SizedBox(width: 6),
                            _textPill('音轨', onTap: onTrack),
                          ],
                          const SizedBox(width: 6),
                        ] else ...[
                          _textPill(rateLabel,
                              active: isRateCustom, onTap: onCycleRate),
                          const SizedBox(width: 4),
                        ],
                        _miniBtn(
                          icon: muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                          onTap: onToggleMute,
                          tooltip: muted ? '取消静音' : '静音',
                        ),
                        const SizedBox(width: 4),
                        _miniBtn(
                          icon: fullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          onTap: onToggleFullscreen,
                          tooltip: fullscreen ? '退出全屏' : '全屏',
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _textPill(
    String label, {
    required VoidCallback onTap,
    bool active = false,
    bool compact = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        height: 30,
        padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
        decoration: BoxDecoration(
          color: active ? _pink : const Color(0x52000000),
          borderRadius: BorderRadius.circular(999),
          border: active
              ? null
              : Border.all(color: Colors.white.withValues(alpha: 0.14)),
          boxShadow: active
              ? [BoxShadow(color: _pink.withValues(alpha: 0.35), blurRadius: 8)]
              : null,
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: Colors.white,
            fontSize: 12,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  /// 全屏控件行内的弹幕输入条：点一下弹出发送面板（含颜色选择）
  Widget _danmakuInputBar() {
    const h = 34.0;
    return GestureDetector(
      onTap: onDanmakuSend,
      behavior: HitTestBehavior.opaque,
      child: AppGlassSurface(
        preset: AppGlassPreset.tinted,
        tintColor: const Color(0xFF25252B),
        fallbackColor: const Color(0xFF25252B),
        radius: h / 2,
        child: SizedBox(
          height: h,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Icon(
                  Icons.edit_rounded,
                  size: 15,
                  color: Colors.white.withValues(alpha: 0.82),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    '发条弹幕一起聊…',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.72),
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 小按钮：视觉细腻边框，激活态带主题高亮与光晕
  Widget _miniBtn({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
    bool active = false,
  }) {
    final btn = GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 34,
        height: 36,
        child: Center(
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: active ? _pink : Color(PlayerTuning.I.btnBgArgb),
              shape: BoxShape.circle,
              border: active
                  ? null
                  : Border.all(
                      color: Colors.white.withValues(alpha: 0.12),
                      width: 0.7,
                    ),
              boxShadow: active
                  ? [
                      BoxShadow(
                        color: _pink.withValues(alpha: 0.35),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
            child: Icon(icon, size: 17, color: Colors.white),
          ),
        ),
      ),
    );
    return tooltip == null ? btn : Tooltip(message: tooltip, child: btn);
  }

  /// 播放器顶部按钮（磨砂圆形衬底 + 44dp 触控区）
  Widget _pBtn({
    required IconData icon,
    required VoidCallback onTap,
    String? tooltip,
    double size = 20,
    double extent = 44,
    Color foreground = Colors.white,
  }) {
    return AppGlassButton(
      icon: icon,
      onTap: onTap,
      tooltip: tooltip,
      size: extent,
      iconSize: size,
      radius: P.rField,
      preset: AppGlassPreset.tinted,
      tintColor: const Color(0xFF121216),
      foregroundColor: foreground,
    );
  }
}










