import 'kazumi/room_danmaku.dart';
import 'video_log.dart';
import 'remote_diagnostics.dart';
import 'watch_album.dart';
import 'watch_history.dart';
import 'kazumi/bean/widget/collect_button.dart';
import 'kazumi/pages/collect/collect_controller.dart';
import 'kazumi/repositories/collect_crud_repository.dart';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';

import 'room.dart';
import 'playback_codec_hints.dart';
import 'room_stream_cache.dart';
import 'party_covers.dart';
import 'party_source.dart';
import 'party_favorite_button.dart';
import 'auth_service.dart';
import 'kazumi/room_timeline.dart';
import 'settings_page.dart';
import 'kazumi/services/storage/storage.dart';
import 'kazumi/services/shaders/shader_asset_service.dart';
import 'kazumi/services/download/download_manager.dart';
import 'kazumi/services/player/audio_controller.dart';
import 'kazumi/repositories/history_repository.dart';
import 'kazumi/repositories/download_repository.dart';
import 'kazumi/repositories/danmaku_shield_repository.dart';
import 'kazumi/plugins/plugins.dart';
import 'kazumi/plugins/plugins_controller.dart';
import 'kazumi/pages/history/history_controller.dart';
import 'kazumi/pages/download/download_controller.dart';
import 'kazumi/pages/player/player_controller.dart';
import 'kazumi/pages/player/controller/player_playback_controller.dart'
    show isMpvVideoOutputFailure;

import 'kazumi/pages/my/my_controller.dart';
import 'kazumi/pages/video/video_controller.dart';
import 'kazumi/pages/video/video_fullscreen_controller.dart';
import 'kazumi/services/platform/display_mode_service.dart';
import 'kazumi/pages/video/video_page.dart';
import 'kazumi/pages/video/video_playback_args.dart';
import 'kazumi/modules/bangumi/bangumi_item.dart';
import 'kazumi/room_interface.dart';
import 'kazumi/utils/constants.dart' show nearEndWatchedThreshold;
import 'live/live_site.dart';
import 'bilibili/bili_service.dart';
import 'video_danmaku.dart';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart'
    show MediaKit, AudioTrack, NativePlayer;

String positionKey(String scope, Map f) => watchPositionKey(scope, f);

Future<void> command(
  AuthService auth,
  Room r,
  String action, {
  double? seconds,
  double? rate,
}) async {
  await auth.playerRequest(r, 'playback-command', {
    'fileId': r.playback['fileId'],
    'revision': r.playback['revision'],
    'action': action,
    'currentTime': ?seconds,
    'playbackRate': ?rate,
  });
}

extension RoomPlayerSync on RoomTimeline {
  Future<void> handlePlayerCommand(
    PlayerController player,
    String action,
    double? seconds,
    double? rate,
    VoidCallback markIntent,
  ) async {
    if (action == 'seek') {
      final identity = player.playback.playbackIdentity;
      try {
        final room = link.current(control: true);
        if (room.playback['isLive'] == true ||
            room.currentFile?['isLive'] == true) {
          return;
        }
        await command(
          link.service,
          room,
          action,
          seconds: _roomSeconds(seconds),
        );
      } catch (_) {
        if (identity != null &&
            identical(identity, player.playback.playbackIdentity)) {
          forceRealign();
        }
        rethrow;
      }
      return;
    }
    final native = player.playback.media3;
    if (action == 'play' &&
        native != null &&
        native.interrupted &&
        !link.service.canControl(link.current())) {
      // Accept the local audio interruption without changing the room's intent.
      resetLocalIntent();
      await native.clearInterruption();
      if (identical(native, player.playback.media3)) {
        await syncMedia3Player(player);
      }
      return;
    }
    final r = link.current(control: true);
    final live =
        r.playback['isLive'] == true || r.currentFile?['isLive'] == true;
    if (live && rate != null) return;
    if (action == 'rate' && rate != null && native != null) {
      return duringManualRate(() async {
        await Future.wait([
          player.playback.restoreMedia3BaseSpeed(),
          command(link.service, r, action, rate: rate),
        ]);
        if (identical(native, player.playback.media3)) {
          final accepted = link.current().playback['playbackRate'];
          if (accepted is num && accepted.isFinite && accepted > 0) {
            await player.setPlaybackSpeed(accepted.toDouble());
          }
        }
      });
    }
    if (action == 'pause') {
      markIntent();
      unawaited(player.pause(enableSync: false));
    } else if (action == 'play') {
      if (native != null &&
          player.playback.completed &&
          native.seekable &&
          !native.params.isLive) {
        // Let the room's reply drive seek + play, including on the host.
        seconds = 0;
      } else {
        markIntent();
        unawaited(player.play(enableSync: false));
      }
    }
    await command(
      link.service,
      r,
      action,
      seconds: _roomSeconds(seconds),
      rate: rate,
    );
  }

  double? _roomSeconds(double? seconds) => seconds == null
      ? null
      : (seconds - link.delayMs / 1000).clamp(0.0, double.infinity);

  Future<void> syncMedia3Player(
    PlayerController player, {
    bool protectLocalIntent = false,
  }) async {
    final state = player.playback;
    final native = state.media3;
    if (native == null ||
        state.loading ||
        native.blocked ||
        player.seeking.hasActiveInteractiveSeek) {
      return;
    }
    // Playback intent and speed must reach the session even before a seek map.
    final earlySeek =
        !native.prepared &&
        state.isBuffering &&
        native.seekable &&
        !native.params.isLive &&
        hasNewMedia3Target(link.current());
    final completed = state.completed;
    bool current() =>
        identical(native, state.media3) &&
        !native.blocked &&
        !player.seeking.hasActiveInteractiveSeek;
    await applyMedia3(
      position: state.playerPosition,
      wantsPlay: native.wantsPlay,
      buffering: state.isBuffering,
      rebufferCount: native.rebufferCount,
      starting: !native.startupComplete,
      seekable: earlySeek || state.canSeek,
      completed: completed,
      duration: state.duration,
      isCurrent: current,
      speedHeld: state.heldPlaybackSpeed != null,
      protectLocalIntent: protectLocalIntent,
      currentRate: native.speed,
      currentBaseRate: state.playerSpeed,
      seek: (target) async {
        final accepted = earlySeek
            ? await state.seekMedia3(target)
            : await player.seeking.seekTo(target, enableSync: false);
        if (accepted && completed && current()) state.completed = false;
        return accepted;
      },
      rate: (baseSpeed, effectiveSpeed) {
        final baseChanged = state.playerSpeed != baseSpeed;
        final apply = state.setMedia3RoomSpeed(baseSpeed, effectiveSpeed);
        if (baseChanged) {
          try {
            player.updateDanmakuSpeed();
          } catch (_) {}
        }
        return apply;
      },
      play: () => player.play(enableSync: false),
      pause: () => player.pause(enableSync: false),
    );
  }
}

// Selection is a proposal. Its ACK can still describe the previous file.
Future<void> playFile(
  Room r,
  Map file, {
  AuthService? service,
  double? resumeAt,
}) => _logSelection(
  'playFile · ${file['isLive'] == true ? 'live' : 'drive'}',
  () => _playFile(service ?? AuthService.instance, r, file, resumeAt),
);

Future<void> _logSelection(String stage, Future<void> Function() select) async {
  final revision = RemoteDiagnostics.sessionRevision;
  final log = VideoLog.instance;
  log.add('$stage · 请求');
  try {
    await select();
    if (revision == RemoteDiagnostics.sessionRevision) {
      log.add('$stage · 已确认', level: NetworkLogLevel.success);
    }
  } catch (error) {
    if (revision == RemoteDiagnostics.sessionRevision) {
      log.addFailure(stage, error);
    }
    rethrow;
  }
}

