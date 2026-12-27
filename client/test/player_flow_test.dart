import 'package:video_player/video_player.dart' show VideoPlayerController;
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/pages/player/player_progress_bar.dart';
import 'package:xingchen/kazumi/pages/player/player_transport_bar.dart';
import 'package:xingchen/kazumi/pages/video/video_page_layout.dart';

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart' as canvas;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/settings_page.dart';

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
  }) async {
    if (rejectDanmaku) throw StateError('未连接');
    sent.add((text, destination));
  }

  bool owner = true;
  String? mode;
  Completer<void>? resolving;
  final requests = <(String, Map<String, dynamic>)>[];
  @override
  bool canControl(Room r) => owner;
  @override
  Uri get adminPage => Uri.https('fixture.invalid');
  @override
  Future<Map<String, dynamic>> streamFor(Room r) async {
    await resolving?.future;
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

class _Video extends VideoPlayerPlatform {
  final outputs = <VideoViewType>[];
  int created = 0, released = 0;
  bool playing = false;
  Duration duration = const Duration(seconds: 90);
  int seeks = 0;
  Duration position = Duration.zero;
  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(VideoCreationOptions options) async {
    position = Duration.zero;
    outputs.add(options.viewType);
    return ++created;
  }

  final events = <int, StreamController<VideoEvent>>{};
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    final controller = events[playerId] = StreamController<VideoEvent>();
    controller.add(
      VideoEvent(
        eventType: VideoEventType.initialized,
        size: const Size(640, 360),
        duration: duration,
      ),
    );
    return controller.stream;
  }

  @override
  Future<void> dispose(int playerId) async {
    await events.remove(playerId)?.close();
    released++;
  }

  @override
  Future<void> play(int playerId) async {
    playing = true;
  }

  @override
  Future<void> pause(int playerId) async {
    playing = false;
  }

  @override
  Future<void> seekTo(int playerId, Duration value) async {
    seeks++;
    position = value;
  }

  @override
  Future<Duration> getPosition(int playerId) async => position;
  double level = 1;
  @override
  Future<void> setVolume(int playerId, double volume) async {
    level = volume;
  }

  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<void> setPreventsDisplaySleepDuringVideoPlayback(
    int playerId,
    bool prevents,
  ) async {}
  @override
  Widget buildView(int playerId) =>
      ColoredBox(key: ValueKey('frame-$playerId'), color: Colors.green);
}

