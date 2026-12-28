import 'kazumi/room_danmaku.dart';
import 'video_log.dart';
import 'kazumi/bean/widget/collect_button.dart';
import 'kazumi/pages/collect/collect_controller.dart';
import 'kazumi/repositories/collect_crud_repository.dart';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:hive_ce/hive.dart';
import 'package:path_provider/path_provider.dart';

import 'room.dart';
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
import 'kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'kazumi/pages/my/my_controller.dart';
import 'kazumi/pages/video/video_controller.dart';
import 'kazumi/pages/video/video_page.dart';
import 'kazumi/pages/video/video_playback_args.dart';
import 'kazumi/modules/bangumi/bangumi_item.dart';
import 'kazumi/room_interface.dart';
import 'kazumi/request/apis/danmaku_api.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:media_kit/media_kit.dart' show MediaKit;

String positionKey(String scope, Map f) =>
    'watch.v1.${jsonEncode([scope, f['work'], f['episodeId'] ?? f['id']])}';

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

// Selection is a proposal. Its ACK can still describe the previous file.
Future<void> playFile(Room r, Map file, {AuthService? service}) async {
  final auth = service ?? AuthService.instance;
  final scope = auth.cacheScope(r);
  if (scope == null || !auth.canControl(r)) throw StateError('无播放权限');
  final id = file['id'];
  if (r.playback['fileId'] == id) {
    await command(
      auth,
      r,
      'play',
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
      ready.completeError(StateError('房间切换'));
      return;
    }
    if (next.selection > r.selection && next.playback['fileId'] == id) {
      ready.complete(next);
      return;
    }
    if (next.selection != r.selection ||
        (vote != null && next.data['activeVote']?['voteId'] != vote)) {
      ready.completeError(StateError('未通过'));
    }
  }

  auth.room.addListener(check);
  auth.recovering.addListener(check);
  try {
    check();
    final current = await ready.future.timeout(const Duration(seconds: 35));
    if (current.isPlaying) return;
    double? seconds;
    if (file['isLive'] != true && (current.playback['currentTime'] ?? 0) == 0) {
      try {
        if (await PlaybackPreferences(auth.accountScope!).read()) {
          seconds = (await SharedPreferences.getInstance()).getDouble(
            positionKey(scope, file),
          );
        }
      } catch (_) {
        /* optional */
      }
    }
    if (auth.cacheScope(r) == scope &&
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
  static Future<ShaderAssetService>? boot;
  static Future<ShaderAssetService> setup() async {
    MediaKit.ensureInitialized();
    Hive.init((await getApplicationSupportDirectory()).path + '/hive');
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
    await shaders.copyShadersToExternalDirectory();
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
        if (s.hasError)
          return Center(
            child: TextButton(
              onPressed: widget.back,
              child: const Text('播放器初始化失败，返回房间'),
            ),
          );
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        return _Session(
          ValueKey((
            r.id,
            r.data['generation'],
            r.selection,
            r.playback['fileId'],
            widget.service,
          )),
          widget,
          s.requireData,
          _back,
        );
      },
    );
  }
}

/// One room open owns its progress timer through the WebView to MPV handoff.
class RoomPlaybackAttempt {
  RoomPlaybackAttempt({
    required this.page,
    required this.player,
    required this.progress,
    required this.isMounted,
    required this.onTick,
    RoomPlaybackAttempt? previous,
    bool? requireFirstFrame,
  }) : sessionId = page.playbackSessionId,
       requireFirstFrame = requireFirstFrame ?? Platform.isAndroid {
    // Only a new room open reaches here. Concurrent requests for the same
    // selection share their original future in VideoPageController.
    if (previous != null) {
      previous.cancel();
      stopPlayer();
    }
  }

  final VideoPageController page;
  final PlayerController player;
  final RoomProgress progress;
  final bool Function() isMounted;
  final void Function(Timer) onTick;
  final int sessionId;
  final bool requireFirstFrame;
  final _elapsed = Stopwatch()..start();
  Timer? _firstFrameTimer;
  Timer? _timer;
  bool _cancelled = false;
  bool _fallbackStarted = false;

  bool get active =>
      !_cancelled &&
      isMounted() &&
      page.isPlaybackSessionActive(sessionId) &&
      !player.isClosed;
  bool get initialActive => active && !_fallbackStarted;

  void cancel() {
    _cancelled = true;
    _firstFrameTimer?.cancel();
    _firstFrameTimer = null;
    _timer?.cancel();
  }

