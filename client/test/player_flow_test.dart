import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/room_timeline.dart';
import 'package:xingchen/kazumi/pages/player/player_gesture_detector.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/video/video_page_layout.dart';
import 'package:media_kit/media_kit.dart' show Player, PlayerState;

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:canvas_danmaku/canvas_danmaku.dart' as canvas;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/playback.dart';

class _RoomService extends Fake implements AuthService {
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
  String? mode;
  final failures = <String>[];
  var resolveCount = 0;
  Completer<void>? resolving;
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
    return {'mode': mode, 'url': 'https://fixture.invalid/video.mp4'};
  }

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    requests.add((event, fields));
    final p = r.playback;
    if (event == 'select-file') {
      room.value = r.apply('playback-state', {
        'fileId': fields['fileId'],
        'selectionVersion': r.selection + 1,
        'revision': p['revision'] + 1,
        'currentTime': 0,
        'duration': 90,
        'isPlaying': false,
      }, envelope: false);
    } else if (event == 'playback-command') {
      room.value = r.apply('playback-command', {
        ...p,
        ...fields,
        'revision': p['revision'] + 1,
        'isPlaying':
            fields['action'] == 'play' ||
            fields['action'] != 'pause' && p['isPlaying'] == true,
      }, envelope: false);
    } else if (event == 'selection-vote-cast') {
      room.value = r.apply('selection-vote', {
        'type': 'vote-decided',
      }, envelope: false);
    }
    return {'success': true};
  }
}

class _Media extends Fake implements Player {
  @override
  PlayerState state = const PlayerState();
  final seeks = <Duration>[];
  Completer<void>? pending;
  @override
  Future<void> seek(Duration pos) async {
    seeks.add(pos);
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
    state = state.copyWith(playing: true);
  }
}

void main() {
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
    auth.owner = false;
    expect(() => link.current(control: true), throwsStateError);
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

  test('WebView 页面 Origin 随播放参数保留且不会丢失同源鉴权头', () {
    const params = PlaybackInitParams(
      videoUrl: 'https://media.invalid/episode.mp4',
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
      useWebView: true,
    );
    final copied = params.copyWith(useWebView: true);
    expect(copied.pageUrl, 'https://xingchen.example/room/1');
    expect(copied.httpHeaders['Authorization'], 'Bearer redacted');
  });
}
