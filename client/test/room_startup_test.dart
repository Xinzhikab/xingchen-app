import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/services/platform/platform_environment_service.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/kazumi/room_timeline.dart';

class _Downloads extends Fake implements DownloadController {}

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Manager extends Fake implements IDownloadManager {}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('xingchen/room');
  // On Linux, VideoPageController.dispose restores the desktop window mode.
  const desktop = MethodChannel('window_manager');
  setUp(
    () => messenger.setMockMethodCallHandler(desktop, (call) async {
      if (call.method == 'setFullScreen') return null;
      throw MissingPluginException();
    }),
  );
  tearDown(() => messenger.setMockMethodCallHandler(desktop, null));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));
  test('解析失败连续刷新，未创建的播放器不发释放命令或清理告警', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    final progress = RoomProgress();
    RoomPlaybackAttempt? previous;
    VideoLog.instance.clear();
    const methods = MethodChannel('xingchen/media3/methods');
    var calls = 0;
    messenger.setMockMethodCallHandler(methods, (call) async {
      calls++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(methods, null));
    page.roomOpen = (_, _) async {
      final attempt = RoomPlaybackAttempt(
        previous: previous,
        page: page,
        player: player,
        progress: progress,
        isMounted: () => true,
        onTick: (_) {},
      );
      previous = attempt;
      attempt.stopPlayer();
      attempt.stopPlayer();
      throw StateError('解析失败');
    };
    for (var i = 0; i < 3; i++) {
      await page.changeEpisode(1, playerController: player);
      expect(page.errorMessage, isNotNull);
    }
    await player.stop();
    await player.stop();
    expect(calls, 0);
    expect(VideoLog.instance.entries, isEmpty);
    player.dispose();
    page.dispose();
  });
  test('roomOpen 先结束再显示 Media3，不依赖 ready 或首帧回调', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    final done = Completer<void>();
    final configured = Completer<void>();
    page.roomOpen = (_, _) async {
      player.playback.configureMedia3(
        const PlaybackInitParams(
          videoUrl: 'https://media.invalid/movie.mkv',
          offset: 0,
          isLocalPlayback: false,
          bangumiId: 1,
          pluginName: '星辰',
          episode: 1,
          danmakuEpisodeNumber: 1,
          httpHeaders: {},
          adBlockerEnabled: false,
          episodeTitle: '',
          referer: '',
          currentRoad: 0,
          useMedia3: true,
        ),
        onFailure: fail,
        onSync: () {},
        onPlaying: (_) {},
      );
      configured.complete();
      await done.future;
    };
    final opening = page.changeEpisode(1, playerController: player);
    await configured.future;
    expect(player.playback.loading, isTrue);
    done.complete();
    await opening;
    expect(player.playback.loading, isFalse);
    expect(page.loading, isFalse);
    expect(player.playback.media3!.ready, isFalse);
    await player.stop();
    player.dispose();
    page.dispose();
  });
  test('重开后无进度进入当前页刷新入口，旧尝试不干扰手动刷新', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    final progress = RoomProgress()..retried = true;
    late RoomPlaybackAttempt attempt;
    page.roomOpen = (_, _) async {
      attempt = RoomPlaybackAttempt(
        previous: null,
        page: page,
        player: player,
        progress: progress,
        isMounted: () => true,
        onTick: (_) {},
      );
      player.playback.loading = false;
    };
    await page.changeEpisode(1, playerController: player);
    final old = attempt;
    for (var i = 0; i < 24; i++) {
      progress.sampleMedia3(
        position: Duration.zero,
        buffer: Duration.zero,
        completed: false,
        playing: true,
      );
    }
    expect(progress.exhausted, isTrue);
    old.failMedia3('自动重试后仍无播放进度');
    expect(page.errorMessage, contains('刷新重试'));
    expect(player.playback.loading, isTrue);
    await page.changeEpisode(1, playerController: player);
    old.failMedia3('旧事件');
    expect(page.errorMessage, isNull);
    expect(player.playback.loading, isFalse);
    attempt.cancel();
    await player.stop();
    player.dispose();
    page.dispose();
  });
  test('通过星辰原生通道读取 Android 版本', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'getAndroidSdkVersion');
      return 35;
    });
    expect(await PlatformEnvironmentService.readAndroidSdk(), 35);
  });
  test('通道缺失或异常回退兼容渲染器', () async {
    expect(await PlatformEnvironmentService.readAndroidSdk(), 0);
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => throw PlatformException(code: 'unsupported'),
    );
    expect(await PlatformEnvironmentService.readAndroidSdk(), 0);
  });
  test('初始化失败保留原版重试入口，重试成功清除错误', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    page.roomOpen = (episode, road) async {
      throw StateError('https://fixture.invalid/video');
    };
    await page.changeEpisode(1, playerController: player);
    expect(page.errorMessage, isNotNull);
    expect(player.playback.loading, true);
    expect(page.errorMessage, isNot(contains('fixture.invalid')));
    page.roomOpen = (episode, road) async {
      player.playback.loading = false;
    };
    await page.changeEpisode(1, playerController: player);
    expect(page.errorMessage, isNull);
    expect(page.loading, false);
    expect(player.playback.loading, false);
    page.failRoomMedia3(page.playbackSessionId, 'HTTP 403');
    expect(page.errorMessage, contains('Media3 播放失败'));
    expect(page.errorMessage, contains('刷新重试'));
    expect(
      VideoLog.issue('HTTP 403 https://fixture.invalid/video'),
      'HTTP 403',
    );
  });
  test('同集并发打开共享失败结果，手动重试重新请求', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    final response = Completer<void>();
    var requests = 0;
    page.roomOpen = (episode, road) async {
      if (++requests == 1) await response.future;
      player.playback.loading = false;
    };
    final first = page.changeEpisode(1, playerController: player);
    final duplicate = page.changeEpisode(1, playerController: player);
    await Future<void>.delayed(Duration.zero);
    final initialRequests = requests;
    final wasLoading = page.loading;
    response.completeError(StateError('解析失败'));
    await Future.wait([first, duplicate]);
    expect(initialRequests, 1);
    expect(wasLoading, isTrue);
    expect(page.errorMessage, isNotNull);
    await page.changeEpisode(1, playerController: player);
    expect(requests, 2);
    expect(page.errorMessage, isNull);
    expect(player.playback.loading, isFalse);
  });
  test('切集投票不提前结束当前片源解析，成功后可再刷新', () async {
    final page = VideoPageController(_History(), _Repo(), _Manager());
    final player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    final response = Completer<void>();
    final requests = <int>[];
    page.roomOpen = (episode, road) async {
      requests.add(episode);
      if (episode == 1) {
        await response.future;
        player.playback.loading = false;
      }
    };
    final first = page.changeEpisode(1, playerController: player);
    await page.changeEpisode(2, playerController: player);
    expect(page.loading, isTrue);
    final duplicate = page.changeEpisode(1, playerController: player);
    response.complete();
    await Future.wait([first, duplicate]);
    expect(page.loading, isFalse);
    expect(requests, [1, 2]);
    await page.changeEpisode(1, playerController: player);
    expect(requests, [1, 2, 1]);
  });
}
