import 'dart:async';
import 'dart:io';

import 'package:xingchen/kazumi/bean/widget/collect_button.dart';
import 'package:xingchen/kazumi/pages/collect/collect_controller.dart';
import 'package:xingchen/kazumi/repositories/collect_crud_repository.dart';
import 'package:xingchen/kazumi/modules/bangumi/bangumi_item.dart';
import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/bilibili/bili_danmaku.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/kazumi/pages/player/media3_video_surface.dart';
import 'package:xingchen/kazumi/pages/player/player_item.dart';
import 'package:xingchen/kazumi/pages/player/player_danmaku_screen.dart';
import 'package:xingchen/kazumi/pages/player/player_item_surface.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/pages/my/my_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/video_danmaku.dart';
import 'package:xingchen/video_log.dart';

class _Downloads extends Fake implements DownloadController {}

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Manager extends Fake implements IDownloadManager {}

class _Profile extends Fake implements MyController {
  @override
  bool isDanmakuBlocked(String? value) => false;
}

class _Comments extends Fake implements BiliService {
  final result = Completer<List<BiliDanmakuItem>>();
  @override
  Future<List<BiliDanmakuItem>> danmaku(
    int cid, {
    int Function()? fallbackSegment,
  }) => result.future;
  @override
  void close() {}
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  late Directory temp;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('bili-render-');
    Hive.init(temp.path);
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    await GStorage.init();
    await GStorage.putSetting(SettingsKeys.danmakuArea, .25);
    await GStorage.putSetting(SettingsKeys.danmakuFontSize, 16.0);
    await GStorage.putSetting(SettingsKeys.danmakuLineHeight, 1.6);
    await GStorage.putSetting(SettingsKeys.backgroundPlayback, false);
  });
  tearDownAll(() async {
    await Hive.close();
    messenger.setMockMethodCallHandler(paths, null);
    await temp.delete(recursive: true);
  });
  testWidgets('高度微变与行高浮点误差不重复更新画布，真实设置变化生效', (t) async {
    late DanmakuController canvas;
    Widget view(double height) => MaterialApp(
      home: Center(
        child: SizedBox(
          width: 360,
          height: height,
          child: PlayerDanmakuScreen(
            option: const DanmakuOption(area: .5),
            createdController: (controller) => canvas = controller,
          ),
        ),
      ),
    );
    await t.pumpWidget(view(202));
    final original = canvas;
    final updates = <DanmakuOption>[];
    // Count calls at the boundary to the canvas_danmaku library.
    t
        .widget<DanmakuScreen>(find.byType(DanmakuScreen))
        .createdController(
          DanmakuController(
            getOption: original.getOption,
            updateOption: updates.add,
            addDanmaku: original.addDanmaku,
            pause: original.pause,
            resume: original.resume,
            clear: original.clear,
            isRunning: original.isRunning,
            findDanmaku: original.findDanmaku,
            findSingleDanmaku: original.findSingleDanmaku,
            getViewWidth: original.getViewWidth,
            getViewHeight: original.getViewHeight,
            scrollDanmaku: original.scrollDanmaku,
            staticDanmaku: original.staticDanmaku,
            specialDanmaku: original.specialDanmaku,
          ),
        );
    await t.pumpWidget(view(202.1));
    await t.pumpWidget(view(205));
    canvas.updateOption(canvas.option.copyWith(lineHeight: 1.60000001));
    expect(updates, isEmpty);
    canvas.updateOption(canvas.option.copyWith(opacity: .6));
    expect(updates.single.opacity, .6);
    expect(updates.single.lineHeight, 1.6);
    await t.pumpWidget(view(40));
    expect(updates, hasLength(2));
    expect(updates.last.area, greaterThan(.5));
  });

  testWidgets('Media3 状态、延迟原生弹幕、跳转、前后台及竖屏单轨实际绘制', (t) async {
    for (final channel in [
      SystemChannels.platform_views,
      Media3Bridge.methods,
      MethodChannel(Media3Bridge.events.name),
      const MethodChannel('window_manager'),
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async => null);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    final history = _History();
    final page = VideoPageController(history, _Repo(), _Manager())
      ..bangumiItem = BangumiItem.fromJson({
        'id': 0,
        'name': '星辰',
        'rating': {},
        'images': <String, String>{},
      })
      ..roomProfile = _Profile()
      ..roomHistory = history;
    final player =
        PlayerController(ShaderAssetService(), _Downloads(), AudioController())
          ..currentEpisode = 1
          ..currentRoad = 0
          ..bangumiId = 0;
    final layer = player.danmaku
      ..toggleRoomVideo = (_) {}
      ..setDanmakuEnabled(true);
    final state = player.playback;
    state.configureMedia3(
      const PlaybackInitParams(
        videoUrl: 'https://media.invalid/movie.mp4',
        offset: 0,
        isLocalPlayback: false,
        bangumiId: 0,
        pluginName: '星辰',
        episode: 1,
        danmakuEpisodeNumber: 1,
        httpHeaders: {},
        adBlockerEnabled: false,
        episodeTitle: '',
        referer: '',
        currentRoad: 0,
        useMedia3: true,
        external: true,
      ),
      onFailure: fail,
      onSync: () {},
      onPlaying: (playing) => layer.syncCanvas(playing && !state.isBuffering),
    );
    state.loading = false;
    final service = _Comments();
    final room = Room.parse({
      'id': 'ABC',
      'generation': 1,
      'playback': {
        'selectionVersion': 1,
        'fileId': 'remote:bili://BV1xx411c7mD/23/2',
      },
    })!;
    final lane = VideoDanmaku(
      clear: layer.danDanmakus.clear,
      apply: layer.addDanmakus,
      message: (_) {},
      current: () => true,
      bili: () => service,
      live: (_) async => null,
    );
    final loading = lane.load(room);
    final focus = FocusNode();
    final collection = CollectController(CollectCrudRepository());
    Widget view(double width, double height) => MaterialApp(
      home: RoomCollection(
        controller: collection,
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: height,
              child: PlayerItem(
                playerController: player,
                videoPageController: page,
                fillsWindow: false,
                changeEpisode: (_, {currentRoad = 0, offset = 0}) async {},
                onBackPressed: () {},
                keyboardFocus: focus,
                pauseForTimedShutdown: () {},
                disableAnimations: true,
              ),
            ),
          ),
        ),
      ),
    );
    await t.pumpWidget(view(360, 202));
    await t.pump();
    expect(find.byType(Media3VideoSurface), findsOneWidget);
    expect(find.byType(DanmakuScreen), findsNWidgets(2));
    final canvas = layer.canvasController;
    expect(canvas.running, isFalse);
    final native = state.media3!;
    var seq = 0;
    Future<void> event(
      int ms, {
      bool playing = true,
      bool buffering = false,
      bool live = false,
    }) async {
      await messenger.handlePlatformMessage(
        Media3Bridge.events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...native.identity,
          'seq': ++seq,
          'type': 'position',
          'isLive': live,
          'positionMs': ms,
          'durationMs': 600000,
          'bufferedMs': 550000,
          'playing': playing,
          'buffering': buffering,
          'completed': false,
          'ready': !buffering,
          'playWhenReady': playing,
        }),
        null,
      );
      await t.pump();
    }

    final snapshots = <(int, bool, bool, bool, int, int)>[];
    final subscription = state.positionStream.listen(
      (p) => snapshots.add((
        p.inMilliseconds,
        state.playing,
        state.isBuffering,
        state.completed,
        state.duration.inMilliseconds,
        state.buffer.inMilliseconds,
      )),
    );
    // A later event in the same turn must not overwrite the state observed
    // by the earlier position listener.
    native.onEvent({
      'type': 'position',
      'positionMs': 0,
      'playing': true,
      'buffering': false,
      'completed': false,
      'durationMs': 600000,
      'bufferedMs': 3000,
    });
    native.onEvent({
      'type': 'position',
      'positionMs': 0,
      'playing': false,
      'buffering': true,
      'completed': false,
      'durationMs': 600000,
      'bufferedMs': 4000,
    });
    expect(snapshots, [
      (0, true, false, false, 600000, 3000),
      (0, false, true, false, 600000, 4000),
    ]);
    unawaited(subscription.cancel());
    await event(3000, playing: false, buffering: true);
    await event(3250);
    expect(state.playerPosition.inMilliseconds, 3250);
    service.result.complete(
      BiliDanmaku.parse(
        '''<i><d p="0,1,25,1">old</d><d p="3.10,1,25,16777215">late</d><d p="3.35,5,25,2">top</d><d p="300,1,25,3">skip</d><d p="538.1,1,25,4">seek</d><d p="538.3,1,25,5">resume</d></i>''',
      ),
    );
    await t.pump();
    expect(await loading, isTrue);
    expect(VideoLog.instance.entries.last.message, contains('B站原生加载成功 (6 条)'));
    expect(
      VideoLog.instance.entries.map((e) => e.message),
      contains('视频弹幕 · B站首条已入画布'),
    );
    expect(canvas.scrollDanmaku.single.content.text, 'late');
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 250));
    expect(canvas.scrollDanmaku.single.xPosition, lessThan(canvas.viewWidth));
    // Exercise the fullscreen cursor branch even on the Linux test host.
    final item = canvas.scrollDanmaku.single;
    page.fullscreen.attach(ModalRoute.of(t.element(find.byType(PlayerItem)))!);
    page.fullscreen.onDesktopFullscreenChanged(true);
    await t.pump();
    expect(canvas.scrollDanmaku.single, same(item));
    final screens = find.byType(PlayerDanmakuScreen);
    final before = t.widgetList<PlayerDanmakuScreen>(screens).toList();
    final surface = t.widget<PlayerItemSurface>(find.byType(PlayerItemSurface));
    final startX = item.xPosition;
    for (final visible in [false, true, false, true]) {
      await t.tapAt(t.getCenter(find.byType(PlayerItem)));
      await t.pump(const Duration(milliseconds: 350));
      await t.pump();
      expect(player.panel.showVideoController, visible);
      expect(t.widgetList<PlayerDanmakuScreen>(screens), orderedEquals(before));
      expect(
        t.widget<PlayerItemSurface>(find.byType(PlayerItemSurface)),
        same(surface),
      );
      expect(layer.canvasController, same(canvas));
      expect(canvas.running, isTrue);
      expect(canvas.scrollDanmaku.single, same(item));
    }
    expect(item.xPosition, lessThan(startX));
    page.fullscreen.onDesktopFullscreenChanged(false);
    await t.pump();
    expect(canvas.scrollDanmaku.single, same(item));
    await event(3400, playing: false, buffering: true);
    expect(canvas.running, isFalse);
    await event(3500);
    expect(canvas.staticDanmaku.single.content.text, 'top');
    await t.pumpWidget(view(700, 360));
    expect(canvas.scrollDanmaku.single, same(item));
    canvas.updateOption(canvas.option.copyWith(fontSize: 40, lineHeight: 2));
    await t.pumpWidget(view(360, 202));
    await event(538000);
    expect(canvas.scrollDanmaku, isEmpty);
    await event(538250);
    expect(canvas.scrollDanmaku.single.content.text, 'seek');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(canvas.running, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    canvas.clear();
    await event(538500);
    expect(canvas.running, isTrue);
    expect(canvas.scrollDanmaku.single.content.text, 'resume');
    expect(layer.chatCanvas!.scrollDanmaku, isEmpty);
    await event(3000);
    expect(canvas.scrollDanmaku, isEmpty);
    await event(3250);
    expect(canvas.scrollDanmaku.single.content.text, 'late');
    expect(
      VideoLog.instance.entries.where((e) => e.message.contains('首条已入画布')),
      hasLength(1),
    );
    final clears = VideoLog.instance.entries.where(
      (e) => e.message.contains('清空画布'),
    );
    expect(clears.single.message, '视频弹幕 · 清空画布(点播进度跳变)');
    await event(3200);
    expect(canvas.scrollDanmaku.single.content.text, 'late');
    await event(95000, live: true);
    expect(native.isLive, isTrue);
    expect(canvas.scrollDanmaku.single.content.text, 'late');
    lane.stop();
    layer.danDanmakus.clear();
    canvas.clear();
    canvas.addDanmaku(DanmakuContentItem('直播中'));
    final liveItem = canvas.scrollDanmaku.single;
    for (final ms in [94950, 500, 10000, 0]) {
      await event(ms, live: ms != 0);
      expect(state.playerPosition.inMilliseconds, ms);
      expect(canvas.scrollDanmaku.single, same(liveItem));
      expect(canvas.running, isTrue);
    }
    await t.pumpWidget(const SizedBox());
    player.dispose();
    page.dispose();
    focus.dispose();
    await t.pump();
  });
}
