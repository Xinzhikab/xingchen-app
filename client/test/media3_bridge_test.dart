import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late Media3Bridge bridge;
  final calls = <MethodCall>[];
  final failures = <String>[];
  final received = <Object?>[];

  void prepare() {
    calls.clear();
    received.clear();
    failures.clear();
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
      calls.add(call);
      return null;
    });
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      (call) async => null,
    );
    bridge = Media3Bridge(
      ownerId: 42,
      generation: 3,
      speed: 1.25,
      params: const PlaybackInitParams(
        videoUrl: 'https://room.invalid/movie',
        pageUrl: 'https://room.invalid',
        offset: 5,
        startPositionMs: 5289,
        autoPlay: false,
        isLocalPlayback: false,
        bangumiId: 1,
        pluginName: '星辰',
        episode: 1,
        danmakuEpisodeNumber: 1,
        httpHeaders: {'Authorization': 'Bearer fixture'},
        adBlockerEnabled: false,
        episodeTitle: '',
        referer: '',
        currentRoad: 0,
        useMedia3: true,
      ),
      onFailure: failures.add,
      onEvent: (e) => received.add(e['type']),
    );
  }

  tearDown(() {
    messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      null,
    );
  });

  void send(String type, int seq, [Map<String, Object?> extra = const {}]) =>
      messenger.handlePlatformMessage(
        Media3Bridge.events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...bridge.identity,
          'seq': seq,
          'type': type,
          'viewId': 1,
          ...extra,
        }),
        null,
      );

  test('挂载前保留意图，重新挂载只换画面，重复释放只调用一次', () async {
    prepare();
    bridge.expectSurface();
    await bridge.setSpeed(1.5);
    await bridge.setVolume(0.6);
    expect(calls, isEmpty);
    await bridge.attach(1, 'contain');
    await bridge.attach(1, 'contain');
    final args = calls.single.arguments as Map;
    expect(args['autoPlay'], false);
    expect(args['speed'], 1.5);
    expect(args['volume'], 0.6);
    expect(args['startPositionMs'], 5289);
    expect(args['headers'], {'Authorization': 'Bearer fixture'});
    await bridge.play();
    await bridge.seek(const Duration(milliseconds: 12345));
    await bridge.pause();
    await bridge.attach(2, 'cover');
    await bridge.setSuspended(true);
    await bridge.setSuspended(false);
    final releasing = bridge.dispose();
    expect(bridge.dispose(), same(releasing));
    await releasing;
    await bridge.play();
    expect(calls.map((c) => c.method), [
      'open',
      'play',
      'seek',
      'pause',
      'attach',
      'fit',
      'suspend',
      'resume',
      'dispose',
    ]);
    for (final call in calls) {
      expect(call.arguments['ownerId'], 42);
      expect(call.arguments['generation'], 3);
    }
    expect(failures, isEmpty);
  });

  testWidgets('旧代次、旧视图和乱序事件隔离，ready 不等于首帧', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('error', 90, {'generation': 2});
    send('error', 91, {'ownerId': 43});
    send('ready', 1, {'hasVideo': true, 'seekable': true});
    send('position', 1);
    send('firstFrame', 2, {'viewId': 99});
    await t.pump();
    expect(bridge.ready, true);
    expect(bridge.firstFrame, false);
    expect(bridge.seekable, true);
    send('firstFrame', 3);
    await t.pump();
    expect(bridge.firstFrame, true);
    expect(received, ['ready', 'firstFrame']);
    await t.pump(const Duration(seconds: 30));
    expect(failures, isEmpty);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('终态错误脱敏且只报一次，迟到事件不得复活', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('error', 1, {
      'http': 403,
      'message': 'https://example.invalid/private',
    });
    send('error', 2);
    send('ready', 3);
    await t.pump();
    expect(failures, ['HTTP 403']);
    expect(bridge.ready, false);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('重新绑定输出后等待当前视图首帧，后台旧事件无效', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'hasVideo': true});
    send('firstFrame', 2);
    await t.pump();
    expect(bridge.firstFrame, true);
    await bridge.attach(2, 'contain');
    send('firstFrame', 3);
    await t.pump();
    expect(bridge.firstFrame, false);
    send('firstFrame', 4, {'viewId': 2});
    await t.pump();
    expect(bridge.firstFrame, true);
    await bridge.setSuspended(true);
    send('ready', 5, {'viewId': 2});
    await t.pump();
    expect(bridge.ready, false);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('片尾直接 ENDED 无首帧不超时，回退重播后恢复首帧守护', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('completed', 1, {'completed': true, 'ready': false, 'seekable': true});
    send('surfaceReset', 2, {'surfaceEpoch': 1, 'valid': true});
    await t.pump();
    expect(bridge.prepared && bridge.seekable, isTrue);
    expect(bridge.firstFrame, isFalse);
    await t.pump(const Duration(seconds: 101));
    expect(failures, isEmpty);
    await bridge.seek(Duration.zero);
    await bridge.play();
    send('buffering', 3, {'completed': false, 'buffering': true});
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    expect(failures, isEmpty);
    send('ready', 4, {'completed': false, 'hasVideo': true});
    send('firstFrame', 5, {'surfaceEpoch': 1});
    await t.pump();
    expect(bridge.firstFrame, isTrue);
    await t.pump(const Duration(seconds: 21));
    expect(failures, isEmpty);
    send('surfaceReset', 6, {'surfaceEpoch': 2, 'valid': true});
    send('completed', 7, {'completed': true});
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    expect(failures, isEmpty);
    await bridge.seek(Duration.zero);
    send('ready', 8, {'completed': false, 'hasVideo': true});
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    expect(failures, ['首帧等待超时']);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('首帧先到仍守护 READY，挂载和首帧超时互不替代', (t) async {
    prepare();
    bridge.expectSurface();
    await t.pump(const Duration(seconds: 16));
    expect(failures, ['画面挂载超时']);
    await t.runAsync(bridge.dispose);
    prepare();
    await bridge.attach(1, 'contain');
    send('firstFrame', 1, {'ready': false});
    await t.pump();
    expect(bridge.firstFrame, isTrue);
    await t.pump(const Duration(seconds: 101));
    expect(failures, ['播放就绪超时']);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('同 viewId 重建只认新 Surface 的首帧，旧回调无效', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'hasVideo': true});
    send('firstFrame', 2);
    send('surfaceReset', 3, {'surfaceEpoch': 2, 'valid': false});
    send('firstFrame', 4, {'surfaceEpoch': 2});
    await t.pump();
    expect(bridge.firstFrame, isFalse);
    send('surfaceReset', 5, {'surfaceEpoch': 3, 'valid': true});
    send('firstFrame', 6, {'surfaceEpoch': 1});
    await t.pump();
    expect(bridge.firstFrame, isFalse);
    send('firstFrame', 7, {'surfaceEpoch': 3});
    await t.pump();
    expect(bridge.firstFrame, isTrue);
    await t.pump(const Duration(seconds: 21));
    expect(failures, isEmpty);
    send('surfaceReset', 8, {'surfaceEpoch': 4, 'valid': false});
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    expect(failures, ['首帧等待超时']);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('FLAC 系统回退重新要求 READY 和首帧，保留播放意图', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'hasVideo': true, 'playWhenReady': true});
    send('firstFrame', 2);
    send('flacFallback', 3);
    await t.pump();
    expect(bridge.wantsPlay, isTrue);
    expect(bridge.prepared || bridge.ready || bridge.firstFrame, isFalse);
    send('ready', 4, {'hasVideo': true});
    send('firstFrame', 5);
    await t.pump();
    await t.pump(const Duration(seconds: 101));
    expect(bridge.prepared && bridge.firstFrame, isTrue);
    expect(failures, isEmpty);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('周期位置不刷屏，重试耗尽仅通知一次', (t) async {
    prepare();
    VideoLog.instance.clear();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'state': 3, 'hasVideo': true});
    send('firstFrame', 2, {'state': 3});
    for (var i = 3; i <= 40; i++) {
      send('position', i, {'state': 3, 'positionMs': i});
    }
    await t.pump();
    expect(VideoLog.instance.entries, hasLength(1));
    bridge.logStall(3);
    expect(VideoLog.instance.entries.last.message, contains('pos=40'));
    bridge.stallFailed();
    bridge.stallFailed();
    expect(failures, ['自动重试后仍无播放进度']);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('允许后台音频时丢失 Surface 不误报，回前台重新守护', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'hasVideo': true});
    send('firstFrame', 2);
    send('surfaceReset', 3, {'surfaceEpoch': 2, 'valid': false});
    await t.pump();
    bridge.expectVideoOutput(false);
    await t.pump(const Duration(seconds: 30));
    expect(failures, isEmpty);
    bridge.expectVideoOutput(true);
    await t.pump(const Duration(seconds: 21));
    expect(failures, ['首帧等待超时']);
    await t.runAsync(bridge.dispose);
  });

  testWidgets('视频 ready 后无首帧超时，后台暂停不误报', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('ready', 1, {'hasVideo': true});
    await t.pump();
    await bridge.setSuspended(true);
    await t.pump(const Duration(seconds: 21));
    expect(failures, isEmpty);
    await bridge.setSuspended(false);
    send('ready', 2, {'hasVideo': true});
    await t.pump();
    await t.pump(const Duration(seconds: 21));
    expect(failures, ['首帧等待超时']);
    await t.runAsync(bridge.dispose);
  });
}
