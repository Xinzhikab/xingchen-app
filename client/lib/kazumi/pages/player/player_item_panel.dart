import 'dart:async';
import 'dart:io';

import 'package:xingchen/kazumi/pages/player/subtitle/player_subtitle_sheet.dart';
import 'package:xingchen/kazumi/pages/player/player_audio_sheet.dart';
import 'package:flutter/gestures.dart';
import 'package:xingchen/ui/liquid_glass/player_glass.dart';
import 'package:xingchen/kazumi/pages/player/player_sheet.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/content_section.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:xingchen/kazumi/bean/widget/kazumi_menu.dart';
import 'package:xingchen/kazumi/bean/widget/player_glass_menu.dart';
import 'package:xingchen/kazumi/bean/widget/play_pause_icon.dart';
import 'package:xingchen/kazumi/pages/player/player_adjustment_hud.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_aspect_ratio.dart';
import 'package:xingchen/kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:xingchen/kazumi/pages/player/player_panel_hold.dart';
import 'package:xingchen/kazumi/services/player/pip_utils.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:flutter/services.dart';
import 'package:xingchen/kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_settings_sheet.dart';
import 'package:xingchen/kazumi/utils/constants.dart';
import 'package:xingchen/kazumi/utils/device.dart';
import 'package:xingchen/kazumi/services/player/timed_shutdown_service.dart';
import 'package:xingchen/kazumi/utils/format.dart';
import 'package:xingchen/kazumi/pages/player/player_transport_bar.dart';
import 'package:xingchen/kazumi/pages/player/player_screenshot_controls.dart';
import 'package:xingchen/kazumi/pages/player/player_progress_bar.dart';

class PlayerItemPanel extends StatefulWidget {
  const PlayerItemPanel({
    super.key,
    required this.playerController,
    required this.videoPageController,
    required this.fillsWindow,
    required this.onBackPressed,
    required this.setPlaybackSpeed,
    required this.showDanmakuSwitch,
    required this.handleFullscreen,
    required this.enterAndroidPictureInPicture,
    required this.handleScreenShot,
    required this.showScreenshotCandidates,
    required this.onNextEpisode,
    required this.handleProgressBarDragStart,
    required this.handleProgressBarDragEnd,
    required this.showSuperResolutionDialog,
    required this.panelVisibilityController,
    this.onToggleSidePanel,
    required this.keyboardFocus,
    required this.acquirePlayerPanelHold,
    required this.onMenuVisibilityChanged,
    required this.handleDanmaku,
    required this.skipOP,
    required this.showVideoInfo,
    required this.showSyncPlayPanel,
    required this.pauseForTimedShutdown,
    this.disableAnimations = false,
  });

  final PlayerController playerController;
  final VideoPageController videoPageController;
  final bool fillsWindow;
  final VoidCallback onBackPressed;
  final Future<void> Function(double) setPlaybackSpeed;
  final VoidCallback showDanmakuSwitch;
  final VoidCallback? onToggleSidePanel;
  final VoidCallback handleFullscreen;
  final Future<void> Function() enterAndroidPictureInPicture;
  final VoidCallback handleScreenShot;
  final VoidCallback showScreenshotCandidates;
  final VoidCallback handleProgressBarDragStart;
  final void Function(bool cancelled) handleProgressBarDragEnd;
  final VoidCallback showSuperResolutionDialog;
  final AnimationController panelVisibilityController;
  final FocusNode keyboardFocus;
  final PlayerPanelHold Function() acquirePlayerPanelHold;
  final ValueChanged<bool> onMenuVisibilityChanged;
  final VoidCallback handleDanmaku;
  final VoidCallback onNextEpisode;
  final VoidCallback skipOP;
  final VoidCallback showVideoInfo;
  final VoidCallback showSyncPlayPanel;
  final VoidCallback pauseForTimedShutdown;
  final bool disableAnimations;

  @override
  State<PlayerItemPanel> createState() => _PlayerItemPanelState();
}

class _PlayerItemPanelState extends State<PlayerItemPanel> {
  late final Animation<Offset> _topOffsetAnimation;
  late final Animation<Offset> _bottomOffsetAnimation;
  late final Animation<Offset> _rightOffsetAnimation;
  late final VideoPageController videoPageController =
      widget.videoPageController;
  late final PlayerController playerController;
  final TextEditingController textController = TextEditingController();
  final FocusNode textFieldFocus = FocusNode();
  int? _danmakuPauseTick;

  /// Whether this editor currently owns a pause. The sleep timer bumps
  /// [TimedShutdownService.expiryTicks] when it actually expires, which revokes
  /// the ownership even if the panel was rebuilt in between.
  bool get _pausedByDanmakuEdit =>
      _danmakuPauseTick == TimedShutdownService().expiryTicks.value;
  bool _holdResumeForDestinationSheet = false;

  String? _cachedDanmakuColorHex;
  late Widget _cachedDanmakuOnIcon;
  late final Widget _cachedDanmakuOffIcon;
  late final Widget _cachedDanmakuSettingsIcon;

  static const double _danmakuIconSize = 24.0;

  KazumiDialogHandle<void>? _subtitlePanel;
  KazumiDialogHandle<void>? _audioPanel;
  bool _showingSubtitles = false;
  bool _showingAudio = false;
  KazumiDialogHandle<void>? _danmakuSettingsPanel;
  KazumiDialogHandle<void>? _autoNextPanel;
  bool _showingAutoNext = false;
  KazumiDialogHandle<void>? _forwardPanel;
  bool _showingDanmakuSettings = false;

