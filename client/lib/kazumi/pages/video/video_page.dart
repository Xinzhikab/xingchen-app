// Adapted from Predidit/Kazumi video_page.dart and player_item_panel.dart (GPLv3).
part of '../../../playback.dart';

class VideoPage extends StatelessWidget {
  const VideoPage._(this._session);
  final _RoomVideoState _session;
  @override
  Widget build(BuildContext context) => _session.buildVideoPage(context);
}

extension _KazumiRoomPage on _RoomVideoState {
  bool get live =>
      room.playback['isLive'] == true || room.currentFile?['isLive'] == true;
  bool get ready => video?.value.isInitialized == true && !initializing;
  bool get canSeek =>
      ready && control && !live && video!.value.duration > Duration.zero;
  void seek(Duration target) {
    if (!canSeek) return;
    final ms = (target.inMilliseconds - offset).clamp(
      0,
      video!.value.duration.inMilliseconds,
    );
    run(() => command(auth, room, 'seek', seconds: ms / 1000));
  }

  void beginDrag({bool gesture = false}) {
    if (!canSeek) return;
    hideTimer?.cancel();
    updatePanel(() {
      dragging = video!.value.position.inMilliseconds.toDouble();
      scrubbing = gesture;
      cancelPending = false;
    });
    monitorProgress();
  }

  void endDrag(bool cancel) {
    if (!mounted || dragging == null) return;
    final target = Duration(milliseconds: dragging!.round());
    updatePanel(() {
      dragging = null;
      scrubbing = false;
    });
    if (!cancel) seek(target);
    monitorProgress();
    scheduleHide();
  }

  Future<void> changeBrightness(double? delta) async {
    try {
      final result = await const MethodChannel('xingchen/room')
          .invokeMethod<double>('playerBrightness', delta);
      if (mounted && result != null && delta != null) {
        updatePanel(() => brightness = result);
      }
    } on PlatformException {
      /* Unavailable on this device. */
    } on MissingPluginException {
      /* Non Android. */
    }
  }

  void adjust(DragUpdateDetails d, Size size) {
    if (!ready || size.isEmpty) return;
    final delta = -d.delta.dy / size.height;
    adjustment ??= d.localPosition.dx < size.width / 2
        ? PlayerAdjustmentHudType.brightness
        : PlayerAdjustmentHudType.volume;
    if (adjustment == PlayerAdjustmentHudType.volume) {
      updatePanel(() => volume = (volume + delta).clamp(0.0, 1.0));
      run(() => video!.setVolume(volume));
    } else {
      brightnessChanged = true;
      unawaited(changeBrightness(delta));
    }
  }

  void endAdjust() => updatePanel(() => adjustment = null);
  void toggle() {
    if (ready && control) {
      run(() => command(auth, room, room.isPlaying ? 'pause' : 'play'));
    }
  }

