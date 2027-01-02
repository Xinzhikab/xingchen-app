import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';

class _Clock extends Fake implements Stopwatch {
  @override
  int elapsedMilliseconds = 0;
}

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  late Media3Bridge bridge;
  final calls = <MethodCall>[];
  final failures = <String>[];
  final received = <Object?>[];

  void prepare({Stopwatch? clock, int generation = 3}) {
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
      generation: generation,
      speed: 1.25,
      diagnosticClock: clock,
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

  List<String> startupLines() => VideoLog.instance.entries
      .map((entry) => entry.message)
      .where((message) => message.startsWith('Media3 首缓冲'))
      .toList();

  for (final format in [
    {'mimeType': 'video/dolby-vision', 'codecs': 'dvhe.05.06'},
    {'colorInfo': 'DolbyVision'},
    {'dvProfile': 5},
    {'mimeType': 'video/hevc', 'dvProfile': 5},
    for (final codec in ['dvhe', 'dvh1', 'dvav', 'dva1', 'dav1', 'dvc1'])
      {'codecs': '$codec.05.06'},
  ]) {
    testWidgets('未选中杜比视界轨识别回退模式 $format', (t) async {
      prepare();
      VideoLog.instance.clear();
      await bridge.attach(1, 'contain');
      send('trackFormat', 1, {
        'kind': 'video',
        'stage': 'selection',
        'selected': false,
        'support': 1,
        ...format,
        'url': 'https://private.invalid/?token=private',
        'headers': {'Authorization': 'private'},
      });
      send('error', 2, {'category': 'VIDEO_UNSUPPORTED', 'code': 4005});
      await t.pump();
      expect(
        bridge.mpvFallbackMode,
        (format['dvProfile'] == 5) ||
                (format['codecs'] is String &&
                    Media3Bridge.isDolbyVisionProfile5Codec(
                      format['codecs'] as String,
                    ))
            ? MpvFallbackMode.dolbyVisionProfile5
            : MpvFallbackMode.dolbyVision,
      );
      expect(failures.single, contains('Media3 4005'));
      expect(
        VideoLog.instance.entries.any((e) => e.message.contains('private')),
        isFalse,
      );
      await t.runAsync(bridge.dispose);
    });
  }

  for (final codec in ['vp09.00.10.08', 'hev1.02.10', 'avc1.640028']) {
    testWidgets('非杜比 codec 不会凭两位数字误判 Profile $codec', (t) async {
      prepare();
      await bridge.attach(1, 'contain');
      send('trackFormat', 1, {
        'kind': 'video',
        'stage': 'selection',
        'selected': false,
        'support': 1,
        'mimeType': codec.startsWith('vp09')
            ? 'video/x-vnd.on2.vp9'
            : 'video/hevc',
        'codecs': codec,
      });
      send('error', 2, {'category': 'VIDEO_UNSUPPORTED', 'code': 4005});
      await t.pump();
      expect(bridge.mpvFallbackMode, MpvFallbackMode.software);
      await t.runAsync(bridge.dispose);
    });
  }

  for (final codec in ['dvhe.05.06', 'dvc1.08.06']) {
    testWidgets('显式杜比 codec $codec 提取 DV profile', (t) async {
      prepare();
      await bridge.attach(1, 'contain');
      send('trackFormat', 1, {
        'kind': 'video',
        'stage': 'selection',
        'selected': false,
        'support': 1,
        'mimeType': 'video/hevc',
        'codecs': codec,
      });
      send('error', 2, {'category': 'VIDEO_UNSUPPORTED', 'code': 4005});
      await t.pump();
      expect(
        bridge.mpvFallbackMode,
        codec == 'dvhe.05.06'
            ? MpvFallbackMode.dolbyVisionProfile5
            : MpvFallbackMode.dolbyVision,
      );
      await t.runAsync(bridge.dispose);
    });
  }

  testWidgets('失败视频轨优先于备选轨，音轨和过期事件不能污染回退模式', (t) async {
    prepare();
    await bridge.attach(1, 'contain');
    send('trackFormat', 1, {
      'kind': 'video',
      'stage': 'error',
      'mimeType': 'video/dolby-vision',
    });
    send('trackFormat', 2, {
      'kind': 'video',
      'stage': 'error',
      'selected': false,
      'mimeType': 'video/avc',
    });
    await t.pump();
    expect(bridge.mpvFallbackMode, MpvFallbackMode.dolbyVision);
    await t.runAsync(bridge.dispose);

    prepare(generation: 4);
    await bridge.attach(1, 'contain');
    for (final event in [
      {'generation': 3, 'kind': 'video'},
      {'kind': 'audio'},
      {'kind': 'video', 'viewId': 2},
    ]) {
      send('trackFormat', 1, {
        'stage': 'error',
        'mimeType': 'video/dolby-vision',
        ...event,
      });
    }
    send('trackFormat', 2, {
      'kind': 'video',
      'stage': 'selection',
      'selected': true,
      'mimeType': 'video/avc',
      'codecs': 'avc1.6e0033',
    });
    send('trackFormat', 3, {
      'kind': 'video',
      'stage': 'selection',
      'selected': false,
      'support': 1,
      'mimeType': 'video/dolby-vision',
    });
    await t.pump();
    expect(bridge.mpvFallbackMode, MpvFallbackMode.software);
    await t.runAsync(bridge.dispose);
  });

  void buffering(int seq, int bytes, {int serial = 0, int generation = 3}) =>
      send('position', seq, {
        'generation': generation,
        'state': 2,
        'ready': false,
        'buffering': true,
        'playWhenReady': true,
        'seekSerial': serial,
        'bytes': bytes,
        'networkBytes': bytes * 2,
        'prefetch': '4x1M',
        'positionMs': 68573,
        'bufferedMs': 69000,
        'totalBuffer': 427,
        'videoReady': true,
        'audioReady': false,
        'audioTrackInit': false,
        'frames': 0,
        'loading': true,
      });

  testWidgets('旋转尺寸只记首尾与有效性变化，不漏事件，释放后不补写', (t) async {
    prepare();
    VideoLog.instance.clear();
    await bridge.attach(1, 'contain');
    void surface(int n, {bool valid = true}) => send('surface', n, {
      'surfaceType': 'surfaceView',
      'viewW': n,
      'viewH': 100,
      'surfaceW': n,
      'surfaceH': 100,
      'valid': valid,
    });
    List<String> lines() => VideoLog.instance.entries
        .map((e) => e.message)
        .where((s) => s.contains('surfaceView'))
        .toList();
    for (var i = 1; i <= 25; i++) {
      surface(i);
      await t.pump(const Duration(milliseconds: 40));
    }
    expect(received.where((e) => e == 'surface'), hasLength(25));
    expect(lines(), hasLength(1));
    await t.pump(const Duration(milliseconds: 300));
    expect(lines(), hasLength(2));
    expect(lines().last, contains('25×100'));
    surface(26, valid: false);
    surface(27);
    surface(28);
    await t.pump();
    expect(lines(), hasLength(4));
    await t.runAsync(bridge.dispose);
    await t.pump(const Duration(seconds: 1));
    expect(lines(), hasLength(4));
  });

  testWidgets('首次缓冲按 5、12、20 秒采样，seek 只换吞吐基线', (t) async {
    final clock = _Clock();
    prepare(clock: clock);
    VideoLog.instance.clear();
    await bridge.attach(1, 'contain');
    buffering(1, 1000);
    await t.pump();
    Future<void> advance(int ms) async {
      clock.elapsedMilliseconds += ms;
      await t.pump(Duration(milliseconds: ms));
    }

    await advance(4900);
    buffering(2, 491000);
    await t.pump();
    expect(startupLines(), isEmpty);
    await advance(100);
    expect(startupLines().single, contains('5 秒 · pos=68573 buffered=69000'));
    expect(
      startupLines().single,
      contains('ahead=427 ms bytesDelta=490000 kbps=800'),
    );
    expect(
      startupLines().single,
      contains('videoReady=true audioReady=false audioTrackInit=false'),
    );
    expect(
      startupLines().single,
      contains('frames=0 seekSerial=0 loading=true'),
    );
    expect(startupLines().single, contains('prefetch=4x1M netKbps=1600'));
    expect(startupLines().single, endsWith('sampleAgeMs=100'));
    await advance(2000);
    send('seekBaseline', 3, {'seekSerial': 1, 'bytes': 900000});
    await t.pump();
    await advance(4900);
    buffering(4, 1880000, serial: 1);
    await t.pump();
    await advance(100);
    expect(startupLines()[1], contains('12 秒'));
    expect(startupLines()[1], contains('bytesDelta=980000 kbps=1600'));
    expect(startupLines()[1], contains('seekSerial=1'));
    await advance(7900);
    buffering(5, 1880000, serial: 1);
    await t.pump();
    await advance(100);
    expect(startupLines()[2], contains('20 秒'));
    expect(startupLines()[2], contains('bytesDelta=0 kbps=0'));
    await advance(20000);
    expect(startupLines(), hasLength(3));
    await t.runAsync(bridge.dispose);
  });

  for (final stop in [
    'pause',
    'remotePause',
    'suspend',
    'background',
    'ready',
    'ended',
    'release',
    'replace',
  ]) {
    testWidgets('首缓冲采样停止于 $stop，迟到事件不会恢复', (t) async {
      final clock = _Clock();
      prepare(clock: clock);
      VideoLog.instance.clear();
      await bridge.attach(1, 'contain');
      buffering(1, 0);
      await t.pump();
      clock.elapsedMilliseconds = 5000;
      await t.pump(const Duration(seconds: 5));
      expect(startupLines(), hasLength(1));
      switch (stop) {
        case 'pause':
          await bridge.pause();
        case 'remotePause':
          send('buffering', 2, {'playWhenReady': false});
        case 'suspend':
          await bridge.setSuspended(true);
        case 'background':
          bridge.expectVideoOutput(false);
        case 'ready':
          send('ready', 2, {'hasVideo': false});
        case 'ended':
          send('completed', 2, {'completed': true});
        case 'release':
          await t.runAsync(bridge.dispose);
        case 'replace':
          await t.runAsync(bridge.dispose);
          prepare(clock: clock, generation: 4);
          await bridge.attach(1, 'contain');
      }
      if (stop != 'remotePause') buffering(3, 100, generation: 3);
      await t.pump();
      clock.elapsedMilliseconds = 30000;
      await t.pump(const Duration(seconds: 25));
      expect(startupLines(), hasLength(1));
      await t.runAsync(bridge.dispose);
    });
  }

  testWidgets('暂停前的缓冲时间保留，恢复后不重复已记录的时点', (t) async {
    final clock = _Clock();
    prepare(clock: clock);
    VideoLog.instance.clear();
    await bridge.attach(1, 'contain');
    Future<void> advance(int ms) async {
      clock.elapsedMilliseconds += ms;
      await t.pump(Duration(milliseconds: ms));
    }

    buffering(1, 0);
    await t.pump();
    await advance(7000);
    await bridge.pause();
    send('buffering', 2, {'playWhenReady': false});
    await t.pump();
    await advance(20000);
    expect(startupLines(), hasLength(1));
    await bridge.play();
    buffering(3, 200000);
    await t.pump();
    await advance(4999);
    expect(startupLines(), hasLength(1));
    await advance(1);
    expect(startupLines(), hasLength(2));
    expect(startupLines().last, contains('12 秒'));
    await t.runAsync(bridge.dispose);
  });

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
    expect(bridge.startupComplete, false);
    expect(bridge.seekable, true);
    send('firstFrame', 3);
    await t.pump();
    expect(bridge.firstFrame, true);
    expect(bridge.startupComplete, true);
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
    expect(bridge.startupComplete, true);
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