Future<void> _playFile(
  AuthService auth,
  Room r,
  Map file,
  double? resumeAt,
) async {
  final scope = auth.cacheScope(r), account = auth.accountScope;
  if (scope == null || account == null || !auth.canControl(r)) {
    throw SourceFailure(
      scope == null || account == null ? 'NOT_CONNECTED' : 'FORBIDDEN',
    );
  }
  final id = file['id'];
  if (r.playback['fileId'] == id) {
    await command(
      auth,
      r,
      'play',
      seconds: file['isLive'] == true || r.playback['isLive'] == true
          ? null
          : resumeAt,
      rate: r.members.length == 1 && file['isLive'] != true ? 1.0 : null,
    );
    return;
  }
  final response = await auth.playerRequest(r, 'select-file', {'fileId': id});
  final vote = response['activeVote']?['voteId'];
  final ready = Completer<Room>();
  void check() {
    if (ready.isCompleted) return;
    final next = auth.room.value;
    if (next == null || auth.cacheScope(r) != scope || auth.recovering.value) {
      ready.completeError(const SourceFailure('STALE_REQUEST'));
      return;
    }
    if (next.selection > r.selection && next.playback['fileId'] == id) {
      ready.complete(next);
      return;
    }
    if (next.selection != r.selection ||
        (vote != null && next.data['activeVote']?['voteId'] != vote)) {
      ready.completeError(const SourceFailure('VOTE_REJECTED'));
    }
  }

  auth.room.addListener(check);
  auth.recovering.addListener(check);
  try {
    check();
    final current = await ready.future.timeout(const Duration(seconds: 35));
    final live = file['isLive'] == true || current.playback['isLive'] == true;
    if (current.isPlaying && (resumeAt == null || live)) return;
    double? seconds = live ? null : resumeAt;
    if (!live &&
        seconds == null &&
        (current.playback['currentTime'] ?? 0) == 0) {
      try {
        if (await PlaybackPreferences(account).read()) {
          seconds = await WatchHistoryStore.instance.resumeSeconds(
            account,
            scope,
            file,
          );
        }
      } catch (_) {
        /* optional */
      }
    }
    if (auth.accountScope == account &&
        auth.cacheScope(r) == scope &&
        !auth.recovering.value &&
        auth.room.value?.selection == current.selection &&
        auth.room.value?.playback['fileId'] == id &&
        auth.room.value?.playback['revision'] == current.playback['revision']) {
      await command(
        auth,
        current,
        'play',
        seconds: seconds,
        rate: current.members.length == 1 && file['isLive'] != true
            ? 1.0
            : null,
      );
    }
  } finally {
    auth.room.removeListener(check);
    auth.recovering.removeListener(check);
  }
}

String playbackClock(num value) {
  final seconds = value.isFinite ? value.clamp(0, 2592000).floor() : 0;
  final minutes = (seconds % 3600) ~/ 60;
  final tail = (seconds % 60).toString().padLeft(2, '0');
  if (seconds < 3600) return '$minutes:$tail';
  return '${seconds ~/ 3600}:${minutes.toString().padLeft(2, '0')}:$tail';
}

class RoomVideo extends StatefulWidget {
  final AuthService? service;

  const RoomVideo({
    super.key,
    this.service,

    required this.room,
    required this.back,
  });
  final Room room;
  final VoidCallback back;
  @override
  State<RoomVideo> createState() => _RoomVideoState();
}

class _RoomVideoState extends State<RoomVideo> {
  // The route and its back-stack entry outlive selection-scoped players.
  final _fullscreen = VideoFullscreenController(
    applyFullscreen: DisplayModeService.applyVideoFullscreen,
  );

  @override
  void dispose() {
    unawaited(_fullscreen.close());
    super.dispose();
  }

  static Future<ShaderAssetService>? boot;
  static Future<ShaderAssetService> setup() async {
    if (!Platform.isAndroid) MediaKit.ensureInitialized();
    await GStorage.init();
    final auth = AuthService.instance;
    await Future.wait([
      GStorage.putSetting(
        SettingsKeys.danmakuEnabledByDefault,
        auth.danmakuEnabled.value,
      ),
      GStorage.putSetting(
        SettingsKeys.danmakuFollowSpeed,
        auth.danmakuFollowSpeed.value,
      ),
      GStorage.putSetting(
        SettingsKeys.danmakuBiliBiliSource,
        auth.danmakuBiliBiliSource.value,
      ),
      GStorage.putSetting(
        SettingsKeys.danmakuGamerSource,
        auth.danmakuGamerSource.value,
      ),
      GStorage.putSetting(
        SettingsKeys.danmakuDanDanSource,
        auth.danmakuDanDanSource.value,
      ),
    ]);
    final shaders = ShaderAssetService();
    if (!Platform.isAndroid) await shaders.copyShadersToExternalDirectory();
    return shaders;
  }

  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    canPop: false,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && mounted) _back();
    },
    child: _content(context),
  );

  void _back() {
    final route = ModalRoute.of(context);
    if (route != null && route.willHandlePopInternally) {
      Navigator.of(context).pop();
      return;
    }
    widget.back();
  }

  Widget _content(BuildContext context) {
    final r = widget.room;
    if (r.currentFile == null) return const Center(child: Text('请从片库选择影片'));
    return FutureBuilder<ShaderAssetService>(
      future: boot ??= setup(),
      builder: (context, s) {
        if (s.hasError) {
          return Center(
            child: TextButton(
              onPressed: widget.back,
              child: const Text('播放器初始化失败，返回房间'),
            ),
          );
        }
        if (!s.hasData) {
          return ColoredBox(
            color: Colors.black,
            child: Center(
              child: ThemePackPlayerLoading(
                fallback: LoadingIndicator(
                  color: Theme.of(context).colorScheme.tertiaryContainer,
                ),
              ),
            ),
          );
        }
        return _Session(
          ValueKey((
            r.id,
            r.data['generation'],
            r.selection,
            r.playback['fileId'],
            r.party?.descriptor,
            widget.service,
            (widget.service ?? AuthService.instance).adminPage?.origin,
          )),
          widget,
          s.requireData,
          _back,
          _fullscreen,
        );
      },
    );
  }
}

/// Claims an unsupported Media3 error once per playback attempt.
class RoomSoftwareFallback {
  bool _used = false;
  bool get used => _used;

  static final _transport = RegExp(
    r'HTTP|RANGE|NETWORK|TIMEOUT|DNS|SOCKET|TLS|DRM|NOT_MEDIA|Media3 2\d{3}|网络|超时|范围|续传|非媒体|不安全|内容保护',
    caseSensitive: false,
  );
  static final _unsupported = RegExp(
    r'Media3 (400[1-5]|3003)\b|\bPARSE\b|设备没有支持该(视频|音频)格式的解码器|格式超出解码能力',
    caseSensitive: false,
  );

  bool claim(String reason) {
    if (_used ||
        _transport.hasMatch(reason) ||
        !_unsupported.hasMatch(reason)) {
      return false;
    }
    _used = true;
    return true;
  }
}

/// Only an attempt that started initialization can own playback resources.
class RoomPlaybackAttempt {
  RoomPlaybackAttempt({
    required this.page,
    required this.player,
    required this.progress,
    required this.isMounted,
    required this.onTick,
    RoomPlaybackAttempt? previous,
    bool? requireFirstFrame,
    this.mpvVideoOutputProbe,
  }) : sessionId = page.playbackSessionId,
       requireFirstFrame = requireFirstFrame ?? Platform.isAndroid {
    // Only a new room open reaches here. Concurrent requests for the same
    // selection share their original future in VideoPageController.
    if (previous != null) {
      previous.cancel();
      previous.stopPlayer();
      progress.resetSamples();
    }
  }

  final VideoPageController page;
  final PlayerController player;
  final RoomProgress progress;
  final bool Function() isMounted;
  final void Function(Timer) onTick;
  final int sessionId;
  final bool requireFirstFrame;

  /// Overrides NativePlayer.getProperty for offline probes. Non-native Players
  /// retain their controller's first-frame contract when no probe is supplied.
  final Future<String> Function(String)? mpvVideoOutputProbe;
  final _elapsed = Stopwatch()..start();
  Timer? _firstFrameTimer;
  Timer? _videoOutputTimer;
  final _videoOutputSubscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool _cancelled = false;
  bool _ownsResources = false;
  bool mpvFrameReady = false;
  bool usesSoftware = false;
  VoidCallback? onMpvStartFailure;
  VoidCallback? invalidateStream;
  final _historySubscriptions = <StreamSubscription<dynamic>>[];

  int? _playingSeekSerial;
  bool _requestedNext = false;
  bool _suppressLead = false;

  // Dragging or reconnecting into the credits must not immediately skip them.
  // A subsequent normal approach to the boundary arms it again.
  void interruptProgress() {
    _playingSeekSerial = null;
    _suppressLead = true;
  }

