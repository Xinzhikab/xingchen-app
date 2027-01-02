import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/bean/widget/side_panel_transition.dart';
import 'package:xingchen/kazumi/pages/player/player_item_panel.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/live/bilibili_live_site.dart';
import 'package:xingchen/live/live_site.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
import 'package:xingchen/video_log.dart';

class _Service extends AuthService {
  _Service() : super.forTest(const MethodChannel('fixture')) {
    room.value = Room.parse({
      'id': 'A',
      'generation': 2,
      'name': '旧名',
      'playback': {'fileId': '1', 'selectionVersion': 5},
      'files': [
        {'id': '1', 'work': 'show'},
      ],
    });
  }

  @override
  Uri get adminPage => Uri.https('room.invalid');
  @override
  String cacheScope(Room expected) => 'scope';
  @override
  bool canControl(Room r) => false;
  final calls = <(String, Map<String, dynamic>)>[];
  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    calls.add((event, fields));
    return {'success': true};
  }
}

class _Mpv extends Fake implements NativePlayer {
  _Mpv(this.calls);
  final List<Object> calls;

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async => calls.add((property, value, waitForInitialization));
}

class _Player extends Fake implements Player {
  final calls = <Object>[];

  @override
  late final platform = _Mpv(calls);

  @override
  Future<void> open(Playable playable, {bool play = true}) async =>
      calls.add(('open', play));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('杜比视界保留硬解和 10-bit 帧处理，仅启用快速探测并暂停打开', () async {
    for (final forced in [true, false]) {
      final player = _Player();
      await openMpvMedia(
        player,
        Media('https://media.invalid/dv'),
        forceSoftwareDecode: forced,
        fallbackMode: MpvFallbackMode.dolbyVision,
        isAndroid: true,
        play: true,
        isCurrent: () => true,
      );
      expect(player.calls, [
        ('hwdec', 'mediacodec-copy', true),
        ('vo', 'gpu', true),
        ('tone-mapping', 'bt.2390', true),
        ('hr-seek', 'no', true),
        ('demuxer-lavf-probesize', '1048576', true),
        ('demuxer-lavf-analyzeduration', '1', true),
        ('open', false),
      ]);
    }
  });

  testWidgets('杜比视界首帧诊断区分模式且过滤原始 MPV 日志凭据', (t) async {
    final log = VideoLog.instance..clear();
    addTearDown(log.clear);
    final logs = StreamController<PlayerLog>.broadcast(sync: true);
    addTearDown(logs.close);
    final diagnostics = MpvStartupDiagnostics(
      logs: logs.stream,
      state: () => const PlayerState(),
      isCurrent: () => true,
      fallbackMode: MpvFallbackMode.dolbyVision,
    );
    addTearDown(diagnostics.dispose);
    logs.add(
      const PlayerLog(
        prefix: 'vo/gpu',
        level: 'error',
        text: 'surface https://private.invalid/?token=secret Cookie=private',
      ),
    );
    await t.pump(const Duration(seconds: 6));
    expect(log.entries, hasLength(2));
    expect(
      log.entries.every((e) => e.message.contains('杜比视界 (gpu + bt.2390)')),
      isTrue,
    );
    expect(
      log.entries.any(
        (e) => RegExp('private|secret|Cookie').hasMatch(e.message),
      ),
      isFalse,
    );
  });

  test('VO 初始化失败匹配原生日志且排除普通解码/网络和信息日志', () {
    for (final message in [
      'Failed initializing any suitable GPU context!',
      'Failed to create a surface',
      'Could not open video output',
      'Unable to configure renderer',
    ]) {
      expect(
        isMpvVideoOutputFailure(message, prefix: 'vo/gpu-next', level: 'error'),
        isTrue,
      );
    }
    for (final message in [
      'Error opening/initializing the selected video_out (--vo) device.',
      'Video output initialization failed',
    ]) {
      expect(isMpvVideoOutputFailure(message), isTrue);
    }
    expect(
      isMpvVideoOutputFailure(
        'Failed initializing context',
        prefix: 'vo/gpu-next',
        level: 'info',
      ),
      isFalse,
    );
    expect(
      isMpvVideoOutputFailure(
        'Failed initializing decoder',
        prefix: 'vd',
        level: 'error',
      ),
      isFalse,
    );
    expect(isMpvVideoOutputFailure('HTTP connection failed'), isFalse);
  });

