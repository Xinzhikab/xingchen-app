import 'dart:async';

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:hive_ce/hive.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';
import 'package:media_kit/media_kit.dart' show Player, PlayerState;
import 'package:media_kit_video/media_kit_video.dart' show VideoController;
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/room_timeline.dart';
import 'package:xingchen/playback.dart' show RoomPlaybackAttempt;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:xingchen/kazumi/pages/player/chromium_video_player.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/utils/async_session.dart';
import 'package:xingchen/video_log.dart';

class _Downloads extends Fake implements DownloadController {}

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Manager extends Fake implements IDownloadManager {}

class _Output extends Fake implements VideoController {
  final frame = Completer<void>();

  @override
  Future<void> get waitUntilFirstFrameRendered => frame.future;
}

class _Media extends Fake implements Player {
  int plays = 0;
  @override
  Future<void> play() async {
    plays++;
  }
}

// Hold native open while exercising the real PlayerController.init/stop,
// AsyncSession and Android autoplay check.
class _DelayedPlayback extends PlayerPlaybackController {
  _DelayedPlayback()
    : super(
        shaderAssetService: ShaderAssetService(),
        debug: PlayerDebugController(),
        videoUrl: () => '',
        isLocalPlayback: () => false,
      );

  final opened = Completer<void>();
  final opening = Completer<void>();
  late bool Function() current;
  final media = _Media();

  @override
  Player get mediaPlayer => media;

  @override
  Future<Player?> createVideoController(
    Map<String, String> httpHeaders,
    bool adBlockerEnabled, {
    required bool Function() canInstall,
    int offset = 0,
    VideoSourceFormat videoSourceFormat = VideoSourceFormat.auto,
  }) async {
    current = canInstall;
    opening.complete();
    await opened.future;
    await startIfCurrent(media, canInstall);
    return media;
  }
}

class _DelayedPlayer extends PlayerController {
  _DelayedPlayer()
    : super(ShaderAssetService(), _Downloads(), AudioController());

  @override
  final _DelayedPlayback playback = _DelayedPlayback();
}

class _FailingAudio extends AudioController {
  int releases = 0;

  @override
  Future<void> deactivate() async {
    if (++releases == 1) throw StateError('audio release failed');
  }
}

class _FallbackPlayer extends PlayerController {
  _FallbackPlayer()
    : super(ShaderAssetService(), _Downloads(), AudioController());

  final result = Completer<bool>();
  int starts = 0, stops = 0;
  PlaybackInitParams? received;