void main() {
  testWidgets('Kazumi 全屏输入、目标选择、失败保留草稿和设置', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() {
      VideoPlayerPlatform.instance = old;
    });
    final files = auth.room.value!.files;
    SharedPreferences.setMockInitialValues({
      for (final file in files) positionKey('scope', file): 12.0,
    });
    await playFile(auth.room.value!, files.first, service: auth);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(680, 360);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();

    final field = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.hintText == '发个友善的弹幕见证当下',
    );
    expect(find.text('发个友善的弹幕见证当下'), findsOneWidget);
    await t.tap(find.byTooltip('关闭弹幕'));
    await t.pump();
    expect(find.text('发个友善的弹幕见证当下'), findsNothing);
    await t.tap(find.byTooltip('打开弹幕'));
    await t.pump();
    Future<void> submit(String message) async {
      await t.enterText(field, message);
      await t.pump();
      await t.tap(find.text('发送').hitTestable().first);
      await t.pumpAndSettle();
    }

    await submit('   ');
    expect(find.text('弹幕内容为空'), findsOneWidget);
    ScaffoldMessenger.of(t.element(field)).removeCurrentSnackBar();
    await t.pump();
    await submit('你好');
    expect(find.text('发送到'), findsOneWidget);
    await t.tap(find.text('一起看聊天室'));
    await t.pumpAndSettle();
    expect(auth.sent, [('你好', 'chat')]);
    await submit('测试');
    await t.tap(find.text('视频弹幕'));
    await t.pumpAndSettle();
    expect(auth.sent.last, ('测试', 'video'));
    await t.tap(find.byTooltip('弹幕设置'));
    await t.pumpAndSettle();
    expect(find.text('字体大小'), findsOneWidget);
    await t.tap(find.text('播放'));
    await t.pumpAndSettle();
    expect(find.text('停留时间'), findsOneWidget);
    t.widget<Slider>(find.byType(Slider).hitTestable().first).onChanged!(9);
    await t.pumpAndSettle();
    expect(auth.danmakuOption.value.duration, 9);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getDouble('danmakuDuration'), 9);
    Navigator.of(t.element(find.text('停留时间'))).pop();
    await t.pumpAndSettle();
    await submit('失败保留');
    auth.rejectDanmaku = true;
    await t.tap(find.text('一起看聊天室'));
    await t.pumpAndSettle();
    expect(find.text('未连接，请稍后重试'), findsOneWidget);
    expect(t.widget<TextField>(field).controller!.text, '失败保留');
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 4));
  });

  testWidgets('Kazumi 双击、横滑、音量、窗口亮度恢复和成员权限', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() {
      VideoPlayerPlatform.instance = old;
    });
    final files = auth.room.value!.files;
    SharedPreferences.setMockInitialValues({
      for (final file in files) positionKey('scope', file): 12.0,
    });
    await playFile(auth.room.value!, files.first, service: auth);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, true);
    const channel = MethodChannel('xingchen/room');
    final calls = <dynamic>[];
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'playerBrightness') {
        calls.add(call.arguments);
        return .4;
      }
      return false;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final surface = find.byKey(const Key('player-surface'));
    final center = t.getCenter(surface);
    await t.tapAt(center);
    await t.pump(const Duration(milliseconds: 80));
    await t.tapAt(center);
    await t.pumpAndSettle();
    expect(video.playing, false);
    await t.dragFrom(center, const Offset(100, 0));
    await t.pumpAndSettle();
    expect(video.position.inSeconds, greaterThan(12));
    await t.dragFrom(center + const Offset(80, 0), const Offset(0, 40));
    await t.pumpAndSettle();
    expect(video.level, lessThan(1));
    await t.dragFrom(center - const Offset(80, 0), const Offset(0, 40));
    await t.pumpAndSettle();
    expect(calls.last, lessThan(0));
    auth.owner = false;
    t.view.physicalSize = const Size(568, 320);
    await t.pumpAndSettle();
    final before = auth.requests.length;
    await t.drag(surface, const Offset(100, 0));
    await t.pumpAndSettle();
    expect(auth.requests.length, before);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    expect(calls.last, isNull);
  });
  testWidgets('模拟播放平台：续播、暂停、拖动、旋转、切集、关闭续播、释放', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() {
      VideoPlayerPlatform.instance = old;
    });
    final files = auth.room.value!.files;
    SharedPreferences.setMockInitialValues({
      for (final file in files) positionKey('scope', file): 12.0,
    });
    await playFile(auth.room.value!, files.first, service: auth);
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, true);
    expect(video.position.inSeconds, 12);
    final frame = find.byKey(const ValueKey('frame-1'));
    final originalFrame = t.element(frame);
    final surface = find.byKey(const Key('player-surface'));
    expect(t.getSize(surface), const Size(320, 180));
    expect(find.text('选集'), findsOneWidget);
    await t.tap(find.byTooltip('切换为列表视图'));
    await t.pumpAndSettle();
    expect(find.text('第二集'), findsOneWidget);
    await t.tap(find.byTooltip('切换为网格视图'));
    await t.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.pause), findsNothing);
    await t.tap(surface);
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.pause));
    await t.pumpAndSettle();
    expect(video.playing, false);
    await t.pump(const Duration(seconds: 15));
    expect(video.created, 1);
    expect(find.byType(VideoPageLayout), findsOneWidget);
    expect(find.byType(PlayerTransportBar), findsOneWidget);
    await t.tap(find.byType(PlayerProgressBar));
    await t.pumpAndSettle();
    expect(video.position.inSeconds, greaterThan(35));
    t.view.physicalSize = const Size(568, 320);
    await t.pumpAndSettle();
    expect(t.getSize(surface), const Size(568, 320));
    expect(video.created, 1);
    expect(t.element(frame), same(originalFrame));
    expect(video.released, 0);
    expect(find.text('选集'), findsNothing);
    await t.tap(find.byTooltip('选集面板'));
    await t.pumpAndSettle();
    expect(find.text('选集'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('选集'), findsNothing);
    await PlaybackPreferences('account').save(false);
    await t.tap(find.byTooltip('下一集'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.position.inSeconds, 0);
    expect(video.created, 2);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await t.pump();
    expect(video.released, 2);
  });
  testWidgets('缓冲和起播时忽略时钟跳转，本机进度推进后恢复同步', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, isTrue);
    Future<void> tick(int time) async {
      final r = auth.room.value!;
      auth.room.value = r.apply('playback-sync', {
        ...r.playback,
        'currentTime': time,
        'serverTime': time * 1000,
      }, envelope: false);
      await t.pumpAndSettle();
    }

    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    await tick(3);
    await tick(6);
    expect(video.seeks, 0);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
    await t.pumpAndSettle();
    await tick(8);
    expect(video.seeks, 0);
    video.position = const Duration(seconds: 1);
    await t.pump(const Duration(milliseconds: 300));
    await tick(9);
    expect(video.position.inSeconds, 9);
    await tick(12);
    expect(video.seeks, 1);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    await command(auth, auth.room.value!, 'seek', seconds: 24);
    await t.pumpAndSettle();
    expect(video.position.inSeconds, 24);
    await command(auth, auth.room.value!, 'pause');
    await t.pumpAndSettle();
    expect(video.playing, isFalse);
    await t.pump(const Duration(seconds: 40));
    expect(find.text('正在缓冲'), findsNothing);
    expect(video.created, 1);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  for (final count in [1, 2]) {
    testWidgets('Android 网盘原生输出，加载期间房间前进12秒，人数 $count', (t) async {
      final old = VideoPlayerPlatform.instance,
          video = _Video(),
          auth = _RoomService()
            ..mode = 'provider-direct'
            ..resolving = Completer<void>();
      VideoPlayerPlatform.instance = video;
      addTearDown(() => VideoPlayerPlatform.instance = old);
      SharedPreferences.setMockInitialValues({});
      auth.room.value = Room.parse({
        ...auth.room.value!.data,
        'users': List.generate(count, (i) => {'username': 'u$i'}),
      });
      await playFile(
        auth.room.value!,
        auth.room.value!.files.first,
        service: auth,
      );
      if (count == 1) expect(auth.room.value!.playback['playbackRate'], 1.0);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder(
              valueListenable: auth.room,
              builder: (_, r, _) =>
                  RoomVideo(room: r!, back: () {}, service: auth),
            ),
          ),
        ),
      );
      final r = auth.room.value!;
      auth.room.value = r.apply('playback-sync', {
        ...r.playback,
        'currentTime': 12,
        'serverTime': 12000,
      }, envelope: false);
      await t.pump();
      auth.resolving!.complete();
      await t.pumpAndSettle();
      expect(video.outputs, [VideoViewType.platformView]);
      expect(video.position.inSeconds, count == 1 ? 0 : 12);
      expect(video.playing, isTrue);
      expect(
        auth.requests.where((e) => e.$2['action'] == 'seek').length,
        count == 1 ? 1 : 0,
      );
      await command(auth, auth.room.value!, 'seek', seconds: 24);
      await t.pumpAndSettle();
      expect(video.position.inSeconds, 24);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    });
  }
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
  testWidgets('网盘内核不可用自动切换系统播放器且不循环', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService()..mode = 'provider-direct';
    var attempts = 0;
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(
            driveFactory: (uri) {
              attempts++;
              throw StateError('unavailable');
            },
            room: auth.room.value!,
            back: () {},
            service: auth,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, isTrue);
    expect(video.outputs, [VideoViewType.platformView]);
    await t.tap(find.byTooltip('切回网盘播放器'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(attempts, 1);
    expect(video.created, 2);
    expect(find.byTooltip('切回网盘播放器'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('网盘慢缓冲保留内核，切换后回到片头只纠正一次并保护续播', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video()..duration = const Duration(hours: 2),
        auth = _RoomService()..mode = 'provider-direct';
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    const target = Duration(minutes: 27, seconds: 31);
    final key = positionKey('scope', auth.room.value!.files.first);
    SharedPreferences.setMockInitialValues({key: 1651.0});
    auth.room.value = Room.parse({
      ...auth.room.value!.data,
      'users': [
        {'username': 'u'},
      ],
      'playback': {
        'fileId': 'film',
        'isPlaying': true,
        'currentTime': 1651,
        'revision': 1,
        'duration': 7200,
      },
    });
    VideoLog.instance.clear();
    await t.pumpWidget(
      MaterialApp(
        home: RoomVideo(
          room: auth.room.value!,
          back: () {},
          service: auth,
          driveFactory: (uri) => VideoPlayerController.networkUrl(uri),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.position, target);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    for (final ms in [200, 400, 600]) {
      video.events[1]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [
            DurationRange(target, target + Duration(milliseconds: ms)),
          ],
        ),
      );
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 24));
      expect(video.created, 1);
    }
    await t.pump(const Duration(seconds: 19));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.created, 2);
    expect(video.position, target);
    expect(
      VideoLog.instance.entries.any((e) => e.message.contains('进度开始推进')),
      false,
    );
    final seeks = video.seeks;
    for (final seconds in [1, 2]) {
      video.position = Duration(seconds: seconds);
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(seconds: 3));
      if (seconds == 1) expect(video.position, target);
      expect(video.seeks, seeks + 1);
    }
    await t.pump(const Duration(seconds: 11));
    expect((await SharedPreferences.getInstance()).getDouble(key), 1651.0);
    await t.pump(const Duration(seconds: 9));
    await t.pumpAndSettle();
    expect(find.text('播放无响应，点击重试'), findsOneWidget);
    await t.tap(find.text('播放无响应，点击重试'));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.position, target);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('持续有缓存但没有播放进度也必须恢复', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(room: auth.room.value!, back: () {}, service: auth),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, isTrue);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    for (final seconds in [2, 4]) {
      video.events[1]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, Duration(seconds: seconds))],
        ),
      );
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 12));
      expect(find.text('正在缓冲'), findsOneWidget);
    }
    expect(video.created, 1);
    video.events[1]!.add(
      VideoEvent(
        eventType: VideoEventType.bufferingUpdate,
        buffered: [DurationRange(Duration.zero, const Duration(seconds: 8))],
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 13));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.created, 2);
    video.events[2]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 13));
    await t.pumpAndSettle();
    expect(find.text('缓冲超时，点击重试'), findsOneWidget);
    expect(video.created, 2);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('缓冲增加时保留播放器，读取失败提示不包含地址', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(room: auth.room.value!, back: () {}, service: auth),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, isTrue);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    for (final seconds in [2, 4]) {
      video.events[1]!.add(
        VideoEvent(
          eventType: VideoEventType.bufferingUpdate,
          buffered: [DurationRange(Duration.zero, Duration(seconds: seconds))],
        ),
      );
      await t.pumpAndSettle();
      await t.pump(const Duration(seconds: 12));
      expect(find.text('正在缓冲'), findsOneWidget);
    }
    expect(video.created, 1);
    video.events[1]!.addError(
      PlatformException(
        code: 'VideoError',
        message: 'Source error https://fixture.invalid/private',
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('视频数据读取失败，点击重试'), findsOneWidget);
    expect(find.textContaining('fixture.invalid'), findsNothing);
    final report = VideoLog.instance.entries
        .map((entry) => entry.message)
        .join(' ');
    expect(report, contains('初始化系统播放器'));
    expect(report, contains('开始缓冲'));
    expect(report, contains('视频数据读取失败'));
    expect(report, isNot(contains('fixture.invalid')));
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('房间播放中但本机无进度，限次重连并提供手动重试', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(room: auth.room.value!, back: () {}, service: auth),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(video.playing, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(seconds: 15));
    expect(video.created, 1);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 13));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.created, 2);
    await t.pump(const Duration(seconds: 13));
    await t.pumpAndSettle();
    expect(find.text('播放无响应，点击重试'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
    expect(video.created, 2);
    await t.tap(find.text('播放无响应，点击重试'));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.created, 3);
    expect(video.seeks, 0);
    for (var i = 1; i <= 3; i++) {
      video.position = Duration(seconds: i * 6);
      await t.pump(const Duration(seconds: 6));
    }
    expect(video.created, 3);
    expect(video.playing, isTrue);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('黑屏时切换显示保留本机进度，缓冲结束清除提示', (t) async {
    final old = VideoPlayerPlatform.instance,
        video = _Video(),
        auth = _RoomService();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    await playFile(
      auth.room.value!,
      auth.room.value!.files.first,
      service: auth,
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomVideo(room: auth.room.value!, back: () {}, service: auth),
        ),
      ),
    );
    await t.pumpAndSettle();
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    expect(find.text('正在缓冲'), findsOneWidget);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingEnd));
    video.position = const Duration(seconds: 18);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('正在缓冲'), findsNothing);
    video.position = Duration.zero;
    await t.tap(find.byTooltip('黑屏？切换兼容显示'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.outputs, [
      VideoViewType.textureView,
      VideoViewType.platformView,
    ]);
    expect(video.position.inSeconds, 18);
    expect(video.playing, isTrue);
    expect(video.released, 1);
    await t.tap(find.byTooltip('切回默认画面'));
    await t.pumpAndSettle();
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.outputs.last, VideoViewType.textureView);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
  testWidgets('直播无进度条，成员只能跟随但可以投票', (t) async {
    final old = VideoPlayerPlatform.instance;
    final auth = _RoomService()..owner = false;
    final video = _Video()..duration = Duration.zero;
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = old);
    SharedPreferences.setMockInitialValues({});
    auth.room.value = Room.parse({
      'id': 'A',
      'playback': {'fileId': 'live', 'isLive': true, 'playing': true},
      'files': [
        {'id': 'live', 'title': '频道一', 'isLive': true},
        {'id': 'other', 'title': '频道二', 'isLive': true},
        {'id': 'film', 'title': '点播影片'},
      ],
    });
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 568);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: auth.room,
            builder: (_, r, _) =>
                RoomVideo(room: r!, back: () {}, service: auth),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('频道'), findsOneWidget);
    expect(find.textContaining('跟随播放'), findsOneWidget);
    expect(find.byType(PlayerProgressBar), findsNothing);
    expect(find.byTooltip('播放速度'), findsNothing);
    expect(
      t
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.pause))
          .onPressed,
      isNull,
    );
    await t.tap(find.text('频道二'));
    expect(auth.requests, isEmpty);
    t.view.physicalSize = const Size(568, 320);
    await t.pumpAndSettle();
    auth.room.value = auth.room.value!.apply('selection-vote', {
      'voteId': 'v1',
    }, envelope: false);
    await t.pumpAndSettle();
    await t.tap(find.text('同意'));
    await t.pumpAndSettle();
    expect(auth.requests.single.$1, 'selection-vote-cast');
    expect(auth.requests.single.$2, {'voteId': 'v1', 'choice': 'agree'});
    expect(find.text('同意'), findsNothing);
    await t.pump(const Duration(seconds: 40));
    expect(video.created, 1);
    video.events[1]!.add(VideoEvent(eventType: VideoEventType.bufferingStart));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 13));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pumpAndSettle();
    expect(video.created, 2);
    expect(video.position, Duration.zero);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  });
}