  test('网盘预热额外预留 6 秒，前台解析仍有 25 秒', () {
    final service = _Service();
    final room = service.room.value!;
    final normal = RoomInterface(service, room, room.files);
    addTearDown(normal.dispose);
    expect(normal.resolveTimeout, const Duration(seconds: 25));
    final drive = Room.parse({
      ...room.data,
      'files': [
        {'id': '1', 'provider': 'openlist'},
      ],
    })!;
    final link = RoomInterface(service, drive, drive.files);
    addTearDown(link.dispose);
    expect(link.resolveTimeout, const Duration(seconds: 31));
  });

  test('仅 Android 强制软解在打开前启用快速探测和关键帧跳转', () async {
    for (final android in [true, false]) {
      for (final software in [true, false]) {
        final player = _Player();
        await openMpvMedia(
          player,
          Media('https://media.invalid/video'),
          forceSoftwareDecode: software,
          isAndroid: android,
          play: true,
          isCurrent: () => true,
        );
        expect(player.calls, [
          if (software) ('hwdec', 'no', true),
          if (android && software) ...[
            ('hr-seek', 'no', true),
            ('vd-lavc-fast', 'yes', true),
            ('demuxer-lavf-probesize', '1048576', true),
            ('demuxer-lavf-analyzeduration', '1', true),
          ],
          ('open', !software),
        ]);
      }
    }
  });

  testWidgets('软解首帧前只记录三条脱敏警告和一次六秒快照，首帧或切片后停止', (t) async {
    final log = VideoLog.instance..clear();
    addTearDown(log.clear);
    final logs = StreamController<PlayerLog>.broadcast(sync: true);
    addTearDown(logs.close);
    var current = true;
    const external = 'https://media.invalid/external';
    MpvStartupDiagnostics start() => MpvStartupDiagnostics(
      logs: logs.stream,
      isCurrent: () => current,
      state: () => const PlayerState(
        buffering: true,
        width: 1920,
        height: 1080,
        position: Duration(milliseconds: 84072),
        tracks: Tracks(
          audio: [
            AudioTrack('auto', null, null),
            AudioTrack('no', null, null),
            AudioTrack(external, null, null),
          ],
        ),
      ),
    );
    void emit(String source, String level) => logs.add(
      PlayerLog(
        prefix: source,
        level: level,
        text: 'surface timeout $external',
      ),
    );
    final slow = start();
    emit('ad', 'error');
    emit('vo', 'info');
    emit('vd', 'warn');
    emit('vo/gpu', 'error');
    emit('vd', 'error');
    emit('vo', 'warn');
    await t.pump(const Duration(milliseconds: 5999));
    expect(log.entries, hasLength(3));
    expect(log.entries[1].message, contains('vo · error'));
    await t.pump(const Duration(milliseconds: 1));
    expect(
      log.entries.last.message,
      'MPV 软解等待首帧 · 6s · 播放=false · 缓冲=true · 视频轨=0 · 音轨=1 · 尺寸=1920×1080 · 位置=84072 ms',
    );
    expect(
      log.entries.any((e) => e.message.contains('media.invalid')),
      isFalse,
    );
    await t.pump(const Duration(seconds: 7));
    slow.dispose();
    start().dispose();
    emit('vo', 'error');
    final stale = start();
    current = false;
    emit('vd', 'warn');
    await t.pump(const Duration(seconds: 7));
    stale.dispose();
    expect(log.entries, hasLength(4));
  });

  test('MPV 软解先关闭硬解，再暂停打开，过期会话不打开媒体', () async {
    final player = _Player();
    final media = Media('https://media.invalid/video');
    for (final current in [false, true]) {
      await openMpvMedia(
        player,
        media,
        forceSoftwareDecode: true,
        play: true,
        isCurrent: () => current,
      );
    }
    expect(player.calls, [
      ('hwdec', 'no', true),
      ('hwdec', 'no', true),
      ('open', false),
    ]);
  });