  @override
  void didUpdateWidget(covariant PlayerItemPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.onToggleSidePanel == null) !=
        (oldWidget.onToggleSidePanel == null)) {
      _subtitlePanel?.dismiss();
      _audioPanel?.dismiss();
      _autoNextPanel?.dismiss();
      _forwardPanel?.dismiss();
    }
    final panel = _danmakuSettingsPanel;
    if (panel != null && widget.onToggleSidePanel == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => panel.dismiss());
    }
  }

  @override
  void dispose() {
    final subtitlePanel = _subtitlePanel;
    if (subtitlePanel != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => subtitlePanel.dismiss(),
      );
    }
    _autoNextPanel?.dismiss();
    _audioPanel?.dismiss();
    _forwardPanel?.dismiss();
    final panel = _danmakuSettingsPanel;
    if (panel != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => panel.dismiss());
    }
    textFieldFocus.removeListener(_onDanmakuEditFocusChanged);
    textController.dispose();
    textFieldFocus.dispose();
    super.dispose();
  }

  bool _submitting = false;
  Future<void> _submitDanmakuText(String message) async {
    if (_submitting) return;
    if (message.trim().length > 100) {
      KazumiDialog.showToast(message: '弹幕内容过长');
      return;
    }
    _submitting = true;
    try {
      await _sendDanmakuText(message);
    } finally {
      _submitting = false;
    }
  }

  Future<void> _sendDanmakuText(String message) async {
    _holdResumeForDestinationSheet = true;
    textFieldFocus.unfocus();
    final text = message.trim();
    if (text.isEmpty) {
      KazumiDialog.showToast(message: '弹幕内容为空');
      _holdResumeForDestinationSheet = false;
      _onDanmakuEditFocusChanged();
      return;
    }
    if (text.length > 100) {
      KazumiDialog.showToast(message: '弹幕内容过长');
      _holdResumeForDestinationSheet = false;
      _onDanmakuEditFocusChanged();
      return;
    }
    widget.keyboardFocus.requestFocus();
    final send = playerController.roomSend;
    if (send == null) {
      KazumiDialog.showToast(message: '当前房间不支持聊天室发送');
      _holdResumeForDestinationSheet = false;
      _onDanmakuEditFocusChanged();
      return;
    }
    try {
      await send(text, chat: true);
      if (mounted && textController.text.trim() == text) textController.clear();
    } catch (_) {
      if (mounted) KazumiDialog.showToast(message: '聊天室发送失败，请重试');
    } finally {
      _holdResumeForDestinationSheet = false;
      _onDanmakuEditFocusChanged();
    }
  }

  // A SyncPlay room is left alone: a local pause there is either broadcast to
  // everyone or undone by the next server state message.
  void _onDanmakuEditFocusChanged() {
    if (playerController.roomSend != null ||
        playerController.syncplay.hasSession) {
      return;
    }
    if (textFieldFocus.hasFocus) {
      if (GStorage.getSetting<bool>(SettingsKeys.pauseOnDanmakuEdit) &&
          playerController.playback.playing) {
        _danmakuPauseTick = TimedShutdownService().expiryTicks.value;
        unawaited(playerController.pause(enableSync: false));
      }
    } else if (_canResumeAfterDanmakuEdit) {
      _danmakuPauseTick = null;
      unawaited(playerController.play(enableSync: false));
    }
  }

  /// Only undoes a pause this editor created, and only when nothing else owns
  /// playback: no destination sheet, no app in the background (desktop window
  /// switches report inactive), and no dialog on top.
  bool get _canResumeAfterDanmakuEdit =>
      _pausedByDanmakuEdit &&
      !_holdResumeForDestinationSheet &&
      (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) ==
          AppLifecycleState.resumed &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  // Keeps the tap that dismisses the composer away from the video and the play
  // button. The region must stay in the text field's group, or the paste/copy/
  // select-all toolbar stops responding.
  Widget _danmakuEditBarrier(Widget child) {
    return ListenableBuilder(
      listenable: textFieldFocus,
      builder: (context, _) => TextFieldTapRegion(
        consumeOutsideTaps: textFieldFocus.hasFocus && _pausedByDanmakuEdit,
        child: child,
      ),
    );
  }

  bool get _canCompose =>
      playerController.roomSend != null || playerController.danmaku.danmakuOn;

  Widget get _danmakuTextField {
    return Observer(
      builder: (context) {
        return PlayerPanelHoldFocusRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          child: Container(
            constraints: isDesktop()
                ? const BoxConstraints(maxWidth: 500, maxHeight: 33)
                : const BoxConstraints(maxHeight: 33),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: TextField(
              focusNode: textFieldFocus,
              style: TextStyle(
                fontSize: isDesktop() ? 15 : 13,
                color: Colors.white,
              ),
              controller: textController,
              textAlignVertical: TextAlignVertical.center,
              decoration: InputDecoration(
                enabled: _canCompose,
                filled: true,
                fillColor: Colors.white38,
                floatingLabelBehavior: FloatingLabelBehavior.never,
                hintText: _canCompose ? '发个友善的弹幕见证当下' : '已关闭弹幕',
                hintStyle: TextStyle(
                  fontSize: isDesktop() ? 15 : 13,
                  color: Colors.white60,
                ),
                alignLabelWithHint: true,
                contentPadding: EdgeInsets.symmetric(
                  vertical: 8,
                  horizontal: isDesktop() ? 8 : 12,
                ),
                border: OutlineInputBorder(
                  borderSide: BorderSide.none,
                  borderRadius: BorderRadius.all(
                    Radius.circular(isDesktop() ? 8 : 20),
                  ),
                ),
                suffixIconConstraints: const BoxConstraints(minWidth: 0),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: () {
                        unawaited(_submitDanmakuText(textController.text));
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: _canCompose
                            ? Theme.of(context).colorScheme.onPrimaryContainer
                            : Colors.white60,
                        backgroundColor: _canCompose
                            ? Theme.of(context).colorScheme.primaryContainer
                            : Theme.of(context).disabledColor,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            isDesktop() ? 8 : 20,
                          ),
                        ),
                      ),
                      child: const Text('发送'),
                    ),
                  ],
                ),
              ),
              onSubmitted: (msg) {
                unawaited(_submitDanmakuText(msg));
              },
              onTapOutside: (event) {
                // Only a primary press dismisses the composer and resumes.
                if ((event.buttons & kPrimaryButton) == 0) {
                  ContextMenuController.removeAny();
                  return;
                }
                textFieldFocus.unfocus();
                widget.keyboardFocus.requestFocus();
              },
            ),
          ),
        );
      },
    );
  }

  Future<void> _showForwardChange() async {
    if (_forwardPanel != null) return;
    final handle = _forwardPanel = KazumiDialogHandle<void>();
    try {
      await PlayerSheet.skip.show<void>(
        context,
        handle: handle,
        useSidePanel:
            widget.onToggleSidePanel != null ||
            MediaQuery.orientationOf(context) == Orientation.landscape,
        disableAnimations: widget.disableAnimations,
        builder: (_) => _SkipEditor(
          initial: playerController.playback.buttonSkipTime,
          onConfirm: (seconds) {
            if (mounted) {
              setState(() => playerController.setButtonForwardTime(seconds));
            }
          },
        ),
      );
    } finally {
      _forwardPanel = null;
    }
  }

  @override
  void initState() {
    super.initState();
    playerController = widget.playerController;
    textFieldFocus.addListener(_onDanmakuEditFocusChanged);
    final visibility = widget.panelVisibilityController.drive(
      CurveTween(curve: Curves.easeInOut),
    );
    _topOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, -1), end: Offset.zero),
    );
    _bottomOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero),
    );
    _rightOffsetAnimation = visibility.drive(
      Tween<Offset>(begin: const Offset(1, 0), end: Offset.zero),
    );
    _cachedDanmakuOffIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_off.svg',
        height: _danmakuIconSize,
      ),
    );

    _cachedDanmakuSettingsIcon = RepaintBoundary(
      child: SvgPicture.asset(
        'assets/images/danmaku_setting.svg',
        height: _danmakuIconSize,
      ),
    );
  }

  Widget _danmakuOnIcon(BuildContext context) {
    final colorHex = Theme.of(context).colorScheme.primary
        .toARGB32()
        .toRadixString(16)
        .substring(2);

    if (_cachedDanmakuColorHex != colorHex) {
      _cachedDanmakuColorHex = colorHex;
      final svgString = danmakuOnSvg.replaceFirst('00AEEC', colorHex);
      _cachedDanmakuOnIcon = RepaintBoundary(
        child: SvgPicture.string(svgString, height: _danmakuIconSize),
      );
    }

    return _cachedDanmakuOnIcon;
  }

  Widget _buildDanmakuToggleButton(BuildContext context) {
    return Observer(
      builder: (context) {
        final danmakuLoading = playerController.danmaku.danmakuLoading;
        final danmakuOn = playerController.danmaku.danmakuOn;
        return IconButton(
          color: Colors.white,
          icon: danmakuLoading
              ? const LoadingIndicator(
                  size: 20,
                  color: Colors.white,
                  semanticsLabel: '弹幕加载中',
                )
              : (danmakuOn ? _danmakuOnIcon(context) : _cachedDanmakuOffIcon),
          onPressed: danmakuLoading ? null : widget.handleDanmaku,
          tooltip: danmakuLoading
              ? '弹幕加载中...'
              : (danmakuOn ? '关闭视频弹幕' : '显示视频弹幕'),
        );
      },
    );
  }

  Widget _forwardButton() {
    return Tooltip(
      message: '快进${playerController.playback.buttonSkipTime}秒，长按修改时间',
      child: GestureDetector(
        onLongPress: _showForwardChange,
        child: IconButton(
          icon: Image.asset(
            'assets/images/forward_80.png',
            color: Colors.white,
            height: 24,
          ),
          onPressed: widget.skipOP,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => _buildPanel(
      constraints.maxWidth < MediaQuery.textScalerOf(context).scale(600),
      constraints.maxWidth,
    ),
  );

  Widget _buildPanel(bool compact, double panelWidth) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              // Hidden HUDs must not observe playback ticks.
              final visible = playerController.panel.showSeekTime;
              return PlayerSeekHud(
                visible: visible,
                currentPosition: visible
                    ? playerController.playback.currentPosition
                    : Duration.zero,
                playerPosition: visible
                    ? playerController.playback.playerPosition
                    : Duration.zero,
                duration: visible
                    ? playerController.playback.duration
                    : Duration.zero,
                direction: playerController.panel.seekDirection,
                cancelPending: playerController.panel.seekCancelPending,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              final speed = playerController.playback.heldPlaybackSpeed;
              return PlayerSpeedHud(
                visible: playerController.panel.showPlaySpeed && speed != null,
                speed: speed ?? playerController.playback.playerSpeed,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        Positioned(
          top: 25,
          child: Observer(
            builder: (context) {
              final showVolume = playerController.panel.showVolume;
              final showBrightness = playerController.panel.showBrightness;
              return PlayerAdjustmentHud(
                visible: showVolume || showBrightness,
                type: showVolume
                    ? PlayerAdjustmentHudType.volume
                    : PlayerAdjustmentHudType.brightness,
                value: showVolume
                    ? playerController.playback.volume
                    : playerController.panel.brightness,
                disableAnimations: widget.disableAnimations,
              );
            },
          ),
        ),
        if (!isDesktop())
          Positioned(
            right: 0,
            top: 0,
            bottom: 0,
            child: Observer(
              builder: (context) {
                if ((compact || !widget.fillsWindow) &&
                    !playerController.panel.lockPanel) {
                  return const SizedBox.shrink();
                }
                return Visibility(
                  visible: widget.disableAnimations
                      ? playerController.panel.showVideoController
                      : true,
                  child: widget.disableAnimations
                      ? _rightControls
                      : SlideTransition(
                          position: _rightOffsetAnimation,
                          child: _rightControls,
                        ),
                );
              },
            ),
          ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildTopControls(compact, panelWidth)
                    : SlideTransition(
                        position: _topOffsetAnimation,
                        child: _buildTopControls(compact, panelWidth),
                      ),
              );
            },
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          child: Observer(
            builder: (context) {
              return Visibility(
                visible:
                    !playerController.panel.lockPanel &&
                    (widget.disableAnimations
                        ? playerController.panel.showVideoController
                        : true),
                child: widget.disableAnimations
                    ? _buildBottomControls(compact)
                    : SlideTransition(
                        position: _bottomOffsetAnimation,
                        child: _buildBottomControls(compact),
                      ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _showAutoNext(RoomInterface link) async {
    if (_showingAutoNext) return;
    _showingAutoNext = true;
    final sidePanel = widget.onToggleSidePanel != null;
    final handle = _autoNextPanel = KazumiDialogHandle<void>();
    try {
      await showRoomAutoNext(
        context,
        link,
        sidePanel: sidePanel,
        disableAnimations: widget.disableAnimations,
        handle: handle,
      );
    } finally {
      _autoNextPanel = null;
      _showingAutoNext = false;
    }
  }

  Future<void> _showSubtitles() async {
    if (_showingSubtitles) return;
    _showingSubtitles = true;
    final hold = widget.acquirePlayerPanelHold();
    final handle = _subtitlePanel = KazumiDialogHandle<void>();
    try {
      await showPlayerSubtitleSheet(
        context: context,
        controller: playerController.playback.subtitles,
        useSidePanel: widget.onToggleSidePanel != null,
        disableAnimations: widget.disableAnimations,
        handle: handle,
      );
    } finally {
      hold.release();
      if (identical(_subtitlePanel, handle)) _subtitlePanel = null;
      _showingSubtitles = false;
    }
  }

  Future<void> _showAudio() async {
    if (_showingAudio) return;
    _showingAudio = true;
    final hold = widget.acquirePlayerPanelHold();
    final handle = _audioPanel = KazumiDialogHandle<void>();
    try {
      await showPlayerAudioSheet(
        context: context,
        controller: playerController.playback,
        useSidePanel: widget.onToggleSidePanel != null,
        disableAnimations: widget.disableAnimations,
        handle: handle,
      );
    } finally {
      hold.release();
      if (identical(_audioPanel, handle)) _audioPanel = null;
      _showingAudio = false;
    }
  }

  Future<void> _showDanmakuSettings() async {
    if (_showingDanmakuSettings) return;
    _showingDanmakuSettings = true;
    final useSidePanel = widget.onToggleSidePanel != null;
    final panel = useSidePanel ? KazumiDialogHandle<void>() : null;
    _danmakuSettingsPanel = panel;
    try {
      await showDanmakuSettingsSheet(
        context: context,
        useSidePanel: useSidePanel,
        disableAnimations: widget.disableAnimations,
        sidePanelHandle: panel,
        shieldController: videoPageController.roomProfile,
        danmakuController: playerController.danmaku.canvasController,
        onUpdateDanmakuSpeed: playerController.updateDanmakuSpeed,
        onTimelineOffsetChanged:
            playerController.danmaku.canvasController.clear,
      );
    } finally {
      _danmakuSettingsPanel = null;
      _showingDanmakuSettings = false;
    }
  }

  List<Widget> _choiceItems<T>(
    Iterable<T> values, {
    required String Function(T) label,
    required bool Function(T) selected,
    required void Function(T) onSelected,
  }) => [
    for (final value in values)
      KazumiMenuItem(
        onPressed: () => onSelected(value),
        label: label(value),
        selected: selected(value),
      ),
  ];

  List<Widget> get _aspectRatioItems => _choiceItems(
    PlayerAspectRatio.values,
    label: (value) => value.label,
    selected: (value) => value == playerController.panel.aspectRatioMode,
    onSelected: (value) => playerController.panel.aspectRatioMode = value,
  );

  List<Widget> get _speedItems => _choiceItems(
    defaultPlaySpeedList,
    label: (value) => '${value}x',
    selected: (value) => value == playerController.playback.playerSpeed,
    onSelected: widget.setPlaybackSpeed,
  );

  Widget _menuButton({
    required Widget child,
    required List<Widget> items,
    String? tooltip,
  }) => PlayerPanelHoldMenuAnchor(
    acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
    onVisibilityChanged: widget.onMenuVisibilityChanged,
    fromBottom: true,
    builder: (context, toggle) => tooltip == null
        ? TextButton(style: playerControlStyle, onPressed: toggle, child: child)
        : IconButton(
            style: playerControlStyle,
            onPressed: toggle,
            icon: child,
            tooltip: tooltip,
          ),
    menuChildren: items,
  );

  Widget get _danmakuSettingsButton => IconButton(
    onPressed: _showDanmakuSettings,
    color: Colors.white,
    icon: _cachedDanmakuSettingsIcon,
    tooltip: '弹幕设置',
  );

  Widget get _desktopDanmakuControls => LayoutBuilder(
    builder: (context, constraints) => Center(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildDanmakuToggleButton(context),
          _danmakuSettingsButton,
          if (constraints.maxWidth > 600)
            _danmakuEditBarrier(_danmakuTextField),
        ],
      ),
    ),
  );

  Widget get _danmakuSettingsMenuItem =>
      KazumiMenuItem(onPressed: _showDanmakuSettings, label: '弹幕设置');

  Widget get _wideControls => Row(
    children: [
      if (isDesktop()) Expanded(child: _desktopDanmakuControls),
      if (!isDesktop()) ...[
        IconButton(
          color: Colors.white,
          icon: playerController.danmaku.danmakuOn
              ? _danmakuOnIcon(context)
              : _cachedDanmakuOffIcon,
          onPressed: widget.handleDanmaku,
          tooltip: playerController.danmaku.danmakuOn ? '关闭视频弹幕' : '显示视频弹幕',
        ),
        if (_canCompose) ...[
          _danmakuSettingsButton,
          Expanded(child: _danmakuEditBarrier(_danmakuTextField)),
        ] else
          const Spacer(),
      ],
      _menuButton(
        child: Text(
          playerController.playback.playerSpeed == 1
              ? '倍速'
              : '${playerController.playback.playerSpeed}x',
          style: const TextStyle(color: Colors.white),
        ),
        items: _speedItems,
      ),
      _menuButton(
        child: const Icon(Icons.aspect_ratio_rounded, color: Colors.white),
        tooltip: '视频比例',
        items: _aspectRatioItems,
      ),
      if (widget.onToggleSidePanel != null)
        IconButton(
          color: Colors.white,
          icon: const Icon(Icons.menu_open_rounded),
          tooltip: '选集面板',
          onPressed: widget.onToggleSidePanel,
        ),
    ],
  );

  Widget _buildBottomControls(bool compact) => SafeArea(
    top: false,
    bottom: !compact && widget.fillsWindow,
    left: !compact && widget.fillsWindow,
    right: !compact && widget.fillsWindow,
    child: PlayerPanelHoldMouseRegion(
      acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
      cursor:
          (videoPageController.isFullscreen &&
              !playerController.panel.showVideoController)
          ? SystemMouseCursors.none
          : SystemMouseCursors.basic,
      child: PlayerTransportBar(
        compact: compact,
        timePlacement: PlayerTimeLabelPlacement.forViewport(
          MediaQuery.sizeOf(context),
          desktop: isDesktop(),
        ),
        playPause: IconButton(
          style: playerControlStyle,
          tooltip: playerController.playback.playing ? '暂停' : '播放',
          onPressed: () => playerController.playOrPause(),
          icon: PlayPauseIcon(
            iconColor: Colors.white,
            playing: playerController.playback.playing,
          ),
        ),
        nextEpisode: IconButton(
          color: Colors.white,
          icon: const Icon(Icons.skip_next_rounded),
          tooltip: '下一集',
          onPressed: widget.onNextEpisode,
        ),
        // Playback ticks only rebuild the progress bar and its time labels.
        progressBuilder: ({required sideLabels}) => Observer(
          builder: (context) => PlayerProgressBar(
            sideLabels: sideLabels,
            progress: playerController.playback.currentPosition,
            buffered: playerController.playback.buffer,
            total: playerController.playback.duration,
            onDragStart: widget.handleProgressBarDragStart,
            onDragUpdate: (position) =>
                playerController.seeking.updateInteractiveSeek(position),
            onDragEnd: widget.handleProgressBarDragEnd,
            onSeek: playerController.seek,
          ),
        ),
        timeLabel: Observer(
          builder: (context) => Text(
            '${compact ? '    ' : ''}${durationToString(playerController.playback.currentPosition)} / ${durationToString(playerController.playback.duration)}',
            style: TextStyle(
              color: Colors.white,
              fontSize: !compact && isDesktop() ? 16 : 12,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        controls: compact ? const SizedBox.shrink() : _wideControls,
        fullscreen: _buildFullscreenButton(compact),
      ),
    ),
  );

  Widget _buildFullscreenButton(bool compact) {
    if (videoPageController.isPip) {
      return compact ? const Text('    ') : const SizedBox.shrink();
    }
    if (!isDesktop() &&
        widget.fillsWindow &&
        !videoPageController.isFullscreen) {
      return const SizedBox.shrink();
    }
    return IconButton(
      color: Colors.white,
      icon: Icon(
        videoPageController.isFullscreen
            ? Icons.fullscreen_exit_rounded
            : Icons.fullscreen_rounded,
      ),
      tooltip: videoPageController.isFullscreen ? '退出全屏' : '全屏',
      onPressed: widget.handleFullscreen,
    );
  }

  String get _panelTitle {
    final title = videoPageController.title.trim();
    final episode = videoPageController.selectedEpisode;
    if (episode.road < 0 || episode.episode < 1) return title;
    final identifier = videoPageController.roadList
        .elementAtOrNull(episode.road)
        ?.identifier
        .elementAtOrNull(episode.episode - 1)
        ?.trim();
    if (identifier == null ||
        identifier.isEmpty ||
        title.contains(identifier)) {
      return title;
    }
    return title.isEmpty ? identifier : '$title [$identifier]';
  }

  Widget _buildTopControls(bool compact, double panelWidth) {
    final horizontalSafeInset = !compact && widget.fillsWindow
        ? MediaQuery.paddingOf(context).horizontal
        : 0.0;
    final availableWidth = panelWidth - horizontalSafeInset;
    final showDesktopScreenshot = isDesktop();
    final showAlbumCapture =
        !showDesktopScreenshot &&
        !compact &&
        !widget.fillsWindow &&
        playerController.recordsToWatchAlbum;
    final showPip =
        (showDesktopScreenshot &&
            (compact || !videoPageController.isFullscreen)) ||
        Platform.isAndroid;
    final showDanmakuToggle = compact;
    final roomFavorite = playerController.roomFavorite;
    final showCollect =
        roomFavorite == null &&
        !compact &&
        videoPageController.roomLink == null;

    final baseButtons =
        3 + // back, forward, more_vert
        (showDesktopScreenshot
            ? (playerController.screenshots.candidates.isNotEmpty ? 2 : 1)
            : (showAlbumCapture ? 1 : 0)) +
        (showPip ? 1 : 0) +
        (showDanmakuToggle ? 1 : 0) +
        ((roomFavorite != null || showCollect) ? 1 : 0);

    // Reserve breathing room / title space for the Expanded slot so narrow
    // screens (e.g. 360dp portrait with fillsWindow + roomFavorite) never
    // overflow; subtitle & audio remain accessible in the more_vert menu.
    final minExpandedWidth = compact ? 32.0 : 96.0;
    final extraBudget =
        availableWidth -
        baseButtons * kMinInteractiveDimension -
        minExpandedWidth;
    final allowTrackShortcuts =
        !compact ||
        widget.fillsWindow ||
        MediaQuery.orientationOf(context) == Orientation.landscape;
    final showSubtitleShortcut =
        allowTrackShortcuts && extraBudget >= kMinInteractiveDimension;
    final showAudioShortcut =
        allowTrackShortcuts && extraBudget >= kMinInteractiveDimension * 2;

    return EmbeddedNativeControlArea(
      requireOffset: compact || !videoPageController.isFullscreen,
      child: SafeArea(
        top: false,
        bottom: false,
        left: !compact && widget.fillsWindow,
        right: !compact && widget.fillsWindow,
        child: PlayerPanelHoldMouseRegion(
          acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
          cursor:
              (videoPageController.isFullscreen &&
                  !playerController.panel.showVideoController)
              ? SystemMouseCursors.none
              : SystemMouseCursors.basic,
          child: Row(
            children: [
              IconButton(
                style: playerControlStyle,
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: '返回',
                onPressed: widget.onBackPressed,
              ),
              Expanded(
                child: dtb.DragToMoveArea(
                  child: compact
                      ? const SizedBox(height: 40)
                      : Text(
                          _panelTitle,
                          maxLines: 1,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: Theme.of(context)
                                .textTheme
                                .titleMedium!
                                .fontSize,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                ),
              ),
              _forwardButton(),
              if (showDesktopScreenshot)
                PlayerScreenshotControls(
                  controller: playerController.screenshots,
                  onCapture: widget.handleScreenShot,
                  onReview: widget.showScreenshotCandidates,
                )
              else if (showAlbumCapture)
                IconButton(
                  style: playerControlStyle,
                  tooltip: '记录此刻',
                  onPressed: widget.handleScreenShot,
                  icon: const Icon(Icons.photo_camera_outlined),
                ),
              if (showPip)
                IconButton(
                  onPressed: () async {
                    if (isDesktop()) {
                      if (videoPageController.isPip) {
                        await PipUtils.exitDesktopPIPWindow();
                      } else {
                        await PipUtils.enterDesktopPIPWindow(
                          width: playerController.debug.playerWidth,
                          height: playerController.debug.playerHeight,
                        );
                      }
                      videoPageController.isPip = !videoPageController.isPip;
                      return;
                    }
                    await widget.enterAndroidPictureInPicture();
                  },
                  tooltip: '画中画',
                  icon: const Icon(
                    Icons.picture_in_picture,
                    color: Colors.white,
                  ),
                ),
              if (showSubtitleShortcut)
                IconButton(
                  style: playerControlStyle,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  tooltip: '字幕',
                  onPressed: _showSubtitles,
                  icon: Icon(
                    playerController.activeSubtitleTrackId == null
                        ? Icons.subtitles_outlined
                        : Icons.subtitles_rounded,
                  ),
                ),
              if (showAudioShortcut)
                IconButton(
                  style: playerControlStyle,
                  constraints: const BoxConstraints.tightFor(
                    width: 40,
                    height: 40,
                  ),
                  tooltip: '音轨与人声',
                  onPressed: _showAudio,
                  icon: const Icon(Icons.record_voice_over_outlined),
                ),
              if (showDanmakuToggle) _buildDanmakuToggleButton(context),
              if (roomFavorite != null)
                roomFavorite
              else if (showCollect)
                PlayerPanelHoldCollectButton(
                  acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
                  bangumiItem: videoPageController.bangumiItem,
                ),
              PlayerPanelHoldMenuAnchor(
                acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
                onVisibilityChanged: widget.onMenuVisibilityChanged,
                builder: (context, toggle) => IconButton(
                  style: playerControlStyle,
                  onPressed: toggle,
                  tooltip: '更多选项',
                  icon: const Icon(Icons.more_vert),
                ),
                menuChildren: [
                  KazumiMenuItem(onPressed: _showSubtitles, label: '字幕'),
                  KazumiMenuItem(onPressed: _showAudio, label: '音轨与人声'),
                  if (videoPageController.roomLink case final link?
                      when !link.isLive)
                    ListenableBuilder(
                      listenable: Listenable.merge([link, link.service.room]),
                      builder: (context, _) => MenuItemButton(
                        onPressed: () => _showAutoNext(link),
                        trailingIcon: Text(
                          _leadLabel(link.autoNext?.leadSeconds ?? 0),
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        child: const Text('片尾自动下一集'),
                      ),
                    ),
                  if (compact && playerController.recordsToWatchAlbum)
                    KazumiMenuItem(
                      onPressed: widget.handleScreenShot,
                      label: '记录此刻',
                    ),
                  if (compact) ...[
                    PlayerGlassSubmenuButton(
                      menuChildren: _aspectRatioItems,
                      child: const Text('视频比例'),
                    ),
                    PlayerGlassSubmenuButton(
                      menuChildren: _speedItems,
                      child: const Text('倍速'),
                    ),
                  ],
                  if (playerController.danmaku.toggleRoomVideo == null ||
                      playerController.danmaku.selectRoomEpisode != null)
                    KazumiMenuItem(
                      onPressed: widget.showDanmakuSwitch,
                      label: '弹幕切换',
                    ),
                  if (compact) _danmakuSettingsMenuItem,
                  KazumiMenuItem(
                    onPressed: widget.showVideoInfo,
                    label: '视频详情',
                  ),
                  PlayerGlassSubmenuButton(
                    menuChildren: [
                      KazumiMenuItem(
                        onPressed: TimedShutdownService().cancel,
                        label: '不开启',
                        selected: !TimedShutdownService().isActive,
                      ),
                      for (final int minutes in [15, 30, 60])
                        KazumiMenuItem(
                          onPressed: () {
                            TimedShutdownService().start(
                              minutes,
                              onExpired: widget.pauseForTimedShutdown,
                            );
                            KazumiDialog.showToast(
                              message:
                                  '已设置 ${TimedShutdownService().formatMinutesToDisplay(minutes)} 后定时关闭',
                            );
                          },
                          label: '$minutes 分钟',
                          selected:
                              TimedShutdownService().setMinutes == minutes,
                        ),
                      KazumiMenuItem(
                        onPressed: () {
                          TimedShutdownService.showCustomTimerDialog(
                            context: context,
                            useSidePanel: widget.onToggleSidePanel != null,
                            onExpired: widget.pauseForTimedShutdown,
                          );
                        },
                        label: '自定义',
                      ),
                    ],
                    child: ValueListenableBuilder<int>(
                      valueListenable:
                          TimedShutdownService().remainingSecondsNotifier,
                      builder: (context, remainingSeconds, _) => Text(
                        remainingSeconds > 0
                            ? "定时关闭 (${TimedShutdownService().formatRemainingTime()})"
                            : "定时关闭",
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget get _rightControls {
    return SafeArea(
      top: false,
      bottom: false,
      left: widget.fillsWindow,
      right: widget.fillsWindow,
      child: PlayerPanelHoldMouseRegion(
        acquirePlayerPanelHold: widget.acquirePlayerPanelHold,
        cursor: SystemMouseCursors.basic,
        child: Column(
          children: [
            const Spacer(),
            if (!playerController.panel.lockPanel)
              IconButton(
                icon: const Icon(
                  Icons.photo_camera_outlined,
                  color: Colors.white,
                ),
                tooltip: playerController.recordsToWatchAlbum ? '记录此刻' : '截图',
                onPressed: widget.handleScreenShot,
              ),
            IconButton(
              icon: Icon(
                playerController.panel.lockPanel
                    ? Icons.lock_outline
                    : Icons.lock_open,
                color: Colors.white,
              ),
              tooltip: playerController.panel.lockPanel ? '解锁面板' : '锁定面板',
              onPressed: () {
                playerController.panel.lockPanel =
                    !playerController.panel.lockPanel;
              },
            ),
            const Spacer(),
          ],
        ),
      ),
    );
  }
}

String _leadLabel(int seconds) => seconds == 0
    ? '关闭'
    : '提前 ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

Future<void> showRoomAutoNext(
  BuildContext context,
  RoomInterface link, {
  required bool sidePanel,
  bool disableAnimations = false,
  KazumiDialogHandle<void>? handle,
}) async {
  final owner = handle ?? KazumiDialogHandle<void>();
  void checkSelection() {
    if (link.selectedRoom == null) owner.dismiss();
  }

  link.service.room.addListener(checkSelection);
  try {
    await PlayerSheet.autoNext.show<void>(
      context,
      useSidePanel: sidePanel,
      handle: owner,
      disableAnimations: disableAnimations,
      builder: (_) => _AutoNextEditor(link: link),
    );
  } finally {
    link.service.room.removeListener(checkSelection);
  }
}

class _SkipEditor extends StatefulWidget {
  const _SkipEditor({required this.initial, required this.onConfirm});
  final int initial;
  final ValueChanged<int> onConfirm;

  @override
  State<_SkipEditor> createState() => _SkipEditorState();
}

class _SkipEditorState extends State<_SkipEditor> {
  late final _input = TextEditingController(text: '${widget.initial}');

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seconds = int.tryParse(_input.text);
    final valid = seconds != null && seconds >= 1 && seconds <= 600;
    void close() => KazumiDialog.dismiss(context: context);
    void confirm() {
      if (!valid || ModalRoute.of(context)?.isCurrent != true) return;
      widget.onConfirm(seconds);
      close();
    }

    return PlayerSheetBody(
      header: MaterialBottomSheetHeader(
        title: '跳过秒数',
        description: '单次点击快进按钮跳过的时长',
        onClose: close,
      ),
      children: [
        _PresetSection(
          presets: {
            for (final n in [15, 30, 60, 80, 90, 120]) n: '$n 秒',
          },
          selected: seconds,
          onSelect: (n) => setState(() => _input.text = '$n'),
        ),
        ContentSection.group(
          title: '自定义时长',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _input,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => confirm(),
                onTap: () => _input.selection = TextSelection(
                  baseOffset: 0,
                  extentOffset: _input.text.length,
                ),
                decoration: InputDecoration(
                  labelText: '秒',
                  helperText: '1 至 600 秒',
                  errorText: valid ? null : '请输入 1 至 600 的整数',
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
          ],
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: valid ? confirm : null,
          child: const Text('确定'),
        ),
      ],
    );
  }
}

class _PresetSection extends StatelessWidget {
  const _PresetSection({
    required this.presets,
    required this.selected,
    required this.onSelect,
  });
  final Map<int, String> presets;
  final int? selected;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) => ContentSection.group(
    title: '快捷预设',
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final preset in presets.entries)
              ChoiceChip(
                shape: const StadiumBorder(),
                showCheckmark: false,
                label: Text(preset.value),
                selected: selected == preset.key,
                onSelected: onSelect == null
                    ? null
                    : (_) {
                        FocusScope.of(context).unfocus();
                        onSelect!(preset.key);
                      },
              ),
          ],
        ),
      ),
    ],
  );
}

class _AutoNextEditor extends StatefulWidget {
  const _AutoNextEditor({required this.link});
  final RoomInterface link;

  @override
  State<_AutoNextEditor> createState() => _AutoNextEditorState();
}

class _AutoNextEditorState extends State<_AutoNextEditor> {
  static const _presets = {
    0: '关闭',
    30: '提前 30秒',
    60: '1分钟',
    90: '1分30秒',
    120: '2分钟',
    150: '2分30秒',
  };
  final _minutes = TextEditingController();
  final _seconds = TextEditingController();
  bool _saving = false, _edited = false;
  String? _error;
  RoomInterface get link => widget.link;
  late final _changes = Listenable.merge([link, link.service.room]);

  @override
  void initState() {
    super.initState();
    _fill(link.autoNext?.leadSeconds ?? 0);
    _changes.addListener(_updated);
  }

  void _updated() {
    setState(() {
      if (!_edited && !_saving) {
        final value = link.autoNext?.leadSeconds ?? 0;
        if (value != _total) _fill(value);
      }
    });
  }

  void _fill(int value) {
    _minutes.text = '${value ~/ 60}';
    _seconds.text = (value % 60).toString().padLeft(2, '0');
  }

  @override
  void dispose() {
    _changes.removeListener(_updated);
    _minutes.dispose();
    _seconds.dispose();
    super.dispose();
  }

  int? get _total {
    final m = int.tryParse(_minutes.text), s = int.tryParse(_seconds.text);
    if (m == null || s == null || s > 59 || m * 60 + s > 600) return null;
    return m * 60 + s;
  }

  Future<void> _apply() async {
    final value = _total;
    if (_saving || value == null || link.seriesKey == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await link.setAutoNext(value);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '同步失败，请检查房间连接后重试';
        });
      }
    }
  }

  Widget _field(TextEditingController controller, String label) => Expanded(
    child: TextField(
      controller: controller,
      enabled: !_saving,
      keyboardType: TextInputType.number,
      textInputAction: controller == _minutes
          ? TextInputAction.next
          : TextInputAction.done,
      textAlign: TextAlign.center,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(2),
      ],
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      onTap: () => controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: controller.text.length,
      ),
      onChanged: (_) => setState(() {
        _edited = true;
        _error = null;
      }),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final setting = link.autoNext;
    final total = _total;
    final error = total == null ? '请输入 0:00 至 10:00，秒数须小于 60' : _error;
    return PlayerSheetBody(
      header: MaterialBottomSheetHeader(
        title: '片尾自动下一集',
        description: '仅对当前剧集生效 · 一人设置全房同步',
        onClose: () => KazumiDialog.dismiss(context: context),
      ),
      children: [
        if (setting != null && setting.updatedBy.isNotEmpty)
          Text(
            '当前由 ${setting.updatedBy} 设置 · ${_leadLabel(setting.leadSeconds)}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: secondary,
          ),
        _PresetSection(
          presets: _presets,
          selected: total,
          onSelect: _saving
              ? null
              : (seconds) => setState(() {
                  _edited = true;
                  _error = null;
                  _fill(seconds);
                }),
        ),
        ContentSection.group(
          title: '自定义提前时间',
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _field(_minutes, '分钟'),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 12),
                        child: Text(':'),
                      ),
                      _field(_seconds, '秒'),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (link.seriesKey == null)
                    Text('暂未获取到当前剧集信息', style: secondary)
                  else if (error != null)
                    Text(
                      error,
                      style: secondary?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    )
                  else
                    Text('最多提前 10 分钟，0:00 关闭', style: secondary),
                ],
              ),
            ),
          ],
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          onPressed: _saving || total == null || link.seriesKey == null
              ? null
              : _apply,
          child: Text(_saving ? '同步中…' : '确认应用'),
        ),
      ],
    );
  }
}
