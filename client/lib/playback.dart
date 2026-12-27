import 'video_log.dart';

import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, kReleaseMode;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import 'auth_service.dart';
import 'drive_player.dart';
import 'player_panel.dart';
import 'room.dart';

import 'settings_page.dart';
import 'kazumi/pages/video/video_page_layout.dart';
import 'kazumi/pages/video/video_side_panel.dart';
import 'kazumi/pages/player/player_gesture_detector.dart';
import 'kazumi/pages/player/player_transport_bar.dart';
import 'kazumi/pages/player/player_progress_bar.dart';
import 'kazumi/pages/player/player_adjustment_hud.dart';
import 'kazumi/utils/format.dart';
import 'kazumi/pages/player/danmaku_destination_sheet.dart';
import 'kazumi/pages/player/danmaku_input.dart';
import 'kazumi/pages/player/player_panel_hold.dart';
import 'kazumi/pages/settings/danmaku/danmaku_settings_sheet.dart';

part 'kazumi/pages/video/video_page.dart';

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
  final VideoPlayerController Function(Uri) driveFactory;
  const RoomVideo({
    super.key,
    this.service,
    this.driveFactory = createDrivePlayer,
    required this.room,
    required this.back,
  });
  final Room room;
  final VoidCallback back;
  @override
  State<RoomVideo> createState() => _RoomVideoState();
}