  test('解码和容器错误每次选片仅回退一次，网络、Range、非媒体与内容保护不回退', () {
    for (final reason in [
      'Media3 4001',
      'Media3 4002',
      'Media3 4003',
      '播放异常 · Media3 4003',
      '视频格式超出解码能力 · Media3 4003',
      VideoLog.media3Issue({'code': 4001}),
      VideoLog.media3Issue({'code': 4002}),
      VideoLog.media3Issue({'code': 4003}),
      VideoLog.media3Issue({'category': 'VIDEO_CAPABILITIES', 'code': 4003}),
      VideoLog.media3Issue({'code': 4005}),
      VideoLog.media3Issue({'code': 3003}),
      VideoLog.media3Issue({'category': 'VIDEO_UNSUPPORTED'}),
      VideoLog.media3Issue({'category': 'AUDIO_UNSUPPORTED'}),
      'PARSE',
    ]) {
      final fallback = RoomSoftwareFallback();
      for (final excluded in [
        'PARSE HTTP 403',
        'PARSE RANGE',
        'PARSE · 网络超时',
        'PARSE · Media3 2000',
        for (final category in [
          'DRM',
          'RANGE',
          'NOT_MEDIA',
          'HTTP 403',
          '网络',
          '内容保护',
        ]) ...[
          '$category · Media3 4003',
          '视频格式超出解码能力 · Media3 4003 · $category',
        ],
        for (final category in ['DRM', 'RANGE', 'NOT_MEDIA'])
          VideoLog.media3Issue({'category': category, 'code': 4003}),
        VideoLog.media3Issue({'category': 'RANGE', 'code': 3003}),
        VideoLog.media3Issue({'category': 'NOT_MEDIA', 'code': 3003}),
        VideoLog.media3Issue({'category': 'DRM', 'code': 4005}),
        '首帧等待超时',
        '自动重试后仍无播放进度',
      ]) {
        expect(fallback.claim(excluded), isFalse, reason: excluded);
      }
      expect(fallback.used, isFalse);
      expect(fallback.claim(reason), isTrue, reason: reason);
      expect(fallback.claim('Media3 4005'), isFalse);
    }
  });

  test('房间改名与片尾事件按房间和代次隔离，支持清除和合法范围', () {
    final initial = _Service().room.value!;
    final renamed = initial.apply('room-renamed', {
      'roomId': 'a',
      'generation': 2,
      'payload': {'roomId': 'A', 'name': '新名'},
    }, envelope: true);
    expect(renamed.data['name'], '新名');
    expect(renamed.playback, same(initial.playback));
    const value = {
      'seriesKey': 'work:show',
      'leadSeconds': 600,
      'updatedBy': '小明',
    };
    final room = renamed.apply('auto-next-updated', {
      'roomId': 'A',
      'generation': 2,
      'payload': {'roomId': 'A', 'autoNext': value},
    }, envelope: true);
    expect(room.autoNext, (
      seriesKey: 'work:show',
      leadSeconds: 600,
      updatedBy: '小明',
    ));
    for (final (id, generation) in [('B', 2), ('A', 1)]) {
      expect(
        room.apply('auto-next-updated', {
          'roomId': id,
          'generation': generation,
          'payload': null,
        }, envelope: true),
        same(room),
      );
    }
    for (final invalid in [-1, 601, 2.5, '90']) {
      expect(
        room.apply('auto-next-updated', {
          ...value,
          'leadSeconds': invalid,
        }, envelope: false).autoNext,
        isNull,
      );
    }
    expect(
      room.apply('auto-next-updated', {
        'roomId': 'A',
        'autoNext': null,
      }, envelope: false).autoNext,
      isNull,
    );
  });

  test('普通成员也能配置，切集后旧面板不可写，直播没有剧集键', () async {
    final service = _Service();
    final r = service.room.value!;
    final link = RoomInterface(service, r, r.files);
    addTearDown(link.dispose);
    await link.setAutoNext(0);
    expect(service.calls.single.$1, 'series-auto-next');
    expect(service.calls.single.$2, {
      'seriesKey': 'work:show',
      'leadSeconds': 0,
    });
    await expectLater(link.setAutoNext(601), throwsRangeError);
    final live = r.apply('playback-state', {
      ...r.playback,
      'selectionVersion': 6,
      'isLive': true,
    }, envelope: false);
    service.room.value = live;
    expect(() => link.setAutoNext(90), throwsStateError);
    final next = RoomInterface(service, live, live.files);
    addTearDown(next.dispose);
    expect(next.seriesKey, isNull);
    expect(service.calls, hasLength(1));
  });

