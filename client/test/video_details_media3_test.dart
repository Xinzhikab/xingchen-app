import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart' show NetworkLogLevel;
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/player/video_details_sheet.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
import 'package:xingchen/video_log.dart';

class _Downloads extends Fake implements DownloadController {}

const _params = PlaybackInitParams(
  videoUrl: 'https://media.invalid/fixture?token=fixture-query',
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
);

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late PlayerController player;
  int sequence = 0;
  String? copied;

  void configure() => player.playback.configureMedia3(
    _params,
    onFailure: fail,
    onSync: () {},
    onPlaying: (_) {},
  );

  Future<void> send(
    String type, [
    Map<String, Object?> fields = const {},
    Media3Bridge? owner,
  ]) async {
    final session = owner ?? player.playback.media3!;
    await messenger.handlePlatformMessage(
      Media3Bridge.events.name,
      const StandardMethodCodec().encodeSuccessEnvelope({
        ...session.identity,
        'viewId': 1,
        'seq': ++sequence,
        'type': type,
        ...fields,
      }),
      (_) {},
    );
  }

  Future<void> tracks() async {
    await send('trackFormat', {
      'kind': 'video',
      'selected': true,
      'stage': 'selection',
      'mimeType': 'video/hevc',
      'codecs': 'hvc1.1.6.L120.B0',
      'trackWidth': 1920,
      'trackHeight': 1080,
      'frameRate': 23.976,
    });
    await send('trackFormat', {
      'kind': 'audio',
      'selected': true,
      'stage': 'selection',
      'mimeType': 'audio/mp4a-latm',
      'codecs': 'mp4a.40.2',
      'channels': 2,
      'sampleRate': 48000,
    });
    await send('decoder', {
      'kind': 'video',
      'decoder': 'c2.qti.hevc.decoder',
      'decoderMode': 'hardware',
    });
    await send('decoder', {
      'kind': 'audio',
      'decoder': 'c2.android.aac.decoder',
      'decoderMode': 'software',
    });
  }

  Future<void> open(
    WidgetTester t, {
    Size size = const Size(390, 844),
    Brightness brightness = Brightness.light,
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = size;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: Colors.blue,
            brightness: brightness,
          ),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  showVideoDetailsSheet(context, playerController: player),
              child: const Text('打开详情'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开详情'));
    await t.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    if (size.width < size.height) {
      expect(find.byType(GlassSurface), findsNothing);
      expect(find.byType(BottomSheet), findsOneWidget);
      expect(
        t.getTopLeft(find.byType(BottomSheet)).dy,
        greaterThanOrEqualTo(size.width * 9 / 16),
      );
      expect(Theme.of(t.element(find.text('播放信息'))).brightness, brightness);
    }
  }

  setUp(() {
    sequence = 0;
    copied = null;
    player = PlayerController(
      ShaderAssetService(),
      _Downloads(),
      AudioController(),
    );
    VideoLog.instance.clear();
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (_) async => null);
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String;
      }
      return null;
    });
  });

  tearDown(() async {
    await player.playback.detachMedia3();
    VideoLog.instance.clear();
    messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
    messenger.setMockMethodCallHandler(
      MethodChannel(Media3Bridge.events.name),
      null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });

  testWidgets('采集选中轨道和累计快照，拒绝备选轨道及非技术字符串', (t) async {
    configure();
    final bridge = player.playback.media3!;
    await bridge.attach(1, 'contain');
    await tracks();
    await send('trackFormat', {
      'kind': 'video',
      'selected': false,
      'mimeType': 'video/avc',
      'trackWidth': 640,
    });
    await send('audioFormat', {'channels': 6, 'sampleRate': 96000});
    await send('position', {
      'positionMs': 2000,
      'durationMs': 10000,
      'bufferedMs': 5000,
      'totalBuffer': 3000,
      'bytes': 2097152,
      'frames': 48,
      'speed': 1.5,
    });
    await send('loadCancel', {'bytes': 12});
    final data = bridge.telemetry;
    expect(data.width, 1920);
    expect(data.height, 1080);
    expect(data.videoMime, 'video/hevc');
    expect(data.videoCodecs, 'hvc1.1.6.L120.B0');
    expect(data.fps, 23.976);
    expect(data.audioMime, 'audio/mp4a-latm');
    expect(data.channels, 6);
    expect(data.sampleRate, 96000);
    expect(data.videoDecoder, 'c2.qti.hevc.decoder');
    expect(data.audioDecoder, 'c2.android.aac.decoder');
    expect(data.decoderMode, 'hardware');
    expect(data.positionMs, 2000);
    expect(data.durationMs, 10000);
    expect(data.bufferedMs, 5000);
    expect(data.aheadMs, 3000);
    expect(data.bytes, 2097152);
    expect(data.frames, 48);
    expect(data.speed, 1.5);
    await send('trackFormat', {
      'kind': 'audio',
      'selected': true,
      'mimeType': _params.videoUrl,
      'codecs': 'token=fixture-codec',
    });
    await send('decoder', {'kind': 'audio', 'decoder': _params.videoUrl});
    expect(bridge.telemetry.audioMime, isEmpty);
    expect(bridge.telemetry.audioCodecs, isEmpty);
    expect(bridge.telemetry.audioDecoder, 'unknown');
    await t.runAsync(player.playback.detachMedia3);
  });

  testWidgets('切集与 detach 同步清空，旧代次和迟到事件不能污染新集', (t) async {
    configure();
    final old = player.playback.media3!;
    await old.attach(1, 'contain');
    await tracks();
    await send('position', {
      'positionMs': 5000,
      'durationMs': 10000,
      'width': 1920,
      'height': 1080,
    });
    configure();
    expect(old.telemetry.width, isNull);
    expect(player.playback.media3!.telemetry.videoMime, isEmpty);
    expect(player.playback.duration, Duration.zero);
    expect(player.debug.playerWidth, 0);
    final current = player.playback.media3!;
    await current.attach(1, 'contain');
    await send('videoSize', {'width': 99, 'height': 99}, old);
    expect(current.telemetry.width, isNull);
    await send('videoSize', {'width': 1280, 'height': 720});
    expect(current.telemetry.width, 1280);
    final release = player.playback.detachMedia3();
    expect(current.telemetry.width, isNull);
    expect(player.playback.usingMedia3, isFalse);
    expect(player.debug.playerWidth, 0);
    await t.runAsync(() => release);
  });

  testWidgets('Media3 概览随原生事件实时刷新全部技术信息', (t) async {
    configure();
    await player.playback.media3!.attach(1, 'contain');
    await open(t);
    expect(find.text('等待画面'), findsOneWidget);
    await tracks();
    await send('position', {
      'positionMs': 2000,
      'durationMs': 10000,
      'bufferedMs': 5000,
      'totalBuffer': 3000,
      'bytes': 2097152,
      'frames': 48,
      'speed': 1.5,
      'playing': true,
    });
    await t.pump();
    for (final text in [
      '1920 × 1080',
      'Media3（硬解）',
      'video/hevc · hvc1.1.6.L120.B0',
      '23.98 fps',
      'audio/mp4a-latm · mp4a.40.2',
      '48000 Hz',
      '2 channels',
      'c2.qti.hevc.decoder · 硬解',
      'c2.android.aac.decoder · 系统软解',
      '0:00:02 / 0:00:10',
      '0:00:05',
      '3.00 s',
      '2.00 MB',
      '48',
      '1.50×',
    ]) {
      expect(find.text(text), findsOneWidget, reason: text);
    }
    await send('position', {
      'positionMs': 3000,
      'bytes': 512,
      'frames': 72,
      'speed': 2.0,
    });
    await t.pump();
    expect(find.text('0.50 KB'), findsOneWidget);
    expect(find.text('2.00×'), findsOneWidget);
    await send('decoder', {
      'kind': 'video',
      'decoder': 'c2.android.hevc.decoder',
      'decoderMode': 'software',
    });
    await t.pump();
    expect(find.text('Media3（系统软解）'), findsOneWidget);
    await player.playback.media3!.setSpeed(1.75);
    await t.pump();
    expect(find.text('1.75×'), findsOneWidget);
    await t.runAsync(player.playback.detachMedia3);
    await t.pump();
    expect(find.text('MPV'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('VideoLog 实时显示级别时间，复制和展示均脱敏', (t) async {
    configure();
    await open(t);
    await t.tap(find.text('日志'));
    await t.pumpAndSettle();
    VideoLog.instance.add(
      'fixture-log https://user:fixture-pass@media.invalid/private/fixture-path?token=fixture-query,fixture-tail#fixture-fragment token=fixture-loose',
      level: NetworkLogLevel.warning,
    );
    await t.pumpAndSettle();
    expect(find.text('1 条记录'), findsOneWidget);
    final rich = t
        .widgetList<RichText>(find.byType(RichText))
        .map((w) => w.text.toPlainText())
        .join('\n');
    expect(rich, contains('warn'));
    expect(rich, matches(RegExp(r'\d{2}:\d{2}:\d{2}')));
    for (final secret in [
      'fixture-pass',
      'fixture-path',
      'fixture-query',
      'fixture-tail',
      'fixture-fragment',
      'fixture-loose',
    ]) {
      expect(rich, isNot(contains(secret)));
    }
    await t.tap(find.text('复制全部'));
    await t.pump();
    expect(copied, contains('fixture-log'));
    expect(copied, isNot(contains('fixture-query')));
    expect(copied, isNot(contains('fixture-loose')));
    VideoLog.instance.add('second-log');
    await t.pumpAndSettle();
    expect(find.text('2 条记录'), findsOneWidget);
    await t.tap(find.textContaining('second-log', findRichText: true));
    await t.pump();
    expect(copied, contains('second-log'));
    expect(t.takeException(), isNull);
  });

  testWidgets('MPV 保留原有参数轨道码率及日志', (t) async {
    final debug = player.debug;
    debug.playerWidth = 640;
    debug.playerHeight = 360;
    debug.playerVideoBitrate = '1200 kbps';
    debug.playerAudioBitrate = '128 kbps';
    debug.playerVideoParams = 'mpv-video-params';
    debug.playerVideoTracks = 'mpv-video-track';
    debug.playerAudioParams = 'mpv-audio-params';
    debug.playerAudioTracks = 'mpv-audio-track';
    debug.playerLog.add('PlayerLog(prefix: mpv, level: info, text: mpv-log)');
    await open(t);
    expect(find.text('MPV'), findsOneWidget);
    expect(find.text('640 × 360'), findsOneWidget);
    expect(find.text('1200 kbps'), findsOneWidget);
    await t.scrollUntilVisible(
      find.text('视频参数'),
      200,
      scrollable: find
          .descendant(
            of: find.byKey(const PageStorageKey('video-details-overview')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.tap(find.text('视频参数'));
    await t.pumpAndSettle();
    expect(find.text('mpv-video-params'), findsOneWidget);
    expect(find.text('mpv-video-track'), findsOneWidget);
    await t.tap(find.text('日志'));
    await t.pumpAndSettle();
    expect(find.textContaining('mpv-log', findRichText: true), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    for (final size in [
      const Size(320, 640),
      const Size(844, 390),
      const Size(640, 320),
    ]) {
      testWidgets('双主题横竖屏布局 $brightness $size', (t) async {
        configure();
        await open(t, size: size, brightness: brightness);
        expect(find.byType(BackdropFilter), findsNothing);
        if (size.width > size.height) {
          final rect = t.getRect(find.byType(VideoSidePanelSurface));
          expect(rect.right, size.width);
          expect(rect.left, greaterThanOrEqualTo(size.width / 2));
          expect(
            Theme.of(t.element(find.text('播放信息'))).brightness,
            Brightness.dark,
          );
        } else {
          expect(find.byTooltip('关闭'), findsOneWidget);
        }
        await t.tap(find.text('日志'));
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      });
    }
  }
}