  Widget buildVideoPage(BuildContext context) {
    final items = playableItems(live);
    final current = room.currentFile;
    final i = items.indexWhere(room.isCurrent);
    final next = live || i < 0 || current?['episode'] == null
        ? null
        : items
              .skip(i + 1)
              .where(
                (f) =>
                    f['episode'] != null &&
                    (f['season'] != current?['season'] ||
                        f['episode'] != current?['episode']),
              )
              .firstOrNull;
    Widget tabs({VoidCallback? close}) => PlayerPanel(
      room: room,
      items: items,
      live: live,
      select: control ? select : null,
      service: auth,
      close: close,
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) back();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: VideoPageLayout(
          fullscreen: landscape,
          isPip: false,
          playerBuilder: (context, layout) => ColoredBox(
            color: Colors.black,
            child: Focus(autofocus: true, child: stage(context, layout, next)),
          ),
          tabs: tabs(),
          sidePanel: VideoSidePanel(
            key: sidePanelKey,
            fullscreen: landscape,
            disableAnimations: MediaQuery.disableAnimationsOf(context),
            onOpened: () {
              hideTimer?.cancel();
              updatePanel(() => panelOpen = true);
            },
            onClosed: () {
              updatePanel(() => panelOpen = false);
              scheduleHide();
            },
            child: tabs(close: () => sidePanelKey.currentState?.close()),
          ),
        ),
      ),
    );
  }

  Widget surface(VideoPlayerController? c) {
    if (failed) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: TextButton(
            onPressed: () => updatePanel(() => load(resume: retryPosition)),
            child: Text('$failure，点击重试'),
          ),
        ),
      );
    }
    if (c == null || !ready) {
      return ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text(
            auth.recovering.value
                ? '正在重连'
                : (room.playback['fileId'] ?? '') == ''
                ? '请从片库选择影片'
                : fallback
                ? '正在切换播放内核'
                : c == null
                ? '正在解析片源'
                : '正在加载视频',
          ),
        ),
      );
    }
    return ValueListenableBuilder(
      valueListenable: c,
      child: c is DrivePlayer ? c.view() : VideoPlayer(c),
      builder: (_, v, child) => Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: AspectRatio(aspectRatio: v.aspectRatio, child: child),
          ),
          if (v.isBuffering && room.isPlaying || v.size.isEmpty)
            Center(
              child: ColoredBox(
                color: Colors.black54,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(v.size.isEmpty ? '未检测到视频画面' : '正在缓冲'),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget stage(BuildContext context, VideoPlayerLayout layout, Map? next) {
    final c = video, vote = room.data['activeVote'];
    final compact = !layout.fillsWindow;
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: DefaultTextStyle(
        style: const TextStyle(color: Colors.white, fontSize: 13),
        child: IconButtonTheme(
          data: IconButtonThemeData(
            style: IconButton.styleFrom(
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white54,
            ),
          ),
          child: Stack(
            key: const Key('player-surface'),
            fit: StackFit.expand,
            children: [
              surface(c),
              ValueListenableBuilder<bool>(
                valueListenable: auth.danmakuEnabled,
                builder: (_, enabled, __) => ValueListenableBuilder(
                  valueListenable: auth.danmakuOption,
                  builder: (_, option, __) => ValueListenableBuilder<bool>(
                    valueListenable: auth.danmakuFollowSpeed,
                    builder: (_, follow, __) => DanmakuOverlay(
                      service: auth,
                      room: room,
                      enabled: enabled,
                      option: follow
                          ? option.copyWith(
                              duration:
                                  option.duration /
                                  ((room.playback['playbackRate'] as num?) ?? 1)
                                      .clamp(.25, 4),
                            )
                          : option,
                    ),
                  ),
                ),
              ),
              if (ready)
                LayoutBuilder(
                  builder: (_, box) => GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      updatePanel(() => visible = !visible);
                      scheduleHide();
                    },
                    onDoubleTap: control ? toggle : null,
                    child: PlayerGestureDetector(
                      onSeekStart: () => beginDrag(gesture: true),
                      onSeekUpdate: (dx, cancel) {
                        if (!canSeek || dragging == null) return;
                        updatePanel(() {
                          cancelPending = cancel;
                          dragging = (dragging! + dx * 90000 / box.maxWidth)
                              .clamp(
                                0.0,
                                c!.value.duration.inMilliseconds.toDouble(),
                              );
                        });
                      },
                      onSeekEnd: endDrag,
                      onVerticalDragUpdate: (d) => adjust(d, box.biggest),
                      onVerticalDragEnd: (_) => endAdjust(),
                      onVerticalDragCancel: endAdjust,
                    ),
                  ),
                ),
              if ((visible || failed || vote is Map) &&
                  !scrubbing &&
                  adjustment == null) ...[
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black87,
                          Colors.transparent,
                          Colors.black87,
                        ],
                      ),
                    ),
                  ),
                ),
                SafeArea(
                  top: !compact,
                  bottom: !compact,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      topBar(compact),
                      if (vote is Map)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Flexible(child: Text('等待确认换片')),
                            for (final agree in [true, false])
                              TextButton(
                                onPressed: auth.recovering.value
                                    ? null
                                    : () => run(
                                        () => auth.playerRequest(
                                          room,
                                          'selection-vote-cast',
                                          {
                                            'voteId': vote['voteId'],
                                            'choice': agree
                                                ? 'agree'
                                                : 'reject',
                                          },
                                        ),
                                      ),
                                child: Text(agree ? '同意' : '拒绝'),
                              ),
                          ],
                        ),
                      if (c != null && ready)
                        ValueListenableBuilder(
                          valueListenable: c,
                          builder: (_, v, _) =>
                              transport(context, compact, next, v),
                        ),
                    ],
                  ),
                ),
              ],
              if (scrubbing && dragging != null && c != null)
                IgnorePointer(
                  child: Center(
                    child: PlayerSeekHud(
                      visible: true,
                      currentPosition: Duration(
                        milliseconds: dragging!.round(),
                      ),
                      playerPosition: c.value.position,
                      duration: c.value.duration,
                      direction: dragging! >= c.value.position.inMilliseconds
                          ? 1
                          : -1,
                      cancelPending: cancelPending,
                    ),
                  ),
                ),
              if (adjustment != null)
                IgnorePointer(
                  child: Center(
                    child: PlayerAdjustmentHud(
                      visible: true,
                      type: adjustment!,
                      value: adjustment == PlayerAdjustmentHudType.volume
                          ? volume * 100
                          : brightness,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget speedMenu() => PopupMenuButton<double>(
    tooltip: '播放速度',
    enabled: control,
    onOpened: () => hideTimer?.cancel(),
    onCanceled: scheduleHide,
    onSelected: (rate) {
      scheduleHide();
      if (control) run(() => command(auth, room, 'rate', rate: rate));
    },
    itemBuilder: (_) => [
      for (final speed in [.75, 1.0, 1.25, 1.5, 2.0])
        PopupMenuItem(value: speed, child: Text('$speed×')),
    ],
    child: SizedBox(
      width: 52,
      height: 48,
      child: Center(
        child: Text(
          (room.playback['playbackRate'] ?? 1) == 1
              ? '倍速'
              : '${room.playback['playbackRate']}×',
        ),
      ),
    ),
  );

  Widget topBar(bool compact) => Row(
    children: [
      IconButton(
        tooltip: compact ? '返回房间' : '退出全屏',
        onPressed: back,
        icon: const Icon(Icons.arrow_back_rounded),
      ),
      Expanded(
        child: Text(room.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      if (defaultTargetPlatform == TargetPlatform.android && (ready || failed))
        IconButton(
          tooltip: driveSource
              ? (usingSystem ? '切回网盘播放器' : '切换系统播放器')
              : nativeOutput
              ? '切回默认画面'
              : '黑屏？切换兼容显示',
          icon: const Icon(Icons.tv_outlined),
          onPressed: switchOutput,
        ),
      if (compact && !live) speedMenu(),
      if (compact)
        ValueListenableBuilder<bool>(
          valueListenable: auth.danmakuEnabled,
          builder: (_, enabled, __) => IconButton(
            tooltip: enabled ? '关闭弹幕' : '打开弹幕',
            icon: Icon(
              enabled ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
            ),
            onPressed: () => auth.danmakuEnabled.value = !enabled,
          ),
        ),
      if (!compact)
        IconButton(
          icon: const Icon(Icons.menu_open_rounded),
          tooltip: '选集面板',
          onPressed: () => sidePanelKey.currentState?.toggle(),
        ),
    ],
  );
  Future<void> _showDanmakuSettings() async {
    final hold = holdDanmakuPanel();
    try {
      await showDanmakuSettingsSheet(
        context: context,
        danmakuController: auth.danmakuOption,
        followSpeed: auth.danmakuFollowSpeed,
      );
    } finally {
      hold.release();
    }
  }

  Widget get _wideControls => ValueListenableBuilder<bool>(
    valueListenable: auth.danmakuEnabled,
    builder: (_, enabled, __) => LayoutBuilder(
      builder: (_, constraints) {
        final current = room;
        return Row(
          children: [
            IconButton(
              color: Colors.white,
              icon: Icon(
                enabled ? Icons.subtitles_rounded : Icons.subtitles_off_rounded,
              ),
              onPressed: () => auth.danmakuEnabled.value = !enabled,
              tooltip: enabled ? '关闭弹幕' : '打开弹幕',
            ),
            if (enabled) ...[
              IconButton(
                onPressed: _showDanmakuSettings,
                color: Colors.white,
                icon: const Icon(Icons.tune_rounded),
                tooltip: '弹幕设置',
              ),
              Expanded(
                child: DanmakuInput(
                  key: ValueKey((
                    current.id,
                    current.data['generation'],
                    current.selection,
                    current.playback['fileId'],
                  )),
                  enabled: enabled,
                  acquirePlayerPanelHold: holdDanmakuPanel,
                  send: (text, destination) => auth.sendDanmaku(
                    current,
                    text,
                    destination: destination == DanmakuDestination.chatRoom
                        ? 'chat'
                        : 'video',
                  ),
                ),
              ),
            ] else
              const Spacer(),
            if (!live && constraints.maxWidth >= 310) speedMenu(),
          ],
        );
      },
    ),
  );

  Widget transport(
    BuildContext context,
    bool compact,
    Map? next,
    VideoPlayerValue v,
  ) {
    final position = dragging == null
        ? v.position
        : Duration(milliseconds: dragging!.round());
    return PlayerTransportBar(
      compact: compact,
      timePlacement: live
          ? PlayerTimeLabelPlacement.afterPlaybackButtons
          : PlayerTimeLabelPlacement.forViewport(
              MediaQuery.sizeOf(context),
              desktop: false,
            ),
      playPause: IconButton(
        tooltip: room.isPlaying ? '暂停' : '播放',
        onPressed: control ? toggle : null,
        icon: Icon(room.isPlaying ? Icons.pause : Icons.play_arrow),
      ),
      nextEpisode: next == null
          ? const SizedBox.shrink()
          : IconButton(
              icon: const Icon(Icons.skip_next_rounded),
              tooltip: '下一集',
              onPressed: control ? () => select(next) : null,
            ),
      progressBuilder: ({required sideLabels}) => live
          ? const SizedBox.shrink()
          : IgnorePointer(
              ignoring: !canSeek,
              child: PlayerProgressBar(
                sideLabels: sideLabels,
                progress: position,
                buffered: v.position + bufferedAhead(v),
                total: v.duration,
                onDragStart: beginDrag,
                onDragUpdate: (p) {
                  if (canSeek) {
                    updatePanel(() => dragging = p.inMilliseconds.toDouble());
                  }
                },
                onDragEnd: endDrag,
                onSeek: seek,
              ),
            ),
      timeLabel: Text(
        live
            ? '直播'
            : '  ${durationToString(position)} / ${durationToString(v.duration)}',
        style: const TextStyle(
          fontSize: 12,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      controls: _wideControls,
      fullscreen: IconButton(
        tooltip: '切换横竖屏',
        onPressed: rotate,
        icon: Icon(
          compact ? Icons.fullscreen_rounded : Icons.fullscreen_exit_rounded,
        ),
      ),
    );
  }
}
