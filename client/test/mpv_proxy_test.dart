import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';
import 'package:xingchen/video_log.dart';

class _Native extends Fake implements NativePlayer {
  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {}
}

class _Player extends Fake implements Player {
  @override
  final platform = _Native();
  Media? opened;
  int disposed = 0;
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened = playable as Media;
  }

  @override
  Future<void> dispose() async {
    disposed++;
  }

  @override
  PlayerState get state => const PlayerState();
}

const remote = 'https://media.invalid/movie.mkv';
const local = 'http://127.0.0.1:12345/0123456789abcdef0123456789abcdef/media';
const reply = {'id': 12, 'url': local};
PlaybackInitParams params({
  String url = remote,
  bool live = false,
  bool file = false,
  bool hls = false,
}) => PlaybackInitParams(
  videoUrl: url,
  offset: 84,
  startPositionMs: 84072,
  forceSoftwareDecode: true,
  isLocalPlayback: file,
  isLive: live,
  external: true,
  videoSourceFormat: hls ? VideoSourceFormat.hls : VideoSourceFormat.auto,
  httpHeaders: const {'User-Agent': 'fixture', 'Cookie': 'fixture'},
  bangumiId: 1,
  pluginName: '',
  episode: 1,
  danmakuEpisodeNumber: 1,
  adBlockerEnabled: false,
  episodeTitle: '',
  referer: '',
  currentRoad: 0,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const events = MethodChannel('xingchen/media3/events');
  final calls = <MethodCall>[];
  final log = VideoLog.instance;
  late PlayerPlaybackController controller;
  late _Player player;
  late Future<Object?> Function() open;
  setUp(() {
    calls.clear();
    log.clear();
    player = _Player();
    controller = PlayerPlaybackController(
      shaderAssetService: ShaderAssetService(),
      debug: PlayerDebugController(),
      videoUrl: () => remote,
      isLocalPlayback: () => false,
    );
    open = () async => reply;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
      calls.add(call);
      if (call.method == 'openMpvProxy') return open();
      return null;
    });
  });
  tearDown(() async {
    await controller.stop();
    messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
    messenger.setMockMethodCallHandler(events, null);
    log.clear();
  });

  Future<Media?> prepare(PlaybackInitParams input, {bool android = true}) =>
      controller
          .installMpvPlayer(player)
          .prepareMedia(
            input,
            owner: 3,
            generation: 7,
            isAndroid: android,
            isCurrent: () => controller.isCurrentPlayer(player),
            suspended: () => controller.backgroundPaused,
          );

  test('杜比视界硬解回退复用 4×1MB 代理、毫秒 Media.start 与凭据隔离', () async {
    final input = params().copyWith(
      forceSoftwareDecode: false,
      mpvFallbackMode: MpvFallbackMode.dolbyVision,
    );
    final media = await prepare(input);
    expect(media!.uri, local);
    expect(media.start, const Duration(milliseconds: 84072));
    expect(media.httpHeaders, isEmpty);
    expect(calls.single.method, 'openMpvProxy');
    expect(log.entries.single.message, 'MPV 并发预取代理已启用 · 4×1MB');
  });

  test('代理只接收本代指标，MPV 续播不携带远端头，前后台转发且只关闭一次', () async {
    final media = await prepare(params());
    await openMpvMedia(
      player,
      media!,
      forceSoftwareDecode: true,
      play: false,
      isCurrent: () => true,
      isAndroid: true,
    );
    expect(player.opened!.uri, local);
    expect(player.opened!.httpHeaders, isEmpty);
    expect(player.opened!.start, const Duration(milliseconds: 84072));
    expect(calls.single.arguments, {
      'owner': 3,
      'generation': 7,
      'url': remote,
      'external': true,
      'headers': params().httpHeaders,
      'trustedOrigin': null,
    });
    for (final generation in [6, 7]) {
      await messenger.handlePlatformMessage(
        events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          'type': 'mpvFirstByte',
          'id': 12,
          'generation': generation,
          'ownerId': 3,
          'ms': 42,
        }),
        (_) {},
      );
    }
    await Future<void>.delayed(Duration.zero);
    expect(log.entries.map((e) => e.message), [
      'MPV 并发预取代理已启用 · 4×1MB',
      'MPV 代理首字节 · 42 ms',
    ]);
    await controller.setPrefetchSuspended(true);
    await controller.setPrefetchSuspended(false);
    await Future.wait([controller.stop(), controller.stop()]);
    expect(player.disposed, 1);
    expect(calls.map((c) => c.method), [
      'openMpvProxy',
      'setMpvProxySuspended',
      'setMpvProxySuspended',
      'closeMpvProxy',
    ]);
    expect(calls.skip(1).map((c) => c.arguments), [
      {'id': 12, 'suspended': true},
      {'id': 12, 'suspended': false},
      {'id': 12},
    ]);
  });

  test('直播、清单、本地文件、非 Android 均跳过代理', () async {
    for (final input in [
      params(live: true),
      params(hls: true),
      params(file: true),
      params(url: 'file:///movie'),
      params(url: 'https://media.invalid/playlist.M3U8?q=1'),
      params(url: local),
    ]) {
      final media = await prepare(input);
      expect(media!.uri, input.videoUrl);
      await controller.stop();
    }
    expect((await prepare(params(), android: false))!.uri, remote);
    expect(calls, isEmpty);
  });

  test('通道失败静默使用直链和原始请求头', () async {
    open = () async => throw PlatformException(code: 'unavailable');
    final media = await prepare(params());
    expect(media!.uri, remote);
    expect(media.httpHeaders, params().httpHeaders);
    expect(log.entries, isEmpty);
    expect(calls.single.method, 'openMpvProxy');
  });

  for (final timeout in [false, true]) {
    testWidgets('代理返回前${timeout ? "超时直连" : "切集"}，迟到句柄立即释放', (tester) async {
      final pending = Completer<Object?>();
      open = () => pending.future;
      final media = prepare(params());
      await tester.pump();
      if (timeout) {
        await tester.pump(const Duration(seconds: 1));
        expect((await media)!.uri, remote);
      } else {
        await controller.stop();
      }
      pending.complete(reply);
      await tester.pump();
      if (!timeout) expect(await media, isNull);
      await controller.stop();
      expect(calls.map((e) => e.method), ['openMpvProxy', 'closeMpvProxy']);
      expect(calls.last.arguments, {'id': 12});
      expect(log.entries, isEmpty);
    });
  }

  testWidgets('轨道晚于六秒就绪，五秒后只采样一次，属性值严格脱敏', (tester) async {
    final startup = MpvStartupDiagnostics(
      logs: const Stream.empty(),
      isCurrent: () => true,
      state: () => const PlayerState(
        buffering: true,
        position: Duration(milliseconds: 84072),
        buffer: Duration(seconds: 86),
      ),
      getProperty: (key) async => switch (key) {
        'vid' => '1',
        'aid' => local,
        'vo' => 'gpu',
        'video-params/w' => '1920',
        'video-params/h' => '1080',
        _ => throw StateError('unexpected'),
      },
    );
    await tester.pump(const Duration(milliseconds: 7740));
    expect(log.entries.single.message, contains('等待首帧 · 6s'));
    startup.tracksReady();
    await tester.pump(const Duration(milliseconds: 4999));
    startup.tracksReady();
    expect(log.entries, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(
      log.entries.last.message,
      'MPV 软解轨道后等待首帧 · 5s · vid=1 · aid=? · vo=gpu · video-params=1920×1080 · 播放=false · 缓冲=true · 位置=84072 ms · 已缓冲至=86000 ms',
    );
    await tester.pump(const Duration(seconds: 7));
    expect(log.entries, hasLength(2));
    startup.dispose();
  });

  testWidgets('首帧在定时器或属性读取期间到达时都取消快照', (tester) async {
    for (final seconds in [4, 5]) {
      final pending = Completer<String>();
      final owned = controller.installMpvPlayer(player);
      owned.startup = MpvStartupDiagnostics(
        logs: const Stream.empty(),
        isCurrent: () => true,
        state: () => player.state,
        getProperty: (_) => pending.future,
      );
      owned.startup!.tracksReady();
      await tester.pump(Duration(seconds: seconds));
      controller.markMpvFrameReady();
      pending.complete(local);
      await tester.pump(const Duration(seconds: 8));
      await controller.stop();
      expect(log.entries, isEmpty);
    }
  });
}