class _RoomVideoState extends State<RoomVideo> with WidgetsBindingObserver {
  late final auth = widget.service ?? AuthService.instance;
  final sidePanelKey = GlobalKey<VideoSidePanelState>();
  VideoPlayerController? video;
  double? dragging;
  int epoch = 0, offset = 0;
  bool get failed => failure != null;
  bool ended = false, rotated = false;
  late final Timer timer;
  Room get room => widget.room;
  bool get control => auth.canControl(room) && !auth.recovering.value;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    load();
    auth.recovering.addListener(connection);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => save(room));
  }

  void connection() {
    if (mounted) {
      setState(load);
    }
  }

  @override
  void didUpdateWidget(RoomVideo old) {
    super.didUpdateWidget(old);
    if (old.room.selection != room.selection ||
        old.room.playback['fileId'] != room.playback['fileId']) {
      // Invalidate an in-flight seek before changing source. A late MPV
      // callback must not apply the previous room's position.
      change++;
      save(old.room);
      load();
    } else if (old.room.playback != room.playback) {
      if (old.room.playback['revision'] != room.playback['revision'] ||
          old.room.isPlaying != room.isPlaying) {
        change++;
      }
      if (old.room.playback['revision'] != room.playback['revision'] ||
          soloPosition() == null) {
        retryPosition = null;
      }
      if (initializing &&
          (old.room.playback['revision'] != room.playback['revision'] ||
              old.room.isPlaying != room.isPlaying)) {
        soloStart = soloPosition();
      }
      monitorProgress();
      final clockOnly =
          old.room.playback['revision'] == room.playback['revision'] &&
          old.room.isPlaying &&
          room.isPlaying &&
          old.room.playback['playbackRate'] == room.playback['playbackRate'];
      // Regular server ticks advance even when the local decoder is waiting.
      // A new seek on every tick can discard the first buffer indefinitely.
      if (!initializing &&
          (!clockOnly ||
              (advanced &&
                  video?.value.isBuffering == false &&
                  !(driveSource && soloPosition() != null)))) {
        sync();
      }
    }
    if (old.room.isPlaying != room.isPlaying ||
        old.room.data['activeVote'] != room.data['activeVote']) {
      visible = true;
      scheduleHide();
    }
  }

  bool nativeOutput = false;
  final log = VideoLog.instance;
  final loading = Stopwatch();
  bool buffering = false, progressed = false;
  String progressInfo(VideoPlayerValue v) =>
      '进度 ${playbackClock(v.position.inSeconds)}，已缓冲 ${(bufferedAhead(v).inMilliseconds / 1000).toStringAsFixed(1)} 秒';
  bool driveSource = false;
  // Cloud-drive playback used to start with MPV and only fall back to the
  // system decoder when MPV failed. Keep that order on Android too. The
  // system decoder can report an initialized 4K surface while its range is
  // still empty, which triggers a needless 24-second retry.
  // Release Android builds use the proven MPV-first order. Debug/widget runs
  // retain the system decoder so platform mocks can exercise the fallback.
  bool systemEngine =
      !kReleaseMode && defaultTargetPlatform == TargetPlatform.android;
  bool get usingSystem => systemEngine != fallback;
  bool initializing = false;
  Duration? soloStart;
  Duration? soloPosition() =>
      control &&
          room.members.length == 1 &&
          room.isPlaying &&
          room.playback['isLive'] != true
      ? Duration(
          milliseconds: (((room.playback['currentTime'] as num?) ?? 0) * 1000)
              .round(),
        )
      : null;
  bool fallback = false;
  Future<void>? releasing;

  // A seek completion also updates position. Only allow clock corrections
  // after playback itself advances beyond the most recent seek.
  bool advanced = false;
  bool seeking = false;
  Duration baseline = Duration.zero;
  Timer? stallTimer, bufferLimit, correction;
  Duration? driveTarget, retryPosition;
  bool corrected = false;

  bool behindTarget(Duration position) =>
      driveTarget != null &&
      position + const Duration(seconds: 2) < driveTarget!;

  Duration stablePosition(Duration position) =>
      behindTarget(position) ? driveTarget! : position;

  void setDriveTarget(Duration? target) {
    correction?.cancel();
    corrected = false;
    driveTarget = target;
  }

  // A seek command may complete before the backend publishes its new position.
  // Ignore transient old samples and correct a persistent rollback only once.
  void checkRollback(VideoPlayerValue v) {
    if (!behindTarget(v.position) || !room.isPlaying || v.isCompleted) {
      correction?.cancel();
      return;
    }
    if (seeking || corrected || correction?.isActive == true) return;
    correction = Timer(const Duration(seconds: 2), () async {
      final c = video, target = driveTarget;
      if (!mounted ||
          c == null ||
          target == null ||
          !room.isPlaying ||
          dragging != null ||
          !behindTarget(c.value.position)) {
        return;
      }
      corrected = true;
      advanced = false;
      log.add(
        '续播位置回退 · 实际 ${playbackClock(c.value.position.inSeconds)}，重新定位 ${playbackClock(target.inSeconds)}',
        level: NetworkLogLevel.warning,
      );
      try {
        await c.seekTo(target);
      } catch (_) {
        if (mounted && c == video && driveTarget == target) recoverStall();
      }
    });
  }

  Duration? lastPosition;
  bool retried = false;
  String? failure;
  Duration bufferedAhead(VideoPlayerValue v) {
    for (final range in v.buffered) {
      if (range.start <= v.position && range.end > v.position) {
        return range.end - v.position;
      }
    }
    return Duration.zero;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    monitorProgress();
    if (state == AppLifecycleState.resumed && mounted && room.isPlaying) {
      unawaited(sync());
    }
  }

  void recoverStall() {
    if (!mounted || !room.isPlaying || video == null || dragging != null) {
      return;
    }
    if (retried) {
      if (driveSource && soloPosition() != null) {
        retryPosition = stablePosition(video!.value.position);
      }
      fail(video!.value.isBuffering ? '缓冲超时' : '播放无响应');
    } else {
      log.add(
        '播放停滞，重新获取片源 · ${progressInfo(video!.value)}',
        level: NetworkLogLevel.warning,
      );
      if (driveSource) fallback = true;
      setState(
        () => load(
          resume: room.playback['isLive'] == true ? null : lastPosition,
          retry: true,
        ),
      );
    }
  }

  void monitorProgress() {
    final v = video?.value;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if ((lifecycle != null && lifecycle != AppLifecycleState.resumed) ||
        v == null ||
        !v.isInitialized ||
        !room.isPlaying ||
        (v.isCompleted && v.duration > Duration.zero) ||
        dragging != null ||
        (room.playback['isLive'] == true &&
            v.duration == Duration.zero &&
            !v.isBuffering)) {
      bufferLimit?.cancel();
      bufferLimit = null;
      stallTimer?.cancel();
      lastPosition = null;
      return;
    }
    // Downloaded ranges can grow without the decoder producing any frames.
    if (v.isBuffering) {
      bufferLimit ??= Timer(
        Duration(seconds: driveSource ? 90 : 36),
        recoverStall,
      );
    } else {
      bufferLimit?.cancel();
      bufferLimit = null;
    }
    final position = stablePosition(v.position);
    if (lastPosition == position && stallTimer?.isActive == true) return;
    lastPosition = position;
    stallTimer?.cancel();
    final ahead = bufferedAhead(v);
    stallTimer = Timer(Duration(seconds: driveSource ? 24 : 12), () {
      if (!mounted || !room.isPlaying) return;
      final now = video?.value;
      if (now == null) return;
      if (now.isBuffering) {
        log.add('仍在缓冲 · ${progressInfo(now)}', level: NetworkLogLevel.warning);
      }
      if (dragging != null ||
          (now.isBuffering &&
              (driveSource
                  ? bufferedAhead(now) > ahead
                  : bufferedAhead(now) - ahead >=
                        const Duration(milliseconds: 750)))) {
        monitorProgress();
        return;
      }
      recoverStall();
    });
  }

  void releaseVideo() {
    bufferLimit?.cancel();
    bufferLimit = null;
    stallTimer?.cancel();
    lastPosition = null;
    setDriveTarget(null);
    advanced = seeking = false;
    baseline = Duration.zero;
    final old = video;
    video = null;
    if (old == null) return;
    old.removeListener(changed);
    // Unmount the old Texture/Surface before releasing its Android
    // SurfaceProducer. Disposing in the same frame as replacing Video can
    // expose the platform surface's white clear color during episode changes.
    releasing = () async {
      try {
        await WidgetsBinding.instance.endOfFrame.timeout(
          const Duration(milliseconds: 500),
        );
      } catch (_) {
        // Tests and teardown may not have a frame scheduler.
      }
      await old
          .dispose()
          .timeout(const Duration(seconds: 3))
          .catchError((Object _) {});
    }();
  }

  void switchOutput() {
    log.add('手动切换播放输出');
    final value = video?.value;
    final resume =
        room.playback['isLive'] != true && value?.isInitialized == true
        ? stablePosition(value!.position)
        : null;
    setState(() {
      if (driveSource) {
        systemEngine = !usingSystem;
        fallback = false;
      } else {
        nativeOutput = !nativeOutput;
      }
      load(resume: resume);
    });
  }

  void load({Duration? resume, bool retry = false}) {
    retryPosition = null;
    if (!retry || resume != null) soloStart = soloPosition();
    initializing = true;
    retried = retry;
    if (!retry) fallback = false;
    failure = null;
    visible = true;
    hideTimer?.cancel();
    final ticket = ++epoch;
    releaseVideo();
    resetGestures();

    ended = false;
    if (!auth.recovering.value && (room.playback['fileId'] ?? '') != '') {
      start(ticket, resume, room.playback['revision']);
    }
  }

  Future<void> start(int ticket, Duration? resume, Object? revision) async {
    bool openingDrive = false;
    bool openingSystemDrive = false;
    try {
      await releasing;
      if (!mounted || ticket != epoch) return;
      buffering = progressed = false;
      loading
        ..reset()
        ..start();
      log.add('开始解析片源 · ${room.playback['isLive'] == true ? '直播' : '点播'}');
      final result = await auth.streamFor(room);
      if (!mounted || ticket != epoch) return;
      final uri = auth.adminPage!.resolve(result['url']);
      final local = result['mode'] == 'same-origin';
      if (uri.scheme != 'https' ||
          uri.userInfo.isNotEmpty ||
          (local && uri.origin != auth.adminPage!.origin)) {
        throw const FormatException();
      }
      offset = (result['delayMs'] as num?)?.round() ?? 0;
      final source =
          room.files
              .where(
                (f) =>
                    result['resourceId'] != null &&
                    f['id'] == result['resourceId'],
              )
              .firstOrNull ??
          room.currentFile;
      driveSource = useDriveEngine(
        result['mode'],
        provider: source?['provider'],
        live: room.playback['isLive'] == true || source?['isLive'] == true,
      );
      openingDrive = driveSource && !usingSystem;
      openingSystemDrive = driveSource && usingSystem;
      final platformView = openingSystemDrive
          ? defaultTargetPlatform == TargetPlatform.android
          : nativeOutput;
      final kind = driveSource
          ? '网盘直链'
          : local
          ? '同源视频'
          : '网络直链';
      log.add(
        '$kind 解析成功 · ${loading.elapsedMilliseconds} ms',
        level: NetworkLogLevel.success,
      );
      log.add(
        openingDrive
            ? '初始化 MPV · 64 MiB 缓冲'
            : '初始化系统播放器 · ${platformView ? "原生显示" : "纹理显示"}',
      );
      final controller = openingDrive
          ? widget.driveFactory(uri)
          : VideoPlayerController.networkUrl(
              uri,
              viewType: platformView
                  ? VideoViewType.platformView
                  : VideoViewType.textureView,
              httpHeaders: {
                if (local) 'Authorization': 'Bearer ${auth.sessionToken}',
              },
            );
      if (controller is DrivePlayer) {
        final start =
            (revision == room.playback['revision'] ? resume : null) ??
            (soloStart ??
                    Duration(
                      milliseconds: ((room.playback['currentTime'] ?? 0) * 1000)
                          .round(),
                    )) +
                Duration(milliseconds: offset);
        if (start > Duration.zero) controller.startPosition = start;
      }
      setState(() => video = controller);
      await controller.initialize().timeout(const Duration(seconds: 25));
      if (!mounted || ticket != epoch) return;
      final size = controller.value.size;
      log.add(
        '播放器就绪 · ${size.width.round()}×${size.height.round()} · 总耗时 ${loading.elapsedMilliseconds} ms',
        level: NetworkLogLevel.success,
      );
      // Room ticks include time spent resolving the URL and opening the decoder.
      // Keep an explicit seek or resume point, but never rewind other viewers.
      Duration? startAt = revision == room.playback['revision'] ? resume : null;
      final currentSolo = soloPosition();
      if (driveSource && soloStart != null && currentSolo != null) {
        startAt ??= soloStart! + Duration(milliseconds: offset);
        final anchor = startAt - Duration(milliseconds: offset);
        if ((currentSolo - anchor).inMilliseconds.abs() > 150 &&
            !anchor.isNegative) {
          unawaited(
            run(
              () => command(
                auth,
                room,
                'seek',
                seconds: anchor.inMilliseconds / 1000,
              ),
            ),
          );
        }
      }
      if (volume != 1) await controller.setVolume(volume);
      if (!mounted || ticket != epoch) return;
      initializing = false;
      controller.addListener(changed);
      trackBuffer(controller.value);
      monitorProgress();
      setState(() {});
      scheduleHide();
      await sync(initial: true, resume: startAt);
      if (mounted && ticket == epoch) save(room);
    } catch (error) {
      if (mounted && ticket == epoch) {
        log.add(
          '加载异常 · ${VideoLog.issue(error)}',
          level: NetworkLogLevel.error,
        );
        if ((openingDrive || openingSystemDrive) && !retried) {
          log.add(
            openingDrive ? 'MPV 未就绪，切换系统播放器' : '系统播放器未就绪，切换 MPV',
            level: NetworkLogLevel.warning,
          );
          fallback = true;
          setState(
            () => load(
              resume: revision == room.playback['revision'] ? resume : null,
              retry: true,
            ),
          );
          return;
        }
        fail(
          video == null
              ? '片源解析失败'
              : error is TimeoutException
              ? '视频加载超时'
              : mediaFailure(error.toString()),
        );
      }
    }
  }

  String mediaFailure(String? error) {
    // Never display raw platform errors: they can contain temporary URLs.
    final message = error?.toLowerCase() ?? '';
    if (message.contains('decoder') ||
        message.contains('videorenderer') ||
        message.contains('mediacodec')) {
      return '视频解码失败';
    }
    if (message.contains('source error') || message.contains('http')) {
      return '视频数据读取失败';
    }
    return '播放器加载失败';
  }

  void fail([String reason = '播放控制失败']) {
    log.add(reason, level: NetworkLogLevel.error);
    epoch++;
    releaseVideo();
    resetGestures();
    hideTimer?.cancel();
    visible = true;
    setState(() => failure = reason);
  }

  void trackBuffer(VideoPlayerValue v) {
    if (buffering == v.isBuffering) return;
    buffering = v.isBuffering;
    log.add(
      '${buffering ? '开始缓冲' : '缓冲结束'} · ${progressInfo(v)}',
      level: buffering ? NetworkLogLevel.warning : NetworkLogLevel.info,
    );
  }

  void changed() {
    final v = video?.value;
    if (!mounted || v == null) return;
    if (v.hasError) {
      log.add(VideoLog.issue(v.errorDescription), level: NetworkLogLevel.error);
      fail(mediaFailure(v.errorDescription));
      return;
    }
    checkRollback(v);
    trackBuffer(v);
    if (!seeking &&
        !v.isBuffering &&
        v.isPlaying &&
        v.position > baseline + const Duration(milliseconds: 200)) {
      if (!progressed) {
        progressed = true;
        log.add(
          '进度开始推进 · ${loading.elapsedMilliseconds} ms · ${progressInfo(v)}',
          level: NetworkLogLevel.success,
        );
      }
      advanced = true;
    }
    monitorProgress();
    if (v.isCompleted &&
        v.duration > Duration.zero &&
        !ended &&
        control &&
        !v.isBuffering &&
        room.playback['isLive'] != true) {
      ended = true;
      run(
        () => auth.playerRequest(room, 'playback-ended', {
          'revision': room.playback['revision'],
          'fileId': room.playback['fileId'],
        }),
      );
    }
    if (!v.isCompleted) ended = false;
  }

  Future<void> run(Future<void> Function() op) async {
    try {
      await op();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('操作未生效，请检查权限或重试')));
      }
    }
  }

  Future<void> save(Room r) async {
    final f = r.currentFile, scope = auth.cacheScope(r), v = video?.value;
    if (initializing ||
        seeking ||
        scope == null ||
        f == null ||
        v == null ||
        !v.isInitialized ||
        behindTarget(v.position) ||
        v.isBuffering ||
        f['isLive'] == true) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(
        positionKey(scope, f),
        v.isCompleted
            ? 0
            : (v.position.inMilliseconds - offset).clamp(
                    0,
                    v.duration.inMilliseconds,
                  ) /
                  1000,
      );
    } catch (_) {
      /* optional */
    }
    try {
      if (f['work'] != null) {
        await auth.libraryRequest(r, {
          'op': 'checkpoint',
          'scope': 'personal',
          'resourceId': f['id'],
          'revision': r.playback['revision'],
        });
      }
    } catch (_) {
      /* stale checkpoint */
    }
    if (mounted &&
        control &&
        !v.isBuffering &&
        v.duration.inMilliseconds > 0 &&
        r.playback['duration'] == null) {
      try {
        await auth.playerRequest(r, 'playback-progress', {
          'fileId': f['id'],
          'revision': r.playback['revision'],
          'duration': v.duration.inMilliseconds / 1000,
        });
      } catch (_) {
        /* retry next tick */
      }
    }
  }

  int change = 0;
  Future<void> sync({bool initial = false, Duration? resume}) async {
    final c = video, p = room.playback;
    if (c == null || !c.value.isInitialized) return;
    if (seeking) {
      baseline = c.value.position;
      seeking = false;
    }
    final seq = ++change;
    bool valid() => mounted && c == video && seq == change;
    try {
      final pos =
          resume ??
          Duration(
            milliseconds: ((p['currentTime'] ?? 0) * 1000).round() + offset,
          );
      if (p['isLive'] != true) {
        final target = pos.isNegative ? Duration.zero : pos;
        if (driveSource && (initial || target != driveTarget)) {
          setDriveTarget(target);
          baseline = target;
        }
        final tolerance = initial
            ? (c is DrivePlayer ? 250 : 0)
            : room.isPlaying
            ? 1200
            : 150;
        if ((c.value.position - target).inMilliseconds.abs() > tolerance) {
          advanced = false;
          seeking = true;
          await c.seekTo(target);
          if (valid()) {
            baseline = driveSource ? target : c.value.position;
            seeking = false;
          }
        }
        if (!valid()) return;
        final speed = (p['playbackRate'] as num?)?.toDouble() ?? 1.0;
        if (c.value.playbackSpeed != speed) await c.setPlaybackSpeed(speed);
        if (valid() && driveSource) checkRollback(c.value);
        if (valid() && initial) {
          log.add(
            '起播目标 ${playbackClock(target.inSeconds)} · 房间 $speed× · 内核 ${c.value.playbackSpeed}×',
          );
        }
      }
      if (!valid()) return;
      if (room.isPlaying && !c.value.isPlaying) {
        log.add('执行播放');
        await c.play();
      } else if (!room.isPlaying && c.value.isPlaying) {
        log.add('执行暂停');
        await c.pause();
      }
    } catch (_) {
      if (valid()) fail();
    }
  }

  Future<void> setFullscreen(bool enabled) async {
    try {
      const channel = MethodChannel('xingchen/room');
      if (await channel.invokeMethod<bool>('setPlayerFullscreen', enabled) ==
          true) {
        return;
      }
    } on MissingPluginException {
      // Android versions without the native handler use SystemChrome.
    }
    if (enabled != (mounted && landscape)) return;
    await SystemChrome.setEnabledSystemUIMode(
      enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  @override
  void dispose() {
    hideTimer?.cancel();
    if (brightnessChanged) unawaited(changeBrightness(null));
    if (landscape) {
      landscape = false;
      unawaited(setFullscreen(false));
    }
    WidgetsBinding.instance.removeObserver(this);
    timer.cancel();
    auth.recovering.removeListener(connection);
    save(room);
    releaseVideo();
    if (rotated) SystemChrome.setPreferredOrientations([]);
    super.dispose();
  }

  Timer? hideTimer;
  bool brightnessChanged = false, cancelPending = false, scrubbing = false;
  double volume = 1, brightness = .5;
  PlayerAdjustmentHudType? adjustment;
  bool visible = true, landscape = false, panelOpen = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (wide == landscape) return;
    panelOpen = false;
    landscape = wide;
    visible = true;
    resetGestures();
    monitorProgress();
    unawaited(setFullscreen(wide));
    scheduleHide();
  }

  void resetGestures() {
    dragging = null;
    scrubbing = false;
    cancelPending = false;
    adjustment = null;
  }

  int _danmakuHolds = 0;
  PlayerPanelHold holdDanmakuPanel() {
    hideTimer?.cancel();
    _danmakuHolds++;
    return PlayerPanelHold(
      onRelease: () {
        _danmakuHolds--;
        if (mounted) scheduleHide();
      },
    );
  }

  void scheduleHide() {
    hideTimer?.cancel();
    if (_danmakuHolds > 0 ||
        panelOpen ||
        !visible ||
        dragging != null ||
        room.data['activeVote'] is Map ||
        !room.isPlaying ||
        video?.value.isInitialized != true) {
      return;
    }
    hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => visible = false);
    });
  }

  void rotate() {
    rotated = true;
    SystemChrome.setPreferredOrientations(
      landscape
          ? [DeviceOrientation.portraitUp]
          : [DeviceOrientation.landscapeLeft, DeviceOrientation.landscapeRight],
    );
  }

  void back() {
    if (panelOpen) {
      sidePanelKey.currentState?.close();
      scheduleHide();
      return;
    }
    if (landscape) {
      rotate();
    } else {
      widget.back();
    }
  }

  void select(Map file) {
    if (!control || room.isCurrent(file)) return;
    sidePanelKey.currentState?.close();
    run(() => playFile(room, file, service: auth));
  }

  List<Map> playableItems(bool live) {
    final current = room.currentFile;
    final items = room.files
        .where(
          (f) =>
              f['directory'] != true &&
              f['unavailable'] != true &&
              (live
                  ? f['isLive'] == true
                  : current?['work'] != null &&
                        f['work'] == current?['work'] &&
                        f['isLive'] != true),
        )
        .toList();
    int number(Map f, String key) => int.tryParse('${f[key]}') ?? 0;
    if (!live) {
      items.sort((a, b) {
        final bySeason = number(a, 'season').compareTo(number(b, 'season'));
        if (bySeason != 0) return bySeason;
        final byEpisode = number(a, 'episode').compareTo(number(b, 'episode'));
        return byEpisode != 0
            ? byEpisode
            : number(b, 'priority').compareTo(number(a, 'priority'));
      });
    }
    return items;
  }

  @override
  Widget build(BuildContext context) => VideoPage._(this);
  void updatePanel(VoidCallback change) {
    if (mounted) setState(change);
  }
}
