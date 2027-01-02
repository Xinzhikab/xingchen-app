import 'package:dio/dio.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/room_timeline.dart';
import 'package:xingchen/kazumi/services/storage/settings_keys.dart';
import 'package:xingchen/kazumi/pages/player/player_adjustment_hud.dart';
import 'package:xingchen/kazumi/pages/player/player_gesture_detector.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/player/player_item.dart';
import 'package:xingchen/kazumi/pages/player/player_item_surface.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_fullscreen_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/kazumi/pages/video/video_page_layout.dart';
import 'package:media_kit/media_kit.dart'
    show
        PlatformPlayer,
        NativePlayer,
        Player,
        PlayerState,
        PlayerStream,
        PlayerLog;
import 'package:media_kit_video/media_kit_video.dart'
    show PlatformVideoController, VideoController;
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobx/mobx.dart' show autorun;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:canvas_danmaku/canvas_danmaku.dart' as canvas;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/playback_codec_hints.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_auth.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/party_source.dart';
import 'package:xingchen/live/live_site.dart';

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _DownloadManager extends Fake implements IDownloadManager {}

class _Downloads extends Fake implements DownloadController {}

class _PlaybackPlayer extends PlayerController {
  _PlaybackPlayer()
    : super(ShaderAssetService(), _Downloads(), AudioController());

  final danmakuSpeeds = <double>[];

  @override
  void updateDanmakuSpeed() => danmakuSpeeds.add(playback.playerSpeed);
}

class _RejectedOpen extends _PlaybackPlayer {
  final opens = <PlaybackInitParams>[];
  @override
  Future<bool> init(PlaybackInitParams params) async {
    opens.add(params);
    return false;
  }
}

class _Output extends Fake implements VideoController {
  late final frame = Completer<void>();
  @override
  Future<void> get waitUntilFirstFrameRendered => frame.future;
}

class _Texture extends Fake implements PlatformVideoController {
  @override
  final id = ValueNotifier<int?>(7);
  @override
  final rect = ValueNotifier<Rect?>(const Rect.fromLTWH(0, 0, 1920, 1080));
}

class _TextureOutput extends Fake implements VideoController {
  _TextureOutput(this.player);
  @override
  final Player player;
  @override
  final notifier = ValueNotifier<PlatformVideoController?>(_Texture());
}

class _SoftwarePlayback extends PlayerPlaybackController {
  _SoftwarePlayback(_PlaybackPlayer owner, this.mediaPlayer)
    : super(
        shaderAssetService: owner.shaderAssetService,
        debug: owner.debug,
        videoUrl: () => '',
        isLocalPlayback: () => false,
      );
  @override
  final Player mediaPlayer;
  @override
  bool mpvVideoOutputFailed = false;
}

class _SoftwarePlayer extends _PlaybackPlayer {
  _SoftwarePlayer(this.media);
  final _Media media;
  final output = _Output();
  final opens = <PlaybackInitParams>[];
  late final ready = Completer<void>();
  late final _playback = _SoftwarePlayback(this, media);
  @override
  PlayerPlaybackController get playback => _playback;

  @override
  Future<bool> init(PlaybackInitParams params) async {
    opens.add(params);
    playback.resetForInit();
    await ready.future;
    playback.videoController = output;
    playback.loading = false;
    return true;
  }
}

class _Clock extends Fake implements Stopwatch {
  @override
  int elapsedMilliseconds = 0;
}

class _Video extends Fake implements BiliService {
  Future<BiliVideoDetail>? detailResult;
  @override
  Future<BiliVideoDetail> detail({String? bvid, int? aid}) => detailResult!;
  @override
  Future<List<BiliPlaySource>> playSources({
    required String bvid,
    required int cid,
    bool mp4Only = false,
  }) async {
    expect(bvid, 'BV1xx411c7mD');
    return [
      for (final q in [120, 80])
        BiliPlaySource(
          bvid: bvid,
          quality: q,
          label: '$q',
          codec: 'AVC',
          videoUrl: 'https://video.example/$cid/$q',
          audioUrl: 'https://audio.example/$cid',
        ),
    ];
  }

  @override
  void close() {}
}

class _LocalBili extends BiliAuth {
  final video = _Video();
  @override
  BiliService service({HttpClientAdapter? adapter}) => video;
}

class _LiveSite extends LiveSite {
  @override
  LivePlatform get platform => LivePlatform.douyin;
  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async => LiveRoomDetail(
    platform: platform,
    roomId: roomId,
    title: '直播',
    isLive: true,
    anchor: '主播',
    sources: {
      for (final id in ['HD1', 'FULL_HD1', 'ORIGIN'])
        LivePlayQuality(id, id): LivePlayUrl(
          ['https://cdn.example/$id.m3u8'],
          {
            'User-Agent': 'mobile',
            'Referer': 'https://live.douyin.com/',
            'Cookie': 'local-only-marker',
            'Authorization': 'local-only-marker',
          },
        ),
    },
  );
  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) => throw UnimplementedError();
  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) =>
      throw UnimplementedError();
}

class _RoomService extends Fake implements AuthService {
  @override
  final _LocalBili biliAuth = _LocalBili();
  @override
  ({String scope, String descriptor, String quality, int line})? partyChoice;
  @override
  final recovering = ValueNotifier(false);
  @override
  final danmaku = ValueNotifier<List<Map<String, dynamic>>>(const []);
  @override
  final danmakuEnabled = ValueNotifier(true);
  @override
  final danmakuFollowSpeed = ValueNotifier(false);
  @override
  final danmakuOption = ValueNotifier(
    const canvas.DanmakuOption(
      area: 0.55,
      opacity: 1,
      fontSize: 18,
      duration: 8,
      lineHeight: 1.2,
      strokeWidth: 2,
    ),
  );
  @override
  final room = ValueNotifier(
    Room.parse({
      'id': 'A',
      'playback': {'fileId': '', 'selectionVersion': 0, 'revision': 0},
      'files': [
        {
          'id': 'film',
          'title': '第一集',
          'work': 'w',
          'workTitle': '旅途',
          'season': '01',
          'episode': 1,
        },
        {
          'id': 'episode',
          'title': '第二集',
          'work': 'w',
          'season': '01',
          'episode': 2,
        },
      ],
    }),
  );
  @override
  String get accountScope => 'account';
  @override
  String cacheScope(Room expected) => 'scope';
  final sent = <(String, String)>[];
  bool rejectDanmaku = false;
  @override
  Future<void> sendDanmaku(
    Room r,
    String text, {
    String color = '#ffffff',
    String destination = 'chat',
    Object? localPendingId,
  }) async {
    if (rejectDanmaku) throw StateError('未连接');
    sent.add((text, destination));
  }

  bool owner = true;
  @override
  String? username = 'u0';
  bool rejectSeek = false;
  @override
  String? sessionToken = "fixture";
  String? mode;
  String? resolvedResourceId;
  final failures = <String>[];
  var resolveCount = 0;
  Completer<void>? resolving;
  Completer<void>? rateAck;
  final requests = <(String, Map<String, dynamic>)>[];
  @override
  bool canControl(Room r) => owner;
  @override
  Uri get adminPage => Uri.https('fixture.invalid');
  @override
  Future<Map<String, dynamic>> streamFor(Room r) async {
    resolveCount++;
    await resolving?.future;
    if (failures.isNotEmpty) throw SourceFailure(failures.removeAt(0));
    return {
      'mode': mode,
      'url': 'https://fixture.invalid/video.mp4',
      'resourceId': ?resolvedResourceId,
    };
  }

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    requests.add((event, fields));
    final p = r.playback;
    if (event == 'play-remote') {
      room.value = r.apply('playback-state', {
        'fileId': 'remote:opaque-${r.selection}',
        'remote': {'quarkPath': fields['quarkPath'], 'name': fields['name']},
        'selectionVersion': r.selection + 1,
        'revision': p['revision'] + 1,
        'isPlaying': false,
      }, envelope: false);
    } else if (event == 'select-file') {
      room.value = r.apply('playback-state', {
        'fileId': fields['fileId'],
        'selectionVersion': r.selection + 1,
        'revision': p['revision'] + 1,
        'currentTime': 0,
        'duration': 90,
        'isPlaying': false,
      }, envelope: false);
    } else if (event == 'playback-command') {
      if (rejectSeek && fields['action'] == 'seek') {
        throw StateError('rejected');
      }
      final Room latest;
      if (fields['action'] == 'rate') {
        await rateAck?.future;
        latest = room.value!;
      } else {
        latest = r;
      }
      final playback = latest.playback;
      room.value = latest.apply('playback-command', {
        ...(Map.of(playback)
          ..remove('remote')
          ..removeWhere(
            (key, _) => r.party != null && key == 'selectionVersion',
          )),
        ...fields,
        'revision': playback['revision'] + 1,
        'isPlaying':
            fields['action'] == 'play' ||
            fields['action'] != 'pause' && playback['isPlaying'] == true,
      }, envelope: false);
    } else if (event == 'selection-vote-cast') {
      room.value = r.apply('selection-vote', {
        'type': 'vote-decided',
      }, envelope: false);
    }
    return {'success': true};
  }
}

class _MediaStream extends Fake implements PlayerStream {
  final logs = StreamController<PlayerLog>.broadcast(sync: true);
  final errors = StreamController<String>.broadcast(sync: true);
  @override
  Stream<PlayerLog> get log => logs.stream;
  @override
  Stream<String> get error => errors.stream;
  @override
  Stream<int?> get width => const Stream.empty();
  @override
  Stream<int?> get height => const Stream.empty();
  @override
  Stream<bool> get playing => const Stream.empty();
  @override
  Stream<List<String>> get subtitle => const Stream.empty();

  final durations = StreamController<Duration>.broadcast();
  @override
  Stream<Duration> get duration => durations.stream;
}

class _NativeOutputProbe extends Fake implements NativePlayer {
  _NativeOutputProbe(this.read);
  final Future<String> Function(String) read;
  @override
  Future<String> getProperty(String key, {bool waitForInitialization = true}) =>
      read(key);
}

class _Media extends Fake implements Player {
  PlatformPlayer? nativePlatform;
  @override
  PlatformPlayer? get platform => nativePlatform;

  @override
  late final _MediaStream stream = _MediaStream();
  @override
  PlayerState state = const PlayerState();
  final seeks = <Duration>[];
  bool failSeek = false;
  int plays = 0;
  Completer<void>? pending;
  @override
  Future<void> seek(Duration pos) async {
    seeks.add(pos);
    if (failSeek) throw StateError('seek failed');
    await pending?.future;
    state = state.copyWith(position: pos);
  }

  @override
  Future<void> setRate(double value) async {
    state = state.copyWith(rate: value);
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(playing: false);
  }

  @override
  Future<void> play() async {
    plays++;
    state = state.copyWith(playing: true);
  }
}

