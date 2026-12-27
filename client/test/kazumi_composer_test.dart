import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/bean/widget/collect_button.dart';
import 'package:xingchen/kazumi/pages/collect/collect_controller.dart';
import 'package:xingchen/kazumi/modules/roads/road_module.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/pages/player/player_item_panel.dart';
import 'package:xingchen/kazumi/pages/player/player_controller.dart';
import 'package:xingchen/kazumi/pages/player/player_panel_hold.dart';
import 'package:xingchen/kazumi/pages/video/video_controller.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/pages/history/history_controller.dart';
import 'package:xingchen/kazumi/services/download/download_manager.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/repositories/download_repository.dart';
import 'package:xingchen/kazumi/modules/bangumi/bangumi_item.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_syncplay_controller.dart';

class _Collection extends Fake implements CollectController {
  @override
  int getCollectType(dynamic item) => 0;
}

class _Downloads extends Fake implements DownloadController {}

class _History extends Fake implements HistoryController {}

class _Repo extends Fake implements IDownloadRepository {}

class _Manager extends Fake implements IDownloadManager {}

class _Sync extends Fake implements PlayerSyncPlayController {
  @override
  bool get hasSession => true;
}

class _Controller extends PlayerController {
  _Controller() : super(ShaderAssetService(), _Downloads(), AudioController());
  @override
  final syncplay = _Sync();
}

void main() {
  testWidgets('原版输入条发送失败保留草稿，成功后清空', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1600, 800);
    addTearDown(t.view.reset);
    final player = _Controller();
    player.danmaku.danmakuOn = true;
    final page = VideoPageController(_History(), _Repo(), _Manager())
      ..title = '星辰'
      ..bangumiItem = BangumiItem.fromJson({
        'id': 0,
        'rating': {},
        'images': <String, String>{},
        'name': '星辰',
      });
    page.roadList.add(Road(name: '房间', data: ['film'], identifier: ['第一集']));
    final focus = FocusNode();
    final animation = AnimationController(vsync: t, value: 1);
    addTearDown(focus.dispose);
    addTearDown(animation.dispose);
    var attempts = 0;
    player.roomSend = (text, {required chat}) async {
      attempts++;
      if (attempts == 1) throw StateError('未连接');
    };
    void noop() {}
    await t.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: rootScaffoldMessengerKey,
        home: Scaffold(
          body: RoomCollection(
            controller: _Collection(),
            child: PlayerItemPanel(
              playerController: player,
              videoPageController: page,
              fillsWindow: true,
              onBackPressed: noop,
              setPlaybackSpeed: (_) async {},
              showDanmakuSwitch: noop,
              handleFullscreen: noop,
              enterAndroidPictureInPicture: () async {},
              handleScreenShot: noop,
              showScreenshotCandidates: noop,
              onNextEpisode: noop,
              handleProgressBarDragStart: noop,
              handleProgressBarDragEnd: (_) {},
              showSuperResolutionDialog: noop,
              panelVisibilityController: animation,
              keyboardFocus: focus,
              acquirePlayerPanelHold: () => PlayerPanelHold(onRelease: noop),
              onMenuVisibilityChanged: (_) {},
              handleDanmaku: noop,
              skipOP: noop,
              showVideoInfo: noop,
              showSyncPlayPanel: noop,
              pauseForTimedShutdown: noop,
            ),
          ),
        ),
      ),
    );
    // A room user must still be able to submit with provider comments off.
    player.danmaku.setDanmakuEnabled(false);
    await t.pump();
    expect(find.byType(TextField), findsOneWidget);
    expect(
      t.widget<TextField>(find.byType(TextField)).decoration!.enabled,
      isTrue,
    );
    final field = find.byType(TextField);
    await t.enterText(field, '失败保留');
    for (final expected in ['失败保留', '']) {
      await t.tap(find.text('发送').first);
      await t.pumpAndSettle(
        const Duration(milliseconds: 50),
        EnginePhase.sendSemanticsUpdate,
        const Duration(seconds: 3),
      );
      await t.tap(find.text('一起看聊天室'));
      await t.pumpAndSettle();
      if (expected.isNotEmpty) {
        expect(find.text('弹幕发送失败，请重试'), findsOneWidget);
        await t.pump(const Duration(seconds: 6));
        await t.pumpAndSettle();
      }
      expect(t.widget<TextField>(field).controller!.text, expected);
    }
    expect(attempts, 2);
    await t.pumpWidget(const SizedBox());
  });
}
