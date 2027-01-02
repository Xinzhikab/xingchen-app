import 'package:xingchen/kazumi/navigation.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/bean/widget/collect_button.dart';
import 'package:xingchen/kazumi/pages/collect/collect_controller.dart';
import 'package:xingchen/kazumi/modules/roads/road_module.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';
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
  int type = 0;

  @override
  int getCollectType(dynamic item) => type;

  @override
  Future<void> addCollect(BangumiItem bangumiItem, {dynamic type = 1}) async {
    this.type = type as int;
  }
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
  final _sync = _Sync();
  @override
  _Sync get syncplay => _sync;
  final saved = <int>[];
  @override
  void setButtonForwardTime(int time) {
    saved.add(time);
    playback.buttonSkipTime = time;
  }
}

Future<_Controller> _pumpPanel(
  WidgetTester t, {
  Size size = const Size(1600, 800),
  String title = '星辰',
  String identifier = '第一集',
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  addTearDown(t.view.reset);
  final player = _Controller();
  player.danmaku.danmakuOn = true;
  final page = VideoPageController(_History(), _Repo(), _Manager())
    ..title = title
    ..bangumiItem = BangumiItem.fromJson({
      'id': 0,
      'rating': {},
      'images': <String, String>{},
      'name': '星辰',
    });
  page.roadList.add(Road(name: '房间', data: ['film'], identifier: [identifier]));
  final focus = FocusNode();
  final animation = AnimationController(vsync: t, value: 1);
  addTearDown(focus.dispose);
  addTearDown(animation.dispose);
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
  page.fullscreen
    ..attach(ModalRoute.of(t.element(find.byType(PlayerItemPanel)))!)
    ..onDesktopFullscreenChanged(true);
  await t.pump();
  return player;
}

void main() {
  for (final size in [const Size(390, 844), const Size(844, 390)]) {
    testWidgets('长按快进修改秒数、键盘避让和校验 $size', (t) async {
      final player = await _pumpPanel(t, size: size);
      final side = size.width > size.height;
      await t.longPress(find.byTooltip('快进80秒，长按修改时间'));
      await t.pumpAndSettle();
      final panel = find.byType(side ? VideoSidePanelSurface : BottomSheet);
      expect(panel, findsOneWidget);
      expect(find.text('跳过秒数'), findsOneWidget);
      expect(find.byType(ChoiceChip), findsNWidgets(6));
      await t.tap(find.text('90 秒'));
      await t.pumpAndSettle();
      final input = find.descendant(
        of: panel,
        matching: find.byType(TextField),
      );
      expect(t.widget<TextField>(input).controller!.text, '90');
      final confirm = find.widgetWithText(FilledButton, '确定');
      await t.ensureVisible(input);
      await t.showKeyboard(input);
      t.view.viewInsets = FakeViewPadding(bottom: side ? 210 : 320);
      await t.pumpAndSettle();
      for (final invalid in ['', '0', '601', '1000']) {
        await t.enterText(input, invalid);
        await t.pump();
        expect(t.widget<FilledButton>(confirm).onPressed, isNull);
      }
      expect(player.saved, isEmpty);
      await t.enterText(input, side ? '600' : '1');
      await t.pumpAndSettle();
      await t.ensureVisible(confirm);
      await t.pumpAndSettle();
      expect(
        t.getBottomLeft(confirm).dy,
        lessThanOrEqualTo(size.height - t.view.viewInsets.bottom),
      );
      await t.tap(confirm);
      await t.pumpAndSettle();
      expect(player.saved, [side ? 600 : 1]);
      expect(panel, findsNothing);
      expect(t.takeException(), isNull);
    });
  }

  const part = 'P1 · 我们是特殊刑警课哦！)';
  for (final (identifier, expected) in [
    (part, part),
    ('  我们是特殊刑警课哦！) ', part),
    ('  ', part),
    ('第二集', '$part [第二集]'),
  ]) {
    testWidgets('全屏标题仅追加未包含的分集名「$identifier」', (t) async {
      await _pumpPanel(t, title: part, identifier: identifier);
      expect(find.text(expected), findsOneWidget);
      expect(find.textContaining(part), findsOneWidget);
    });
  }

  for (final height in [360.0, 240.0]) {
    testWidgets('横屏追番菜单 $height 高度下六项可选且无背景模糊', (t) async {
      await _pumpPanel(t, size: Size(920, height));
      await t.tap(find.byTooltip('未追'));
      await t.pumpAndSettle();
      final popup = find.byType(GlassPopup);
      expect(t.widget<GlassPopup>(popup).useBackdropBlur, isFalse);
      expect(find.byType(BackdropFilter), findsNothing);
      expect(Theme.of(t.element(find.text('在看'))).brightness, Brightness.dark);
      expect(t.getSize(popup).height, lessThanOrEqualTo(height));
      for (final label in ['未追', '在看', '想看', '搁置', '看过', '抛弃']) {
        final item = find.descendant(of: popup, matching: find.text(label));
        expect(item, findsOneWidget);
        if (height < 300 && label == '看过') {
          await t.drag(popup, const Offset(0, -120));
          await t.pumpAndSettle();
        }
        expect(item.hitTestable(), findsOneWidget);
      }
      await t.tap(find.text('抛弃'));
      await t.pumpAndSettle();
      expect(popup, findsNothing);
      expect(find.byTooltip('抛弃'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('原版输入条发送失败保留草稿，成功后清空', (t) async {
    final player = await _pumpPanel(t);
    var attempts = 0;
    player.roomSend = (text, {required chat}) async {
      attempts++;
      if (attempts == 1) throw StateError('未连接');
    };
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
    await t.tap(find.text('发送').first);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '失败保留');
    await t.tap(find.text('发送').first);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(field).controller!.text, '');
    expect(attempts, 2);
    await t.pumpWidget(const SizedBox());
  });
}