void main() {
  test('Android 杜比视界覆盖偏好及旧软解标记，使用 gpu-next 硬解和 SurfaceProducer', () {
    for (final renderer in ['auto', 'gpu', 'gpu-next', 'mediacodec_embed']) {
      for (final software in [true, false]) {
        final config = mpvVideoConfiguration(
          androidRenderer: renderer,
          forceSoftwareDecode: software,
          fallbackMode: MpvFallbackMode.dolbyVision,
          enableHardwareAcceleration: false,
          hardwareDecoder: 'no',
        );
        expect(config.vo, 'gpu-next');
        expect(config.hwdec, 'mediacodec-copy');
        expect(config.enableHardwareAcceleration, isTrue);
        expect(config.enableAndroidSurfaceProducer, isTrue);
      }
    }
  });
  test('Android 软解覆盖已保存的渲染器和硬解选项，始终使用 GPU 和 SurfaceProducer', () {
    for (final renderer in ['auto', 'gpu', 'gpu-next', 'mediacodec_embed']) {
      final config = mpvVideoConfiguration(
        androidRenderer: renderer,
        forceSoftwareDecode: true,
        enableHardwareAcceleration: true,
        hardwareDecoder: 'mediacodec',
      );
      expect(config.vo, 'gpu');
      expect(config.hwdec, 'no');
      expect(config.enableHardwareAcceleration, isFalse);
      expect(config.enableAndroidSurfaceProducer, isTrue);
    }
  });

  test('直接使用 MPV 时保留解码选择，仅 Android 开启 SurfaceProducer', () {
    for (final (renderer, hardware, vo, hwdec) in [
      ('auto', false, 'gpu', 'no'),
      ('auto', true, 'gpu', 'mediacodec-copy'),
      ('gpu-next', true, 'gpu-next', 'auto-safe'),
      ('mediacodec_embed', false, 'mediacodec_embed', 'mediacodec'),
      (null, true, null, 'auto-safe'),
    ]) {
      final config = mpvVideoConfiguration(
        androidRenderer: renderer,
        forceSoftwareDecode: false,
        enableHardwareAcceleration: hardware,
        hardwareDecoder: 'auto-safe',
      );
      expect((config.vo, config.hwdec), (vo, hwdec));
      expect(config.enableAndroidSurfaceProducer, renderer != null);
    }
  });

  testWidgets('同一帧换 MPV 控制器后，旧控制器的零尺寸不会隐藏新视频纹理', (t) async {
    final player = _PlaybackPlayer();
    Future<void> mount(_Media media) async {
      player.playback
        ..videoController = _TextureOutput(media)
        ..loading = false;
      await t.pumpWidget(
        MaterialApp(home: PlayerItemSurface(playerController: player)),
      );
    }

    await mount(_Media());
    expect(find.byType(Texture), findsNothing);
    await mount(_Media()..state = const PlayerState(width: 1920, height: 1080));
    expect(t.widget<Texture>(find.byType(Texture)).textureId, 7);
  });

  testWidgets('播放页系统返回先退出全屏，再返回房间，根页面保留', (t) async {
    final room = _RoomService().room.value!;
    var backs = 0;
    var fullscreen = true;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(room: room, back: () => backs++),
        ),
      ),
    );
    final route = ModalRoute.of(t.element(find.byType(RoomVideo)))!;
    route.addLocalHistoryEntry(
      LocalHistoryEntry(onRemove: () => fullscreen = false),
    );
    await t.pump();
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pump();
    expect(fullscreen, isFalse);
    expect(backs, 0);
    expect(await t.binding.handlePopRoute(), isTrue);
    await t.pump();
    expect(backs, 1);
    expect(route.isActive, isTrue);
  });

  late _RoomService auth;
  late _Media media;
  late RoomInterface link;
  late RoomTimeline timeline;
  void update(Map<String, dynamic> fields) {
    final r = auth.room.value!;
    auth.room.value = Room.parse({
      ...r.data,
      'playback': {...r.playback, ...fields},
    });
  }

  Future<void> sync() => timeline.apply(media, media.setRate);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    auth = _RoomService();
    media = _Media();
    update({'fileId': 'film', 'isPlaying': true, 'currentTime': 12});
    final r = auth.room.value!;
    link = RoomInterface(auth, r, r.files);
    timeline = RoomTimeline(link);
  });
  test('同集 play 与恢复连接保留 B站公开弹幕归属，换集或换代立即失效', () {
    update({'fileId': 'remote:bili://BV1xx411c7mD/23/2'});
    final selected = auth.room.value!;
    final owner = RoomInterface(auth, selected, selected.files);
    addTearDown(owner.dispose);
    update({'isPlaying': true, 'revision': 3});
    expect(owner.selectedRoom, same(auth.room.value));
    auth.recovering.value = true;
    expect(owner.current, throwsStateError);
    expect(owner.selectedRoom, same(auth.room.value));
    auth.recovering.value = false;
    update({'fileId': 'remote:bili://BV1xx411c7mD/24/3'});
    expect(owner.selectedRoom, isNull);
    auth.room.value = Room.parse({...selected.data, 'generation': 42});
    expect(owner.selectedRoom, isNull);
  });
  testWidgets('单人重新选同一部影片恢复正常速度，多人保留房间倍速', (t) async {
    for (final count in [1, 2]) {
      final auth = _RoomService();
      final r = Room.parse({
        ...auth.room.value!.data,
        'users': List.generate(count, (i) => {'username': 'u$i'}),
        'playback': {
          'fileId': 'film',
          'revision': 3,
          'playbackRate': 2.0,
          'currentTime': 42,
        },
      })!;
      auth.room.value = r;
      await playFile(r, r.files.first, service: auth);
      expect(auth.room.value!.playback['playbackRate'], count == 1 ? 1.0 : 2.0);
      expect(auth.room.value!.playback['currentTime'], 42);
    }
  });
  test('片库按季排序并按 Road 和集号发送房间切集', () async {
    final original = auth.room.value!;
    final r = Room.parse({
      ...original.data,
      'files': [
        {'id': 's2e1', 'season': '02', 'episode': 1, 'work': 'w'},
        ...original.files,
        {'id': 'special', 'season': 0, 'episode': 1, 'work': 'w'},
        {'id': 's2e3', 'season': 2, 'episode': 3, 'work': 'w'},
        {'id': 'unknown', 'episode': 2, 'work': 'w'},
      ],
      'playback': {...original.playback, 'fileId': 's2e3'},
    })!;
    auth.room.value = r;
    link = RoomInterface(auth, r, r.files);
    addTearDown(link.dispose);
    expect(link.fileRoads.map((r) => r.name), ['特别篇', '第 1 季', '第 2 季', '未分季']);
    expect(link.fileRoads[2].identifier, ['第1集', '第3集']);
    expect(link.filePosition, (road: 2, episode: 2));
    final params = await link.resolve(bangumiId: 0);
    expect((params.currentRoad, params.episode), (2, 2));

    Future<void> select(int episode, int road) =>
        link.select(episode, road, (r, f) => playFile(r, f, service: auth));
    await select(2, 2);
    expect(auth.requests, isEmpty);
    await expectLater(select(3, 2), throwsRangeError);
    await expectLater(select(1, 4), throwsRangeError);
    await select(1, 1);
    expect(auth.requests.first.$1, 'select-file');
    expect(auth.requests.first.$2, {'fileId': 'film'});
    expect(auth.room.value!.playback['fileId'], 'film');
  });

  test('单季片库保留标题与原有集号', () {
    expect(link.fileRoads.single.identifier, ['第1季 · 第1集', '第1季 · 第2集']);
    expect(link.filePosition, (road: 0, episode: 1));
  });

  Future<void> playToEnd(
    VideoPageController page, {
    bool enabled = true,
    bool started = true,
    bool live = false,
    int endMs = 90000,
    int endSeek = 0,
    List<int> progressMs = const [],
    int progressSeek = 0,
    VoidCallback? beforeCompletion,
    void Function(PlayerController, RoomPlaybackAttempt)? beforeEnd,
    bool repeat = false,
  }) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final events = MethodChannel(Media3Bridge.events.name);
    for (final channel in [Media3Bridge.methods, events]) {
      messenger.setMockMethodCallHandler(channel, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final player = _PlaybackPlayer();
    addTearDown(player.dispose);
    final attempt = RoomPlaybackAttempt(
      page: page,
      player: player,
      progress: RoomProgress(),
      isMounted: () => true,
      onTick: (_) {},
    );
    addTearDown(attempt.cancel);
    Future<void>? request;
    player.roomCommand = (_, _, _) async => fail('不应下发本地播放命令');
    player.playback.configureMedia3(
      (await link.resolve(bangumiId: 1)).copyWith(useMedia3: true),
      onFailure: fail,
      onSync: () {},
      onPlaying: (_) {},
      onProgress: (_) {
        request = attempt.handleMedia3Progress(
          link,
          autoPlayNext: () => enabled,
        );
      },
    );
    player.playback.loading = false;
    final native = player.playback.media3!;
    await native.attach(1, 'contain');
    var sequence = 0;
    Future<void> emit({required bool end, int? progress}) async {
      await messenger.handlePlatformMessage(
        Media3Bridge.events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...native.identity,
          'viewId': 1,
          'seq': ++sequence,
          'type': end
              ? 'completed'
              : progress == null
              ? 'firstFrame'
              : 'snapshot',
          'ready': !end,
          'playing': !end,
          'playWhenReady': true,
          'completed': end,
          'positionMs': end ? endMs : progress ?? 12000,
          'durationMs': 90000,
          'isLive': live,
          'seekable': !live,
          'seekSerial': end
              ? endSeek
              : progress == null
              ? 0
              : progressSeek,
        }),
        null,
      );
      await Future<void>.delayed(Duration.zero);
      await request;
    }

    if (started) await emit(end: false);
    beforeEnd?.call(player, attempt);
    for (final ms in progressMs) {
      await emit(end: false, progress: ms);
    }
    beforeCompletion?.call();
    await emit(end: true);
    expect(player.playback.completed, isTrue);
    expect(PlayerItem.shouldHandleLocalCompletion(player), isFalse);
    if (auth.recovering.value || !auth.owner) {
      auth.recovering.value = false;
      auth.owner = true;
      await emit(end: true);
    }
    if (repeat) {
      await emit(end: true);
      await emit(end: false);
      await emit(end: true);
    }
    await player.stop();
  }

  VideoPageController filePage() {
    const desktop = MethodChannel('window_manager');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(desktop, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(desktop, null));
    final page = VideoPageController(_History(), _Repo(), _DownloadManager());
    addTearDown(page.dispose);
    page.roadList.addAll(link.fileRoads);
    page.resetEpisodeState(
      episode: link.filePosition.episode,
      road: link.filePosition.road,
    );
    page.roomOpen = (episode, road) =>
        link.select(episode, road, (r, f) => playFile(r, f, service: auth));
    return page;
  }

  test('软解重开复用授权头、毫秒起点和当前集，初始化失败不再重开', () async {
    auth.mode = 'same-origin';
    update({'currentTime': 12.345});
    final original = (await link.resolve(bangumiId: 1))
        .copyWith(useMedia3: true);
    final player = _RejectedOpen();
    addTearDown(player.dispose);
    final attempt = RoomPlaybackAttempt(
      page: filePage(),
      player: player,
      progress: RoomProgress(),
      isMounted: () => true,
      onTick: (_) {},
    );
    addTearDown(attempt.cancel);
    await expectLater(
      attempt.initialize(original, software: true),
      throwsStateError,
    );
    final retry = player.opens.single;
    expect(retry.useMedia3, isFalse);
    expect(retry.forceSoftwareDecode, isTrue);
    expect(retry.autoPlay, isFalse);
    expect(retry.offset, 0);
    expect(retry.videoUrl, original.videoUrl);
    expect(retry.httpHeaders, same(original.httpHeaders));
    expect(retry.httpHeaders, isNotEmpty);
    expect(retry.startPositionMs, 12345);
    expect(retry.episode, original.episode);
    expect(retry.danmakuEpisodeNumber, original.danmakuEpisodeNumber);
    expect(auth.resolveCount, 1);
  });

  group('Media3 转 MPV 软解', () {
    late _SoftwarePlayer player;
    late RoomPlaybackAttempt attempt;
    late PlaybackInitParams params;
    setUp(() async {
      player = _SoftwarePlayer(media);
      addTearDown(player.dispose);
      attempt = RoomPlaybackAttempt(
        page: filePage(),
        player: player,
        progress: RoomProgress(),
        isMounted: () => true,
        onTick: (_) {},
        requireFirstFrame: true,
      );
      addTearDown(attempt.cancel);
      params = await link.resolve(bangumiId: 1);
    });
    for (final failure in [false, true]) {
      testWidgets('杜比视界回退保留毫秒起点与最新房间时钟，失败清除模式记忆=$failure', (t) async {
        final hints = PlaybackCodecHints();
        const file = {'id': 'dv-film'};
        await hints.markPreferSoftware(
          'scope',
          file,
          mode: MpvFallbackMode.dolbyVision,
        );
        var cleared = false;
        attempt.onMpvStartFailure = () {
          cleared = true;
          unawaited(hints.clearHint('scope', file));
        };
        media.state = const PlayerState(duration: Duration(minutes: 20));
        final open = attempt.startSoftware(
          link,
          params,
          mode: MpvFallbackMode.dolbyVision,
          before: link.current().playback,
          position: const Duration(milliseconds: 13579),
        );
        expect(attempt.startSoftware(link, params), same(open));
        expect(
          player.opens.single.mpvFallbackMode,
          MpvFallbackMode.dolbyVision,
        );
        expect(player.opens.single.forceSoftwareDecode, isFalse);
        expect(player.opens.single.isMpvFallback, isTrue);
        expect(player.opens.single.startPositionMs, 13579);
        update({'currentTime': 44, 'playbackRate': 1.5});
        player.ready.complete();
        await open;
        expect(media.seeks, [const Duration(seconds: 44)]);
        expect(media.state.rate, 1.5);
        expect(media.plays, 1);
        if (failure) {
          player.output.frame.completeError(StateError('fixture'));
        } else {
          player.output.frame.complete();
        }
        await t.pump();
        expect(cleared, failure);
        expect(attempt.active, !failure);
        expect(attempt.mpvFrameReady, !failure);
        final restored = PlaybackCodecHints();
        await restored.prepare();
        expect(
          restored.preferredMpvMode('scope', file),
          failure ? null : MpvFallbackMode.dolbyVision,
        );
      });
    }
    for (final mode in [
      MpvFallbackMode.dolbyVision,
      MpvFallbackMode.software,
    ]) {
      for (final scenario in [
        'vo-configured=no',
        'current-vo=null',
        'current-vo=no',
        'current-vo=empty',
        'no-output-params',
        'probe-error',
        'probe-timeout',
        'log-error',
        'stream-error',
        'latched-error',
        'ready',
        'cancelled',
      ]) {
        testWidgets('尺寸已就绪后仍确认真实 VO，模式=$mode，场景=$scenario', (t) async {
          attempt.cancel();
          final hints = PlaybackCodecHints();
          const file = {'id': 'synthetic-dv-output'};
          await hints.markPreferSoftware('scope', file, mode: mode);
          var configured = false;
          var failures = 0;
          var invalidations = 0;
          var probes = 0;
          final output = <String, String>{
            'vo-configured': 'yes',
            'current-vo': mode == MpvFallbackMode.dolbyVision
                ? 'gpu-next'
                : 'gpu',
            'video-out-params/w': '1920',
            'video-out-params/h': '1080',
          };
          Future<String> probe(String key) async {
            probes++;
            if (scenario == 'probe-timeout') {
              return Completer<String>().future;
            }
            if (scenario == 'probe-error') throw StateError('synthetic probe');
            if (!configured && key == 'vo-configured') return 'no';
            return output[key]!;
          }

          // Exercise injection and production NativePlayer discovery.
          if (mode == MpvFallbackMode.software) {
            media.nativePlatform = _NativeOutputProbe(probe);
          }
          attempt = RoomPlaybackAttempt(
            page: filePage(),
            player: player,
            progress: RoomProgress(),
            isMounted: () => true,
            onTick: (_) {},
            requireFirstFrame: true,
            mpvVideoOutputProbe: mode == MpvFallbackMode.dolbyVision
                ? probe
                : null,
          );
          addTearDown(attempt.cancel);
          addTearDown(media.stream.logs.close);
          addTearDown(media.stream.errors.close);
          attempt.onMpvStartFailure = () {
            failures++;
            unawaited(hints.clearHint('scope', file));
          };
          attempt.invalidateStream = () => invalidations++;
          media.state = const PlayerState(
            playing: true,
            width: 1920,
            height: 1080,
          );
          final open = attempt.startSoftware(link, params, mode: mode);
          if (scenario == 'latched-error') {
            (player.playback as _SoftwarePlayback).mpvVideoOutputFailed = true;
          }
          player.ready.complete();
          await open;
          player.output.frame.complete();
          await t.pump();
          expect(attempt.mpvFrameReady, isFalse);
          expect(failures, scenario == 'latched-error' ? 1 : 0);
          if (scenario != 'latched-error') {
            // Audio/time and video size can advance while the actual VO is absent.
            media.state = media.state.copyWith(
              position: const Duration(seconds: 10),
            );
            await t.pump(const Duration(milliseconds: 100));
            expect(attempt.mpvFrameReady, isFalse);
            expect(failures, 0);
            switch (scenario) {
              case 'vo-configured=no':
                output['vo-configured'] = 'no';
              case 'current-vo=null':
                output['current-vo'] = 'null';
              case 'current-vo=no':
                output['current-vo'] = 'no';
              case 'current-vo=empty':
                output['current-vo'] = '';
              case 'no-output-params':
                output['video-out-params/w'] = '0';
              case 'log-error':
                media.stream.logs.add(
                  const PlayerLog(
                    prefix: 'vo/gpu-next',
                    level: 'error',
                    text: 'Failed initializing video output surface',
                  ),
                );
              case 'stream-error':
                media.stream.errors.add(
                  'Error opening/initializing the selected video_out (--vo) device.',
                );
              case 'cancelled':
                attempt.cancel();
            }
            configured = true;
            await t.pump(const Duration(milliseconds: 100));
            expect(attempt.mpvFrameReady, isFalse);
            await t.pump(const Duration(milliseconds: 100));
            expect(attempt.mpvFrameReady, scenario == 'ready');
          }
          final probesBeforeWait = probes;
          await t.pump(const Duration(seconds: 40));
          final success = scenario == 'ready';
          final cancelled = scenario == 'cancelled';
          expect(attempt.mpvFrameReady, success);
          expect(attempt.active, success);
          expect(failures, success || cancelled ? 0 : 1);
          expect(invalidations, success || cancelled ? 0 : 1);
          if (success || cancelled) expect(probes, probesBeforeWait);
          final restored = PlaybackCodecHints();
          await restored.prepare();
          expect(
            restored.preferredMpvMode('scope', file),
            success || cancelled ? mode : null,
          );
        });
      }
    }
    for (final initiallyPaused in [false, true]) {
      testWidgets('关闭后台播放时软解切换保持暂停，前台按最新房间快照同步一次，初始后台=$initiallyPaused', (
        t,
      ) async {
        final binding = t.binding;
        binding.handleAppLifecycleStateChanged(
          initiallyPaused
              ? AppLifecycleState.paused
              : AppLifecycleState.resumed,
        );
        addTearDown(
          () =>
              binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed),
        );
        var resumes = 0;
        timeline = RoomTimeline(
          link,
          isBackgroundPaused: () => player.playback.backgroundPaused,
        );
        final lifecycle = RoomPlaybackLifecycle(
          player,
          allowBackground: () => false,
          onResume: () {
            resumes++;
            unawaited(sync());
          },
        );
        addTearDown(lifecycle.dispose);
        final open = attempt.startSoftware(link, params);
        if (!initiallyPaused) {
          binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        }
        player.ready.complete();
        await open;
        await t.pump(const Duration(seconds: 40));
        expect(attempt.active, isTrue);
        expect(player.playback.backgroundPaused, isTrue);
        update({'currentTime': 24});
        await sync();
        expect(media.plays, 0);
        expect(media.seeks, isEmpty);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
        player.output.frame.complete();
        await t.pump();
        expect(resumes, 1);
        expect(media.plays, 1);
        expect(media.seeks, [const Duration(seconds: 24)]);
        binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await t.pump();
        expect(media.state.playing, isFalse);
      });
    }

    testWidgets('允许后台播放时不阻止软解起播', (t) async {
      final lifecycle = RoomPlaybackLifecycle(
        player,
        allowBackground: () => true,
        onResume: () => fail('unexpected resume'),
      );
      addTearDown(lifecycle.dispose);
      lifecycle.didChangeAppLifecycleState(AppLifecycleState.paused);
      player.ready.complete();
      await attempt.startSoftware(link, params);
      player.output.frame.complete();
      await t.pump();
      expect(media.plays, 1);
    });

    for (final cancelled in [false, true]) {
      testWidgets('直接软解首帧失败仅在仍属当前尝试时清除记忆，取消=$cancelled', (t) async {
        var failures = 0;
        var invalidations = 0;
        attempt.onMpvStartFailure = () => failures++;
        attempt.invalidateStream = () => invalidations++;
        player.ready.complete();
        await attempt.startSoftware(link, params);
        expect(attempt.usesSoftware, isTrue);
        expect(player.opens.single.forceSoftwareDecode, isTrue);
        expect(player.opens.single.useMedia3, isFalse);
        expect(failures, 0);

        if (cancelled) attempt.cancel();
        player.output.frame.completeError(StateError('fixture'));
        await t.pump();
        expect(attempt.active, isFalse);
        expect(failures, cancelled ? 0 : 1);
        expect(invalidations, cancelled ? 0 : 1);
      });
    }

    test('保留毫秒进度，未收到时长也能起播，重复回退只打开一次', () async {
      const position = Duration(milliseconds: 13579);
      final open = attempt.startSoftware(
        link,
        params,
        before: link.current().playback,
        position: position,
      );
      expect(attempt.startSoftware(link, params), same(open));
      expect(attempt.startingSoftware, isTrue);
      expect(player.opens.single.startPositionMs, 13579);
      expect(player.opens.single.offset, 0);
      expect(player.opens.single.autoPlay, isFalse);
      player.ready.complete();
      await open;
      expect(attempt.startingSoftware, isFalse);
      expect(media.seeks, isEmpty);
      expect(media.plays, 1);
      expect(player.playback.playing, isTrue);
      expect(player.playback.startOffset, 13);
      await attempt.startSoftware(link, params);
      expect(media.plays, 1);
      expect(player.opens, hasLength(1));
    });
    test('房间改进度时跳转失败，继续按最新倍速播放并同步首帧尺寸', () async {
      media.state = const PlayerState(duration: Duration(minutes: 20));
      media.failSeek = true;
      final open = attempt.startSoftware(link, params);
      update({'currentTime': 44, 'playbackRate': 1.5});
      player.ready.complete();
      await open;
      expect(media.seeks, [const Duration(seconds: 44)]);
      expect(media.plays, 1);
      expect(media.state.rate, 1.5);
      media.state = media.state.copyWith(width: 1920, height: 1080);
      player.output.frame.complete();
      await Future<void>.delayed(Duration.zero);
      expect(attempt.mpvFrameReady, isTrue);
      expect(
        (player.debug.playerWidth, player.debug.playerHeight),
        (1920, 1080),
      );
    });
    test('初始化中房间暂停，缓冲未清且尺寸迟到也在首帧后撤掉遮罩', () async {
      media.state = const PlayerState(buffering: true);
      final open = attempt.startSoftware(link, params);
      update({'isPlaying': false});
      player.ready.complete();
      await open;
      expect(media.plays, 0);
      expect(player.playback.showBuffering, isTrue);
      player.output.frame.complete();
      await Future<void>.delayed(Duration.zero);
      expect(player.playback.loading, isFalse);
      expect(player.playback.showBuffering, isFalse);
      expect(player.playback.isBuffering, isTrue);
      player.playback.resetForInit();
      expect(player.playback.showBuffering, isTrue);
    });
    testWidgets('时长迟到且房间持续更新，跳转等待超时后只起播一次', (tester) async {
      addTearDown(media.stream.durations.close);
      final open = attempt.startSoftware(link, params);
      update({'currentTime': 52});
      player.ready.complete();
      await tester.pump();
      expect(media.stream.durations.hasListener, isTrue);
      update({'currentTime': 54, 'playbackRate': 1.25});
      await tester.pump(const Duration(seconds: 3));
      expect(media.plays, 1);
      expect(media.state.rate, 1.25);
      media.stream.durations.add(const Duration(minutes: 20));
      await tester.pump();
      await open;
      expect(media.seeks, isEmpty);
      expect(media.plays, 1);
      await tester.pump(const Duration(seconds: 28));
      expect(attempt.active, isTrue);
      player.output.frame.complete();
      await tester.pump();
      expect(attempt.mpvFrameReady, isTrue);
    });

    test('软解缓冲能等完 30 秒网络读取，35 秒无进度仍会超时', () {
      final progress = RoomProgress();
      for (var i = 1; i <= 35; i++) {
        expect(
          progress.sample(
            const PlayerState(buffering: true),
            playing: true,
            software: true,
          ),
          i == 35,
        );
      }
    });

    test('等待跳转中取消，旧播放器不能再起播或同步首帧', () async {
      media.state = const PlayerState(duration: Duration(minutes: 20));
      media.pending = Completer<void>();
      final open = attempt.startSoftware(link, params);
      update({'currentTime': 52});
      player.ready.complete();
      await Future<void>.delayed(Duration.zero);
      expect(media.seeks, [const Duration(seconds: 52)]);
      attempt.cancel();
      media.pending!.complete();
      player.output.frame.complete();
      await open;
      expect(media.plays, 0);
      expect(attempt.mpvFrameReady, isFalse);
    });
  });

  void lead({String key = 'work:w', int seconds = 30}) {
    auth.room.value = auth.room.value!.apply('auto-next-updated', {
      'seriesKey': key,
      'leadSeconds': seconds,
      'updatedBy': '成员',
    }, envelope: false);
  }

  testWidgets('选集、下一集、片尾自动切集重建控制器时共享全屏与同一条返回记录', (t) async {
    await t.pumpWidget(const MaterialApp(home: Scaffold()));
    final route = ModalRoute.of(t.element(find.byType(Scaffold)))!;
    final requests = <bool>[];
    final fullscreen = VideoFullscreenController(
      applyFullscreen: (value) async {
        requests.add(value);
      },
    );
    final player = _PlaybackPlayer();
    addTearDown(player.dispose);
    final selected = <int>[];
    VideoPageController open() {
      final page = VideoPageController(
        _History(),
        _Repo(),
        _DownloadManager(),
        fullscreen: fullscreen,
      );
      page.fullscreen.attach(route);
      page.roadList.addAll(link.fileRoads);
      page.roomOpen = (episode, road) async => selected.add(episode);
      return page;
    }

    var page = open();
    await page.fullscreen.toggle();
    for (final change in ['手动选集', '下一集', '自动切集']) {
      if (change == '自动切集') {
        lead();
        player.playback.loading = false;
        final attempt = RoomPlaybackAttempt(
          page: page,
          player: player,
          progress: RoomProgress(),
          isMounted: () => true,
          onTick: (_) {},
          requireFirstFrame: false,
        );
        await attempt.handleMpvProgress(
          link,
          position: const Duration(seconds: 60),
          duration: const Duration(seconds: 90),
          playing: true,
          completed: false,
          autoPlayNext: () => false,
        );
        attempt.cancel();
      } else {
        final target = change == '手动选集'
            ? 2
            : page
                  .adjacentEpisode(page.selectedEpisode, forward: true)!
                  .episode;
        await page.changeEpisode(target, playerController: player);
      }
      final old = page;
      page = open();
      old.closeOwnedFullscreen();
      old.dispose();
      await t.pump();
      expect(page.isFullscreen, isTrue, reason: change);
      expect(requests, [true], reason: change);
    }
    expect(selected, [2, 2, 2]);
    page.dispose();
    await fullscreen.close();
    await t.pump();
    expect(route.willHandlePopInternally, isFalse);
    expect(requests, [true, false]);
  });

  for (final reason in [
    '正常',
    '其他剧集',
    '关闭',
    '提前量等于总时长',
    '提前量超过总时长',
    '非房主',
    '拖动',
    '跳转',
    '重连',
    '片尾续播',
    '直播',
    '暂停',
    '代次过期',
  ]) {
    test('Media3 片尾到达提前量时检查权限、同步状态和单次请求 · $reason', () async {
      final page = filePage();
      var count = 0;
      page.roomOpen = (episode, road) async {
        expect((episode, road), (2, 0));
        count++;
      };
      await playToEnd(
        page,
        enabled: false,
        live: reason == '直播',
        progressMs: [if (reason != '跳转') 59999, 60000, 61000],
        progressSeek: reason == '跳转' ? 1 : 0,
        beforeEnd: (player, attempt) {
          lead(
            key: reason == '其他剧集' ? 'work:other' : 'work:w',
            seconds: switch (reason) {
              '关闭' => 0,
              '提前量等于总时长' => 90,
              '提前量超过总时长' => 91,
              _ => 30,
            },
          );
          if (reason == '非房主') auth.owner = false;
          if (reason == '拖动') player.seeking.beginInteractiveSeek();
          if (reason == '重连') auth.recovering.value = true;
          if (reason == '片尾续播') player.playback.startOffset = 70;
          if (reason == '暂停') update({'isPlaying': false});
          if (reason == '代次过期') update({'selectionVersion': 99});
        },
        beforeCompletion: () => expect(count, reason == '正常' ? 1 : 0),
      );
      expect(count, reason == '正常' ? 1 : 0);
    });
  }

  test('MPV 播放进度同步应用新设置，拖入片尾与重连不跳集，提前量和完播共用去重', () async {
    final page = filePage();
    final player = _PlaybackPlayer();
    addTearDown(player.dispose);
    player.playback.loading = false;
    final attempt = RoomPlaybackAttempt(
      page: page,
      player: player,
      progress: RoomProgress(),
      isMounted: () => true,
      onTick: (_) {},
      requireFirstFrame: false,
    );
    addTearDown(attempt.cancel);
    var count = 0;
    page.roomOpen = (_, _) async {
      count++;
    };
    Future<void>? tick(int ms, {bool completed = false}) =>
        attempt.handleMpvProgress(
          link,
          position: Duration(milliseconds: ms),
          duration: const Duration(seconds: 90),
          playing: !completed,
          completed: completed,
          autoPlayNext: () => true,
        );
    for (final seconds in [90, 91]) {
      lead(seconds: seconds);
      await tick(1);
      expect(count, 0);
    }
    lead(key: 'work:other');
    await tick(61000);
    lead();
    auth.owner = false;
    await tick(61000);
    auth.owner = true;
    auth.recovering.value = true;
    await tick(61000);
    auth.recovering.value = false;
    await tick(62000);
    await tick(58000);
    attempt.interruptProgress();
    await tick(65000);
    await tick(59999);
    expect(count, 0);
    await tick(60000);
    expect(count, 1);
    await tick(61000);
    await tick(90000, completed: true);
    expect(count, 1);
  });

  for (final crossSeason in [false, true]) {
    test('房主 Media3 完播自动选中片库下一集并全房起播，跨季=$crossSeason', () async {
      expect(SettingsKeys.autoPlayNext.defaultValue, isTrue);
      if (crossSeason) {
        final original = link.current();
        final room = Room.parse({
          ...original.data,
          'files': [
            ...original.files,
            {'id': 's2e1', 'season': 2, 'episode': 1, 'work': 'w'},
          ],
          'playback': {...original.playback, 'fileId': 'episode'},
        })!;
        auth.room.value = room;
        link = RoomInterface(auth, room, room.files);
      }
      await playToEnd(filePage());
      expect(auth.requests.map((e) => e.$1), [
        'select-file',
        'playback-command',
      ]);
      expect(
        auth.requests.first.$2['fileId'],
        crossSeason ? 's2e1' : 'episode',
      );
      expect(auth.requests.last.$2['action'], 'play');
      expect(auth.room.value!.isPlaying, isTrue);
    });
  }

  test('Media3 同一代次重复完播或请求未生效也只尝试切集一次', () async {
    final page = filePage();
    var attempts = 0;
    page.roomOpen = (_, _) async {
      attempts++;
    };
    await playToEnd(page, repeat: true);
    expect(attempts, 1);
  });

  for (final reason in [
    '普通成员',
    '关闭连播',
    '直播',
    '房间直播',
    '房间暂停',
    '片尾续播',
    '恢复连接',
    '手动拖动',
    '跳转到结尾',
    '未就绪',
    '提前结束',
    '代次失效',
    '房间已切集',
    '全剧结束',
  ]) {
    test('Media3 完播不自动切集：$reason', () async {
      if (reason == '全剧结束') {
        update({'fileId': 'episode'});
        final room = auth.room.value!;
        link = RoomInterface(auth, room, room.files);
      }
      final page = filePage();
      var attempts = 0;
      page.roomOpen = (_, _) async {
        attempts++;
      };
      await playToEnd(
        page,
        enabled: reason != '关闭连播',
        live: reason == '直播',
        started: reason != '未就绪',
        endMs: reason == '提前结束' ? 40000 : 90000,
        endSeek: reason == '跳转到结尾' ? 1 : 0,
        beforeEnd: (player, attempt) {
          if (reason == '普通成员') auth.owner = false;
          if (reason == '房间暂停') update({'isPlaying': false});
          if (reason == '房间直播') update({'isLive': true});
          if (reason == '片尾续播') player.playback.startOffset = 86;
          if (reason == '恢复连接') auth.recovering.value = true;
          if (reason == '手动拖动') player.seeking.beginInteractiveSeek();
          if (reason == '代次失效') attempt.cancel();
          if (reason == '房间已切集') update({'selectionVersion': 1});
        },
      );
      expect(attempts, 0);
      expect(auth.requests, isEmpty);
    });
  }

  for (final collection in [false, true]) {
    test('B 站多 P/合集后台加载，当前项高亮并在 Media3 完播后同步下一集 (合集=$collection)', () async {
      const first = 'BV1xx411c7mD', second = 'BV1xx411c7mE';
      final detail = Completer<BiliVideoDetail>();
      auth.biliAuth.video.detailResult = detail.future;
      final initial = PartySource.video(
        BiliWatchPayload(
          bvid: first,
          cid: 202,
          page: collection ? 1 : 2,
          title: '当前集',
          cover: '',
        ),
      );
      await playParty(auth, auth.room.value!, initial);
      final r = auth.room.value!;
      link = RoomInterface(auth, r, r.files);
      addTearDown(link.dispose);
      auth.partyChoice = (
        scope: 'scope',
        descriptor: initial.descriptor,
        quality: '80',
        line: 0,
      );
      final pending = link.loadVideoEpisodes();
      // A stalled metadata endpoint cannot delay playback or change quality.
      expect(
        (await link.resolve(bangumiId: 0)).videoUrl,
        'https://video.example/202/80',
      );
      expect(detail.isCompleted, isFalse);

      detail.complete(
        BiliVideoDetail(
          bvid: first,
          title: '样本',
          description: '',
          author: '',
          cover: '',
          pages: collection
              ? const [BiliPage(cid: 202, page: 1, part: '当前集', duration: 40)]
              : const [
                  BiliPage(cid: 101, page: 1, part: '开场', duration: 40),
                  BiliPage(cid: 202, page: 2, part: '当前集', duration: 40),
                  BiliPage(cid: 303, page: 3, part: '下一集', duration: 40),
                ],
          seasonSections: collection
              ? const [
                  BiliEpisodeSection(
                    title: '第九季',
                    episodes: [
                      BiliEpisode(
                        bvid: second,
                        cid: 202,
                        page: 1,
                        title: '同 CID',
                        duration: 40,
                        cover: '',
                      ),
                    ],
                  ),
                  BiliEpisodeSection(
                    title: '第十季',
                    episodes: [
                      BiliEpisode(
                        bvid: first,
                        cid: 202,
                        page: 1,
                        title: '当前集',
                        duration: 40,
                        cover: '',
                      ),
                    ],
                  ),
                  BiliEpisodeSection(
                    title: '第十一季',
                    episodes: [
                      BiliEpisode(
                        bvid: second,
                        cid: 303,
                        page: 1,
                        title: '下一集',
                        duration: 40,
                        cover: '',
                      ),
                    ],
                  ),
                ]
              : const [],
        ),
      );
      final list = (await pending)!;
      expect(link.seriesKey, 'bili:${collection ? second : first}');
      lead(key: link.seriesKey!);
      expect(link.autoNext?.leadSeconds, 30);
      lead(key: 'work:w');
      expect(link.autoNext, isNull);
      const desktop = MethodChannel('window_manager');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(desktop, (_) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(desktop, null));
      final page = VideoPageController(_History(), _Repo(), _DownloadManager());
      addTearDown(page.dispose);
      page.roadList.addAll(link.fileRoads);
      page.replaceRoomEpisodeList(
        list.roads,
        current: VideoEpisodeSelection(
          episode: list.position.episode,
          road: list.position.road,
        ),
      );
      expect(
        page.selectedEpisode,
        collection
            ? const VideoEpisodeSelection(episode: 1, road: 1)
            : const VideoEpisodeSelection(episode: 2, road: 0),
      );
      expect(
        page.roadList.map((road) => road.identifier),
        collection
            ? [
                ['同 CID'],
                ['当前集'],
                ['下一集'],
              ]
            : [
                ['P1 · 开场', 'P2 · 当前集', 'P3 · 下一集'],
              ],
      );
      if (collection) {
        expect(page.roadList.map((r) => r.name), ['第九季', '第十季', '第十一季']);
      }
      auth.requests.clear();
      auth.owner = false;
      final next = collection ? 1 : 3;
      final road = collection ? 2 : 0;
      await expectLater(
        link.selectVideoEpisode(next, road, playParty),
        throwsA(
          isA<SourceFailure>().having((e) => e.code, 'code', 'FORBIDDEN'),
        ),
      );
      expect(auth.requests, isEmpty);
      auth.owner = true;

      await expectLater(
        link.selectVideoEpisode(next, road, (_, _, _) async {
          throw const SourceFailure('UPSTREAM_ERROR');
        }),
        throwsA(isA<SourceFailure>()),
      );
      expect(auth.partyChoice!.descriptor, initial.descriptor);
      page.roomOpen = (episode, road) =>
          link.selectVideoEpisode(episode, road, playParty);
      final adjacent = page.adjacentEpisode(
        page.selectedEpisode,
        forward: true,
      );
      expect(adjacent, VideoEpisodeSelection(episode: next, road: road));
      await playToEnd(page);
      expect(auth.room.value!.isPlaying, isTrue);
      final expected =
          'bili://${collection ? second : first}/303/${collection ? 1 : 3}';
      expect(auth.room.value!.party!.descriptor, expected);
      expect(auth.partyChoice!.descriptor, expected);
      expect(auth.partyChoice!.quality, '80');
      expect(auth.requests.first.$1, 'play-remote');
      expect(auth.requests.first.$2['quarkPath'], expected);
      expect(
        auth.requests.first.$2.keys,
        unorderedEquals(['quarkPath', 'url', 'name', 'isLive']),
      );
      await expectLater(
        link.selectVideoEpisode(1, 0, playParty),
        throwsStateError,
      );
    });
  }

  test('聊天室发送固定走 chat，空内容、超长和失败不会误发', () async {
    await link.send('测试', chat: true);
    expect(auth.sent, [('测试', 'chat')]);
    for (final msg in ['  ', 'a' * 101]) {
      await expectLater(link.send(msg, chat: true), throwsArgumentError);
    }
    auth.rejectDanmaku = true;
    await expectLater(link.send('失败保留', chat: true), throwsStateError);
    expect(auth.sent.length, 1);
  });
  testWidgets('原版手势横滑、竖滑、成员权限', (t) async {
    double horizontal = 0, vertical = 0;
    bool? cancelled;
    await t.pumpWidget(
      MaterialApp(
        home: PlayerGestureDetector(
          onSeekStart: () {},
          onSeekUpdate: (dx, _) => horizontal += dx,
          onSeekEnd: (c) => cancelled = c,
          onVerticalDragUpdate: (d) => vertical += d.delta.dy,
        ),
      ),
    );
    final surface = find.byType(PlayerGestureDetector);
    await t.drag(surface, const Offset(120, 0));
    await t.drag(surface, const Offset(0, -90));
    expect(horizontal, greaterThan(0));
    expect(vertical, lessThan(0));
    expect(cancelled, false);
    final drag = await t.startGesture(t.getCenter(surface));
    await drag.moveBy(const Offset(-60, 0));
    await drag.moveTo(t.getTopLeft(surface) - const Offset(10, 0));
    await drag.up();
    expect(cancelled, isTrue);
    auth.owner = false;
    expect(() => link.current(control: true), throwsStateError);
  });
  testWidgets('拖动偏移和图标同帧换向，零秒不带符号，小时不补零', (t) async {
    Future<void> show(int offsetMs, int direction) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PlayerSeekHud(
              visible: true,
              currentPosition:
                  const Duration(hours: 2) + Duration(milliseconds: offsetMs),
              playerPosition: const Duration(hours: 2),
              duration: const Duration(hours: 4),
              direction: direction,
            ),
          ),
        ),
      ),
    );

    await show(0, 0);
    expect(find.text('00:00'), findsOneWidget);
    expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget);
    await show(65000, 1);
    expect(find.text('+01:05'), findsOneWidget);
    expect(find.byIcon(Icons.fast_forward_rounded), findsOneWidget);
    await show(-9000, 1);
    expect(find.text('-00:09'), findsOneWidget);
    expect(find.byIcon(Icons.fast_rewind_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fast_forward_rounded), findsNothing);
    await show(-300, -1);
    expect(find.text('00:00'), findsOneWidget);
    await show(3723000, -1);
    expect(find.text('+1:02:03'), findsOneWidget);
    expect(find.byIcon(Icons.fast_forward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.fast_rewind_rounded), findsNothing);
  });

  testWidgets('原版横竖屏布局与选集不重复创建播放画面', (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const frame = ColoredBox(key: Key('screen'), color: Colors.black);
    t.view.physicalSize = const Size(320, 640);
    await t.pumpWidget(
      MaterialApp(
        home: VideoPageLayout(
          fullscreen: false,
          isPip: false,
          playerBuilder: (_, layout) => frame,
          tabs: const Text('选集'),
        ),
      ),
    );
    final screen = find.byKey(const Key('screen'));
    final element = t.element(screen);
    expect(t.getSize(screen), const Size(320, 180));
    expect(find.text('选集'), findsOneWidget);
    t.view.physicalSize = const Size(640, 320);
    await t.pump();
    expect(t.element(screen), same(element));
    expect(find.text('选集'), findsNothing);
  });
  test('同源地址保留鉴权和毫秒起点，直播不沿用旧进度', () async {
    auth.mode = 'same-origin';
    update({'currentTime': 6.125, 'isPlaying': false});
    final params = await link.resolve(bangumiId: 0);
    expect(params.httpHeaders['Authorization'], 'Bearer fixture');
    expect(params.pageUrl, 'https://fixture.invalid');
    expect(params.startPositionMs, 6125);
    expect(params.autoPlay, isFalse);
    update({'isLive': true});
    expect((await link.resolve(bangumiId: 0)).startPositionMs, 0);
  });
  group('Media3 房间同步', () {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    late _PlaybackPlayer player;
    late Media3Bridge native;
    late _Clock clock;
    late Future<void> synced;
    late int seq;
    late int syncCount;
    final calls = <String>[];

    setUp(() async {
      auth.owner = false;
      seq = 0;
      syncCount = 0;
      calls.clear();
      clock = _Clock();
      timeline = RoomTimeline(link, clock: clock)
        ..observePlayback(link.current().playback);
      synced = Future.value();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method == 'seek') {
          calls.add('seek ${call.arguments['positionMs']}');
          return true;
        } else if (call.method != 'open') {
          calls.add(call.method);
        }
        return null;
      });
      messenger.setMockMethodCallHandler(
        MethodChannel(Media3Bridge.events.name),
        (_) async => null,
      );
      player = _PlaybackPlayer();
      player.roomCommand = (action, seconds, rate) =>
          timeline.handlePlayerCommand(
            player,
            action,
            seconds,
            rate,
            () => fail('成员不应改变房间意图'),
          );
      player.playback.configureMedia3(
        (await link.resolve(bangumiId: 1)).copyWith(useMedia3: true),
        onFailure: fail,
        onSync: () {
          syncCount++;
          timeline.media3Ready(position: player.playback.media3?.position);
          synced = timeline.syncMedia3Player(player);
        },
        onPlaying: (_) {},
      );
      player.playback.loading = false;
      native = player.playback.media3!;
      await native.attach(1, 'contain');
    });
    tearDown(() async {
      await player.stop();
      player.dispose();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
      messenger.setMockMethodCallHandler(
        MethodChannel(Media3Bridge.events.name),
        null,
      );
    });

    Future<void> emit(
      String type,
      int position, {
      int view = 1,
      bool interrupted = false,
      bool seekable = true,
      bool playWhenReady = true,
      bool? isLive,
      int? seekSerial,
      double? speed,
      String? category,
    }) async {
      final ready = type != 'buffering' && type != 'completed';
      await messenger.handlePlatformMessage(
        Media3Bridge.events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...native.identity,
          'viewId': view,
          'seq': ++seq,
          'type': type,
          'category': ?category,
          'isLive': ?isLive,
          'speed': ?speed,
          'positionMs': position,
          'seekSerial': ?seekSerial,
          'durationMs': 90000,
          'bufferedMs': position + 500,
          'width': 1920,
          'height': 1080,
          'hasVideo': true,
          'playWhenReady': playWhenReady && !interrupted,
          'interrupted': interrupted,
          'ready': ready,
          'playing': playWhenReady && !interrupted && ready,
          'seekable': seekable,
          'completed': type == 'completed',
          'buffering': type == 'buffering',
        }),
        null,
      );
      await Future<void>.delayed(Duration.zero);
      await synced;
    }

    test('房间公开消息往返到 Media3，分 P、暂停、拖动、恢复和直播切换', () async {
      final host = _RoomService();
      final opened = <Map>[];
      final beforeParty = auth.resolveCount;
      await player.playback.detachMedia3();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method == 'open') {
          opened.add(call.arguments as Map);
        } else if (call.method == 'seek') {
          calls.add('seek ${call.arguments['positionMs']}');
          return true;
        } else {
          calls.add(call.method);
        }
        return null;
      });
      // The member only receives JSON. The server omits remote metadata on
      // command updates and uses an opaque fileId.
      void receive() {
        final data = jsonDecode(jsonEncode(host.room.value!.data));
        auth.room.value = Room.parse(data);
      }

      Future<Map> select(PartySource source) async {
        await playParty(host, host.room.value!, source);
        receive();
        expect(link.current, throwsStateError);
        link.dispose();
        await player.playback.detachMedia3();
        final room = auth.room.value!;
        expect(room.party!.descriptor, source.descriptor);
        link = RoomInterface(
          auth,
          room,
          room.files,
          sites: LiveSiteRegistry([_LiveSite()]),
        );
        timeline = RoomTimeline(link, clock: clock)
          ..observePlayback(room.playback);
        final params = (await link.resolve(bangumiId: 0))
            .copyWith(useMedia3: true);
        player.playback.configureMedia3(
          params,
          onFailure: fail,
          onSync: () => timeline.media3Ready(position: native.position),
          onPlaying: (_) {},
        );
        native = player.playback.media3!;
        await native.attach(1, 'contain');
        final args = opened.last;
        expect(args['external'], isTrue);
        expect(args['trustedOrigin'], isNull);
        expect(args['autoPlay'], isTrue);
        expect(
          (args['headers'] as Map).keys,
          unorderedEquals(['User-Agent', 'Referer']),
        );
        return args;
      }

      Future<void> control(String action, {double? seconds}) async {
        await command(host, host.room.value!, action, seconds: seconds);
        receive();
        timeline.observePlayback(link.current().playback);
        await timeline.syncMedia3Player(player);
      }

      for (final page in [1, 2]) {
        final cid = page * 101;
        final args = await select(
          PartySource.video(
            BiliWatchPayload(
              bvid: 'BV1xx411c7mD',
              cid: cid,
              page: page,
              title: '星空',
              cover: '',
            ),
          ),
        );
        expect(host.requests[host.requests.length - 2].$2, {
          'url': 'https://bili.syncwe/BV1xx411c7mD/$cid/$page',
          'quarkPath': 'bili://BV1xx411c7mD/$cid/$page',
          'name': '星空',
          'isLive': false,
        });
        expect(args['url'], 'https://video.example/$cid/120');
        expect(args['audioUrl'], 'https://audio.example/$cid');
        expect(args['isLive'], isFalse);
        expect(args['startPositionMs'], 0);
        if (page == 1) {
          await emit('ready', 0);
          calls.clear();
          await control('pause');
          await emit('position', 0, playWhenReady: false);
          await control('seek', seconds: 17.125);
          final paused = await link.resolve(bangumiId: 0);
          expect(paused.startPositionMs, 17125);
          expect(paused.autoPlay, isFalse);
          await emit('position', 17125, playWhenReady: false, seekSerial: 1);
          await control('play');
          expect(calls, ['pause', 'seek 17125', 'play']);
        }
      }
      final live = await select(
        PartySource.live(LivePlatform.douyin, '88', '直播'),
      );
      expect(host.requests[host.requests.length - 2].$2, {
        'url': 'https://live.syncwe/douyin/88',
        'quarkPath': 'live://douyin/88',
        'name': '直播',
        'isLive': true,
      });
      expect(live['url'], 'https://cdn.example/ORIGIN.m3u8');
      expect(live['isLive'], isTrue);
      expect(live.containsKey('startPositionMs'), isFalse);
      expect(live.containsKey('audioUrl'), isFalse);
      expect(opened, hasLength(3));
      expect(auth.resolveCount, beforeParty);
      expect(auth.requests, isEmpty);
      final wire = jsonEncode([
        for (final (event, fields) in host.requests) [event, fields],
      ]);
      expect(
        RegExp(
          r'cookie|local-only-marker|authorization|fixture|\.example',
          caseSensitive: false,
        ).hasMatch(wire),
        isFalse,
      );
      expect(jsonEncode(opened), isNot(contains('local-only-marker')));
    });

    PlaybackInitParams externalParams(String url) => PlaybackInitParams(
      videoUrl: url,
      offset: 7,
      startPositionMs: 7550,
      isLocalPlayback: false,
      bangumiId: 1,
      pluginName: '外部片源',
      episode: 1,
      danmakuEpisodeNumber: 1,
      httpHeaders: const {'Referer': 'https://www.bilibili.com/'},
      adBlockerEnabled: false,
      episodeTitle: '测试片源',
      referer: '',
      currentRoad: 0,
      pageUrl: 'https://www.bilibili.com/',
      useMedia3: true,
    );

    test('Media3 打开双轨点播，保留毫秒续播位置和外链请求头', () async {
      final state = player.playback;
      await state.detachMedia3();
      final commands = <MethodCall>[];
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        commands.add(call);
        return call.method == 'seek' ? true : null;
      });
      final headers = {'User-Agent': 'Fixture Player'};
      state.configureMedia3(
        externalParams('https://video.bilivideo.com/track.m4s'),
        audioUrl: 'https://audio.bilivideo.com/track.m4s',
        headers: headers,
        external: true,
        onFailure: fail,
        onSync: () {},
        onPlaying: (_) {},
      );
      headers['User-Agent'] = 'Changed after configure';
      native = state.media3!;
      await native.attach(1, 'contain');
      final open = commands.single;
      expect(open.method, 'open');
      final args = open.arguments as Map;
      expect(args['url'], 'https://video.bilivideo.com/track.m4s');
      expect(args['audioUrl'], 'https://audio.bilivideo.com/track.m4s');
      expect(args['headers'], {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': 'Fixture Player',
      });
      expect(args['external'], true);
      expect(args['trustedOrigin'], isNull);
      expect(args['isLive'], false);
      expect(args['startPositionMs'], 7550);
      expect(state.playerPosition.inMilliseconds, 7550);
      await emit('ready', 7550);
      expect(await state.seekMedia3(const Duration(seconds: 9)), isTrue);
      await state.detachMedia3();
      expect(
        commands.where((command) => command.method == 'dispose'),
        hasLength(1),
      );
    });

    test('Media3 显式直播和 FLV 省略起播位置并禁用跳转', () async {
      final state = player.playback;
      for (final (url, explicit) in [
        ('https://live.invalid/play', true),
        ('https://live.invalid/live.M3U8?ttl=1', true),
        ('https://live.invalid/live.%66lv?ttl=1', false),
      ]) {
        await state.detachMedia3();
        final commands = <MethodCall>[];
        messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
          commands.add(call);
          return null;
        });
        state.configureMedia3(
          externalParams(url),
          isLive: explicit,
          external: true,
          onFailure: fail,
          onSync: () {},
          onPlaying: (_) {},
        );
        native = state.media3!;
        await native.attach(1, 'contain');
        final args = commands.single.arguments as Map;
        expect(args['isLive'], true);
        expect(args.containsKey('startPositionMs'), false);
        expect(args.containsKey('audioUrl'), false);
        expect(state.playerPosition, Duration.zero);
        expect(state.startOffset, 0);
        await emit('ready', 0, isLive: false);
        expect(state.canSeek, false);
        expect(await state.seekMedia3(const Duration(seconds: 9)), false);
        expect(await native.seek(const Duration(seconds: 9)), false);
        expect(commands.where((command) => command.method == 'seek'), isEmpty);
        await state.detachMedia3();
      }
    });

    test('Media3 HLS 点播保留续播与拖动，按原生状态识别直播', () async {
      final state = player.playback;
      await state.detachMedia3();
      final commands = <MethodCall>[];
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        commands.add(call);
        return call.method == 'seek' ? true : null;
      });
      state.configureMedia3(
        externalParams('https://cdn.invalid/vod.M3U8?ttl=1'),
        onFailure: fail,
        onSync: () {},
        onPlaying: (_) {},
      );
      native = state.media3!;
      await native.attach(1, 'contain');
      final args = commands.single.arguments as Map;
      expect(args['isLive'], false);
      expect(args['startPositionMs'], 7550);
      expect(state.playerPosition.inMilliseconds, 7550);
      await emit('ready', 7550, isLive: false);
      expect(state.canSeek, true);
      expect(await state.seekMedia3(const Duration(seconds: 9)), true);
      await emit('snapshot', 9000, isLive: true);
      expect(native.isLive, true);
      expect(state.canSeek, false);
      expect(await native.seek(const Duration(seconds: 10)), false);
      expect(commands.map((command) => command.method), ['open', 'seek']);
    });

    test('Media3 应用判定双轨失败时只停载一次，并保留最后播放位置', () async {
      final state = player.playback;
      await state.detachMedia3();
      final commands = <MethodCall>[];
      final failures = <String>[];
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        commands.add(call);
        return null;
      });
      state.configureMedia3(
        externalParams('https://cdn.invalid/video.m4s'),
        audioUrl: 'https://cdn.invalid/audio.m4s',
        onFailure: failures.add,
        onSync: () {},
        onPlaying: (_) {},
      );
      native = state.media3!;
      await native.attach(1, 'contain');
      await emit('ready', 9000);
      native.stallFailed();
      native.stallFailed();
      await native.play();
      await emit('position', 11000);
      expect(state.playerPosition.inMilliseconds, 9000);
      expect(failures, ['自动重试后仍无播放进度']);
      expect(commands.map((command) => command.method), ['open', 'abort']);
      expect(commands.last.arguments, native.identity);
      await state.detachMedia3();
      expect(commands.last.method, 'dispose');
    });

    test('Media3 不兼容分轨的打开错误与轨道错误给出同一提示', () async {
      final state = player.playback;
      for (final rejectOnOpen in [true, false]) {
        await state.detachMedia3();
        final commands = <String>[];
        final failures = <String>[];
        messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
          commands.add(call.method);
          if (rejectOnOpen && call.method == 'open') {
            throw PlatformException(code: 'MEDIA3_TRACKS_INCOMPATIBLE');
          }
          return null;
        });
        state.configureMedia3(
          externalParams(
            rejectOnOpen
                ? 'https://cdn.invalid/video.m3u8'
                : 'https://cdn.invalid/video.m4s',
          ),
          audioUrl: 'https://cdn.invalid/audio',
          onFailure: failures.add,
          onSync: () {},
          onPlaying: (_) {},
        );
        native = state.media3!;
        await native.attach(1, 'contain');
        if (!rejectOnOpen) {
          await emit('error', 0, category: 'INCOMPATIBLE_TRACKS');
        }
        expect(failures, ['音视频分轨需要可跳转的点播片源']);
        expect(native.active, false);
        expect(commands, ['open']);
      }
    });

    test('横滑预览独立于原生心跳，取消恢复最新位置且不跳转或同步预览', () async {
      final state = player.playback;
      await emit('position', 12000);
      final observed = <int>[];
      final stop = autorun(
        (_) => observed.add(state.playerPosition.inMilliseconds),
      );
      addTearDown(stop.call);
      final positions = <Duration>[];
      final subscription = state.positionStream.listen(positions.add);
      addTearDown(subscription.cancel);
      player.seeking.beginInteractiveSeek();
      expect(
        player.seeking.updateInteractiveSeek(const Duration(seconds: 35)),
        isTrue,
      );
      expect((state.currentPosition - state.playerPosition).inSeconds, 23);
      await emit('snapshot', 12250, playWhenReady: false);
      expect(syncCount, 1);
      expect(state.currentPosition.inSeconds, 35);
      expect(observed, [12000, 12250]);
      expect(positions, [const Duration(milliseconds: 12250)]);
      player.seeking.updateInteractiveSeek(const Duration(seconds: 4));
      expect(
        (state.currentPosition - state.playerPosition).inMilliseconds,
        -8250,
      );
      expect(
        await player.seeking.finishInteractiveSeek(cancelled: true),
        isTrue,
      );
      expect(state.currentPosition.inMilliseconds, 12250);
      expect(state.previewingSeek, isFalse);
      expect(calls, ['pause', 'play']);
    });

    test('暂停中快退提交后立即按新位置快进，取消不恢复旧进度或自动播放', () async {
      await emit('position', 41000, playWhenReady: false);
      final commands = <(String, double?)>[];
      player.roomCommand = (action, seconds, _) async =>
          commands.add((action, seconds));
      final state = player.playback;
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 9));
      expect(state.playerPosition.inSeconds, 41);
      await player.seeking.finishInteractiveSeek();
      expect(state.playerPosition.inSeconds, 9);
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 20));
      expect((state.currentPosition - state.playerPosition).inSeconds, 11);
      await player.seeking.finishInteractiveSeek(cancelled: true);
      expect(state.currentPosition.inSeconds, 9);
      expect(commands, [('seek', 9.0)]);
      expect(calls, ['pause', 'seek 9000', 'pause']);
    });

    test('排队期间挂起不预写位置，恢复后不执行旧跳转', () async {
      await emit('position', 12000);
      final state = player.playback;
      final entered = Completer<void>();
      final release = Completer<void>();
      final commands = <double?>[];
      player.roomCommand = (_, seconds, _) async {
        commands.add(seconds);
        entered.complete();
        await release.future;
      };
      final first = player.seekBy(const Duration(seconds: 3));
      await entered.future;
      final queued = player.seeking.seekTo(const Duration(seconds: 40));
      await native.setSuspended(true);
      expect(state.currentPosition.inSeconds, 15);
      await native.setSuspended(false);
      await emit('position', 15500);
      release.complete();
      await Future.wait([first, queued]);
      expect(state.currentPosition.inMilliseconds, 15500);
      expect(state.playerPosition, state.currentPosition);
      expect(commands, [15.0]);
      expect(calls, ['seek 15000', 'suspend', 'resume']);
    });

    test('等待队列时取消拖动，恢复上次受理位置且丢弃未派发的跳转', () async {
      await emit('position', 12000, playWhenReady: false);
      final entered = Completer<void>();
      final release = Completer<void>();
      player.roomCommand = (_, seconds, _) async {
        entered.complete();
        await release.future;
      };
      final first = player.seekBy(const Duration(seconds: 3));
      await entered.future;
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 40));
      final queued = player.seeking.finishInteractiveSeek();
      await Future<void>.delayed(Duration.zero);
      player.seeking.invalidateInteractiveSeek();
      expect(player.playback.currentPosition.inSeconds, 15);
      release.complete();
      await first;
      expect(await queued, isFalse);
      expect(calls, ['seek 15000', 'pause']);
    });

    test('挂起再恢复后迟到的受理确认不能覆盖新位置或同步旧目标', () async {
      await emit('position', 12000);
      final entered = Completer<void>();
      final reply = Completer<bool>();
      final commands = <double?>[];
      player.roomCommand = (_, seconds, _) async => commands.add(seconds);
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method != 'seek') return null;
        entered.complete();
        return reply.future;
      });
      final pending = player.seekBy(const Duration(seconds: 3));
      await entered.future;
      await native.setSuspended(true);
      await native.setSuspended(false);
      await emit('position', 12500);
      reply.complete(true);
      await pending;
      expect(player.playback.currentPosition.inMilliseconds, 12500);
      expect(player.playback.playerPosition.inMilliseconds, 12500);
      expect(commands, isEmpty);
    });

    test('预览期间连续步进从真实位置累加，取消后保留已受理的步进', () async {
      await emit('position', 12000, playWhenReady: false);
      final commands = <double?>[];
      player.roomCommand = (_, seconds, _) async => commands.add(seconds);
      final state = player.playback;
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 60));
      await Future.wait([
        player.seekBy(const Duration(seconds: 5)),
        player.seekBy(const Duration(seconds: -2)),
      ]);
      expect(commands, [17.0, 15.0]);
      expect(calls, ['pause', 'seek 17000', 'seek 15000']);
      expect(state.currentPosition.inSeconds, 60);
      expect(state.playerPosition.inSeconds, 15);
      await player.seeking.finishInteractiveSeek(cancelled: true);
      expect(state.currentPosition.inSeconds, 15);
    });

    for (final reply in [false, null]) {
      test('原生未受理跳转（$reply）不更新真实位置、不发送房间指令', () async {
        await emit('position', 12000, playWhenReady: false);
        final commands = <double?>[];
        player.roomCommand = (_, seconds, _) async => commands.add(seconds);
        messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
          if (call.method != 'seek') return null;
          calls.add('seek ${call.arguments['positionMs']}');
          return reply;
        });
        final state = player.playback;
        await player.seekBy(const Duration(seconds: 5));
        expect(state.currentPosition.inSeconds, 12);
        expect(state.playerPosition.inSeconds, 12);
        player.seeking.beginInteractiveSeek();
        player.seeking.updateInteractiveSeek(const Duration(seconds: 36));
        await player.seeking.finishInteractiveSeek();
        expect(state.currentPosition.inSeconds, 12);
        expect(state.playerPosition.inSeconds, 12);
        expect(calls, ['seek 17000', 'seek 36000']);
        expect(commands, isEmpty);
      });
    }

    test('快速连续拖动时旧跳转确认不覆盖原生回报，也不把新预览发给房间', () async {
      await emit('position', 12000);
      final dispatched = Completer<void>();
      final reply = Completer<void>();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method == 'seek') {
          dispatched.complete();
          await reply.future;
          return true;
        }
        return null;
      });
      final commands = <(String, double?)>[];
      player.roomCommand = (action, seconds, _) async =>
          commands.add((action, seconds));
      final state = player.playback;
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 30));
      final first = player.seeking.finishInteractiveSeek();
      await dispatched.future;
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 48));
      await emit('position', 30125, playWhenReady: false, seekSerial: 1);
      reply.complete();
      expect(await first, isFalse);
      expect(commands, [('seek', 30.0)]);
      expect(state.currentPosition.inSeconds, 48);
      expect(state.playerPosition.inMilliseconds, 30125);
      await player.seeking.finishInteractiveSeek(cancelled: true);
      expect(state.currentPosition.inMilliseconds, 30125);
      expect(native.wantsPlay, isTrue);
    });

    test('起播、从头重播、重置和释放同步清理 Media3 位置', () async {
      final state = player.playback;
      expect(state.playerPosition.inSeconds, 12);
      expect(state.currentPosition, state.playerPosition);
      await emit('position', 43000);
      await state.restartFromBeginning();
      expect(state.playerPosition, Duration.zero);
      expect(state.currentPosition, Duration.zero);
      await emit('position', 2500);
      state.resetForInit();
      expect(state.playerPosition, Duration.zero);
      await emit('position', 4500);
      await state.detachMedia3();
      expect(state.playerPosition, Duration.zero);
    });

    test('起播外推快照年龄和倍速，首次 READY 等待宽限及真实推进', () async {
      update({'playbackRate': 1.5});
      timeline.observePlayback(link.current().playback);
      clock.elapsedMilliseconds = 2000;
      final params = await link.resolve(
        bangumiId: 1,
        startPosition: timeline.media3StartPosition,
      );
      expect(params.startPositionMs, 15000);
      await player.setPlaybackSpeed(1.5);
      calls.clear();
      clock.elapsedMilliseconds += 1929;
      await emit('ready', 15000);
      await emit('firstFrame', 15000);
      clock.elapsedMilliseconds += 2499;
      expect(timeline.startupDue(const Duration(seconds: 16)), isFalse);
      clock.elapsedMilliseconds++;
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      await emit('position', 16000);
      expect(timeline.startupDue(native.position), isTrue);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed']);
      expect(native.speed, greaterThan(1.5));
      expect(player.playback.playerSpeed, 1.5);
      clock.elapsedMilliseconds += 6000;
      await emit('position', 30644);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'setSpeed']);
      expect(native.speed, 1.5);
    });

    test('首次 READY 宽限不拦主动拖动、房主跳转及暂停', () async {
      timeline.media3StartPosition(link.current());
      clock.elapsedMilliseconds += 2000;
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      expect(calls, isEmpty);
      await player.seek(const Duration(seconds: 7), enableSync: false);
      update({'revision': 1, 'currentTime': 24});
      timeline.observePlayback(link.current().playback);
      await timeline.syncMedia3Player(player);
      update({'revision': 2, 'currentTime': 24, 'isPlaying': false});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 7000', 'seek 24000', 'pause']);
    });

    test('首缓冲自然推进 4018 ms 不重开，READY 和首帧齐备后只复核一次', () async {
      update({'currentTime': 68.573});
      expect(timeline.media3StartPosition(link.current()), 68573);
      await emit('buffering', 68573);
      clock.elapsedMilliseconds = 4000;
      update({'revision': 1, 'currentTime': 72.591});
      timeline.observePlayback(link.current().playback);
      await timeline.syncMedia3Player(player);
      expect(timeline.hasNewMedia3Target(link.current()), isFalse);
      await emit('ready', 68573);
      clock.elapsedMilliseconds += 2600;
      await emit('position', 71173);
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      await emit('firstFrame', 71173);
      await timeline.syncMedia3Player(player);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed']);
      expect(native.speed, greaterThan(1));
    });

    test('旧速率按服务端时间外推，首缓冲只改倍速和暂停，明确跳转不延迟', () async {
      update({'serverTime': 1000, 'playbackRate': 2});
      timeline.media3StartPosition(link.current());
      await player.setPlaybackSpeed(2);
      calls.clear();
      await emit('buffering', 12000, seekable: false);
      clock.elapsedMilliseconds = 500;
      update({
        'revision': 1,
        'serverTime': 5000,
        'currentTime': 20,
        'playbackRate': 1,
        'isPlaying': false,
      });
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'pause']);
      await emit('buffering', 12000);
      update({
        'revision': 2,
        'serverTime': 6000,
        'currentTime': 21,
        'action': 'seek',
        'isPlaying': true,
      });
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'pause', 'seek 21000']);
    });

    test('换代清空首缓冲待处理目标，新会话不追旧时钟', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000);
      clock.elapsedMilliseconds = 4000;
      update({'revision': 1, 'currentTime': 16});
      await timeline.syncMedia3Player(player);
      timeline.invalidate();
      update({'revision': 2, 'currentTime': 0, 'isPlaying': false});
      timeline.media3StartPosition(link.current());
      await emit('ready', 0);
      await emit('firstFrame', 0);
      expect(timeline.startupDue(native.position), isFalse);
      expect(calls, ['pause']);
    });

    test('先收到近距快照再收到同版本显式跳转，立即执行且只执行一次', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000);
      update({'revision': 1, 'currentTime': 13});
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      update({'action': 'seek'});
      await timeline.syncMedia3Player(player);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 13000']);
    });

    test('首缓冲不可寻址时保留跳转，后续暂停更新目标到 41 秒', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000, seekable: false);
      update({'revision': 1, 'currentTime': 40, 'action': 'seek'});
      timeline.observePlayback(link.current().playback);
      clock.elapsedMilliseconds = 1000;
      update({
        'revision': 2,
        'currentTime': 41,
        'action': 'pause',
        'isPlaying': false,
        'playbackRate': 1.25,
      });
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'pause']);
      await emit('buffering', 12000, playWhenReady: false);
      // The room monitor uses this predicate before retrying the pending seek.
      final retryNeeded = timeline.hasNewMedia3Target(link.current());
      await timeline.syncMedia3Player(player);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'pause', 'seek 41000']);
      expect(player.playback.playerPosition.inSeconds, 41);
      expect(retryNeeded, isTrue);
    });

    test('首缓冲和就绪时拒跳均保留同版本目标，受理前后不重复派发', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000);
      update({'revision': 1, 'currentTime': 40, 'action': 'seek'});
      final dispatched = Completer<void>();
      final reply = Completer<bool>();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method != 'seek') return null;
        calls.add('seek ${call.arguments['positionMs']}');
        if (calls.length <= 2) return false;
        if (!dispatched.isCompleted) dispatched.complete();
        return reply.future;
      });
      await timeline.syncMedia3Player(player);
      expect(timeline.hasNewMedia3Target(link.current()), isTrue);
      await emit('ready', 12000);
      expect(timeline.hasNewMedia3Target(link.current()), isTrue);
      expect(player.playback.playerPosition.inSeconds, 12);
      final retry = timeline.syncMedia3Player(player);
      await dispatched.future;
      final duplicate = timeline.syncMedia3Player(player);
      reply.complete(true);
      await Future.wait([retry, duplicate]);
      expect(timeline.hasNewMedia3Target(link.current()), isFalse);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000', 'seek 40000', 'seek 40000']);
      expect(player.playback.playerPosition.inSeconds, 40);
    });

    test('大幅跳转已派发，同版本迟到的显式 seek 不重复跳转', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000);
      update({'revision': 1, 'currentTime': 40});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000']);
      await emit('ready', 40000);
      await emit('firstFrame', 40000);
      clock.elapsedMilliseconds = 6000;
      await emit('position', 46000);
      update({'action': 'seek'});
      final retryNeeded = timeline.hasNewMedia3Target(link.current());
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000']);
      expect(retryNeeded, isFalse);
    });

    test('旧位置一直缓冲也立即执行新跳转，同版本采样不重复 seek', () async {
      timeline.media3StartPosition(link.current());
      await emit('buffering', 12000, seekable: false);
      update({'revision': 1, 'currentTime': 40});
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      await emit('buffering', 12000);
      await timeline.syncMedia3Player(player);
      expect(native.prepared, isFalse);
      expect(calls, ['seek 40000']);
      await emit('ready', 40000);
      await emit('buffering', 40000);
      update({'currentTime': 48});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000']);
      update({'revision': 2, 'currentTime': 7});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000', 'seek 7000']);
      await emit('buffering', 40000);
      await timeline.syncMedia3Player(player);
      update({'revision': 3, 'currentTime': 26});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 40000', 'seek 7000', 'seek 26000']);
      await emit('ready', 26000);
      expect(calls, hasLength(3));
    });

    test('卡在 40 秒缓冲时，房主回退至 39 秒立即执行且同版本只跳一次', () async {
      update({'currentTime': 40});
      timeline.media3StartPosition(link.current());
      await emit('ready', 40000);
      await emit('firstFrame', 40000);
      await emit('buffering', 40000);
      update({'revision': 1, 'currentTime': 39, 'action': 'seek'});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 39000']);
      for (final seconds in [39, 42]) {
        await emit('buffering', 40000);
        update({'currentTime': seconds});
        await timeline.syncMedia3Player(player);
      }
      expect(calls, ['seek 39000']);
    });

    void setMembers(int count, {String key = 'users'}) {
      auth.owner = true;
      auth.room.value = Room.parse({
        ...link.current().data,
        key: List.generate(count, (i) => {'username': 'u$i'}),
      });
    }

    test('后台门禁禁止 Media3 同步恢复，回前台解除限制', () async {
      var paused = true;
      timeline = RoomTimeline(
        link,
        clock: clock,
        isBackgroundPaused: () => paused,
      );
      await emit('position', 12000, playWhenReady: false);
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      paused = false;
      await timeline.syncMedia3Player(player);
      expect(calls, ['play']);
    });

    for (final owner in [true, false]) {
      test('唯一成员不同或没有控制权时保留时间纠偏，控制权=$owner', () async {
        setMembers(1);
        auth.owner = owner;
        if (owner) auth.username = 'other';
        await emit('ready', 0);
        await emit('firstFrame', 0);
        await timeline.syncMedia3Player(player);
        expect(calls, ['seek 12750']);
      });
    }

    test('单人拖动被拒后手势结束按原快照回滚一次，不加预估偏移', () async {
      setMembers(1);
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      clock.elapsedMilliseconds = 4500;
      auth.rejectSeek = true;
      final send = player.roomCommand!;
      player.roomCommand = (action, seconds, rate) async {
        try {
          await send(action, seconds, rate);
        } on StateError {
          await timeline.syncMedia3Player(player);
          expect(timeline.needsRealignment, isTrue);
        }
      };
      player.onRoomSeekEnded = () => synced = timeline.syncMedia3Player(player);
      player.seeking.beginInteractiveSeek();
      player.seeking.updateInteractiveSeek(const Duration(seconds: 50));
      await player.seeking.finishInteractiveSeek();
      await synced;
      expect(auth.requests.single.$2['currentTime'], 50);
      expect(calls.where((c) => c.startsWith('seek')), [
        'seek 50000',
        'seek 12000',
      ]);
      expect(player.playback.playerPosition.inMilliseconds, 12000);
      expect(timeline.needsRealignment, isFalse);
      clock.elapsedMilliseconds += 20000;
      await timeline.syncMedia3Player(player);
      expect(calls.where((c) => c.startsWith('seek')), hasLength(2));
    });

    test('强制对齐在重连、不可跳转期间保留，成功后恢复单人保护', () async {
      setMembers(1);
      auth.recovering.value = true;
      timeline.forceRealign();
      await timeline.syncMedia3Player(player);
      auth.recovering.value = false;
      await emit('position', 60000, seekable: false);
      await timeline.syncMedia3Player(player);
      expect(timeline.needsRealignment, isTrue);
      await emit('ready', 60000);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 12000']);
      expect(timeline.needsRealignment, isFalse);
    });

    test('单人弱网卡顿后保留 23106 ms 和原速，暂停、播放、调速不追房间时钟', () async {
      setMembers(1);
      update({'currentTime': 23.106});
      expect(timeline.media3StartPosition(link.current()), 23106);
      await emit('ready', 23106);
      await emit('firstFrame', 23106);
      await emit('buffering', 23106);
      clock.elapsedMilliseconds = 15210;
      await emit('ready', 23106);
      clock.elapsedMilliseconds += 9000;
      await emit('position', 32106);
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      expect(native.speed, 1);
      update({'revision': 1, 'action': 'pause', 'isPlaying': false});
      await timeline.syncMedia3Player(player);
      await emit('state', 32106, playWhenReady: false);
      update({'revision': 2, 'action': 'rate', 'playbackRate': 1.5});
      await timeline.syncMedia3Player(player);
      update({'revision': 3, 'action': 'play', 'isPlaying': true});
      await timeline.syncMedia3Player(player);
      expect(calls, ['pause', 'setSpeed', 'play']);
      expect(native.speed, 1.5);
    });

    test('单人房仍响应缓冲期间的显式跳转和片尾重播', () async {
      setMembers(1, key: 'members');
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      await emit('buffering', 12000);
      update({'revision': 1, 'action': 'seek', 'currentTime': 11});
      await timeline.syncMedia3Player(player);
      await emit('ready', 11000);
      await emit('completed', 90000);
      update({'revision': 2, 'action': 'play', 'currentTime': 0});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 11000', 'seek 0', 'play']);
    });

    test('成员离开停止软纠偏，成员加入恢复同步，空名单仍按多人处理', () async {
      setMembers(2);
      await emit('ready', 8500);
      await emit('firstFrame', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));
      setMembers(1);
      await timeline.syncMedia3Player(player);
      expect(native.speed, 1);
      await emit('position', 0);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'setSpeed']);
      setMembers(2);
      await timeline.syncMedia3Player(player);
      expect(calls.last, 'seek 12750');
      timeline.invalidate();
      calls.clear();
      setMembers(0);
      await emit('position', 0);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 12750']);
    });

    for (final explicit in [false, true]) {
      test('多人卡顿期间无房间消息，恢复后保护缓冲，显式跳转=$explicit', () async {
        setMembers(2);
        await emit('ready', 12000);
        await emit('firstFrame', 12000);
        await emit('buffering', 12000);
        clock.elapsedMilliseconds = 15000;
        await emit('ready', 12000);
        expect(calls, ['setSpeed']);
        expect(native.speed, greaterThan(1));
        if (explicit) {
          update({'revision': 1, 'action': 'seek', 'currentTime': 10});
          await timeline.syncMedia3Player(player);
          expect(calls.last, 'seek 10000');
        } else {
          clock.elapsedMilliseconds += 7999;
          await emit('snapshot', 20000);
          expect(calls.where((m) => m.startsWith('seek')), isEmpty);
          clock.elapsedMilliseconds++;
          await timeline.syncMedia3Player(player);
          expect(calls.last, 'seek 35750');
        }
      });
    }

    test('重现 1080p 与 4K 的起播落后，软同步全程不跳转', () async {
      for (final lag in [2410, 5220, 3091]) {
        timeline.invalidate();
        await player.setPlaybackSpeed(1);
        calls.clear();
        update({'currentTime': 42, 'serverTime': clock.elapsedMilliseconds});
        timeline.media3StartPosition(link.current());
        clock.elapsedMilliseconds += lag;
        await emit('ready', 42000);
        await emit('firstFrame', 42000);
        expect(calls, isEmpty);
        clock.elapsedMilliseconds += 2600;
        await emit('position', 44600);
        await timeline.syncMedia3Player(player);
        expect(calls, ['setSpeed']);
        expect(native.speed, inInclusiveRange(1.08, 1.35));
        expect(player.playback.playerSpeed, 1);
        expect(auth.requests, isEmpty);
      }
    });

    test('超前时减速，原生快照不会把临时倍速写入 UI 或房间', () async {
      await emit('ready', 16000);
      await emit('firstFrame', 16000);
      await timeline.syncMedia3Player(player);
      final temporary = native.speed;
      expect(temporary, inInclusiveRange(0.85, 0.92));
      await emit('snapshot', 16000, speed: temporary);
      expect(player.playback.playerSpeed, 1);
      expect(auth.requests, isEmpty);
      await emit('position', 12450);
      await timeline.syncMedia3Player(player);
      expect(calls, ['setSpeed', 'setSpeed']);
      expect(native.speed, 1);
    });

    test('长按只改原生倍速，软同步挂起，松手恢复房间最新基准', () async {
      await emit('ready', 8500);
      await emit('firstFrame', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));

      final release = player.playback.beginSpeedHold(3)!;
      expect(player.playback.heldPlaybackSpeed, 3);
      expect(player.playback.playerSpeed, 1);
      expect(player.danmakuSpeeds, isEmpty);
      expect(native.speed, 3);
      calls.clear();
      for (var tick = 0; tick < 3; tick++) {
        clock.elapsedMilliseconds += 1000;
        await emit('position', 8500);
        await timeline.syncMedia3Player(player);
      }
      update({'revision': 1, 'action': 'rate', 'playbackRate': 1.5});
      await emit('snapshot', 8500, speed: 3);
      expect(native.speed, 3);
      expect(player.playback.playerSpeed, 1.5);
      expect(player.danmakuSpeeds, [1.5]);
      expect(calls, isEmpty);
      expect(auth.requests, isEmpty);
      await release();
      expect(player.playback.heldPlaybackSpeed, isNull);
      expect(native.speed, 1.5);
      expect(player.danmakuSpeeds, [1.5]);
      expect(calls, ['setSpeed']);
      await emit('position', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1.5));
      expect(player.playback.playerSpeed, 1.5);
    });

    test('房间暂停终止长按，迟到的松手回调不能结束新的长按', () async {
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      final oldRelease = player.playback.beginSpeedHold(3)!;
      update({'isPlaying': false});
      await timeline.syncMedia3Player(player);
      expect(native.speed, 1);
      expect(player.playback.heldPlaybackSpeed, isNull);

      update({'isPlaying': true});
      await emit('position', 12000);
      final release = player.playback.beginSpeedHold(2)!;
      await oldRelease();
      expect(native.speed, 2);
      expect(player.playback.heldPlaybackSpeed, 2);
      await release();
      expect(native.speed, 1);
    });

    test('本机播放保护期内长按松手仍恢复房间最新基准倍速', () async {
      await emit('ready', 8500);
      await emit('firstFrame', 8500);
      final release = player.playback.beginSpeedHold(3)!;
      calls.clear();
      update({
        'revision': 1,
        'action': 'rate',
        'currentTime': 30,
        'playbackRate': 1.5,
        'isPlaying': false,
      });
      await timeline.syncMedia3Player(player, protectLocalIntent: true);
      expect(native.wantsPlay, isTrue);
      expect(native.speed, 3);
      expect(player.playback.playerSpeed, 1.5);
      expect(player.danmakuSpeeds, [1.5]);
      expect(calls, isEmpty);

      await release();
      expect(native.speed, 1.5);
      expect(player.danmakuSpeeds, [1.5]);
      expect(calls, ['setSpeed']);
      expect(auth.requests, isEmpty);
    });

    test('长按不拦房主显式跳转，切集后迟到松手不能修改新播放器', () async {
      timeline.media3StartPosition(link.current());
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      final release = player.playback.beginSpeedHold(3)!;
      update({'revision': 1, 'action': 'seek', 'currentTime': 30});
      await timeline.syncMedia3Player(player);
      expect(calls, contains('seek 30000'));

      player.playback.configureMedia3(
        (await link.resolve(bangumiId: 1)).copyWith(useMedia3: true),
        onFailure: fail,
        onSync: () {},
        onPlaying: (_) {},
      );
      expect(player.playback.heldPlaybackSpeed, isNull);
      final replacement = player.playback.media3!;
      expect(replacement.speed, 1);
      final freshRelease = player.playback.beginSpeedHold(2)!;
      await release();
      expect(replacement.speed, 2);
      await freshRelease();
      expect(replacement.speed, 1);
    });

    test('等待跳转回执期间手动变速，同一版本在回执前后都不重复派发', () async {
      timeline.media3StartPosition(link.current());
      await emit('ready', 12000);
      update({'revision': 1, 'action': 'seek', 'currentTime': 40});
      final dispatched = Completer<void>();
      final reply = Completer<bool>();
      messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
        if (call.method != 'seek') return null;
        calls.add('seek ${call.arguments['positionMs']}');
        if (!dispatched.isCompleted) dispatched.complete();
        return reply.future;
      });

      final first = timeline.syncMedia3Player(player);
      await dispatched.future;
      auth.owner = true;
      final ack = auth.rateAck = Completer<void>();
      final change = player.roomCommand!('rate', null, 1.5);
      try {
        final duplicate = timeline.syncMedia3Player(player);
        reply.complete(true);
        await Future.wait([first, duplicate]);
        await timeline.syncMedia3Player(player);
        expect(calls, ['seek 40000']);
        expect(timeline.hasNewMedia3Target(link.current()), isFalse);
      } finally {
        ack.complete();
        await change;
      }
      expect(native.speed, 1.5);
    });

    test('手动调速等待 ACK 时暂停自动纠偏和写回，显式跳转仍执行一次', () async {
      await emit('ready', 8500);
      await emit('firstFrame', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));
      auth.owner = true;
      auth.rateAck = Completer<void>();
      final change = player.roomCommand!('rate', null, 1.5);
      expect(native.speed, 1);
      await emit('snapshot', 8500);
      expect(native.speed, 1);
      calls.clear();
      update({'revision': 1, 'action': 'rate', 'playbackRate': 1.25});
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      expect(player.playback.playerSpeed, 1);

      update({'revision': 2, 'action': 'seek', 'currentTime': 9});
      await timeline.syncMedia3Player(player);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 9000']);
      expect(native.speed, 1);
      expect(player.danmakuSpeeds, isEmpty);
      auth.rateAck!.complete();
      await change;
      expect(auth.requests.single.$2['playbackRate'], 1.5);
      expect(player.playback.playerSpeed, 1.5);
      expect(native.speed, 1.5);
    });

    test('本机播放保护期与调速 ACK 重叠时只放行明确的新版本跳转', () async {
      timeline.media3StartPosition(link.current());
      await emit('ready', 12000);
      await emit('firstFrame', 12000);
      auth.owner = true;
      final ack = auth.rateAck = Completer<void>();
      final change = player.roomCommand!('rate', null, 1.5);
      calls.clear();

      try {
        update({
          'revision': 1,
          'action': 'rate',
          'playbackRate': 1.25,
          'isPlaying': false,
          'currentTime': 30,
        });
        await timeline.syncMedia3Player(player, protectLocalIntent: true);
        expect(calls, isEmpty);

        update({'revision': 2, 'action': 'seek', 'currentTime': 11});
        await timeline.syncMedia3Player(player, protectLocalIntent: true);
        await timeline.syncMedia3Player(player, protectLocalIntent: true);
        expect(calls, ['seek 11000']);
        expect(native.wantsPlay, isTrue);
        expect(native.speed, 1);
        expect(player.playback.playerSpeed, 1);
        expect(player.danmakuSpeeds, isEmpty);
      } finally {
        ack.complete();
        await change;
      }
      expect(native.speed, 1.5);
    });

    test('本机暂停、房间暂停与退出均恢复基准倍速', () async {
      await emit('ready', 8500);
      await emit('firstFrame', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));
      await player.pause(enableSync: false);
      expect(calls, ['setSpeed', 'setSpeed', 'pause']);
      await emit('position', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));
      update({'isPlaying': false, 'currentTime': 8.5});
      await timeline.syncMedia3Player(player);
      expect(calls, [
        'setSpeed',
        'setSpeed',
        'pause',
        'setSpeed',
        'setSpeed',
        'pause',
      ]);
      expect(native.speed, 1);
      update({'isPlaying': true, 'currentTime': 15});
      await emit('position', 8500);
      await timeline.syncMedia3Player(player);
      expect(native.speed, greaterThan(1));
      await player.playback.detachMedia3();
      expect(calls.skip(calls.length - 2), ['setSpeed', 'dispose']);
      expect(native.speed, 1);
    });

    test('慢速硬跳后余差走软同步，显式跳转可越过冷却', () async {
      await emit('ready', 0);
      await emit('firstFrame', 0);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 12750']);
      await emit('buffering', 12750);
      clock.elapsedMilliseconds = 3000;
      await emit('ready', 12750);
      expect(native.speed, greaterThan(1));
      clock.elapsedMilliseconds += 5000;
      await emit('position', 18000);
      await timeline.syncMedia3Player(player);
      expect(calls.where((m) => m.startsWith('seek')), ['seek 12750']);
      update({'revision': 1, 'action': 'seek', 'currentTime': 7});
      await timeline.syncMedia3Player(player);
      expect(calls.where((m) => m.startsWith('seek')), [
        'seek 12750',
        'seek 7000',
      ]);
      expect(native.speed, 1);
    });

    for (final converges in [false, true]) {
      test('冷却期内是否收敛为 $converges，冷却后大偏差可以再跳', () async {
        await emit('ready', 0);
        await emit('firstFrame', 0);
        await timeline.syncMedia3Player(player);
        await emit('buffering', 12750);
        clock.elapsedMilliseconds = 3000;
        await emit('ready', 12750);
        clock.elapsedMilliseconds = 4000;
        await emit('position', converges ? 16000 : 13000);
        await timeline.syncMedia3Player(player);
        if (converges) expect(native.speed, 1);
        update({'currentTime': 36});
        await timeline.syncMedia3Player(player);
        expect(calls.where((m) => m.startsWith('seek')), ['seek 12750']);
        clock.elapsedMilliseconds = 10999;
        await timeline.syncMedia3Player(player);
        expect(calls.where((m) => m.startsWith('seek')), hasLength(1));
        clock.elapsedMilliseconds = 11000;
        await timeline.syncMedia3Player(player);
        expect(calls.where((m) => m.startsWith('seek')), hasLength(2));
        await timeline.syncMedia3Player(player);
        expect(calls.where((m) => m.startsWith('seek')), hasLength(2));
      });
    }

    test('硬跳耗时估计平滑更新，基准倍速换算后钳制到片尾', () async {
      await player.setPlaybackSpeed(1.5);
      calls.clear();
      update({'playbackRate': 1.5, 'currentTime': 20});
      await emit('ready', 0);
      await emit('firstFrame', 0);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 21125']);
      await emit('buffering', 21125);
      clock.elapsedMilliseconds = 2000;
      await emit('ready', 21125);
      clock.elapsedMilliseconds = 10000;
      update({'currentTime': 25});
      await emit('position', 25000);
      await timeline.syncMedia3Player(player);
      update({'currentTime': 48});
      await timeline.syncMedia3Player(player);
      expect(calls.where((m) => m.startsWith('seek')).last, 'seek 50250');
      await emit('buffering', 50250);
      await emit('ready', 50250);
      clock.elapsedMilliseconds += 9000;
      update({'currentTime': 53});
      await emit('position', 53000);
      await timeline.syncMedia3Player(player);
      update({'currentTime': 89.9});
      await timeline.syncMedia3Player(player);
      expect(calls.where((m) => m.startsWith('seek')).last, 'seek 89999');
    });

    test('重绑时丢失旧 READY，新快照恢复状态与同步，仍须新视图首帧', () async {
      await native.attach(2, 'contain');
      await emit('ready', 0);
      expect(native.ready, isFalse);
      await emit('snapshot', 12000, view: 2);
      expect(syncCount, 1);
      expect(native.ready && native.seekable && native.wantsPlay, isTrue);
      expect(player.playback.playing, isTrue);
      expect(player.playback.isBuffering, isFalse);
      expect(player.playback.currentPosition.inMilliseconds, 12000);
      expect(player.playback.buffer.inMilliseconds, 12500);
      expect(player.playback.duration.inMilliseconds, 90000);
      expect(
        (player.debug.playerWidth, player.debug.playerHeight),
        (1920, 1080),
      );
      await emit('firstFrame', 0);
      expect(native.firstFrame, isFalse);
      await emit('firstFrame', 12000, view: 2);
      expect(native.firstFrame, isTrue);
      expect(calls, ['attach', 'fit']);
    });

    for (final playing in [true, false]) {
      test('成员音频中断点击播放仅在本机追齐，房间播放状态 $playing', () async {
        await emit('ready', 2000, interrupted: true);
        await emit('firstFrame', 2000, interrupted: true);
        expect(native.blocked, isTrue);
        expect(calls, isEmpty);
        update({'isPlaying': playing, 'currentTime': 21});
        timeline.observePlayback(link.current().playback);
        clock.elapsedMilliseconds += 3000;
        await player.playOrPause();
        expect(native.interrupted, isFalse);
        expect(calls, [
          'clearInterruption',
          playing ? 'seek 24750' : 'seek 21000',
          if (playing) 'play',
        ]);
        await expectLater(player.play(), throwsStateError);
        await expectLater(player.pause(), throwsStateError);
        expect(auth.requests, isEmpty);
      });

      test('播完后先回退再按房间意图处理，房间播放状态 $playing', () async {
        update({'currentTime': 90});
        await emit('completed', 90000);
        await timeline.syncMedia3Player(player);
        expect(calls, isEmpty);
        expect(player.playback.completed, isTrue);
        update({
          'revision': 1,
          'isPlaying': playing,
          'currentTime': playing ? 0 : 30,
        });
        await timeline.syncMedia3Player(player);
        expect(calls, playing ? ['seek 0', 'play'] : ['seek 30000', 'pause']);
        expect(player.playback.completed, isFalse);
        expect(auth.requests, isEmpty);
      });
    }
    test('播完后成员列表更新不会重播，房主点击播放等房间确认后从零开始', () async {
      await emit('ready', 12000);
      await emit('completed', 90000);
      auth.room.value = link.current().apply('users-list', [], envelope: false);
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      auth.owner = true;
      await player.playOrPause();
      expect(auth.requests.single.$2['currentTime'], 0);
      expect(calls, isEmpty);
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 0', 'play']);
    });

    test('片尾忽略重复反序列化的旧快照，新版本仍可重播', () async {
      update({'revision': 4, 'serverTime': 1000});
      final original = link.current().playback;
      timeline.observePlayback(original);
      await emit('ready', 12000);
      await emit('completed', 90000);
      update({});
      expect(link.current().playback, isNot(same(original)));
      timeline.observePlayback(link.current().playback);
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      expect(player.playback.completed, isTrue);
      update({'revision': 5, 'currentTime': 0});
      await timeline.syncMedia3Player(player);
      expect(calls, ['seek 0', 'play']);
    });

    test('最后五秒入房播完不触发本机重播，无时间戳的重复快照也不重播', () async {
      update({'currentTime': 86, 'duration': 90});
      timeline.observePlayback(link.current().playback);
      clock.elapsedMilliseconds = 5000;
      final params = await link.resolve(
        bangumiId: 1,
        startPosition: timeline.media3StartPosition,
      );
      expect(params.startPositionMs, 89999);
      expect(params.offset, 89);
      player.playback.startOffset = 86;
      await emit('ready', 86000);
      await emit('completed', 90000);
      expect(player.playback.resumedNearEnd, isTrue);
      expect(PlayerItem.shouldHandleLocalCompletion(player), isFalse);
      update({});
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      expect(auth.requests, isEmpty);
      player.roomCommand = null;
      expect(PlayerItem.shouldHandleLocalCompletion(player), isTrue);
    });

    test('已结束时忽略缺失时间、越界、直播和不可跳转的目标', () async {
      await emit('completed', 90000);
      for (final value in [null, -1, 91]) {
        update({'currentTime': value});
        await timeline.syncMedia3Player(player);
      }
      update({'isLive': false, 'currentTime': 0});
      await emit('completed', 90000, seekable: false);
      await timeline.syncMedia3Player(player);
      await emit('completed', 90000);
      update({'isLive': true});
      await timeline.syncMedia3Player(player);
      expect(calls, isEmpty);
      expect(player.playback.completed, isTrue);
    });
  });
  test('Media3 软同步阈值按基准倍速换算，暂停采用 150 ms 阈值', () async {
    final seeks = <Duration>[];
    final rates = <double>[];
    var effective = 1.5;
    update({'playbackRate': 1.5});
    Future<void> apply(int ms, {bool buffering = false}) =>
        timeline.applyMedia3(
          position: Duration(milliseconds: ms),
          wantsPlay: true,
          buffering: buffering,
          elapsedMs: 0,
          seekable: true,
          currentRate: effective,
          currentBaseRate: 1.5,
          seek: (target) async {
            seeks.add(target);
            return true;
          },
          rate: (base, rate) async {
            expect(base, 1.5);
            rates.add(effective = rate);
          },
          play: () async {},
          pause: () async {},
        );
    await apply(10200);
    await apply(0, buffering: true);
    expect(rates, isEmpty);
    // >8 media seconds is still a moderate drift at the 1.5x room speed.
    await apply(2500);
    await apply(10900);
    expect(rates, hasLength(2));
    expect(rates.last, greaterThan(1.5));
    await apply(11325);
    expect(rates.last, 1.5);
    expect(seeks, isEmpty);
    update({'isPlaying': false});
    await apply(11850);
    await apply(11849);
    expect(seeks, [const Duration(seconds: 12)]);
  });
  test('Media3 切集后旧 seek 完成不得恢复播放', () async {
    update({'playbackRate': 2.0, 'currentTime': 24});
    final done = Completer<bool>();
    final pending = timeline.applyMedia3(
      position: Duration.zero,
      wantsPlay: false,
      buffering: false,
      seekable: true,
      currentRate: 2,
      currentBaseRate: 2,
      seek: (_) => done.future,
      rate: (_, _) async => fail('旧倍速'),
      play: () async => fail('旧播放'),
      pause: () async => fail('旧暂停'),
    );
    timeline.invalidate();
    done.complete(true);
    await pending;
  });
  test('Media3 缓冲结束按房间倍速推进时钟，暂停不外推', () async {
    final seeks = <Duration>[];
    update({'playbackRate': 1.5});
    Future<void> apply() => timeline.applyMedia3(
      position: Duration.zero,
      wantsPlay: true,
      buffering: false,
      seekable: true,
      elapsedMs: 3000,
      currentRate: 1.5,
      currentBaseRate: 1.5,
      seek: (target) async {
        seeks.add(target);
        return true;
      },
      rate: (_, _) async {},
      play: () async {},
      pause: () async {},
    );
    await apply();
    update({'isPlaying': false});
    await apply();
    expect(seeks, [
      const Duration(milliseconds: 17625),
      const Duration(seconds: 12),
    ]);
  });
  test('缓冲时忽略跳转，恢复时对齐最新时钟', () async {
    media.state = media.state.copyWith(buffering: true);
    await sync();
    expect(media.seeks, isEmpty);
    update({'currentTime': 24});
    media.state = media.state.copyWith(buffering: false);
    await sync();
    expect(media.seeks, [const Duration(seconds: 24)]);
  });
  for (final count in [1, 2]) {
    test('网盘解析采用最新房间时间，人数 $count', () async {
      auth.mode = 'provider-direct';
      auth.resolving = Completer();
      final r = auth.room.value!;
      auth.room.value = Room.parse({
        ...r.data,
        'users': List.generate(count, (i) => {'username': 'u$i'}),
      });
      final result = link.resolve(bangumiId: 0);
      update({'currentTime': 24});
      auth.resolving!.complete();
      final p = await result;
      expect(p.offset, 24);
      expect(p.httpHeaders, isEmpty);
      expect(p.episode, 1);
    });
  }
  test('解析版本回退时提供实际文件 ID，而不是房间选择 ID', () async {
    auth.resolvedResourceId = 'episode';
    Object? resolved;
    await link.resolve(bangumiId: 0, onResolvedFile: (id) => resolved = id);
    expect(resolved, 'episode');
    expect(link.snapshot.playback['fileId'], 'film');
    auth.resolvedResourceId = null;
    await link.resolve(bangumiId: 0, onResolvedFile: (id) => resolved = id);
    expect(resolved, 'film');
  });

  testWidgets('直链校验失败后仅重试一次，采用最新房间进度', (t) async {
    auth.mode = 'provider-direct';
    auth.failures.add('OPENLIST_DIRECT_UNVERIFIED');
    final result = link.resolve(bangumiId: 0);
    await t.pump();
    expect(auth.resolveCount, 1);
    update({'currentTime': 29});
    await t.pump(const Duration(seconds: 1));
    final params = await result;
    expect(auth.resolveCount, 2);
    expect(params.offset, 29);
    expect(params.httpHeaders, isEmpty);
  });
  testWidgets('连续拒绝直链时保留错误，手动重试可以重新解析', (t) async {
    auth.failures.addAll([
      'OPENLIST_DIRECT_UNAVAILABLE',
      'OPENLIST_DIRECT_UNVERIFIED',
    ]);
    final failed = expectLater(
      link.resolve(bangumiId: 0),
      throwsA(
        isA<SourceFailure>().having(
          (e) => e.code,
          'code',
          'OPENLIST_DIRECT_UNVERIFIED',
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await failed;
    expect(auth.resolveCount, 2);
    await link.resolve(bangumiId: 0);
    expect(auth.resolveCount, 3);
  });
  testWidgets('延迟重试期间切集，旧请求失效', (t) async {
    auth.failures.add('OPENLIST_DIRECT_UNVERIFIED');
    final failed = expectLater(link.resolve(bangumiId: 0), throwsStateError);
    await t.pump();
    update({'selectionVersion': 2, 'fileId': 'episode'});
    await t.pump(const Duration(seconds: 1));
    await failed;
    expect(auth.resolveCount, 1);
  });
  testWidgets('等待重试时关闭播放页，即使房间仍在线也不再请求', (t) async {
    auth.failures.add('OPENLIST_DIRECT_UNAVAILABLE');
    final failed = expectLater(link.resolve(bangumiId: 0), throwsStateError);
    await t.pump();
    link.dispose();
    await t.pump(const Duration(seconds: 1));
    await failed;
    expect(auth.resolveCount, 1);
  });
  test('权限或选集错误不自动重试', () async {
    auth.failures.addAll(['FORBIDDEN', 'STALE_SELECTION']);
    for (var i = 1; i <= 2; i++) {
      await expectLater(
        link.resolve(bangumiId: 0),
        throwsA(isA<SourceFailure>()),
      );
      expect(auth.resolveCount, i);
    }
  });
  test('解析期间切房时不复用旧源', () async {
    auth.resolving = Completer();
    final result = link.resolve(bangumiId: 0);
    auth.room.value = Room.parse({'id': 'another'});
    auth.resolving!.complete();
    await expectLater(result, throwsStateError);
  });
  test('选集权限、换片请求和旧代次失效', () async {
    auth.owner = false;
    await expectLater(
      link.select(2, 0, (r, f) async => fail('不应换片')),
      throwsStateError,
    );
    auth.owner = true;
    await link.select(2, 0, (r, f) => playFile(r, f, service: auth));
    expect(auth.room.value!.playback['fileId'], 'episode');
    expect(auth.requests.first.$1, 'select-file');
    expect(link.current, throwsStateError);
  });
  test('拖动期间关闭页面不执行后续倍速及播放', () async {
    media.pending = Completer();
    update({'playbackRate': 2});
    final result = sync();
    timeline.invalidate();
    media.pending!.complete();
    await result;
    expect(media.state.playing, false);
    expect(media.state.rate, 1);
  });
  test('重连期间不操作内核，恢复后追齐', () async {
    auth.recovering.value = true;
    await sync();
    expect(media.seeks, isEmpty);
    auth.recovering.value = false;
    await sync();
    expect(media.state.playing, true);
    expect(media.state.position.inSeconds, 12);
  });
  test('房间暂停和微小偏差容限', () async {
    await sync();
    update({'currentTime': 12.8});
    await sync();
    expect(media.seeks.length, 1);
    update({'isPlaying': false});
    await sync();
    expect(media.seeks.last.inMilliseconds, 12800);
    expect(media.state.playing, false);
  });
  test('切集后已过期的同步不会恢复播放', () async {
    media.pending = Completer();
    final first = sync();
    update({'fileId': 'episode', 'selectionVersion': 2});
    media.pending!.complete();
    await first;
    expect(media.state.playing, false);
    await expectLater(sync(), throwsStateError);
  });
  test('直播跟随房主，不跳转或修改倍速', () async {
    auth.owner = false;
    update({'isLive': true, 'playbackRate': 2});
    await sync();
    expect(media.state.rate, 1);
    expect(media.seeks, isEmpty);
    expect(media.state.playing, true);
    update({'isPlaying': false});
    await sync();
    expect(media.state.playing, false);
  });
  test('停滞仅重试一次，真正推进后恢复重试额度', () {
    final guard = RoomProgress();
    final state = media.state.copyWith(buffering: true);
    for (int i = 1; i <= 80; i++) {
      expect(guard.sample(state, playing: true), i == 24);
    }
    expect(
      guard.sample(
        state.copyWith(position: const Duration(seconds: 1)),
        playing: true,
      ),
      false,
    );
    expect(guard.retried, false);
  });
  test('读取重试有上限，重开后再停滞触发终态，seek 不恢复额度', () {
    final guard = RoomProgress();
    bool sample({bool retrying = false, int seek = 0}) => guard.sampleMedia3(
      position: Duration(seconds: seek * 30),
      buffer: Duration.zero,
      completed: false,
      playing: true,
      retryingLoad: retrying,
      seekSerial: seek,
    );
    for (var i = 1; i <= 90; i++) {
      expect(sample(retrying: true), i == 90);
    }
    guard.resetSamples();
    sample();
    for (var i = 1; i <= 24; i++) {
      expect(sample(seek: 1), isFalse);
      expect(guard.exhausted, i == 24);
    }
    expect(guard.retried, isTrue);
  });

  test('持续增加的缓冲最多等待九十秒，暂停时不重试', () {
    final guard = RoomProgress();
    for (int i = 1; i <= 90; i++) {
      expect(
        guard.sample(
          media.state.copyWith(
            buffering: true,
            buffer: Duration(milliseconds: i * 100),
          ),
          playing: true,
        ),
        i == 90,
      );
    }
    final paused = RoomProgress();
    for (int i = 0; i < 100; i++) {
      expect(paused.sample(media.state, playing: false), false);
    }
  });

  test('Media3 片源 Origin 随播放参数保留且不会丢失同源鉴权头', () {
    const params = PlaybackInitParams(
      videoUrl: 'https://xingchen.example/episode.mp4',
      offset: 3,
      isLocalPlayback: false,
      bangumiId: 1,
      pluginName: '星辰',
      episode: 1,
      danmakuEpisodeNumber: 1,
      httpHeaders: {'Authorization': 'Bearer redacted'},
      adBlockerEnabled: false,
      episodeTitle: '第一集',
      referer: '',
      currentRoad: 0,
      pageUrl: 'https://xingchen.example/room/1',
      useMedia3: true,
    );
    final copied = params.copyWith(useMedia3: true);
    expect(copied.pageUrl, 'https://xingchen.example/room/1');
    expect(copied.httpHeaders['Authorization'], 'Bearer redacted');
  });
}