  testWidgets('竖屏片尾连播抽屉在切集时关闭，不影响底层页面', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final service = _Service();
    final r = service.room.value!;
    final link = RoomInterface(service, r, r.files);
    addTearDown(link.dispose);
    await t.pumpWidget(const MaterialApp(home: Scaffold(body: Text('播放页'))));
    final closed = showRoomAutoNext(
      t.element(find.text('播放页')),
      link,
      sidePanel: false,
    );
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    service.room.value = r.apply('playback-state', {
      ...r.playback,
      'selectionVersion': 6,
    }, envelope: false);
    await t.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('播放页'), findsOneWidget);
    await closed;
  });

  for (final landscape in [false, true]) {
    testWidgets('片尾设置随广播更新、校验输入并确认同步，横屏=$landscape', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = landscape
          ? const Size(800, 360)
          : const Size(360, 760);
      addTearDown(t.view.reset);
      final service = _Service();
      final r = service.room.value!;
      final link = RoomInterface(service, r, r.files);
      addTearDown(link.dispose);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showRoomAutoNext(context, link, sidePanel: landscape),
                child: const Text('设置'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('设置'));
      await t.pumpAndSettle();
      expect(
        find.byType(VideoSidePanelSurface),
        landscape ? findsOneWidget : findsNothing,
      );
      expect(
        find.byType(SidePanelTransition),
        landscape ? findsOneWidget : findsNothing,
      );
      expect(find.byType(GlassPopup), findsNothing);
      expect(
        find.byType(BottomSheet),
        landscape ? findsNothing : findsOneWidget,
      );
      expect(find.byTooltip('关闭'), findsOneWidget);
      expect(find.text('快捷预设'), findsOneWidget);
      expect(find.text('自定义提前时间'), findsOneWidget);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(find.text('仅对当前剧集生效 · 一人设置全房同步'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNWidgets(6));
      service.room.value = r.apply('auto-next-updated', {
        'seriesKey': 'work:show',
        'leadSeconds': 90,
        'updatedBy': '小明',
      }, envelope: false);
      await t.pump();
      expect(find.text('当前由 小明 设置 · 提前 1:30'), findsOneWidget);
      expect(
        t.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '1分30秒')).selected,
        isTrue,
      );
      await t.ensureVisible(find.text('提前 30秒'));
      await t.tap(find.text('提前 30秒'));
      await t.pumpAndSettle();
      final minutes = find.byType(TextField).first;
      final seconds = find.byType(TextField).last;
      expect(t.widget<TextField>(minutes).controller!.text, '0');
      expect(t.widget<TextField>(seconds).controller!.text, '30');
      await t.ensureVisible(minutes);
      t.view.viewInsets = FakeViewPadding(bottom: landscape ? 180 : 320);
      await t.enterText(minutes, '10');
      await t.pump();
      expect(
        t.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await t.enterText(seconds, '00');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('确认应用'));
      await t.pumpAndSettle();
      await t.tap(find.text('确认应用'));
      await t.pumpAndSettle();
      expect(service.calls.single.$2, {
        'seriesKey': 'work:show',
        'leadSeconds': 600,
      });
      expect(find.text('片尾自动下一集'), findsNothing);
    });
  }

  test('B 站直播 HLS 优先、AVC FLV 次之、HEVC FLV 最后，同档保序并保留签名', () async {
    Map codec(String name, String file, {int qn = 250}) => {
      'codec_name': name,
      'current_qn': qn,
      'base_url': '/$file',
      'url_info': [
        {'host': 'https://cdn.test', 'extra': '?order=2&x=a%2Bb'},
      ],
    };
    final streams = [
      {
        'protocol_name': 'http_stream',
        'format': [
          {
            'format_name': 'flv',
            'codec': [
              codec('hevc', 'last.flv'),
              codec('other', 'other.flv'),
              codec('avc', 'avc.flv'),
            ],
          },
        ],
      },
      {
        'protocol_name': 'http_hls',
        'format': [
          {
            'format_name': 'fmp4',
            'codec': [
              codec('hevc', 'first.m3u8'),
              codec('avc', 'skip.m3u8', qn: 80),
            ],
          },
          {
            'format_name': 'ts',
            'codec': [codec('avc', 'second.m3u8')],
          },
        ],
      },
    ];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            handler.resolve(
              Response<String>(
                requestOptions: options,
                statusCode: 200,
                data: jsonEncode({
                  'data': {
                    'playurl_info': {
                      'playurl': {'stream': streams},
                    },
                  },
                }),
              ),
            );
          },
        ),
      );
    final site = BilibiliLiveSite(dio: dio);
    final result = await site.getPlayUrls(
      const LiveRoomDetail(
        platform: LivePlatform.bilibili,
        roomId: '7',
        isLive: true,
        title: '演出',
        anchor: '主播',
      ),
      const LivePlayQuality('250', '超清'),
    );
    expect(result.urls, [
      for (final name in [
        'first.m3u8',
        'second.m3u8',
        'avc.flv',
        'other.flv',
        'last.flv',
      ])
        'https://cdn.test/$name?order=2&x=a%2Bb',
    ]);
  });
}
