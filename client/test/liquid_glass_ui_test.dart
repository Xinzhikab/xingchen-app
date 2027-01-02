import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/bean/widget/kazumi_menu.dart';
import 'package:xingchen/kazumi/bean/widget/player_glass_menu.dart';
import 'package:xingchen/kazumi/pages/player/player_adjustment_hud.dart';
import 'package:xingchen/kazumi/pages/player/player_panel_hold.dart';
import 'package:xingchen/kazumi/pages/player/player_progress_bar.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';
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
      final shell = find.descendant(
        of: find.byType(MainPage),
        matching: find.byType(Scaffold),
      );
      expect(t.widget<Scaffold>(shell).extendBody, isTrue);
      expect(t.getSize(dock).height, 64);
      final dockGlass = find.descendant(
        of: dock,
        matching: find.byType(GlassSurface),
      );
      expect(t.widget<GlassSurface>(dockGlass).blurSigma, 16);
      expect(t.widget<GlassSurface>(dockGlass).radius, 32);
      final roomScroll = find.byType(SingleChildScrollView);
      expect(
        t.getBottomLeft(roomScroll).dy,
        greaterThan(t.getTopLeft(dock).dy),
      );
      expect(t.widget<SingleChildScrollView>(roomScroll).padding!.vertical, 98);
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
      final lens = find.byType(GlassFilter);
      final clip = find.descendant(of: lens, matching: find.byType(ClipRRect));
      expect(t.widget<ClipRRect>(clip).borderRadius, BorderRadius.circular(28));
      expect(
        find.descendant(of: lens, matching: find.byType(ClipRect)),
        findsNothing,
      );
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
      final active = DefaultTextStyle.of(t.element(tab('片源'))).style;
      final inactive = DefaultTextStyle.of(t.element(tab('房间'))).style;
      final palette = Theme.of(t.element(dock)).colorScheme;
      expect(active.color, palette.primary);
      expect(active.fontWeight, FontWeight.w600);
      expect(inactive.color, palette.onSurfaceVariant.withValues(alpha: .72));
      expect(inactive.fontWeight, FontWeight.w500);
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
        final popup = find.byType(GlassPopup);
        expect(popup, findsOneWidget);
        final blur = find.descendant(
          of: popup,
          matching: find.byType(BackdropFilter),
        );
        expect(
          t.widget<BackdropFilter>(blur).filter,
          ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
        );
        expect(t.widget<BackdropFilter>(blur).enabled, isFalse);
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

    testWidgets('$brightness 设置分组共用卡片，开关可点击并持久化', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 640);
      addTearDown(t.view.reset);
      final enabled = AuthService.instance.danmakuEnabled;
      final before = enabled.value;
      addTearDown(() => enabled.value = before);
      await t.pumpWidget(app(const SettingsPage(scope: null, room: null)));
      await t.pumpAndSettle();
      Finder groupCard(String row) => find.ancestor(
        of: find.text(row),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Material &&
              w.shape is RoundedRectangleBorder &&
              (w.shape as RoundedRectangleBorder).borderRadius ==
                  BorderRadius.circular(20),
        ),
      );
      final playbackCard = groupCard('自动续播');
      expect(t.widget(playbackCard), same(t.widget(groupCard('自动播放下一集'))));
      expect(t.widget(playbackCard), same(t.widget(groupCard('后台播放与画中画'))));
      final dividers = t.widgetList<Divider>(
        find.descendant(of: playbackCard, matching: find.byType(Divider)),
      );
      expect(dividers, hasLength(2));
      expect(
        dividers.every(
          (divider) => divider.thickness == .5 && divider.height == .5,
        ),
        isTrue,
      );
      for (final (title, row) in [
        ('房间设置', '房间成员与权限'),
        ('连接与缓存', '清除片源缓存'),
        ('帮助与反馈', '我的反馈'),
      ]) {
        await t.scrollUntilVisible(find.text(title), 120);
        await t.scrollUntilVisible(find.text(row), 100);
        expect(groupCard(row), findsOneWidget);
      }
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
      for (final (title, row) in [
        ('弹幕设置', '弹幕跟随倍速'),
        ('主题与显示', '主题模式'),
        ('资料设置', '自动补充影视资料'),
        ('关于', '星辰客户端'),
      ]) {
        await t.scrollUntilVisible(find.text(title), 120);
        await t.scrollUntilVisible(find.text(row), 100);
        expect(groupCard(row), findsOneWidget);
      }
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
                PlayerGlassEdges(visibility: const AlwaysStoppedAnimation(1)),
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
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(GlassFilter), findsNothing);
        expect(t.getSize(find.byType(GlassSurface)), const Size(200, 44));
        expect(
          t.getSize(find.byKey(const ValueKey('liquid-level-track'))).height,
          5,
        );
        expect(
          t.getSize(find.byKey(const ValueKey('liquid-level-thumb'))),
          const Size(12, 12),
        );
        final label = t.widget<Text>(find.text('65%'));
        expect(label.style!.fontFeatures, const [
          ui.FontFeature.tabularFigures(),
        ]);
        await t.tapAt(t.getCenter(find.byType(LiquidLevel)));
        expect(t.takeException(), isNull);
      }
      expect(taps, 2);
    });
  }

  testWidgets('矮横屏片库和片源空态可滚出底栏并返回房间', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(520, 190);
    t.view.viewPadding = t.view.padding = const FakeViewPadding(bottom: 16);
    addTearDown(t.view.reset);

    await t.pumpWidget(
      MaterialApp(theme: ThemeData.dark(), home: const MainPage()),
    );
    await t.pumpAndSettle();
    final dock = find.byType(OriginLiquidDock);
    for (final (index, title) in [(1, '片库'), (2, '片源')]) {
      await t.tap(find.descendant(of: dock, matching: find.text(title)));
      await t.pumpAndSettle();
      expect(t.widget<OriginLiquidDock>(dock).selected, index);
      final button = find.widgetWithText(OutlinedButton, '前往房间');
      final scroll = find.ancestor(
        of: button,
        matching: find.byType(SingleChildScrollView),
      );
      final muted = find.text('片源、影片和播放状态会随当前房间同步');
      expect(
        t.widget<Text>(muted).style!.color,
        Theme.of(t.element(muted)).colorScheme.onSurfaceVariant,
      );
      final dockTop = t.getTopLeft(dock).dy;
      expect(
        t.getBottomLeft(scroll).dy,
        lessThanOrEqualTo(dockTop),
        reason: '滚动区已在悬浮底栏上方结束，避免内容被底栏遮挡',
      );
      expect(button.hitTestable(), findsNothing);
      final scrollable = find.descendant(
        of: scroll,
        matching: find.byType(Scrollable),
      );
      final position = t.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(0));
      await t.drag(scroll, const Offset(0, -300));
      await t.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(t.getBottomLeft(button).dy, lessThan(dockTop));
      final label = find.text('前往房间');
      expect(
        label.hitTestable(),
        findsOneWidget,
        reason:
            '按钮 ${t.getRect(button)}，滚动区 ${t.getRect(scroll)}，底栏 ${t.getRect(dock)}',
      );
      await t.tap(label);
      await t.pumpAndSettle();
      expect(t.widget<OriginLiquidDock>(dock).selected, 0);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('矮横屏有房间片库整体滚动无溢出', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(520, 190);
    t.view.viewPadding = t.view.padding = const FakeViewPadding(bottom: 16);
    addTearDown(t.view.reset);
    final room = Room.parse({
      'id': 'ABC',
      'files': [
        {'id': 'episode-1', 'title': '第一集'},
        {'id': 'episode-2', 'title': '第二集'},
      ],
    })!;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceTab(
            library: true,
            preview: null,
            room: room,
            openSources: () {},
            openLibrary: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, -120));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('矮横屏有房间观看历史无嵌套列表异常', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(520, 190);
    t.view.viewPadding = t.view.padding = const FakeViewPadding(bottom: 16);
    addTearDown(t.view.reset);
    final room = Room.parse({'id': 'ABC', 'files': []})!;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SourceTab(
            activity: '观看历史',
            library: true,
            preview: null,
            room: room,
            openSources: () {},
            openLibrary: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(SingleChildScrollView), findsOneWidget);
    expect(find.byType(ListView), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.drag(find.byType(SingleChildScrollView), const Offset(0, -120));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  testWidgets('矮横屏的弹幕源和主题底部弹窗都能滚动并完成选择', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(520, 210);
    t.view.viewPadding = t.view.padding = const FakeViewPadding(
      top: 20,
      bottom: 16,
    );
    addTearDown(t.view.reset);
    final auth = AuthService.instance;
    final source = auth.danmakuDanDanSource;
    final wasEnabled = source.value;
    final themeMode = auth.themeMode.value;
    addTearDown(() {
      source.value = wasEnabled;
      auth.themeMode.value = themeMode;
    });
    auth.themeMode.value = ThemeMode.system;

    await t.pumpWidget(
      const MaterialApp(home: SettingsPage(scope: null, room: null)),
    );
    final sheet = find.byType(BottomSheet);
    for (final (entry, selection) in [('弹幕源设置', '弹弹play'), ('主题模式', '深色模式')]) {
      final row = find.text(entry);
      await t.scrollUntilVisible(row, 160);
      await t.ensureVisible(row);
      await t.pumpAndSettle();
      await t.tap(row);
      await t.pumpAndSettle();
      expect(sheet, findsOneWidget);
      expect(t.takeException(), isNull);
      final scroll = find.descendant(
        of: sheet,
        matching: find.byType(SingleChildScrollView),
      );
      final scrollable = find.descendant(
        of: scroll,
        matching: find.byType(Scrollable),
      );
      expect(
        t.state<ScrollableState>(scrollable).position.maxScrollExtent,
        greaterThan(0),
      );
      final option = find.descendant(of: sheet, matching: find.text(selection));
      await t.drag(scroll, const Offset(0, -140));
      await t.pumpAndSettle();
      expect(option.hitTestable(), findsOneWidget);
      await t.tap(option);
      await t.pumpAndSettle();
      if (entry == '弹幕源设置') {
        expect(source.value, !wasEnabled);
        expect(
          (await SharedPreferences.getInstance()).getBool(
            'danmakuDanDanSource',
          ),
          !wasEnabled,
        );
        await t.binding.handlePopRoute();
        await t.pumpAndSettle();
      } else {
        expect(auth.themeMode.value, ThemeMode.dark);
      }
      expect(sheet, findsNothing);
      expect(t.takeException(), isNull);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('$brightness 快进与倍速 HUD 共用无模糊视频玻璃', (t) async {
      var taps = 0;
      for (final cancel in [false, true]) {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                  ),
                  Align(
                    alignment: Alignment.topCenter,
                    child: PlayerSeekHud(
                      visible: true,
                      currentPosition: const Duration(seconds: 32),
                      playerPosition: const Duration(seconds: 20),
                      duration: const Duration(minutes: 2),
                      direction: 1,
                      cancelPending: cancel,
                    ),
                  ),
                  const Align(
                    alignment: Alignment.bottomCenter,
                    child: PlayerSpeedHud(visible: true, speed: 2),
                  ),
                ],
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(GlassSurface), findsNWidgets(2));
        expect(
          t
              .widgetList<GlassSurface>(find.byType(GlassSurface))
              .every((surface) => !surface.useBackdropBlur),
          isTrue,
        );
        expect(find.byType(BackdropFilter), findsNothing);
        expect(find.byType(GlassFilter), findsNothing);
        for (final label in [
          cancel ? '松开取消' : '+00:12',
          cancel ? '移回画面继续调整' : '00:32 / 02:00',
          '2.0x',
        ]) {
          final style = t.widget<Text>(find.text(label)).style!;
          expect(style.color, Colors.white);
          expect(style.fontFeatures, const [ui.FontFeature.tabularFigures()]);
        }
        final seekIcon = find.byIcon(
          cancel ? Icons.close_rounded : Icons.fast_forward_rounded,
        );
        expect(t.widget<Icon>(seekIcon).color, Colors.white);
        expect(
          t.widget<Icon>(find.byIcon(Icons.speed_rounded)).color,
          Colors.white,
        );
        await t.tapAt(t.getCenter(find.byType(PlayerSeekHud)));
        await t.tapAt(t.getCenter(find.byType(PlayerSpeedHud)));
        expect(t.takeException(), isNull);
      }
      expect(taps, 4);
    });
  }

  test('着色器单轴无界约束保留非零最小尺寸', () {
    const constraints = BoxConstraints(
      minWidth: 20,
      maxWidth: double.infinity,
      minHeight: 20,
      maxHeight: 40,
    );
    final size = GlassShader.layoutSizeForTest(constraints);
    expect(size, const Size(20, 20));
    expect(constraints.isSatisfiedBy(size), isTrue);
    expect(size.isFinite, isTrue);
  });

  testWidgets('着色器降级可接受无界约束和无效按压值', (t) async {
    await t.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: UnconstrainedBox(child: GlassFilter.lens(press: double.nan)),
        ),
      ),
    );
    expect(t.getSize(find.byType(GlassFilter)), Size.zero);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('窄屏房间快捷操作能从底栏背后滚到上方', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 440);
    addTearDown(t.view.reset);
    await t.pumpWidget(const MaterialApp(home: MainPage()));
    await t.pumpAndSettle();
    final scroll = find.byType(SingleChildScrollView);
    final dock = t.getRect(find.byType(OriginLiquidDock));
    final calendar = find.text('观影日历');
    expect(t.getRect(calendar).bottom, greaterThan(dock.top));
    await t.drag(scroll, const Offset(0, -230));
    await t.pumpAndSettle();
    expect(t.getRect(calendar).bottom, lessThan(dock.top));
    expect(t.takeException(), isNull);
  });

  testWidgets('开关的轨道与滑块比例，按压、取消和反向拖动', (t) async {
    var value = false;
    final changes = <bool>[];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, update) => LiquidSwitchTile(
              title: const Text('测试开关'),
              value: value,
              onChanged: (next) {
                changes.add(next);
                update(() => value = next);
              },
            ),
          ),
        ),
      ),
    );
    final track = find.byKey(const ValueKey('liquid-switch-track'));
    final thumb = find.byKey(const ValueKey('liquid-switch-thumb'));
    expect(t.getSize(track), const Size(50, 30));
    expect(t.getSize(thumb), const Size(24, 24));
    final resting = t.getCenter(thumb);
    final gesture = await t.startGesture(resting);
    await t.pumpAndSettle();
    expect(t.getSize(thumb), const Size(29, 24));
    await gesture.moveBy(const Offset(28, 0));
    await t.pump();
    expect(t.getCenter(thumb).dx, greaterThan(resting.dx));
    await gesture.cancel();
    await t.pumpAndSettle();
    expect(changes, isEmpty);
    expect(t.getCenter(thumb), resting);
    expect(t.getSize(thumb), const Size(24, 24));
    await t.tap(thumb);
    await t.pumpAndSettle();
    expect(changes, [true]);
    await t.drag(thumb, const Offset(-30, 0));
    await t.pumpAndSettle();
    expect(changes, [true, false]);
    expect(t.getCenter(thumb), resting);
    expect(t.takeException(), isNull);
  });

  testWidgets('深浅玻璃保持透明，高对比度降级为实底', (t) async {
    for (final brightness in Brightness.values) {
      final dark = brightness == Brightness.dark;
      for (final highContrast in [false, true]) {
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(highContrast: highContrast),
              child: child!,
            ),
            home: const Scaffold(
              body: Center(
                child: GlassSurface(child: SizedBox(width: 120, height: 60)),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final surface = find.byType(GlassSurface);
        final coating = find.descendant(
          of: surface,
          matching: find.byType(DecoratedBox),
        );
        final tint =
            (t.widget<DecoratedBox>(coating).decoration as BoxDecoration).color;
        final palette = Theme.of(t.element(surface)).colorScheme;
        expect(
          tint,
          highContrast
              ? palette.surface
              : Color(dark ? 0xA8131926 : 0xB8F8FAFF),
        );
        expect(
          find.byType(BackdropFilter),
          highContrast ? findsNothing : findsOneWidget,
        );
      }
    }
    expect(t.takeException(), isNull);
  });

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
    final thumb = find.byKey(const ValueKey('liquid-switch-thumb'));
    expect(t.getSize(thumb), const Size(24, 24));
    final gesture = await t.startGesture(t.getCenter(thumb));
    await gesture.moveBy(const Offset(30, 0));
    await t.pump();
    expect(t.getSize(thumb), const Size(24, 24));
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
    final dialogBlur = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(BackdropFilter),
    );
    expect(
      t.widget<BackdropFilter>(dialogBlur).filter,
      ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
    );
    await t.tap(find.text('确认'));
    await t.pumpAndSettle();
    expect(await result, isTrue);
    expect(t.takeException(), isNull);
  });

  testWidgets('无头模式不初始化着色器，缺失资源安全回退，已注册的资源均可读取', (t) async {
    await GlassShader.preload();
    expect(GlassShader.lens.program.value, isNull);
    for (final shader in [
      GlassShader.lens.name,
      'mochi_metaball_glass',
      'top_edge_blur',
    ]) {
      expect(
        (await rootBundle.load('shaders/$shader.frag')).lengthInBytes,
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
                child: PlayerGlassEdges(visibility: AlwaysStoppedAnimation(1)),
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
              builder: (_, toggle) => IconButton(
                style: playerControlStyle,
                tooltip: '更多选项',
                icon: const Icon(Icons.more_vert),
                onPressed: toggle,
              ),
              menuChildren: [
                PlayerGlassSubmenuButton(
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
    final button = find.byTooltip('更多选项');
    final style = t
        .widget<IconButton>(
          find.ancestor(of: button, matching: find.byType(IconButton)),
        )
        .style!;
    expect(style.backgroundColor!.resolve({}), Colors.transparent);
    expect(
      style.overlayColor!.resolve({WidgetState.pressed}),
      const Color(0x26FFFFFF),
    );
    expect(find.byType(GlassSurface), findsNothing);
    await t.tap(button);
    await t.pumpAndSettle();
    expect(find.byType(GlassPopup), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(Theme.of(t.element(find.text('倍速'))).brightness, Brightness.dark);
    await t.tap(find.text('倍速'));
    await t.pumpAndSettle();
    expect(find.byType(GlassPopup), findsNWidgets(2));
    expect(find.byType(BackdropFilter), findsNothing);
    await t.tap(find.text('1.5x'));
    await t.pumpAndSettle();
    expect(speed, 1.5);
    expect(events, [true, false]);
    expect(released, 1);
    expect(find.byType(GlassPopup), findsNothing);
    expect(t.takeException(), isNull);
  });
}
