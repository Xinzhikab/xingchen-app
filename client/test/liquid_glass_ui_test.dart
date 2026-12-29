import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/bean/widget/kazumi_menu.dart';
import 'package:xingchen/kazumi/pages/player/player_adjustment_hud.dart';
import 'package:xingchen/kazumi/pages/player/player_panel_hold.dart';
import 'package:xingchen/kazumi/pages/player/player_progress_bar.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_drive.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/ui/liquid_glass/controls.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/liquid_glass/player_glass.dart';
import 'package:xingchen/ui/liquid_glass/shaders.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  for (final brightness in Brightness.values) {
    Widget app(Widget child) => MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(body: child),
    );

    testWidgets('$brightness 四个页签保持次序，点击、滑动、取消和静止降级', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 780);
      addTearDown(t.view.reset);
      await t.pumpWidget(app(const MainPage()));
      await t.pumpAndSettle();
      final dock = find.byType(OriginLiquidDock);
      Finder tab(String label) =>
          find.descendant(of: dock, matching: find.text(label));
      expect(t.widget<OriginLiquidDock>(dock).pages.map((p) => p.title), [
        '房间',
        '片库',
        '片源',
        '我的',
      ]);
      final positions = [
        for (final title in ['房间', '片库', '片源', '我的'])
          t.getCenter(tab(title)).dx,
      ];
      expect(positions, orderedEquals([...positions]..sort()));
      for (final label in ['房间成员', '观影相册', '直播', '观影日历']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.byType(GlassFilter), findsNothing);
      await t.tap(tab('片库'));
      await t.pumpAndSettle();
      expect(t.widget<OriginLiquidDock>(dock).selected, 1);
      final gesture = await t.startGesture(t.getCenter(tab('片库')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 160));
      expect(find.byType(GlassFilter), findsOneWidget);
      await gesture.moveTo(t.getCenter(tab('片源')));
      await gesture.cancel();
      await t.pumpAndSettle();
      expect(t.widget<OriginLiquidDock>(dock).selected, 1);
      await t.dragFrom(
        t.getCenter(tab('片库')),
        Offset(positions[2] - positions[1], 0),
      );
      await t.pumpAndSettle();
      expect(t.widget<OriginLiquidDock>(dock).selected, 2);
      expect(find.byType(GlassFilter), findsNothing);
      final text = t.widget<Text>(tab('片源'));
      final palette = Theme.of(t.element(dock)).colorScheme;
      final l1 = text.style!.color!.computeLuminance() + .05;
      final l2 = palette.primaryContainer.computeLuminance() + .05;
      expect(l1 > l2 ? l1 / l2 : l2 / l1, greaterThan(4.5));
      expect(t.takeException(), isNull);
    });

    testWidgets('$brightness 窄屏片源加号菜单可取消并进入片库', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 580);
      addTearDown(t.view.reset);
      var opened = 0;
      await t.pumpWidget(
        app(
          RoomDrive(
            request: (_) async => {},
            owner: true,
            roomId: 'ABC',
            network: true,
            openLibrary: () => opened++,
          ),
        ),
      );
      for (final cancel in [true, false]) {
        await t.tap(find.byTooltip('添加片源'));
        await t.pumpAndSettle();
        expect(find.byType(GlassPopup), findsOneWidget);
        for (final label in ['网盘', '网络', '直播']) {
          expect(find.text(label), findsOneWidget);
        }
        if (cancel) {
          await t.binding.handlePopRoute();
        } else {
          await t.tap(find.text('网络'));
        }
        await t.pumpAndSettle();
        expect(find.byType(GlassPopup), findsNothing);
        expect(opened, cancel ? 0 : 1);
      }
      expect(t.takeException(), isNull);
    });

    testWidgets('$brightness 设置页开关点击与持久化', (t) async {
      final enabled = AuthService.instance.danmakuEnabled;
      final before = enabled.value;
      addTearDown(() => enabled.value = before);
      await t.pumpWidget(app(const SettingsPage(scope: null, room: null)));
      await t.pumpAndSettle();
      expect(find.byType(LiquidSwitchTile), findsWidgets);
      await t.scrollUntilVisible(
        find.text('显示视频弹幕'),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.text('显示视频弹幕'));
      await t.pumpAndSettle();
      await t.tap(find.text('显示视频弹幕'));
      await t.pumpAndSettle();
      expect(enabled.value, !before);
      expect(
        (await SharedPreferences.getInstance()).getBool('danmakuEnabled'),
        !before,
      );
      expect(t.takeException(), isNull);
    });

    testWidgets('$brightness 控制遮罩与水珠指示不拦截手势', (t) async {
      var taps = 0;
      for (final type in PlayerAdjustmentHudType.values) {
        final native = type == PlayerAdjustmentHudType.volume;
        await t.pumpWidget(
          app(
            Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                ),
                PlayerGlassEdges(
                  visibility: const AlwaysStoppedAnimation(1),
                  nativeSurface: native,
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: PlayerAdjustmentHud(
                    visible: true,
                    type: type,
                    value: native ? 65 : .65,
                  ),
                ),
              ],
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(
          find.byType(GlassFilter),
          native ? findsNothing : findsNWidgets(2),
        );
        expect(find.text('65%'), findsOneWidget);
        await t.tapAt(t.getCenter(find.byType(LiquidLevel)));
        expect(t.takeException(), isNull);
      }
      expect(taps, 2);
    });
  }

  testWidgets('关闭动效时开关支持拖动和取消，确认弹窗可提交', (t) async {
    final changes = <bool>[];
    await t.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: LiquidSwitchTile(
            value: false,
            title: const Text('测试开关'),
            onChanged: changes.add,
          ),
        ),
      ),
    );
    final thumb = find.byType(GlassSurface).last;
    final gesture = await t.startGesture(t.getCenter(thumb));
    await gesture.moveBy(const Offset(30, 0));
    await t.pump();
    expect(find.byType(GlassFilter), findsNothing);
    await gesture.cancel();
    await t.pumpAndSettle();
    expect(changes, isEmpty);
    await t.drag(thumb, const Offset(32, 0));
    await t.pumpAndSettle();
    expect(changes, [true]);
    final result = showGlassConfirmation(
      t.element(thumb),
      title: '标题',
      message: '操作说明',
      confirm: '确认',
    );
    await t.pumpAndSettle();
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(await result, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('无头模式不初始化着色器，缺失资源安全回退，已注册的资源均可读取', (t) async {
    await GlassShader.preload();
    for (final effect in GlassShader.values) {
      expect(effect.program.value, isNull);
      expect(
        (await rootBundle.load('shaders/${effect.name}.frag')).lengthInBytes,
        greaterThan(0),
      );
    }
    expect(await GlassShader.tryLoad('shaders/missing.frag'), isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('退出房间先显示确认弹窗，取消保留房间', (t) async {
    final auth = AuthService.instance;
    final original = auth.room.value;
    final room = Room.parse({'id': 'ABC', 'users': []})!;
    auth.room.value = room;
    addTearDown(() => auth.room.value = original);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomHomePage(
            room: room,
            isAuthenticated: true,
            onJoinRoom: () {},
            onCardTap: () {},
            onLogin: () {},
          ),
        ),
      ),
    );
    await t.tap(find.text('房间 ABC').first);
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('退出登录并离开房间'));
    await t.pumpAndSettle();
    await t.tap(find.text('退出登录并离开房间'));
    await t.pumpAndSettle();
    expect(find.byType(GlassSurface), findsOneWidget);
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(auth.room.value, same(room));
    expect(t.takeException(), isNull);
  });

  testWidgets('玻璃遮罩保留进度条精确松手、取消和无障碍操作', (t) async {
    final ends = <bool>[];
    final positions = <Duration>[];
    final seeks = <Duration>[];
    var starts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Align(
                alignment: Alignment.bottomCenter,
                child: SizedBox(
                  width: 305,
                  child: PlayerProgressBar(
                    progress: const Duration(seconds: 40),
                    buffered: const Duration(seconds: 50),
                    total: const Duration(seconds: 100),
                    sideLabels: false,
                    onDragStart: () => starts++,
                    onDragUpdate: positions.add,
                    onDragEnd: ends.add,
                    onSeek: seeks.add,
                  ),
                ),
              ),
              const Positioned.fill(
                child: PlayerGlassEdges(
                  visibility: AlwaysStoppedAnimation(1),
                  nativeSurface: true,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final bar = find.byType(PlayerProgressBar);
    final center = t.getCenter(bar);
    final cancel = await t.startGesture(center);
    await cancel.moveBy(const Offset(-30, 0));
    await cancel.cancel();
    await t.pumpAndSettle();
    expect(ends, [true]);
    final drag = await t.startGesture(center);
    await drag.moveBy(const Offset(75, 0));
    expect(ends, [true]);
    await drag.up();
    await t.pumpAndSettle();
    expect(starts, 2);
    expect(positions.last, const Duration(seconds: 75));
    expect(ends, [true, false]);
    final semantics = t.widget<Semantics>(
      find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == '播放进度',
      ),
    );
    expect(semantics.properties.slider, isTrue);
    semantics.properties.onIncrease!();
    semantics.properties.onDecrease!();
    expect(seeks, const [Duration(seconds: 45), Duration(seconds: 35)]);
    expect(t.takeException(), isNull);
  });

  testWidgets('播放器更多和倍速菜单保留选择和面板释放', (t) async {
    final events = <bool>[];
    var released = 0;
    double? speed;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PlayerPanelHoldMenuAnchor(
              acquirePlayerPanelHold: () =>
                  PlayerPanelHold(onRelease: () => released++),
              onVisibilityChanged: events.add,
              builder: (_, toggle) => PlayerGlassButton(
                child: IconButton(
                  tooltip: '更多选项',
                  icon: const Icon(Icons.more_vert),
                  onPressed: toggle,
                ),
              ),
              menuChildren: [
                SubmenuButton(
                  menuChildren: [
                    KazumiMenuItem(label: '1.5x', onPressed: () => speed = 1.5),
                  ],
                  child: const Text('倍速'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('更多选项'));
    await t.pumpAndSettle();
    expect(find.byType(GlassPopup), findsOneWidget);
    await t.tap(find.text('倍速'));
    await t.pumpAndSettle();
    await t.tap(find.text('1.5x'));
    await t.pumpAndSettle();
    expect(speed, 1.5);
    expect(events, [true, false]);
    expect(released, 1);
    expect(find.byType(GlassPopup), findsNothing);
    expect(t.takeException(), isNull);
  });
}
