import 'dart:io';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobx/mobx.dart';
import 'package:xingchen/kazumi/bean/widget/side_panel_transition.dart';
import 'package:xingchen/kazumi/pages/my/my_controller.dart';
import 'package:xingchen/kazumi/pages/settings/danmaku/danmaku_settings_sheet.dart';
import 'package:xingchen/kazumi/pages/video/video_page_layout.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';

class _Canvas extends Fake implements DanmakuController<Object?> {
  @override
  DanmakuOption get option => const DanmakuOption(
    area: 0.55,
    opacity: 1,
    fontSize: 18,
    duration: 8,
    lineHeight: 1.2,
    strokeWidth: 2,
  );
}

class _Profile extends Fake implements MyController {
  @override
  ObservableList<String> shieldList = ObservableList.of([]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('danmaku-settings-');
    Hive.init(temp.path);
    messenger.setMockMethodCallHandler(paths, (_) async => temp.path);
    await GStorage.init();
  });
  tearDownAll(() async {
    await Hive.close();
    messenger.setMockMethodCallHandler(paths, null);
    await temp.delete(recursive: true);
  });

  for (final (size, fullscreen, side) in [
    (const Size(900, 430), true, true),
    (const Size(900, 430), false, true),
    (const Size(430, 820), true, true),
    (const Size(430, 820), false, false),
  ]) {
    testWidgets('弹幕设置与选集侧栏模式一致 $size 全屏=$fullscreen', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      var offsetChanges = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPageLayout(
              fullscreen: fullscreen,
              isPip: false,
              tabs: const SizedBox(),
              sidePanel: const SizedBox(),
              playerBuilder: (context, layout) => TextButton(
                onPressed: () => showDanmakuSettingsSheet(
                  context: context,
                  useSidePanel: layout.hasSidePanel,
                  danmakuController: _Canvas(),
                  shieldController: _Profile(),
                  onUpdateDanmakuSpeed: () {},
                  onTimelineOffsetChanged: () => offsetChanges++,
                ),
                child: const Text('打开设置'),
              ),
            ),
          ),
        ),
      );
      final open = find.text('打开设置');
      final panel = find.byType(VideoSidePanelSurface);
      await t.tap(open);
      await t.pump();
      if (side) {
        expect(find.byType(SidePanelTransition), findsOneWidget);
        final start = t.getTopLeft(panel).dx;
        await t.pump(const Duration(milliseconds: 60));
        expect(t.getTopLeft(panel).dx, lessThan(start));
      }
      await t.pumpAndSettle();
      expect(panel, side ? findsOneWidget : findsNothing);
      expect(find.byType(BottomSheet), side ? findsNothing : findsOneWidget);

      Future<void> openChild(String name) async {
        final playback = find.text('播放').hitTestable();
        if (playback.evaluate().isNotEmpty) {
          await t.tap(playback);
          await t.pumpAndSettle();
        }
        final item = find.text(name);
        await t.scrollUntilVisible(
          item,
          140,
          scrollable: find.descendant(
            of: find.byKey(const PageStorageKey('danmaku-playback')),
            matching: find.byType(Scrollable),
          ),
        );
        await t.ensureVisible(item);
        await t.pumpAndSettle();
        await t.tap(item.hitTestable());
        await t.pumpAndSettle();
      }

      await openChild('时间校准');
      expect(find.text('弹幕时间校准').hitTestable(), findsOneWidget);
      expect(panel, side ? findsOneWidget : findsNothing);
      expect(find.byType(BottomSheet), side ? findsNothing : findsOneWidget);
      if (side) expect(t.getTopRight(panel).dx, size.width);
      await t.runAsync(() async {
        await t.tap(find.byTooltip('延后 1 秒'));
        await GStorage.putSetting(SettingsKeys.danmakuTimeOffset, 0.0);
      });
      await t.pumpAndSettle();
      expect(offsetChanges, 1);

      if (side) {
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
        expect(find.text('弹幕设置').hitTestable(), findsOneWidget);
        await openChild('屏蔽规则');
        expect(find.text('添加规则').hitTestable(), findsOneWidget);
        expect(panel, findsOneWidget);
        await t.tap(find.byType(BackButton).hitTestable());
        await t.pumpAndSettle();
        expect(find.text('弹幕设置').hitTestable(), findsOneWidget);
        await openChild('屏蔽规则');
        await t.tapAt(const Offset(4, 120));
      } else {
        await t.tap(find.byTooltip('关闭'));
        await t.pumpAndSettle();
        await t.tap(open);
        await t.pumpAndSettle();
        await openChild('屏蔽规则');
        expect(find.byType(BottomSheet), findsOneWidget);
        await t.tap(find.byTooltip('关闭'));
      }
      await t.pumpAndSettle();
      expect(panel, findsNothing);
      expect(find.text('弹幕设置'), findsNothing);
      expect(t.takeException(), isNull);
    });
  }
}