  Future<void>? _checkLead(
    RoomInterface link,
    Duration position,
    Duration duration,
  ) {
    final seconds = link.autoNext?.leadSeconds ?? 0;
    if (seconds <= 0 || duration <= Duration.zero) return null;
    final boundary = duration - Duration(seconds: seconds);
    if (boundary <= Duration.zero) return null;
    final start = Duration(seconds: player.playback.startOffset);
    if (position < boundary) {
      _suppressLead = false;
      return null;
    }
    if (_suppressLead ||
        position <= Duration.zero ||
        (start > Duration.zero &&
            (start >= boundary ||
                start >= duration - nearEndWatchedThreshold))) {
      return null;
    }
    return _requestNext(link);
  }

  // Media3 reports STATE_ENDED on multiple snapshots. Only a playing sample
  // from the same seek can arm EOF. A rejected EOF stays inert until playback
  // actually resumes, even if permissions or connectivity change.
  Future<void>? handleMedia3Progress(
    RoomInterface link, {
    required bool Function() autoPlayNext,
  }) {
    if (_requestedNext || !active) return null;
    final state = player.playback;
    final native = state.media3;
    if (player.seeking.hasActiveInteractiveSeek ||
        link.service.recovering.value) {
      interruptProgress();
      return null;
    }
    if (native == null ||
        native.blocked ||
        native.isLive ||
        !native.wantsPlay ||
        !native.frameReady ||
        !native.startupComplete ||
        state.loading) {
      _playingSeekSerial = null;
      return null;
    }
    if (!state.completed) {
      if (!native.ready ||
          !state.playing ||
          native.positionSeekSerial != native.seekSerial) {
        return null;
      }
      if ((_playingSeekSerial ?? 0) != native.seekSerial) interruptProgress();
      _playingSeekSerial = native.seekSerial;
      return _checkLead(link, native.position, state.duration);
    }
    final playingSerial = _playingSeekSerial;
    _playingSeekSerial = null;
    if (playingSerial != native.seekSerial ||
        state.resumedNearEnd ||
        native.position <= Duration.zero ||
        state.duration - native.position > const Duration(seconds: 1) ||
        !autoPlayNext()) {
      return null;
    }

    return _requestNext(link);
  }

  Future<void>? handleMpvProgress(
    RoomInterface link, {
    required Duration position,
    required Duration duration,
    required bool playing,
    required bool completed,
    required bool Function() autoPlayNext,
  }) {
    if (!active ||
        _requestedNext ||
        link.isLive ||
        player.playback.loading ||
        (requireFirstFrame && !mpvFrameReady)) {
      return null;
    }
    if (player.seeking.hasActiveInteractiveSeek ||
        link.service.recovering.value) {
      interruptProgress();
      return null;
    }
    if (!completed) {
      if (!playing) return null;
      _playingSeekSerial = 0;
      return _checkLead(link, position, duration);
    }
    final armed = _playingSeekSerial != null;
    _playingSeekSerial = null;
    if (!armed ||
        !autoPlayNext() ||
        duration <= Duration.zero ||
        position <= Duration.zero ||
        duration - position > const Duration(seconds: 1) ||
        player.playback.resumedNearEnd) {
      return null;
    }
    return _requestNext(link);
  }

  Future<void>? _requestNext(RoomInterface link) {
    final Room room;
    try {
      // Revalidate the account, selection generation and control permission.
      room = link.current(control: true);
    } on StateError {
      return null;
    }
    if (!room.isPlaying ||
        room.playback['isLive'] == true ||
        room.currentFile?['isLive'] == true) {
      return null;
    }
    final current = page.playbackEpisode;
    if ((road: current.road, episode: current.episode) != link.currentEpisode) {
      return null;
    }
    final next = page.adjacentEpisode(current, forward: true);
    if (next == null) return null;
    _requestedNext = true;
    // The shared roomOpen callback flushes history before playFile/playParty.
    return page.changeEpisode(
      next.episode,
      currentRoad: next.road,
      playerController: player,
    );
  }

  void watchMpvProgress(
    RoomInterface link,
    void Function({bool paused, bool completed}) sample,
  ) {
    final mpv = player.playback.mediaPlayer;
    if (mpv == null) return;
    bool current() => active && player.playback.isCurrentPlayer(mpv);
    void check({bool completed = false}) {
      final state = mpv.state;
      unawaited(
        handleMpvProgress(
          link,
          position: state.position,
          duration: state.duration,
          playing: state.playing && !state.buffering,
          completed: completed || state.completed,
          autoPlayNext: () => GStorage.getSetting(SettingsKeys.autoPlayNext),
        ),
      );
    }

    _historySubscriptions.addAll([
      mpv.stream.position.listen((_) {
        if (!current()) return;
        sample();
        check();
      }),
      mpv.stream.playing.listen((playing) {
        if (current() && !playing) sample(paused: !mpv.state.buffering);
      }),
      mpv.stream.completed.listen((completed) {
        if (!current() || !completed) return;
        sample(completed: true);
        check(completed: true);
      }),
    ]);
  }

  bool get active =>
      !_cancelled &&
      isMounted() &&
      page.isPlaybackSessionActive(sessionId) &&
      !player.isClosed;

  void cancel() {
    _cancelled = true;
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
    _stopVideoOutputGuard();
    _timer?.cancel();
    for (final subscription in _historySubscriptions) {
      unawaited(subscription.cancel());
    }
    _historySubscriptions.clear();
  }

  void _stopVideoOutputGuard() {
    _videoOutputTimer?.cancel();
    _videoOutputTimer = null;
    for (final subscription in _videoOutputSubscriptions) {
      unawaited(subscription.cancel());
    }
    _videoOutputSubscriptions.clear();
  }

