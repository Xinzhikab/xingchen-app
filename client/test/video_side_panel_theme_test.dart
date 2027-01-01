import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/pages/player/room_chat_panel.dart';
import 'package:xingchen/kazumi/pages/video/video_page.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/kazumi/pages/video/video_system_bars.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/kazumi/pages/video/video_page_layout.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

void main() {
  testWidgets('播放背景贯通竖屏安全区，横屏、全屏和画中画无主题层', (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    const screen = ColoredBox(color: Colors.black);
    Future<void> layout(
      Size size, {
      bool fullscreen = false,
      bool pip = false,
    }) async {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: VideoPageLayout(
              fullscreen: fullscreen,
              isPip: pip,
              playerBuilder: (_, _) => screen,
              tabs: buildVideoTabSurface(
                portrait: true,
                child: const Text('竖屏面板'),
              ),
              sidePanel: buildVideoTabSurface(child: const Text('侧栏')),
            ),
          ),
        ),
      );
      final fillsWindow = fullscreen || pip || size.width > size.height;
      expect(
        find.ancestor(
          of: find.byWidget(screen),
          matching: find.byType(ThemePackBackground),
        ),
        fillsWindow ? findsNothing : findsOneWidget,
      );
    }

    const phone = Size(360, 800);
    await layout(phone);
    final bg = find.byType(ThemePackBackground);
    expect(t.widget<ThemePackBackground>(bg).slot, ThemeAssetSlot.playerBg);
    expect(t.getRect(bg).top, 0);
    expect(t.getRect(bg).bottom, 800);
    expect(find.byType(ThemePackImage), findsNothing);
    await layout(phone, fullscreen: true);
    expect(bg, findsNothing);
    await layout(phone, pip: true);
    expect(bg, findsNothing);
    await layout(const Size(800, 360));
    expect(bg, findsNothing);
  });

  testWidgets('竖屏系统栏透明且随明暗主题切换图标对比度', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);

    Future<SystemUiOverlayStyle> show(ThemeData theme) async {
      await t.pumpWidget(
        MaterialApp(
          key: ValueKey(theme.brightness),
          theme: theme,
          home: const VideoSystemBars(
            fullscreen: false,
            isPip: false,
            child: SizedBox.expand(),
          ),
        ),
      );
      final region = t.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
      );
      return region.value;
    }

    final light = await show(ThemeData.light());
    expect(light.statusBarColor, Colors.transparent);
    expect(light.systemStatusBarContrastEnforced, isFalse);
    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.statusBarBrightness, Brightness.light);

    final dark = await show(ThemeData.dark());
    expect(dark.statusBarColor, Colors.transparent);
    expect(dark.systemStatusBarContrastEnforced, isFalse);
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.statusBarBrightness, Brightness.dark);

    await t.pumpWidget(
      const MaterialApp(
        home: VideoSystemBars(
          fullscreen: true,
          isPip: false,
          child: SizedBox.expand(),
        ),
      ),
    );
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsNothing);

    t.view.physicalSize = const Size(800, 360);
    await t.pumpWidget(
      const MaterialApp(
        home: VideoSystemBars(
          fullscreen: false,
          isPip: false,
          child: SizedBox.expand(),
        ),
      ),
    );
    expect(find.byType(AnnotatedRegion<SystemUiOverlayStyle>), findsNothing);
  });
  testWidgets('浅色主题横屏全屏侧边栏的聊天室背景使用局部深色表面', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(920, 360);
    addTearDown(tester.view.reset);
    final chat = RoomChatPanel(
      auth: AuthService.forTest(const MethodChannel('test/panel')),
      room: Room.parse({'id': 'TEST'})!,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: VideoSidePanel(
            fullscreen: true,
            disableAnimations: true,
            child: buildVideoTabSurface(child: chat),
          ),
        ),
      ),
    );
    final panel = find.byType(VideoSidePanel);
    expect(Theme.of(tester.element(panel)).brightness, Brightness.light);
    tester.state<VideoSidePanelState>(panel).toggle();
    await tester.pumpAndSettle();
    final surface = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && identical(w.child, chat),
      ),
    );
    final color = tester.widget<ColoredBox>(surface).color;
    expect(
      color,
      Theme.of(tester.element(find.byWidget(chat))).colorScheme.surface,
    );
    expect(ThemeData.estimateBrightnessForColor(color), Brightness.dark);
    expect(find.text('还没有聊天室消息'), findsOneWidget);
  });
}
