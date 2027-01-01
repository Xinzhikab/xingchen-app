import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/pages/player/room_chat_panel.dart';
import 'package:xingchen/kazumi/pages/video/video_page.dart';
import 'package:xingchen/kazumi/pages/video/episode_selection_panel.dart';
import 'package:xingchen/kazumi/modules/roads/road_module.dart';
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
        find.byType(ThemePackBackground),
        fillsWindow ? findsNothing : findsOneWidget,
      );
      expect(
        find.ancestor(
          of: find.byWidget(screen),
          matching: find.byType(ThemePackBackground),
        ),
        findsNothing,
      );
    }

    const phone = Size(360, 800);
    await layout(phone);
    final scaffold = t.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.backgroundColor, isNull);
    expect(
      Theme.of(t.element(find.byType(Scaffold))).scaffoldBackgroundColor,
      ThemeData.light().scaffoldBackgroundColor,
    );
    expect(t.getSize(find.byWidget(screen)), const Size(360, 202.5));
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
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);

    final dark = await show(ThemeData.dark());
    expect(dark.statusBarColor, Colors.transparent);
    expect(dark.systemStatusBarContrastEnforced, isFalse);
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.statusBarBrightness, Brightness.dark);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);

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

  testWidgets('竖屏系统栏样式在顶层命中状态栏和导航栏采样点', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    t.view.padding = const FakeViewPadding(top: 24, bottom: 24);
    addTearDown(t.view.reset);
    const underlying = SystemUiOverlayStyle(
      statusBarColor: Colors.red,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.red,
      systemNavigationBarIconBrightness: Brightness.light,
    );
    for (final brightness in Brightness.values) {
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: const VideoSystemBars(
            fullscreen: false,
            isPip: false,
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: underlying,
              child: SizedBox.expand(),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final layer = t.binding.renderViews.single.debugLayer!;
      // Use the same screen sampling points as RenderView._updateSystemChrome.
      for (final point in [const Offset(180, 12), const Offset(180, 787)]) {
        final style = layer.find<SystemUiOverlayStyle>(point)!;
        expect(style.statusBarColor, Colors.transparent);
        expect(style.systemNavigationBarColor, Colors.transparent);
        final icons = brightness == Brightness.light
            ? Brightness.dark
            : Brightness.light;
        expect(style.statusBarIconBrightness, icons);
        expect(style.systemNavigationBarIconBrightness, icons);
      }
    }
  });

  testWidgets('横竖屏、全屏与画中画往返保留播放器和面板状态', (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final initialized = <String, int>{};
    final disposed = <String, int>{};
    Future<void> show(
      Size size, {
      bool fullscreen = false,
      bool pip = false,
    }) async {
      t.view.physicalSize = size;
      Widget probe(String name) => _StateProbe(
        name: name,
        onInit: () => initialized.update(name, (n) => n + 1, ifAbsent: () => 1),
        onDispose: () => disposed.update(name, (n) => n + 1, ifAbsent: () => 1),
      );
      await t.pumpWidget(
        MaterialApp(
          home: VideoSystemBars(
            fullscreen: fullscreen,
            isPip: pip,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen: fullscreen,
                isPip: pip,
                playerBuilder: (_, _) =>
                    ColoredBox(color: Colors.black, child: probe('player')),
                tabs: probe('tabs'),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Finder probe(String name) => find.byWidgetPredicate(
      (w) => w is _StateProbe && w.name == name,
      skipOffstage: false,
    );
    const portrait = Size(360, 800);
    await show(portrait);
    final player = t.state<_StateProbeState>(probe('player'));
    final tabs = t.state<_StateProbeState>(probe('tabs'));
    tabs.draft.text = '尚未发送的聊天草稿';

    Future<void> check(
      Size size, {
      bool fullscreen = false,
      bool pip = false,
    }) async {
      await show(size, fullscreen: fullscreen, pip: pip);
      expect(identical(t.state(probe('player')), player), isTrue);
      expect(identical(t.state(probe('tabs')), tabs), isTrue);
      expect(initialized, {'player': 1, 'tabs': 1});
      expect(disposed, isEmpty);
      expect(tabs.draft.text, '尚未发送的聊天草稿');
      final hidden = fullscreen || pip || size.width > size.height;
      expect(find.text('tabs'), hidden ? findsNothing : findsOneWidget);
      expect(t.takeException(), isNull);
    }

    await check(const Size(800, 360));
    await check(portrait);
    await check(portrait, fullscreen: true);
    await check(portrait);
    await check(const Size(240, 135), pip: true);
    await check(portrait);
    await check(const Size(800, 360), fullscreen: true);
    await check(const Size(240, 135), fullscreen: true, pip: true);
    await check(portrait);
    // Probe callbacks also verify the counters work when genuinely unmounted.
    await t.pumpWidget(const SizedBox.shrink());
    expect(disposed, {'player': 1, 'tabs': 1});
  });

  testWidgets('真实聊天室草稿在小窗画中画往返保持且无布局溢出', (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final auth = AuthService.forTest(const MethodChannel('test/draft'));
    final room = Room.parse({'id': 'TEST'})!;
    Future<void> show(Size size, {bool pip = false}) async {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          home: VideoSystemBars(
            fullscreen: false,
            isPip: pip,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen: false,
                isPip: pip,
                playerBuilder: (_, _) => const ColoredBox(color: Colors.black),
                tabs: Column(
                  children: [
                    const SizedBox(height: 48),
                    Expanded(
                      child: RoomChatPanel(room: room, auth: auth),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show(const Size(360, 800));
    final original = t.state(find.byType(RoomChatPanel));
    await t.enterText(find.byType(TextField), '真实草稿');
    await show(const Size(240, 135), pip: true);
    expect(t.takeException(), isNull);
    expect(
      t.state(find.byType(RoomChatPanel, skipOffstage: false)),
      same(original),
    );
    await show(const Size(360, 800));
    expect(t.state(find.byType(RoomChatPanel)), same(original));
    expect(
      t.widget<TextField>(find.byType(TextField)).controller!.text,
      '真实草稿',
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('隐藏竖屏选集与横屏侧栏可同时挂载并独立定位', (t) async {
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final tabsKey = GlobalKey<EpisodeSelectionPanelState>();
    final sideEpisodesKey = GlobalKey<EpisodeSelectionPanelState>();
    final sideKey = GlobalKey<VideoSidePanelState>();
    final episodes = List.generate(100, (i) => '第${i + 1}集');
    Widget panel(GlobalKey<EpisodeSelectionPanelState> key) =>
        EpisodeSelectionPanel(
          key: key,
          title: '旅程',
          roads: [Road(name: '第一季', data: episodes, identifier: episodes)],
          selectedRoad: 0,
          selectedEpisode: 90,
          downloads: const {},
          onEpisodeSelected: (_, _) {},
        );
    Future<void> show(Size size) async {
      t.view.physicalSize = size;
      await t.pumpWidget(
        MaterialApp(
          home: VideoSystemBars(
            fullscreen: false,
            isPip: false,
            child: Scaffold(
              body: VideoPageLayout(
                fullscreen: false,
                isPip: false,
                playerBuilder: (_, _) => const ColoredBox(color: Colors.black),
                tabs: panel(tabsKey),
                sidePanel: VideoSidePanel(
                  key: sideKey,
                  fullscreen: false,
                  disableAnimations: true,
                  child: panel(sideEpisodesKey),
                ),
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    await show(const Size(360, 800));
    final original = tabsKey.currentState;
    expect(original, isNotNull);
    await show(const Size(920, 360));
    sideKey.currentState!.toggle();
    await t.pumpAndSettle();
    expect(tabsKey.currentState, same(original));
    expect(sideEpisodesKey.currentState, isNotNull);
    expect(sideEpisodesKey.currentState, isNot(same(original)));
    sideEpisodesKey.currentState!.revealCurrentEpisode();
    await t.pumpAndSettle();
    final current = find.descendant(
      of: find.byType(VideoSidePanel),
      matching: find.text('第90集'),
    );
    expect(current.hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await show(const Size(360, 800));
    expect(tabsKey.currentState, same(original));
    tabsKey.currentState!.revealCurrentEpisode();
    await t.pumpAndSettle();
    expect(find.text('第90集').hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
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

class _StateProbe extends StatefulWidget {
  const _StateProbe({
    required this.name,
    required this.onInit,
    required this.onDispose,
  });

  final String name;
  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_StateProbe> createState() => _StateProbeState();
}

class _StateProbeState extends State<_StateProbe> {
  final draft = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    draft.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      Column(children: [Expanded(child: Text(widget.name))]);
}