  void startMonitoring() {
    if (active) _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!active) {
        timer.cancel();
        return;
      }
      onTick(timer);
    });
  }

  bool _startingSoftware = false;
  bool get startingSoftware => _startingSoftware;
  Future<void>? _softwareStart;

  // Duplicate failures share one open, including during the handoff.
  Future<void> startSoftware(
    RoomInterface link,
    PlaybackInitParams params, {
    Map? before,
    Duration? position,
    MpvFallbackMode mode = MpvFallbackMode.software,
  }) => _softwareStart ??= _startSoftware(link, params, before, position, mode);

  Future<void> _startSoftware(
    RoomInterface link,
    PlaybackInitParams params,
    Map? before,
    Duration? position,
    MpvFallbackMode mode,
  ) async {
    if (!active) return;
    _startingSoftware = true;
    usesSoftware = true;
    interruptProgress();
    final log = VideoLog.instance;
    var opening = false;
    try {
      final initial = link.current();
      var startMs = params.startPositionMs ?? params.offset * 1000;
      if (before != null && position != null) {
        startMs = identical(before, initial.playback)
            ? position.inMilliseconds
            : link.targetPositionMs(initial);
      }
      if (params.isLive || startMs < 0) startMs = 0;
      final label = mode == MpvFallbackMode.dolbyVisionProfile5
          ? '杜比视界 Profile 5 (gpu + IPT-PQ-C2)'
          : mode == MpvFallbackMode.dolbyVision
          ? '杜比视界 (gpu + bt.2390)'
          : '软解';
      log.add('MPV $label打开 · 起点 $startMs ms · 房间播放=${initial.isPlaying}');
      opening = true;
      await initialize(
        params.copyWith(startPositionMs: startMs, mpvFallbackMode: mode),
        software: true,
      );
      if (!active) return;
      final media = player.playback.mediaPlayer!;
      bool current() => active && player.playback.isCurrentPlayer(media);
      var applied = Duration(milliseconds: startMs);
      var seekFailed = false;
      player.playback.startOffset = applied.inSeconds;
      while (current()) {
        final room = link.current();
        if (!params.isLive) {
          // Position can still be zero during probing. Media.start already
          // carries the initial target. Only seek for a newer room clock.
          final target = identical(room.playback, initial.playback)
              ? Duration(milliseconds: startMs)
              : Duration(milliseconds: link.targetPositionMs(room));
          if (!seekFailed && target != applied) {
            try {
              await _waitForMpvDuration(timeout: const Duration(seconds: 3));
              if (!current()) return;
              if (!identical(room.playback, link.current().playback)) continue;
              await media.seek(target).timeout(const Duration(seconds: 3));
              if (!current()) return;
              applied = target;
              player.playback.startOffset = target.inSeconds;
              log.add('MPV 跳转已提交 · ${target.inMilliseconds} ms');
            } catch (error) {
              if (!current()) return;
              // A stream of room samples must not restart the duration wait.
              // Normal clock sync can retry after playback has started.
              seekFailed = true;
              log.add(
                'MPV 跳转${error is TimeoutException ? "超时" : "失败"} · 继续按房间状态起播',
                level: NetworkLogLevel.warning,
              );
            }
          }
          if (!identical(room.playback, link.current().playback)) continue;
          await player.setPlaybackSpeed(
            (room.playback['playbackRate'] as num?)?.toDouble() ?? 1,
          );
          if (!current()) return;
        }
        final latest = link.current();
        if (!identical(room.playback, latest.playback)) continue;
        final play = latest.isPlaying && !player.playback.backgroundPaused;
        if (play != media.state.playing) {
          await (play ? media.play() : media.pause());
          if (!current()) return;
          if (play != (latest.isPlaying && !player.playback.backgroundPaused)) {
            continue;
          }
        }
        if (!identical(latest.playback, link.current().playback)) continue;
        player.syncPlaybackState();
        log.add('MPV $label起播 · 房间播放=${latest.isPlaying} · ${_mpvStatus()}');
        return;
      }
    } catch (_) {
      if (opening && active && !mpvFrameReady) onMpvStartFailure?.call();
      rethrow;
    } finally {
      _startingSoftware = false;
    }
  }

  String _mpvStatus() =>
      '播放=${player.playback.playing} · 缓冲=${player.playback.isBuffering} · '
      '${player.debug.playerWidth}×${player.debug.playerHeight} · 位置 ${player.playback.currentPosition.inMilliseconds} ms';

  Future<void> initialize(
    PlaybackInitParams params, {
    bool software = false,
  }) async {
    if (software) {
      _timer?.cancel();
      progress.resetSamples();
      if (Platform.isAndroid) MediaKit.ensureInitialized();
      params = params.copyWith(
        useMedia3: false,
        forceSoftwareDecode:
            params.mpvFallbackMode != MpvFallbackMode.dolbyVision &&
            params.mpvFallbackMode != MpvFallbackMode.dolbyVisionProfile5,
        mpvFallbackMode: params.mpvFallbackMode ?? MpvFallbackMode.software,
        autoPlay: false,
        offset: 0,
      );
    }
    final mpvClock = Stopwatch()..start();
    _ownsResources = true;
    final ready = await player
        .init(params)
        .timeout(const Duration(seconds: 35));
    if (!active) return;
    if (!ready) throw StateError('初始化失败');
    if (player.playback.usingMedia3) return;
    if (player.playback.backgroundPaused) {
      await player.playback.setPrefetchSuspended(true);
      if (!active) return;
    }
    final output = player.playback.videoController;
    if (output == null) throw StateError('无画面输出');
    if (params.audioUrl case final audio? when software || Platform.isIOS) {
      final mpv = player.playback.mediaPlayer!;
      await _waitForMpvDuration();
      if (!active) return;
      await mpv.setAudioTrack(AudioTrack.uri(audio));
      if (!active) return;
    }

    // Mounting the room surface depends on roomOpen returning. Observe the
    // frame asynchronously, independently of the audio/progress clock.
    const label = 'MPV';
    final initializedAt = mpvClock.elapsedMilliseconds;
    VideoLog.instance.add('$label 初始化完成 · 等待首帧 · 初始化 $initializedAt ms');
    bool current() =>
        active && identical(output, player.playback.videoController);
    if (requireFirstFrame) {
      final timeout = software
          ? RoomProgress.softwareTimeout
          : const Duration(seconds: 20);
      // A suspended output may not render a frame until the app returns.
      var remaining = timeout.inSeconds;
      _firstFrameTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!current()) return timer.cancel();
        if (!player.playback.backgroundPaused && --remaining == 0) {
          _failMpv(firstFrame: true, timedOut: true);
        }
      });
    }
    final media = player.playback.mediaPlayer!;
    void failOutput() {
      if (current() && !mpvFrameReady) {
        _failMpv(firstFrame: true, timedOut: false);
      }
    }

    if (requireFirstFrame) {
      _videoOutputSubscriptions.addAll([
        media.stream.log.listen((event) {
          if (isMpvVideoOutputFailure(
            event.text,
            prefix: event.prefix,
            level: event.level,
          )) {
            failOutput();
          }
        }),
        media.stream.error.listen((event) {
          if (isMpvVideoOutputFailure(event)) failOutput();
        }),
      ]);
      if (player.playback.mpvVideoOutputFailed) {
        failOutput();
        return;
      }
    }
    void frameReady() {
      if (!current()) return;
      if (requireFirstFrame && player.playback.mpvVideoOutputFailed) {
        failOutput();
        return;
      }
      mpvFrameReady = true;
      player.playback.markMpvFrameReady();
      _firstFrameTimer?.cancel();
      _firstFrameTimer = null;
      _stopVideoOutputGuard();
      VideoLog.instance.add(
        '$label 首帧就绪 · 等待 ${mpvClock.elapsedMilliseconds - initializedAt} ms · ${_mpvStatus()}',
        level: NetworkLogLevel.success,
      );
    }

    unawaited(
      Future<void>.sync(() => output.waitUntilFirstFrameRendered).then(
        (_) async {
          if (!current()) return;
          if (!requireFirstFrame) {
            frameReady();
            return;
          }
          final platform = media.platform;
          final read =
              mpvVideoOutputProbe ??
              (platform is NativePlayer ? platform.getProperty : null);
          if (read == null) {
            frameReady();
            return;
          }
          // Android's controller future only confirms SetSurfaceSize. Require
          // the *active* VO and output dimensions to stay configured across
          // two samples, allowing initialization errors to drain meanwhile.
          var checking = false;
          var configuredSamples = 0;
          Future<void> check() async {
            if (!current()) {
              _stopVideoOutputGuard();
              return;
            }
            if (checking) return;
            checking = true;
            try {
              final values = await Future.wait([
                for (final key in [
                  'vo-configured',
                  'current-vo',
                  'video-out-params/w',
                  'video-out-params/h',
                ])
                  read(key),
              ]).timeout(const Duration(milliseconds: 500));
              if (!current()) return;
              final vo = values[1].trim().toLowerCase();
              final configured =
                  values[0] == 'yes' &&
                  vo.isNotEmpty &&
                  vo != 'null' &&
                  vo != 'no' &&
                  (int.tryParse(values[2]) ?? 0) > 0 &&
                  (int.tryParse(values[3]) ?? 0) > 0;
              configuredSamples = configured ? configuredSamples + 1 : 0;
              if (configuredSamples >= 2) frameReady();
            } catch (_) {
              // An unavailable/unconfigured native property is not proof of a
              // frame. Keep the existing first-frame watchdog armed.
              configuredSamples = 0;
            } finally {
              checking = false;
            }
          }

          _videoOutputTimer = Timer.periodic(
            const Duration(milliseconds: 100),
            (_) => unawaited(check()),
          );
          await check();
        },
        onError: (Object error) {
          if (current() && requireFirstFrame) {
            _failMpv(firstFrame: true, timedOut: error is TimeoutException);
          }
        },
      ),
    );
  }

  Future<void> _waitForMpvDuration({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final mpv = player.playback.mediaPlayer!;
    if (mpv.state.duration <= Duration.zero) {
      await mpv.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(timeout);
    }
  }

  void _failMpv({
    required bool firstFrame,
    required bool timedOut,
    bool stalled = false,
  }) {
    if (!active) return;
    if (!mpvFrameReady) onMpvStartFailure?.call();
    invalidateStream?.call();
    cancel();
    player.playback.loading = true;
    stopPlayer();
    page.failRoomMpv(
      sessionId,
      firstFrame: firstFrame,
      timedOut: timedOut,
      stalled: stalled,
    );
    final stage = stalled
        ? '播放'
        : firstFrame
        ? '首帧'
        : '初始化';
    VideoLog.instance.add(
      'MPV $stage${timedOut ? '超时' : '失败'}',
      level: NetworkLogLevel.error,
    );
  }

  void stopPlayer() {
    if (!_ownsResources) return;
    _ownsResources = false;
    // stop invalidates the initialization synchronously. Native cleanup can
    // continue in the release queue while the retry button is already usable.
    unawaited(
      player.stop().catchError((Object _) {
        if (active) {
          VideoLog.instance.add('播放资源释放异常', level: NetworkLogLevel.warning);
        }
      }),
    );
  }

  void failMedia3(String reason) {
    if (!active) return;
    cancel();
    player.playback.loading = true;
    stopPlayer();
    page.failRoomMedia3(sessionId, reason);
    VideoLog.instance.add(
      'Media3 播放失败 · $reason · 等待手动刷新',
      level: NetworkLogLevel.error,
    );
  }
}