  @override
  Future<bool> init(PlaybackInitParams params) {
    starts++;
    received = params;
    playback.videoController = _Output();
    return result.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    await super.stop();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android 外部容器路由到 MPV，浏览器容器保持 WebView', () {
    bool route(String path) => RoomInterface.shouldUseWebViewForUri(
      Uri.parse('https://media.invalid/$path'),
      isAndroid: true,
      isLocal: false,
    );

    for (final extension in [
      'mkv',
      'ts',
      'm2ts',
      'avi',
      'flv',
      'wmv',
      'rmvb',
    ]) {
      expect(route('episode.$extension'), isFalse, reason: extension);
    }
    for (final extension in ['mp4', 'm4v', 'webm', 'unknown']) {
      expect(route('episode.$extension'), isTrue, reason: extension);
    }
    expect(
      RoomInterface.externalContainerExtension(
        Uri.parse('https://media.invalid/stream'),
        {'name': 'episode.mkv'},
      ),
      'mkv',
    );
    expect(
      RoomInterface.shouldUseWebViewForUri(
        Uri.parse('https://media.invalid/stream'),
        isAndroid: true,
        isLocal: false,
        file: {'name': 'episode.mkv'},
      ),
      isFalse,
    );
    expect(
      RoomInterface.shouldUseWebViewForUri(
        Uri.parse('https://media.invalid/episode.mkv'),
        isAndroid: false,
        isLocal: false,
      ),
      isFalse,
    );
  });

  const params = PlaybackInitParams(
    videoUrl: 'https://media.invalid/episode.mkv',
    offset: 12,
    isLocalPlayback: false,
    bangumiId: 0,
    pluginName: '星辰',
    episode: 2,
    danmakuEpisodeNumber: 2,
    httpHeaders: <String, String>{},
    adBlockerEnabled: false,
    episodeTitle: '第二集',
    referer: '',
    currentRoad: 0,
    useWebView: true,
  );

  test('回退参数复用同一解析结果并关闭 WebView 路由', () {
    final fallback = params.copyWith(useWebView: false);
    expect(fallback.videoUrl, params.videoUrl);
    expect(fallback.offset, params.offset);
    expect(fallback.episode, params.episode);
    expect(fallback.useWebView, isFalse);
  });

  test('WebView 当前视频致命错误只触发一次回退，子资源错误不中断', () async {
    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 7;
    var failures = 0;
    playback.onWebVideoFailure = (_) => failures++;
    VideoLog.instance.clear();

    playback.onWebVideoState({
      'type': 'subresourceError',
      'nativeErrorCode': 'net::ERR_BLOCKED_BY_CLIENT',
    }, generation: 7);
    expect(failures, 0);

    playback.onWebVideoState({
      'type': 'error',
      'nativeErrorCode': 'net::ERR_FAILED',
      'networkState': 3,
      'readyState': 0,
    }, generation: 7);
    await Future<void>.delayed(Duration.zero);
    playback.onWebVideoState({
      'type': 'error',
      'nativeErrorCode': 'net::ERR_FAILED',
    }, generation: 7);
    expect(failures, 1);
    expect(
      VideoLog.instance.entries.any(
        (e) => e.message.contains('net::ERR_FAILED'),
      ),
      isTrue,
    );
    expect(
      VideoLog.instance.entries.any((e) => e.message.contains('media.invalid')),
      isFalse,
    );

    playback.webVideoGeneration = 8;
    playback.onWebVideoState({
      'type': 'error',
      'errorCode': 4,
      'networkState': 3,
      'readyState': 0,
    }, generation: 8);
    playback.onWebVideoState({
      'type': 'httpError',
      'statusCode': 403,
    }, generation: 8);
    expect(
      VideoLog.instance.entries.any(
        (e) =>
            e.message.contains('JS MediaError.code=4') &&
            e.message.contains('networkState=3') &&
            e.message.contains('readyState=0'),
      ),
      isTrue,
    );
    expect(
      VideoLog.instance.entries.any((e) => e.message.contains('HTTP 403')),
      isTrue,
    );
    playback.onWebVideoState({'type': 'error'}, generation: 7);
    expect(failures, 1);
  });

  test('VideoLog 保留网络、HTTP 和 JS 媒体错误码并脱敏', () {
    expect(
      VideoLog.issue(StateError('WebView media error net::ERR_FAILED')),
      'net::ERR_FAILED',
    );
    expect(VideoLog.issue(StateError('WebView HTTP 403')), 'HTTP 403');
    expect(
      VideoLog.issue(
        StateError('JS MediaError.code=4 https://media.invalid/secret'),
      ),
      'JS MediaError.code=4',
    );
    expect(
      VideoLog.issue(StateError('WebView media error https://media.invalid/a')),
      isNot(contains('media.invalid')),
    );
  });

  test('WebView 只把同一主机和路径的请求归因给当前视频', () {
    expect(
      ChromiumVideoPlayerState.matchesVideoRequest(
        'https://media.invalid/episode.mp4?first=1',
        WebUri('https://media.invalid/episode.mp4?second=2'),
      ),
      isTrue,
    );
    expect(
      ChromiumVideoPlayerState.matchesVideoRequest(
        'https://media.invalid/episode.mp4',
        WebUri('https://media.invalid/poster.jpg'),
      ),
      isFalse,
    );
    expect(
      ChromiumVideoPlayerState.requestBelongsToVideo(
        'https://origin.invalid/episode.mp4',
        WebUri('https://cdn.invalid/redirected/video'),
        currentSourceKey: 'cdn.invalid/redirected/video',
      ),
      isTrue,
    );
    expect(
      ChromiumVideoPlayerState.requestBelongsToVideo(
        'https://origin.invalid/episode.mp4',
        WebUri('https://player.xingchen.invalid/favicon.ico'),
      ),
      isFalse,
    );
  });

  test('AsyncSession 和播放器销毁会取消旧 WebView 回退', () async {
    final owner = AsyncSessionOwner();
    final first = owner.begin();
    final second = owner.begin();
    expect(first.isActive, isFalse);
    expect(second.isActive, isTrue);
    owner.close();
    expect(second.isActive, isFalse);

    final playback = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => 'https://media.invalid/episode.mp4',
      isLocalPlayback: () => false,
    );
    playback.webVideoUrl = 'https://media.invalid/episode.mp4';
    playback.webVideoGeneration = 9;
    var failures = 0;
    playback.onWebVideoFailure = (_) => failures++;
    await playback.stop();
    playback.onWebVideoState({
      'type': 'error',
      'nativeErrorCode': 'net::ERR_FAILED',
    }, generation: 9);
    expect(playback.webVideoEnabled, isFalse);
    expect(playback.onWebVideoFailure, isNull);
    expect(failures, 0);
  });

  test('PlayerController 关闭后拒绝旧回退回调', () async {
    final controller = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    controller.onWebViewFatalError = (_) async {};
    controller.beginShutdown();
    expect(controller.isClosed, isTrue);
    expect(controller.onWebViewFatalError, isNull);
    await Future<void>.delayed(Duration.zero);
  });

  test('释放异常只传给本次 stop，空闲队尾无未处理异常且下次仍可释放', () async {
    final audio = _FailingAudio();
    final player = PlayerController(ShaderAssetService(), _Downloads(), audio);
    await expectLater(player.stop(), throwsA(isA<StateError>()));
    // Leave the queue without a subsequent waiter for a full event turn.
    await Future<void>.delayed(Duration.zero);
    await player.stop();
    expect(audio.releases, 2);
  });

  test('刷新开始即取消旧 MPV 初始化，解析期间旧播放器不能自动播放或结束加载', () async {
    final directory = await Directory.systemTemp.createTemp('room_refresh_');
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      await Hive.close();
      await directory.delete(recursive: true);
    });
    Hive.init(directory.path);
    await GStorage.init();

    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = _DelayedPlayer();
    final resolving = Completer<void>();
    RoomPlaybackAttempt? current;
    var requests = 0;
    page.roomOpen = (_, _) async {
      current = RoomPlaybackAttempt(
        previous: current,
        page: page,
        player: player,
        progress: RoomProgress(),
        isMounted: () => true,
        onTick: (_) {},
      );
      if (++requests > 1) await resolving.future;
    };
    await page.changeEpisode(1, playerController: player);
    final previous = current!;
    final pending = previous.fallback(
      params,
      '首帧等待超时',
      onReady: () async {
        fail('旧 MPV 不应恢复同步');
      },
    );
    await player.playback.opening.future.timeout(const Duration(seconds: 3));
    expect(player.playback.current(), isTrue);
    final refresh = page.changeEpisode(1, playerController: player);
    expect(player.playback.current(), isFalse);
    expect(previous.active, isFalse);
    final duplicate = page.changeEpisode(1, playerController: player);
    expect(requests, 2);
    player.playback.opened.complete();
    await pending;
    expect(player.playback.media.plays, 0);
    expect(player.playback.loading, isTrue);
    expect(page.loading, isTrue);
    expect(page.errorMessage, isNull);
    resolving.complete();
    await Future.wait([refresh, duplicate]);
    current!.cancel();
    await player.stop();
  });

  group('房间 MPV 回退', () {
    late VideoPageController page;
    late _FallbackPlayer player;
    late RoomPlaybackAttempt attempt;
    late RoomProgress progress;
    late int ticks, reopens, syncs;

    Future<void> open({bool requireFirstFrame = false}) async {
      page = VideoPageController(_History(), _Repo(), _Manager());
      player = _FallbackPlayer();
      progress = RoomProgress();
      ticks = reopens = syncs = 0;
      page.roomOpen = (_, _) async {
        player.playback.loading = false;
      };
      await page.changeEpisode(1, playerController: player);
      attempt = RoomPlaybackAttempt(
        requireFirstFrame: requireFirstFrame,
        page: page,
        player: player,
        progress: progress,
        isMounted: () => true,
        onTick: (timer) {
          ticks++;
          final stalled = player.starts == 0
              ? progress.sampleWeb(
                  position: Duration.zero,
                  buffer: Duration.zero,
                  completed: false,
                  playing: true,
                )
              : progress.sample(const PlayerState(), playing: true);
          if (stalled) {
            timer.cancel();
            reopens++;
          }
        },
      );
      attempt.startMonitoring();
    }

    Future<void> fallback() => attempt.fallback(
      params,
      '首帧等待超时',
      onReady: () async {
        syncs++;
      },
    );

    testWidgets('20 秒后回退，等待 MPV 期间暂停计时，成功同步后重新计满 24 秒', (t) async {
      await open();
      await t.pump(const Duration(seconds: 20));
      expect(progress.unchanged, 20);
      final pending = fallback();
      expect(progress.stalled, 0);
      expect(progress.unchanged, 0);
      expect(progress.position, isNull);
      expect(progress.buffer, isNull);
      expect(player.received!.useWebView, isFalse);
      await fallback();
      attempt.startMonitoring();
      await t.pump(const Duration(seconds: 10));
      expect(ticks, 20);
      expect(player.starts, 1);
      expect(reopens, 0);
      player.result.complete(true);
      await t.pump();
      await pending;
      expect(syncs, 1);
      await t.pump(const Duration(seconds: 23));
      expect(progress.unchanged, 23);
      expect(reopens, 0);
      await t.pump(const Duration(seconds: 1));
      expect(reopens, 1);
      attempt.cancel();
    });

    for (final direct in [true, false]) {
      for (final timeout in [true, false]) {
        testWidgets(
          '${direct ? '直走' : '回退'} MPV 首帧${timeout ? '超时' : '异常'}后可手动刷新',
          (t) async {
            await open(requireFirstFrame: true);
            final pending = direct
                ? attempt.initialize(params.copyWith(useWebView: false))
                : fallback();
            final output = player.playback.videoController! as _Output;
            player.result.complete(true);
            await t.pump();
            await pending;
            await t.pump(const Duration(seconds: 19));
            expect(page.errorMessage, isNull);
            expect(player.stops, 0);
            if (timeout) {
              await t.pump(const Duration(seconds: 1));
            } else {
              output.frame.completeError(StateError('private renderer detail'));
              await t.pump();
            }
            expect(page.errorMessage, contains(timeout ? '首帧超时' : '首帧失败'));
            expect(page.errorMessage, contains('刷新重试'));
            expect(page.loading, isFalse);
            expect(player.playback.loading, isTrue);
            expect(player.playback.videoController, isNull);
            expect(player.stops, 1);
            expect(attempt.active, isFalse);
            await page.changeEpisode(1, playerController: player);
            if (timeout) output.frame.complete();
            await t.pump(const Duration(seconds: 25));
            expect(page.errorMessage, isNull);
            expect(player.playback.loading, isFalse);
            expect(player.stops, 1);
            expect(reopens, 0);
          },
        );
      }
    }

    testWidgets('回退首帧按时到达后取消超时，旧输出迟到错误不影响刷新', (t) async {
      for (final stale in [false, true]) {
        await open(requireFirstFrame: true);
        final pending = fallback();
        final output = player.playback.videoController! as _Output;
        player.result.complete(true);
        await t.pump();
        await pending;
        if (stale) {
          await page.changeEpisode(1, playerController: player);
          output.frame.completeError(StateError('stale frame'));
        } else {
          output.frame.complete();
        }
        await t.pump();
        await t.pump(const Duration(seconds: 21));
        expect(player.stops, 0);
        expect(page.errorMessage, isNull);
        attempt.cancel();
      }
    });

    for (final failure in ['返回 false', '抛出异常', '超时', '无画面输出']) {
      testWidgets('$failure 后清理播放器并显示可刷新的错误，手动重试可恢复', (t) async {
        await open();
        final pending = fallback();
        switch (failure) {
          case '返回 false':
            player.result.complete(false);
          case '抛出异常':
            player.result.completeError(StateError('private fixture detail'));
          case '超时':
            await t.pump(const Duration(seconds: 34));
            expect(page.errorMessage, isNull);
            expect(player.stops, 0);
            await t.pump(const Duration(seconds: 1));
          case '无画面输出':
            player.playback.videoController = null;
            player.result.complete(true);
        }
        await t.pump();
        await pending;
        expect(player.stops, 1);
        expect(player.playback.videoController, isNull);
        expect(player.playback.loading, isTrue);
        expect(page.loading, isFalse);
        expect(page.errorMessage, contains('刷新重试'));
        expect(page.errorMessage, contains(failure == '超时' ? '超时' : '失败'));
        expect(page.errorMessage, isNot(contains('private fixture detail')));
        await t.pump(const Duration(seconds: 25));
        expect(ticks, 0);
        expect(reopens, 0);
        await page.changeEpisode(1, playerController: player);
        if (!player.result.isCompleted) player.result.complete(true);
        await t.pump(const Duration(seconds: 25));
        expect(page.errorMessage, isNull);
        expect(player.playback.loading, isFalse);
        expect(ticks, 0);
        expect(syncs, 0);
        attempt.cancel();
      });
    }

    for (final ready in [true, false]) {
      testWidgets('刷新后旧回退返回 $ready 不重启监控、不清理新播放器', (t) async {
        await open();
        final pending = fallback();
        await page.changeEpisode(1, playerController: player);
        player.result.complete(ready);
        await t.pump();
        await pending;
        await t.pump(const Duration(seconds: 25));
        expect(player.stops, 0);
        expect(page.errorMessage, isNull);
        expect(player.playback.loading, isFalse);
        expect(ticks, 0);
        expect(syncs, 0);
        attempt.cancel();
      });
    }
  });
}