  void startMonitoring() {
    if (initialActive) _startTimer();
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

  Future<void> initialize(PlaybackInitParams params) async {
    final ready = await player
        .init(params)
        .timeout(const Duration(seconds: 35));
    if (!active) return;
    if (!ready) throw StateError('初始化失败');
    if (player.playback.webVideoEnabled) return;
    final output = player.playback.videoController;
    if (output == null) throw StateError('无画面输出');
    if (!requireFirstFrame) return;

    // Mounting the room surface depends on roomOpen returning. Observe the
    // frame asynchronously, independently of the audio/progress clock.
    final label = _fallbackStarted ? 'MPV 回退' : 'MPV';
    VideoLog.instance.add('$label 初始化完成 · 等待首帧');
    bool current() =>
        active && identical(output, player.playback.videoController);
    _firstFrameTimer = Timer(const Duration(seconds: 20), () {
      if (current()) _failMpv(firstFrame: true, timedOut: true);
    });
    unawaited(
      Future<void>.sync(() => output.waitUntilFirstFrameRendered).then(
        (_) {
          if (!current()) return;
          _firstFrameTimer?.cancel();
          _firstFrameTimer = null;
          VideoLog.instance.add(
            '$label 首帧就绪 · ${_elapsed.elapsedMilliseconds} ms',
            level: NetworkLogLevel.success,
          );
        },
        onError: (Object error) {
          if (current()) {
            _failMpv(firstFrame: true, timedOut: error is TimeoutException);
          }
        },
      ),
    );
  }

  void _failMpv({required bool firstFrame, required bool timedOut}) {
    if (!active) return;
    cancel();
    player.playback.loading = true;
    stopPlayer();
    page.failRoomMpv(sessionId, firstFrame: firstFrame, timedOut: timedOut);
    final stage = firstFrame ? '首帧' : '初始化';
    VideoLog.instance.add(
      'MPV $stage${timedOut ? '超时' : '失败'}',
      level: NetworkLogLevel.error,
    );
  }

  void stopPlayer() {
    // stop invalidates the initialization synchronously. Native cleanup can
    // continue in the release queue while the retry button is already usable.
    unawaited(
      player.stop().catchError((Object _) {
        if (active) {
          VideoLog.instance.add('播放器清理失败', level: NetworkLogLevel.warning);
        }
      }),
    );
  }

  Future<void> fallback(
    PlaybackInitParams params,
    String reason, {
    required Future<void> Function() onReady,
  }) async {
    if (!initialActive) return;
    _fallbackStarted = true;
    _timer?.cancel();
    progress.resetSamples();
    final log = VideoLog.instance;
    log.add(
      'WebView 播放失败 · $reason · 切换 MPV 重试一次',
      level: NetworkLogLevel.warning,
    );
    if (!active) return;
    try {
      await initialize(
        params.copyWith(
          useWebView: false,
          playbackRouteReason: 'WebView 失败，切换 MPV 播放',
        ),
      );
      if (!active) return;
      await onReady();
      if (active) _startTimer();
    } catch (error) {
      _failMpv(firstFrame: false, timedOut: error is TimeoutException);
    }
  }
}

class _Session extends StatefulWidget {
  final VoidCallback onBack;
  const _Session(Key key, this.host, this.shaders, this.onBack)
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
  late final page = VideoPageController(history, downloads, manager);
  late final player = PlayerController(
    widget.shaders,
    download,
    AudioController(),
  );
  late final OnlineVideoPlaybackArgs args;
  late final RoomInterface link;
  @override
  void initState() {
    super.initState();
    final r = widget.host.room, file = r.currentFile!;
    final items = r.files
        .where(
          (f) =>
              r.isCurrent(f) ||
              (f['directory'] != true &&
                  f['unavailable'] != true &&
                  (file['isLive'] == true
                      ? f['isLive'] == true
                      : file['work'] != null && file['work'] == f['work'])),
        )
        .toList();
    link = RoomInterface(widget.host.service ?? AuthService.instance, r, items);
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
      roads: [link.road],
    );
    page.roomHistory = history;
    page.roomProfile = MyController(repo, downloads, DanmakuShieldRepository());
    page.roomBack = widget.onBack;
    final index = items.indexWhere(r.isCurrent) + 1;
    page.applyPlaybackArgs(args);
    page.resetEpisodeState(episode: index);
    page.roomOpen = (episode, road) async {
      if (episode != index || road != 0) {
        await link.select(
          episode,
          road,
          (room, file) => playFile(room, file, service: link.service),
        );
        return;
      }
      final attempt = RoomPlaybackAttempt(
        previous: currentAttempt,
        page: page,
        player: player,
        progress: progress,
        isMounted: () => mounted,
        onTick: (timer) {
          final media = player.playback.mediaPlayer;
          if (link.service.recovering.value) return;
          final stalled = player.playback.webVideoEnabled
              ? progress.sampleWeb(
                  position: player.playback.currentPosition,
                  buffer: player.playback.buffer,
                  completed: player.playback.completed,
                  playing: widget.host.room.isPlaying,
                )
              : media != null &&
                    progress.sample(
                      media.state,
                      playing: widget.host.room.isPlaying,
                    );
          if (stalled) {
            timer.cancel();
            unawaited(page.changeEpisode(index, playerController: player));
          }
        },
      );
      currentAttempt = attempt;
      player.onWebViewFatalError = null;
      timeline.invalidate();
      final log = VideoLog.instance;
      final elapsed = attempt._elapsed;
      bool active() => attempt.initialActive;

      log.add('开始解析房间片源');
      var stage = '片源解析';
      try {
        final params = await link
            .resolve(bangumiId: 0)
            .timeout(const Duration(seconds: 25));
        if (!active()) return;
        final webViewPlayback = params.useWebView && Platform.isAndroid;
        stage = webViewPlayback ? 'WebView 初始化' : 'MPV 初始化';
        if (params.playbackRouteReason != null) {
          log.add(params.playbackRouteReason!);
        }
        log.add(
          '解析成功 · ${elapsed.elapsedMilliseconds} ms · '
          '${webViewPlayback ? '初始化 WebView' : '初始化 MPV'}',
        );
        if (webViewPlayback) {
          player.onWebViewFatalError = (reason) async {
            if (!active()) return;
            timeline.invalidate();
            await attempt.fallback(
              params,
              reason,
              onReady: () async {
                await buffering?.cancel();
                if (!attempt.active) return;
                buffering = player.playback.mediaPlayer?.stream.buffering
                    .distinct()
                    .listen((value) {
                      if (!value && attempt.active) reconnect();
                    });
                try {
                  await sync();
                } catch (_) {
                  // A room change can invalidate the timeline during handoff.
                }
              },
            );
          };
        }
        await attempt.initialize(params);
        if (!active()) return;
        unawaited(_loadRoomDanmaku(widget.host.room, index));
        if (player.playback.webVideoEnabled) {
          // The room page only mounts PlayerItem after roomOpen returns. Do
          // not await the browser frame here or the WebView would deadlock
          // behind VideoPageController.loading and time out before mounting.
          log.add('WebView 初始化完成 · 浏览器加载中');
          unawaited(
            player.playback
                .waitForWebVideoReady()
                .then((_) {
                  if (active() && player.playback.webVideoEnabled) {
                    log.add(
                      'WebView 首帧就绪 · ${elapsed.elapsedMilliseconds} ms',
                      level: NetworkLogLevel.success,
                    );
                    unawaited(sync().catchError((Object _) {}));
                  }
                })
                .catchError((Object error) {
                  if (active() && player.playback.webVideoEnabled) {
                    if (error is TimeoutException) {
                      player.playback.reportWebVideoFailure(
                        generation: player.playback.webVideoGeneration,
                        reason: '首帧等待超时',
                      );
                    }
                    log.add(
                      'WebView 首帧等待失败 · ${error is TimeoutException ? '超时' : VideoLog.issue(error)}',
                      level: NetworkLogLevel.error,
                    );
                  }
                }),
          );
        }
      } catch (error) {
        if (!active()) return;
        log.add(
          '${stage}失败 · ${error is TimeoutException ? "超时" : VideoLog.issue(error)}',
          level: NetworkLogLevel.error,
        );
        attempt.stopPlayer();
        rethrow;
      }
      await buffering?.cancel();
      if (!active()) return;
      if (!player.playback.webVideoEnabled) {
        buffering = player.playback.mediaPlayer?.stream.buffering
            .distinct()
            .listen((value) {
              if (!value && attempt.active) reconnect();
            });
      }
      // Opening a room is an explicit play action. Do not wait for the first
      // room-state tick, which may still describe the previous paused state.
      if (!widget.host.room.isPlaying &&
          link.service.canControl(link.current())) {
        _markPlaybackIntent();
        await command(link.service, link.current(control: true), 'play');
        if (!active()) return;
      }
      await sync();
      attempt.startMonitoring();
    };
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(page.changeEpisode(index, playerController: player));
      }
    });
    player.roomCommand = (action, seconds, rate) async {
      if (!mounted) return;
      try {
        if (action == 'pause') {
          _markPlaybackIntent();
          unawaited(player.pause(enableSync: false));
        } else if (action == 'play') {
          _markPlaybackIntent();
          unawaited(player.play(enableSync: false));
        }
        final r = link.current(control: true);
        if (r.playback['isLive'] == true && (action == 'seek' || rate != null))
          return;
        await command(
          link.service,
          r,
          action,
          seconds: seconds == null
              ? null
              : (seconds - link.delayMs / 1000).clamp(0.0, double.infinity),
          rate: rate,
        );
      } catch (_) {
        if (mounted) await sync();
      }
    };

    link.service.danmaku.addListener(receive);
    link.service.recovering.addListener(reconnect);
    player.roomSend = link.send;
  }

  Future<void> _loadRoomDanmaku(Room room, int episode) async {
    final title = room.title.trim();
    if (title.isEmpty) return;
    try {
      final found = await DanmakuApi.searchAnimes(title);
      if (found.animes.isEmpty || !mounted) return;
      final normalized = title.toLowerCase().replaceAll(RegExp(r'\s+'), '');
      final anime = found.animes.firstWhere(
        (item) =>
            item.animeTitle.toLowerCase().replaceAll(RegExp(r'\s+'), '') ==
            normalized,
        orElse: () => found.animes.first,
      );
      final episodes = await DanmakuApi.getDanDanEpisodesByDanDanBangumiID(
        anime.animeId,
      );
      if (!mounted || episodes.episodes.isEmpty) return;
      final target = (episode - 1).clamp(0, episodes.episodes.length - 1);
      final entries = await DanmakuApi.getDanDanmakuByEpisodeID(
        episodes.episodes[target].episodeId,
      );
      if (!mounted || entries.isEmpty) return;
      player.danmaku.applyDanmakuLoad(
        DanmakuLoadResult.success(danmakus: entries, bangumiID: anime.animeId),
        enableDanmaku: GStorage.getSetting(
          SettingsKeys.danmakuEnabledByDefault,
        ),
      );
    } catch (_) {}
  }

  final incoming = RoomDanmaku();
  int _lastDanmakuSequence = 0;
  void receive() {
    final events = link.service.danmaku.value;
    final layer = player.danmaku;
    if (!mounted ||
        events.isEmpty ||
        player.playback.loading ||
        !layer.roomCanvasReady)
      return;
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
        if (!link.service.danmakuEnabled.value &&
            event['destination'] != 'chat')
          continue;
        final item = incoming.accept(
          event,
          room.id,
          room.selection,
          room.playback['fileId'],
        );
        if (item != null &&
            !page.roomProfile!.isDanmakuBlocked(event['text'].toString())) {
          layer.canvasController.addDanmaku(item);
        }
      }
      _lastDanmakuSequence = nextSequence;
    } on StateError {
      // A reconnect or episode change invalidates the previous session.
      return;
    }
  }

  void reconnect() {
    if (!link.service.recovering.value)
      unawaited(sync().catchError((Object _) {}));
  }

  void _markPlaybackIntent() {
    _playbackIntentAt = DateTime.now();
  }

  bool _protectsLocalPlaybackIntent() {
    final at = _playbackIntentAt;
    return at != null &&
        DateTime.now().difference(at) < const Duration(milliseconds: 1400);
  }

  RoomPlaybackAttempt? currentAttempt;
  Timer? _surfaceRetryTimer;
  final progress = RoomProgress();
  DateTime? _playbackIntentAt;
  late final timeline = RoomTimeline(link);
  StreamSubscription<bool>? buffering;
  Future<void> sync() async {
    final media = player.playback.mediaPlayer;
    if (!mounted || player.playback.loading) return;
    if (player.playback.webVideoEnabled) {
      // Do not copy the room clock into Dart before Chromium has metadata.
      // The WebView command would be dropped while the platform view is still
      // mounting, leaving a fake position and playing state in the controls.
      if (!player.playback.webVideoReady) return;
      if (_protectsLocalPlaybackIntent()) return;
      await timeline.applyWeb(
        position: player.playback.currentPosition,
        isPlaying: player.playback.playerPlaying,
        currentRate: player.playback.playerSpeed,
        seek: (target) => player.seek(target, enableSync: false),
        rate: player.setPlaybackSpeed,
        play: () => player.play(enableSync: false),
        pause: () => player.pause(enableSync: false),
      );
      return;
    }
    if (media == null) return;
    final output = player.playback.videoController;
    if (output != null) {
      try {
        await output.platform.future.timeout(const Duration(seconds: 3));
        if (Platform.isAndroid) {
          await WidgetsBinding.instance.endOfFrame;
          await WidgetsBinding.instance.endOfFrame;
          final state = media.state;
          if ((state.width ?? 0) <= 0 || (state.height ?? 0) <= 0) {
            _surfaceRetryTimer?.cancel();
            _surfaceRetryTimer = Timer(const Duration(milliseconds: 180), () {
              if (mounted) unawaited(sync().catchError((Object _) {}));
            });
            return;
          }
        }
      } catch (_) {
        return;
      }
    }
    if (_protectsLocalPlaybackIntent()) return;
    await timeline.apply(media, player.setPlaybackSpeed);
  }

  @override
  void didUpdateWidget(_Session old) {
    super.didUpdateWidget(old);
    if (widget.host.room != old.host.room)
      unawaited(sync().catchError((Object e) {}));
  }

  @override
  void dispose() {
    link.dispose();
    link.service.danmaku.removeListener(receive);
    link.service.recovering.removeListener(reconnect);
    timeline.invalidate();
    _surfaceRetryTimer?.cancel();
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