/// Lives above the loading placeholder, including the Media3 → MPV handoff.
class RoomPlaybackLifecycle with WidgetsBindingObserver {
  RoomPlaybackLifecycle(
    this.player, {
    required this.allowBackground,
    required this.onResume,
  }) {
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    final initial = binding.lifecycleState;
    if (initial != null) didChangeAppLifecycleState(initial);
  }

  final PlayerController player;
  final bool Function() allowBackground;
  final VoidCallback onResume;
  int _generation = 0;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) return;
    final paused = state != AppLifecycleState.resumed && !allowBackground();
    final playback = player.playback;
    if (paused == playback.backgroundPaused) return;
    playback.backgroundPaused = paused;
    final ticket = ++_generation;
    unawaited(
      _apply(paused).whenComplete(() {
        if (!paused && ticket == _generation) onResume();
      }),
    );
  }

  Future<void> _apply(bool paused) async {
    final playback = player.playback;
    final native = playback.media3;
    if (paused) {
      playback.playing = false;
      player.danmaku.syncCanvas(false);
    }
    if (native != null) {
      await Future.wait([
        native.setSuspended(paused),
        if (paused) playback.restoreMedia3BaseSpeed(),
      ]);
    } else {
      final prefetch = playback.setPrefetchSuspended(paused);
      final media = playback.mediaPlayer;
      if (paused && media != null) {
        try {
          await media.pause();
        } catch (_) {
          // The old player can already have been released during a handoff.
        }
      }
      await prefetch;
    }
  }

  void dispose() {
    _generation++;
    WidgetsBinding.instance.removeObserver(this);
  }
}

class _Session extends StatefulWidget {
  final VoidCallback onBack;
  final VideoFullscreenController fullscreen;
  const _Session(Key key, this.host, this.shaders, this.onBack, this.fullscreen)
    : super(key: key);
  final RoomVideo host;
  final ShaderAssetService shaders;
  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  late final repo = HistoryRepository();
  late final history = HistoryController(repo);
  late final downloads = DownloadRepository();
  late final manager = DownloadManager();
  late final download = DownloadController(
    downloads,
    manager,
    PluginsController(),
  );
  late final page = VideoPageController(
    history,
    downloads,
    manager,
    fullscreen: widget.fullscreen,
  );
  late final player = PlayerController(
    widget.shaders,
    download,
    AudioController(),
  );
  late final OnlineVideoPlaybackArgs args;
  late final RoomInterface link;
  late final RoomPlaybackLifecycle lifecycle;
  @override
  void initState() {
    super.initState();
    final r = widget.host.room, file = r.currentFile!;
    final workId = RoomInterface.workId(file);
    final items = r.files
        .where(
          (f) =>
              r.isCurrent(f) ||
              (r.party == null &&
                  f['party'] != true &&
                  f['directory'] != true &&
                  f['unavailable'] != true &&
                  (file['isLive'] == true
                      ? f['isLive'] == true
                      : workId != null && workId == RoomInterface.workId(f))),
        )
        .toList();
    link = RoomInterface(widget.host.service ?? AuthService.instance, r, items);
    lifecycle = RoomPlaybackLifecycle(
      player,
      allowBackground: () =>
          GStorage.getSetting(SettingsKeys.backgroundPlayback),
      onResume: () {
        _playbackIntentAt = null;
        _intentTimer?.cancel();
        reconnect();
      },
    );
    final auth = link.service, account = link.service.accountScope;
    if (account != null) {
      if (r.party case final party?) {
        player.roomFavorite = PartyFavoriteButton(
          source: party,
          current: () =>
              mounted &&
              auth.signedIn.value &&
              auth.accountScope == account &&
              link.selectedRoom != null,
          liveDetail: () => link.liveDetail,
          videoDetail: () => link.videoDetail,
          networkSession: () => link.networkSession,
        );
      }
      player.watchAlbumAccount = account;
      player.isWatchAlbumAccountCurrent = () =>
          auth.signedIn.value && auth.accountScope == account;
      player.watchAlbumAccountChanges = Listenable.merge([
        auth.signedIn,
        auth.room,
      ]);
      player.recordRoomFrame = () => _recordFrame(account);
    }
    if (Platform.isAndroid) timeline.observePlayback(r.playback);
    _lastDanmakuSequence = link.service.danmaku.value.fold<int>(0, (
      max,
      event,
    ) {
      final sequence = (event['_clientSequence'] as num?)?.toInt() ?? 0;
      return sequence > max ? sequence : max;
    });
    args = OnlineVideoPlaybackArgs(
      bangumiItem: BangumiItem.fromJson({
        'id': 0,
        'name': r.title,
        'rating': {},
        'images': <String, String>{},
      }),
      plugin: Plugin.fromTemplate(),
      title: r.title,
      src: '',
      roads: link.fileRoads,
    );
    page.roomHistory = history;
    page.roomLink = link;
    page.roomProfile = MyController(repo, downloads, DanmakuShieldRepository());
    _bindVideoComments(r);
    page.roomBack = () {
      _finishHistory();
      widget.onBack();
    };
    final initial = link.filePosition;
    page.applyPlaybackArgs(args);
    page.resetEpisodeState(episode: initial.episode, road: initial.road);
    page.roomOpen = (episode, road) async {
      if ((road: road, episode: episode) != link.currentEpisode) {
        _flushHistory();
        if (r.party?.video != null || r.party?.isNetwork == true) {
          await link.selectVideoEpisode(episode, road, playParty);
        } else {
          await link.select(
            episode,
            road,
            (room, file) => playFile(room, file, service: link.service),
          );
        }
        return;
      }
      _finishHistory();
      _videoReady = false;
      _videoComments.stop();
      final initialOpen = currentAttempt == null;
      final softwareFallback = RoomSoftwareFallback();
      if (!_automaticReopen) progress.retried = false;
      _automaticReopen = false;
      final attempt = RoomPlaybackAttempt(
        previous: currentAttempt,
        page: page,
        player: player,
        progress: progress,
        isMounted: () => mounted,
        onTick: (timer) {
          final attempt = currentAttempt;
          if (attempt != null) _sampleHistory(attempt);
          final media = player.playback.mediaPlayer;
          if (player.playback.backgroundPaused ||
              link.service.recovering.value) {
            progress.resetSamples();
            return;
          }
          final native = player.playback.media3;
          // A new target might have arrived before the timeline was seekable.
          if (native != null &&
              native.seekable &&
              player.playback.isBuffering &&
              timeline.hasNewMedia3Target(widget.host.room)) {
            reconnect();
          }
          if (native != null &&
              (!native.prepared ||
                  native.blocked ||
                  !native.frameReady ||
                  player.seeking.hasActiveInteractiveSeek)) {
            progress.resetSamples();
            return;
          }
          if (native != null && native.ready) {
            reconnect();
          }
          if (native != null && !native.wantsPlay) {
            progress.resetSamples();
            return;
          }
          if (media != null &&
              attempt?.usesSoftware == true &&
              attempt?.mpvFrameReady != true) {
            // The first-frame watchdog owns this phase, even when MPV has
            // not published its initial buffering state yet.
            progress.resetSamples();
            return;
          }
          final stalled = native != null
              ? progress.sampleMedia3(
                  position: native.position,
                  buffer: player.playback.buffer,
                  seekSerial: native.seekSerial,
                  advancing: player.playback.playing,
                  retryingLoad: native.retryingLoad,
                  completed: player.playback.completed,
                  playing: widget.host.room.isPlaying,
                )
              : media != null &&
                    progress.sample(
                      media.state,
                      playing: widget.host.room.isPlaying,
                      software: attempt?.usesSoftware == true,
                    );
          if (media != null &&
              attempt != null &&
              attempt.usesSoftware &&
              const {3, 8, 24}.contains(progress.stalled)) {
            VideoLog.instance.add(
              'MPV 进度停滞 ${progress.stalled} 秒 · ${attempt._mpvStatus()}',
            );
          }
          if (native != null) {
            if (stalled ||
                progress.exhausted ||
                const {3, 8, 15, 24}.contains(progress.stalled)) {
              native.logStall(progress.stalled);
            }
            if (progress.exhausted) {
              attempt?.invalidateStream?.call();
              native.stallFailed();
              return;
            }
            if (stalled) {
              _automaticReopen = true;
              VideoLog.instance.add('Media3 停滞自动重开 · 已使用唯一重试');
            }
          }
          if (attempt?.usesSoftware == true &&
              (stalled || progress.exhausted)) {
            attempt?._failMpv(firstFrame: false, timedOut: true, stalled: true);
            return;
          }
          if (stalled) {
            attempt?.invalidateStream?.call();
            timer.cancel();
            unawaited(
              page.changeEpisode(
                initial.episode,
                currentRoad: initial.road,
                playerController: player,
              ),
            );
          }
        },
      );
      currentAttempt = attempt;
      player.onMedia3Failure = null;
      player.onMpvError = null;
      player.onMedia3Sync = null;
      player.onMedia3Progress = null;
      _intentTimer?.cancel();
      _playbackIntentAt = null;
      timeline.invalidate();
      unawaited(player.playback.restoreMedia3BaseSpeed());
      final log = VideoLog.instance;
      final elapsed = attempt._elapsed;
      bool active() => attempt.active;

      final hints = PlaybackCodecHints.shared;
      final hintScope = PlaybackCodecHints.roomScope(
        link.scope,
        link.snapshot.data['generation'],
      );
      Object? resolvedFileId;
      final hintFile = <String, Object?>{};
      bool canRemember() =>
          hintScope != null &&
          resolvedFileId != null &&
          link.snapshot.party == null;
      void clearRememberedSource() {
        if (link.selectedRoom != null && canRemember()) {
          unawaited(hints.clearHint(hintScope!, hintFile));
        }
      }

      if (r.party == null) {
        attempt.invalidateStream = () {
          if (link.selectedRoom case final room?) {
            link.service.invalidateRoomStream(room);
          }
        };
        player.onMpvError = (reason) {
          if (active() && roomStreamNeedsRefresh(reason)) {
            attempt.invalidateStream?.call();
          }
        };
      }
      log.add('开始解析房间片源');
      var stage = '片源解析';
      try {
        final params = await link
            .resolve(
              bangumiId: 0,
              startPosition: Platform.isAndroid
                  ? (room) => active() ? timeline.media3StartPosition(room) : 0
                  : null,
              onResolvedFile: (id) => resolvedFileId = id,
            )
            .timeout(link.resolveTimeout);
        if (!active()) return;
        hintFile['fileId'] = resolvedFileId;
        final eligibleForMedia3 = params.useMedia3 && Platform.isAndroid;
        final rememberedMode =
            eligibleForMedia3 && !params.isLive && canRemember()
            ? hints.preferredMpvMode(hintScope!, hintFile)
            : null;
        final remembered = rememberedMode != null;
        if (remembered) {
          log.add(
            rememberedMode == MpvFallbackMode.dolbyVisionProfile5
                ? '命中杜比视界 Profile 5 记忆 · 跳过 Media3 试播，启用 IPT-PQ-C2'
                : rememberedMode == MpvFallbackMode.dolbyVision
                ? '命中杜比视界记忆 · 跳过 Media3 试播，启用 bt.2390'
                : '命中软解记忆 · 跳过 Media3 试播，直接启 MPV 软解',
          );
          attempt.onMpvStartFailure = clearRememberedSource;
        }
        final native = eligibleForMedia3 && !remembered;
        _startHistory(attempt, params.isLive);
        stage = native ? 'Media3 初始化' : 'MPV 初始化';
        log.add('解析成功 · ${elapsed.elapsedMilliseconds} ms · $stage');
        if (native) {
          player.onMedia3Failure = (reason) {
            if (!active() || link.selectedRoom == null) return;
            if (roomStreamNeedsRefresh(reason)) {
              attempt.invalidateStream?.call();
            }
            if (_isCurrentSelection() && softwareFallback.claim(reason)) {
              final mode =
                  player.playback.media3?.mpvFallbackMode ??
                  MpvFallbackMode.software;
              if (!params.isLive && canRemember()) {
                unawaited(
                  hints.markPreferSoftware(hintScope!, hintFile, mode: mode),
                );
                attempt.onMpvStartFailure = clearRememberedSource;
              }
              log.add(
                mode == MpvFallbackMode.dolbyVisionProfile5
                    ? 'Media3 不支持杜比视界 (Profile 5)，自动切换 MPV 硬解 + IPT-PQ-C2 色彩映射播放'
                    : mode == MpvFallbackMode.dolbyVision
                    ? 'Media3 不支持杜比视界，自动切换 MPV 硬解 + bt.2390 播放'
                    : 'Media3 不支持当前编码/容器，自动切换软解播放',
              );
              unawaited(_switchToSoftware(attempt, params, mode));
              return;
            }
            _finishHistory();
            timeline.invalidate();
            _videoReady = false;
            _videoComments.stop();
            attempt.failMedia3(reason);
          };
          player.onMedia3Progress = (paused) {
            if (!active()) return;
            _sampleHistory(attempt, paused: paused);
            unawaited(
              attempt.handleMedia3Progress(
                link,
                autoPlayNext: () =>
                    GStorage.getSetting(SettingsKeys.autoPlayNext),
              ),
            );
          };
          player.onMedia3Sync = () {
            if (!active()) return;
            timeline.media3Ready(position: player.playback.media3?.position);
            reconnect();
          };
        }
        final requestPlay =
            !player.playback.backgroundPaused &&
            (initialOpen || !Platform.isAndroid) &&
            !params.autoPlay &&
            link.service.canControl(link.current());
        if (remembered) {
          await attempt.startSoftware(link, params, mode: rememberedMode);
        } else {
          await attempt.initialize(
            requestPlay ? params.copyWith(autoPlay: true) : params,
          );
        }
        if (!active()) return;
        _videoReady = true;
        _videoEnabled();
        if (requestPlay &&
            !player.playback.backgroundPaused &&
            !link.current().isPlaying) {
          _markPlaybackIntent();
          await command(link.service, link.current(control: true), 'play');
          if (!active()) return;
        }
        if (native) {
          // VideoPage mounts the platform view only after roomOpen returns.
          // prepare/open starts from onPlatformViewCreated, never await it here.
          log.add('Media3 初始化完成 · 等待画面挂载');
          attempt.startMonitoring();
          return;
        }
      } catch (error) {
        if (!active()) return;
        if (stage == 'MPV 初始化' ||
            roomStreamNeedsRefresh(error) ||
            (error is SourceFailure &&
                const {403, 410}.contains(error.status))) {
          attempt.invalidateStream?.call();
        }
        log.add(
          '$stage失败 · ${error is TimeoutException ? "超时" : VideoLog.issue(error)}',
          level: NetworkLogLevel.error,
        );
        _finishHistory();
        _videoReady = false;
        _videoComments.stop();
        attempt.cancel();
        attempt.stopPlayer();
        rethrow;
      }
      await _monitorMpv(attempt, syncNow: !attempt.usesSoftware);
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(
          page.changeEpisode(
            initial.episode,
            currentRoad: initial.road,
            playerController: player,
          ),
        );
        if (r.party?.video != null || r.party?.isNetwork == true) {
          unawaited(() async {
            try {
              final list = await link.loadVideoEpisodes();
              if (!mounted || list == null) return;
              page.replaceRoomEpisodeList(
                list.roads,
                current: VideoEpisodeSelection(
                  episode: list.position.episode,
                  road: list.position.road,
                ),
              );
            } catch (_) {
              // Detail is optional. Playback can already open from the room ID.
            }
          }());
        }
      }
    });
    player.onRoomSeekEnded = () {
      if (timeline.needsRealignment) reconnect();
    };
    player.roomCommand = (action, seconds, rate) async {
      if (!mounted) return;
      final attempt = currentAttempt;
      if (action == 'seek') attempt?.interruptProgress();
      try {
        await timeline.handlePlayerCommand(
          player,
          action,
          seconds,
          rate,
          _markPlaybackIntent,
        );
      } catch (_) {
        if (mounted && identical(attempt, currentAttempt)) {
          _playbackIntentAt = null;
          reconnect();
        }
      }
    };

    player.onHistoryBoundary = () => _flushHistory();
    link.service.danmaku.addListener(receive);
    link.service.recovering.addListener(reconnect);
    player.roomSend = link.send;
  }

  Future<void> _switchToSoftware(
    RoomPlaybackAttempt attempt,
    PlaybackInitParams params,
    MpvFallbackMode mode,
  ) async {
    final state = player.playback;
    final native = state.media3;
    if (!attempt.active || native == null || attempt.startingSoftware) return;
    final before = link.current().playback;
    final position = native.startupComplete || native.position > Duration.zero
        ? native.position
        : Duration(
            milliseconds: params.startPositionMs ?? params.offset * 1000,
          );
    player.onMedia3Failure = null;
    player.onMedia3Sync = null;
    player.onMedia3Progress = null;
    timeline.invalidate();
    _intentTimer?.cancel();
    _playbackIntentAt = null;
    state.loading = true;
    try {
      await attempt.startSoftware(
        link,
        params,
        before: before,
        position: position,
        mode: mode,
      );
      if (!attempt.active) return;
      await _monitorMpv(attempt, syncNow: false);
    } catch (error) {
      if (!attempt.active) return;
      _finishHistory();
      _videoReady = false;
      _videoComments.stop();
      attempt._failMpv(firstFrame: false, timedOut: error is TimeoutException);
    }
  }

  Future<void> _monitorMpv(
    RoomPlaybackAttempt attempt, {
    bool syncNow = true,
  }) async {
    await buffering?.cancel();
    if (!attempt.active) return;
    attempt.watchMpvProgress(link, ({
      bool paused = false,
      bool completed = false,
    }) {
      _sampleHistory(attempt, paused: paused, completed: completed);
    });
    _sampleHistory(attempt);
    buffering = player.playback.mediaPlayer?.stream.buffering.distinct().listen(
      (value) {
        if (!value && attempt.active) reconnect();
      },
    );
    if (syncNow) await sync();
    attempt.startMonitoring();
  }

  Future<WatchAlbumPhoto?> _recordFrame(String account) async {
    final attempt = currentAttempt;
    final native = player.playback.media3;
    final mpv = Platform.isIOS ? player.playback.mediaPlayer : null;
    if (attempt == null || (native == null && mpv == null)) return null;
    bool current() =>
        mounted &&
        attempt.active &&
        identical(attempt, currentAttempt) &&
        identical(native, player.playback.media3) &&
        (mpv == null || identical(mpv, player.playback.mediaPlayer)) &&
        !player.playback.loading &&
        !player.seeking.hasActiveInteractiveSeek &&
        link.service.accountScope == account &&
        _isCurrentSelection();
    if (!current()) return null;
    final Map<Object?, Object?>? frame;
    if (mpv != null) {
      final position = mpv.state.position.inMilliseconds;
      final jpeg = await mpv.screenshot();
      if (jpeg == null || jpeg.isEmpty || !current()) return null;
      frame = await WatchAlbumPlatform.storeFrame(jpeg, position);
    } else {
      frame = await native!.captureFrame();
    }
    if (frame?['path'] case final String path) {
      var saved = false;
      try {
        if (!current()) return null;
        final room = link.snapshot;
        final file = room.currentFile;
        final title = watchDisplayTitle(room.title);
        final photo = WatchAlbumPhoto.capture(
          path: path,
          width: frame!['width'] as int,
          height: frame['height'] as int,
          title: title,
          workTitle: albumWorkTitle(
            watchDisplayTitle(file?['workTitle'], fallback: title),
          ),
          sourceKind: room.party?.video != null
              ? 'bili'
              : room.party?.isLive == true ||
                    file?['isLive'] == true ||
                    room.playback['isLive'] == true
              ? 'live'
              : 'drive',
          roomId: room.id,
          positionMs: frame['positionMs'] as int,
        );
        saved = await WatchAlbumStore.instance.add(
          account,
          photo,
          isCurrent: current,
        );
        return saved ? photo : null;
      } finally {
        if (!saved) await WatchAlbumPlatform.deleteFrame(path);
      }
    }
    return null;
  }

  WatchHistoryWriter? _historyWriter;

  bool _isCurrentSelection() {
    try {
      link.current();
      return true;
    } on StateError {
      return false;
    }
  }

  void _startHistory(RoomPlaybackAttempt attempt, bool isLive) {
    final cache = link.scope, account = link.service.accountScope;
    final room = link.snapshot;
    final file = room.currentFile;
    if (cache == null || account == null || file == null || isLive) return;
    final party = room.party;
    final cover = party == null
        ? null
        : PartyCovers.shared.watch(
            party,
            auth: link.service.biliAuth,
            douyinAuth: link.service.douyinAuth,
          );
    final media = WatchMedia.forFile(
      cacheScope: cache,
      roomId: room.id,
      file: file,
      title: room.title,
      sourceKind: party?.isNetwork == true
          ? 'network'
          : switch (party?.isLive) {
              true => 'live',
              false => 'bili',
              null => null,
            },
      coverUrl: cover?.value,
    );
    if (media == null) return;
    _historyWriter = WatchHistoryWriter(
      store: WatchHistoryStore.instance,
      accountScope: account,
      media: media,
      isLive: isLive,
      resolveCover: cover == null ? null : () => cover.value,
      isCurrent: () =>
          attempt.active &&
          link.service.accountScope == account &&
          _isCurrentSelection(),
    );
  }

  void _saveHistory(Future<void>? save) {
    unawaited(
      save?.catchError((Object _) {
        VideoLog.instance.add('保存观影历史失败', level: NetworkLogLevel.warning);
      }),
    );
  }

  void _sampleHistory(
    RoomPlaybackAttempt attempt, {
    bool paused = false,
    bool completed = false,
  }) {
    final writer = _historyWriter;
    final room = link.service.room.value;
    if (writer == null ||
        room?.playback['isLive'] == true ||
        room?.currentFile?['isLive'] == true ||
        !identical(attempt, currentAttempt) ||
        player.playback.loading ||
        player.seeking.hasActiveInteractiveSeek) {
      return;
    }
    final playback = player.playback;
    final native = playback.media3;
    final duration = playback.playerDuration.inMilliseconds;
    final ended = completed || playback.playerCompleted;
    _saveHistory(
      writer.sample(
        positionMs:
            (native?.position ?? playback.playerPosition).inMilliseconds,
        durationMs: duration,
        ready: native == null
            ? attempt.mpvFrameReady &&
                  playback.mediaPlayer != null &&
                  (!playback.playerBuffering || ended)
            : native.active &&
                  !native.suspended &&
                  native.prepared &&
                  (native.ready || ended) &&
                  native.frameReady &&
                  native.positionSeekSerial == native.seekSerial,
        playing: playback.playerPlaying,
        paused: paused,
        completed: ended,
      ),
    );
  }

  void _flushHistory() {
    final attempt = currentAttempt;
    if (attempt != null) _sampleHistory(attempt, paused: true);
    _saveHistory(_historyWriter?.flush());
  }

  void _finishHistory() {
    _flushHistory();
    final writer = _historyWriter;
    _historyWriter = null;
    _saveHistory(writer?.close());
  }

  late final VideoDanmaku _videoComments;
  bool _videoReady = false;

  void _videoEnabled() {
    final enabled = link.service.danmakuEnabled.value;
    player.danmaku.setDanmakuEnabled(enabled);
    if (!enabled) {
      _videoComments.stop();
    } else if (_videoReady) {
      final room = link.selectedRoom;
      if (room != null) unawaited(_videoComments.load(room));
    }
  }

  void _checkVideoSelection() {
    if (link.selectedRoom == null) {
      _videoReady = false;
      _videoComments.stop();
    }
  }

  void _bindVideoComments(Room room) {
    final layer = player.danmaku;
    final auth = link.service;
    _videoComments = VideoDanmaku(
      current: () =>
          mounted &&
          _videoReady &&
          currentAttempt?.active == true &&
          auth.danmakuEnabled.value &&
          (room.party?.video != null
              ? link.selectedRoom != null
              : _isCurrentSelection()),
      position: () =>
          player.playback.playerPosition -
          Duration(milliseconds: (layer.timelineOffsetSeconds * 1000).round()),
      positions: player.playback.positionStream,
      clear: () {
        layer.danDanmakus.clear();
        if (layer.roomCanvasReady) layer.canvasController.clear();
      },
      canvasReady: () => layer.roomCanvasReady,
      apply: layer.addDanmakus,
      message: (event) {
        if (!layer.roomCanvasReady ||
            page.roomProfile!.isDanmakuBlocked(event.text)) {
          return;
        }
        layer.canvasController.addDanmaku(
          DanmakuContentItem(
            event.text,
            color: Color(event.color),
            isColorful: true,
            type: switch (event.type) {
              LiveDanmakuType.top => DanmakuItemType.top,
              LiveDanmakuType.bottom => DanmakuItemType.bottom,
              _ => DanmakuItemType.scroll,
            },
          ),
        );
      },
      bili: BiliService.new,
      live: (source) async {
        final site =
            (link.sites ??
            LiveSiteRegistry.defaults(
              localHeaders: auth.biliAuth.apiHeaders,
              douyinLocalHeaders: auth.douyinAuth.apiHeaders,
            ))[source.platform!];
        if (!site.supportsDanmaku) return null;
        final detail =
            link.liveDetail ?? await site.getRoomDetail(source.roomId!);
        return site.createDanmakuClient(detail);
      },
    );
    layer.onRoomCanvasReady = _videoComments.flushCanvas;
    layer.toggleRoomVideo = (value) => auth.danmakuEnabled.value = value;
    layer.setDanmakuEnabled(auth.danmakuEnabled.value);
    if (laneFor(room) == VideoLane.library) {
      layer.roomKeyword = EpisodeQuery.fromFile(room.currentFile!).work;
      layer.selectRoomEpisode = (id) async {
        if (!mounted || !_videoReady || !_isCurrentSelection()) return false;
        if (!auth.danmakuEnabled.value) {
          _videoReady = false;
          auth.danmakuEnabled.value = true;
          _videoReady = true;
          unawaited(
            SharedPreferences.getInstance().then(
              (p) => p.setBool('danmakuEnabled', true),
            ),
          );
        }
        return _videoComments.load(room, manual: id);
      };
    }
    auth.danmakuEnabled.addListener(_videoEnabled);
    auth.room.addListener(_checkVideoSelection);
  }

  final incoming = RoomDanmaku();
  int _lastDanmakuSequence = 0;
  void receive() {
    final events = link.service.danmaku.value;
    final layer = player.danmaku;
    if (!mounted ||
        events.isEmpty ||
        player.playback.loading ||
        !layer.roomCanvasReady) {
      return;
    }
    try {
      final room = link.current();
      final since = _lastDanmakuSequence;
      var nextSequence = since;
      for (final event
          in events
              .where((event) => (event['_clientSequence'] as num? ?? 0) > since)
              .toList(growable: false)) {
        final sequence = (event['_clientSequence'] as num?)?.toInt() ?? since;
        if (sequence > nextSequence) nextSequence = sequence;
        // The room socket only contributes chat. Video comments have exactly
        // one producer, selected by VideoDanmaku for the current source.
        if (event['destination'] != 'chat') continue;
        final item = incoming.accept(
          event,
          room.id,
          room.selection,
          room.playback['fileId'],
        );
        if (item != null &&
            !page.roomProfile!.isDanmakuBlocked(event['text'].toString())) {
          layer.chatCanvas?.addDanmaku(item);
        }
      }
      _lastDanmakuSequence = nextSequence;
    } on StateError {
      // A reconnect or episode change invalidates the previous session.
      return;
    }
  }

  void reconnect() {
    if (link.service.recovering.value) {
      currentAttempt?.interruptProgress();
      unawaited(player.playback.restoreMedia3BaseSpeed());
      return;
    }
    unawaited(sync().catchError((Object _) {}));
  }

  void _markPlaybackIntent() {
    timeline.resetLocalIntent();
    _playbackIntentAt = DateTime.now();
    _intentTimer?.cancel();
    _intentTimer = Timer(const Duration(milliseconds: 1401), reconnect);
  }

  bool _protectsLocalPlaybackIntent() {
    final at = _playbackIntentAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(milliseconds: 1400);
  }

  RoomPlaybackAttempt? currentAttempt;
  bool _automaticReopen = false;
  Timer? _intentTimer;
  final progress = RoomProgress();
  DateTime? _playbackIntentAt;
  late final timeline = RoomTimeline(
    link,
    isBackgroundPaused: () => player.playback.backgroundPaused,
  );
  StreamSubscription<bool>? buffering;
  Future<void> sync() async {
    final media = player.playback.mediaPlayer;
    if (!mounted ||
        player.playback.loading ||
        currentAttempt?.startingSoftware == true) {
      return;
    }
    if (player.playback.usingMedia3) {
      await timeline.syncMedia3Player(
        player,
        protectLocalIntent: _protectsLocalPlaybackIntent(),
      );
      return;
    }
    if (media == null ||
        (timeline.needsRealignment &&
            player.seeking.hasActiveInteractiveSeek)) {
      return;
    }
    final output = player.playback.videoController;
    if (output != null) {
      try {
        await output.platform.future.timeout(const Duration(seconds: 3));
      } catch (_) {
        return;
      }
    }
    if (!mounted ||
        !player.playback.isCurrentPlayer(media) ||
        _protectsLocalPlaybackIntent()) {
      return;
    }
    await timeline.apply(media, player.setPlaybackSpeed);
  }

  @override
  void didUpdateWidget(_Session old) {
    super.didUpdateWidget(old);
    if (widget.host.room != old.host.room) {
      if (Platform.isAndroid) {
        timeline.observePlayback(widget.host.room.playback);
      }
      // Settings and membership events do not carry a new MPV clock.
      if (!player.playback.usingMedia3 &&
          identical(widget.host.room.playback, old.host.room.playback)) {
        return;
      }
      reconnect();
    }
  }

  @override
  void dispose() {
    _finishHistory();
    lifecycle.dispose();
    player.onRoomSeekEnded = null;
    player.onHistoryBoundary = null;
    player.danmaku.onRoomCanvasReady = null;
    link.service.danmakuEnabled.removeListener(_videoEnabled);
    link.service.room.removeListener(_checkVideoSelection);
    _videoReady = false;
    _videoComments.stop();
    link.dispose();
    link.service.danmaku.removeListener(receive);
    link.service.recovering.removeListener(reconnect);
    timeline.invalidate();
    _intentTimer?.cancel();
    unawaited(buffering?.cancel());
    currentAttempt?.cancel();
    page.dispose();
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RoomCollection(
    controller: collection,
    child: VideoPage(
      args: args,
      playerController: player,
      videoPageController: page,
      historyController: history,
      downloadController: download,
      room: widget.host.room,
    ),
  );
  late final collection = CollectController(CollectCrudRepository());
}

Future<void> playParty(
  AuthService auth,
  Room room,
  PartySource source,
) => _logSelection(
  'playParty · ${source.isNetwork ? 'network' : source.platform?.name ?? 'bili'}',
  () => _playParty(auth, room, source),
);

Future<void> _playParty(AuthService auth, Room room, PartySource source) async {
  final scope = auth.cacheScope(room);
  if (scope == null) throw const SourceFailure('NOT_CONNECTED');
  if (!auth.canControl(room)) throw const SourceFailure('FORBIDDEN');
  final accepted = Completer<Room>();
  void check() {
    if (accepted.isCompleted) return;
    final next = auth.room.value;
    if (next == null ||
        auth.cacheScope(room) != scope ||
        auth.recovering.value ||
        !auth.canControl(next)) {
      accepted.completeError(const SourceFailure('STALE_REQUEST'));
    } else if (next.party?.descriptor == source.descriptor &&
        next.selection >= room.selection) {
      accepted.complete(next);
    } else if (next.selection > room.selection) {
      accepted.completeError(const SourceFailure('STALE_SELECTION'));
    }
  }

  await auth.playerRequest(room, 'play-remote', source.fields);
  auth.room.addListener(check);
  auth.recovering.addListener(check);
  try {
    check();
    final next = await accepted.future.timeout(const Duration(seconds: 12));
    if (!next.isPlaying &&
        auth.cacheScope(room) == scope &&
        auth.room.value?.party?.descriptor == source.descriptor) {
      await command(auth, next, 'play');
    }
  } finally {
    auth.room.removeListener(check);
    auth.recovering.removeListener(check);
  }
}
