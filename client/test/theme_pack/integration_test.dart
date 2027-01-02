import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/profile/profile_components.dart';
import 'package:xingchen/profile/profile_overview.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/room_sheets.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/sources.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_page.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';
import 'package:xingchen/ui/liquid_glass/dock.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

import 'fixtures.dart';

Finder _image(String slot) => find.byWidgetPredicate(
  (w) => w is ThemePackImage && w.file.path.endsWith('/$slot.png'),
  description: 'theme image $slot',
);

final _dock = find.byType(OriginLiquidDock);
Finder _tab(String title) =>
    find.descendant(of: _dock, matching: find.text(title));

void main() {
  late Directory temp;
  late ThemePackController controller;
  TestWidgetsFlutterBinding.ensureInitialized();
  final auth = AuthService.instance;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('theme-shell-');
    final store = ThemePackStore(root: temp);
    controller = ThemePackController(store: store);
    final png = await File('../themes/TEMPLATE/assets/wave.png').readAsBytes();
    final assets = {for (final slot in themePackSlots) slot: '$slot.png'};
    await store.importFromZipBytes(
      makeZip(
        values: {
          'mode': 'dark',
          'colors': {
            'primary': '#224466',
            'dark': {'primary': '#AACCEE'},
            'card': '#222244',
            'navTextActive': '#FFEEDD',
            'navTextInactive': '#CCCCDD',
            'navIndicator': '#224411',
            'homeTabActive': '#DDEEFF',
            'homeTabInactive': '#8899AA',
            'homeTabIndicator': '#889900',
            'profileCardText': '#EEEEFF',
            'profileCardMuted': '#AABBCC',
            'chipBg': '#123456',
            'chipText': '#ABCDEF',
            'searchBg': '#112244',
            'sheetBg': '#133355',
          },
          'surfaces': {
            'homeBgFit': 'contain',
            'otherBgFit': 'repeat',
            'scrimOpacity': .5,
            'cardOpacity': .7,
            'cardRadius': 17,
            'cardBorderColor': '#789ABC',
            'cardBorderWidth': 2,
            'profileCardRadius': 19,
            'profileCardBorderColor': '#123ABC',
            'navBgOpacity': .8,
            'navRadius': 21,
            'navBorderColor': '#334455',
          },
          'assets': assets,
        },
        extra: [for (final path in assets.values) ArchiveFile.bytes(path, png)],
      ),
    );
    await store.importFromZipBytes(
      makeZip(
        values: {
          'id': 'common',
          'name': '共用',
          'assets': {'other_bg': 'other_bg.png', 'nav_room_on': 'missing.png'},
        },
        extra: [ArchiveFile.bytes('other_bg.png', png)],
      ),
    );
    await controller.initialize();
    auth.signedIn.value = true;
    auth.themeMode.value = ThemeMode.light;
    auth.room.value = Room.parse({'id': 'DEMO', 'name': '测试放映室'});
  });
  tearDown(() async {
    auth.room.value = null;
    auth.signedIn.value = false;
    auth.themeMode.value = ThemeMode.system;
    controller.dispose();
    await temp.delete(recursive: true);
  });

  Future<void> mount(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('shell'),
        child: SwApp(themePackController: controller),
      ),
    );
    await t.pumpAndSettle();
    expect(ThemePackScope.maybeOf(t.element(_dock)), same(controller));
  }

  Future<String> pixels(WidgetTester t) async {
    final boundary = t.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('shell')),
    );
    final image = boundary.toImageSync();
    try {
      final bytes = await t.runAsync(() => image.toByteData());
      return sha256.convert(bytes!.buffer.asUint8List()).toString();
    } finally {
      image.dispose();
    }
  }

  testWidgets('真实主题包热切换覆盖四个底栏状态、首页、抽屉、片库、片源及个人卡面，装扮入口可恢复默认', (t) async {
    await mount(t);
    MaterialApp app() => t.widget<MaterialApp>(find.byType(MaterialApp));
    final original = await pixels(t);
    final base = app().theme;
    final baseDark = app().darkTheme;
    final roomBounds = t.getRect(find.text('房间成员'));
    expect(find.byType(ThemePackImage), findsNothing);
    expect(find.byIcon(Icons.meeting_room_outlined), findsOneWidget);
    await t.runAsync(() => controller.applyPack('tide'));
    await t.pumpAndSettle();
    expect(app().themeMode, ThemeMode.dark);
    expect(app().theme!.colorScheme.primary, const Color(0xFF224466));
    expect(app().darkTheme!.colorScheme.primary, const Color(0xFFAACCEE));
    expect(Theme.of(t.element(_dock)).brightness, Brightness.dark);
    expect(t.getRect(find.text('房间成员')), roomBounds);
    void checkDock(String active) {
      for (final slot in ['room', 'library', 'source', 'mine']) {
        final state = slot == active ? 'on' : 'off';
        expect(
          find.descendant(of: _dock, matching: _image('nav_${slot}_$state')),
          findsOneWidget,
        );
      }
      expect(_image('nav_bg'), findsOneWidget);
      expect(_image('nav_indicator'), findsOneWidget);
      expect(t.takeException(), isNull);
    }

    checkDock('room');
    final glass = t.widget<GlassSurface>(
      find.descendant(of: _dock, matching: find.byType(GlassSurface)),
    );
    expect(glass.radius, 21);
    expect(glass.backgroundOpacity, .8);
    expect(glass.borderColor, const Color(0xFF334455));
    expect(
      DefaultTextStyle.of(t.element(_tab('房间'))).style.color,
      const Color(0xFFFFEEDD),
    );
    expect(
      DefaultTextStyle.of(t.element(_tab('片库'))).style.color,
      const Color(0xFFCCCCDD),
    );
    for (final slot in ['home_bg', 'room_card_bg']) {
      expect(_image(slot), findsOneWidget);
    }
    for (final slot in ['home_header_bg', 'home_tab_bg']) {
      expect(_image(slot), findsNothing);
    }
    expect(
      t.widget<ThemePackImage>(_image('home_bg')).fit,
      ThemePackFit.contain,
    );
    expect(await pixels(t), isNot(original));
    final bell = find.byTooltip('通知');
    expect(
      t
          .widget<IconButton>(
            find.ancestor(
              of: find.byIcon(Icons.notifications_none_rounded),
              matching: find.byType(IconButton),
            ),
          )
          .color,
      const Color(0xFF8899AA),
    );
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is Container &&
            w.decoration is BoxDecoration &&
            (w.decoration! as BoxDecoration).color == const Color(0xFF889900),
      ),
      findsOneWidget,
    );
    expect(
      find.ancestor(
        of: _image('room_card_bg'),
        matching: find.byWidgetPredicate(
          (w) => w is Opacity && w.opacity == .7,
        ),
      ),
      findsOneWidget,
    );
    for (final (target, sheet) in [
      (bell, RoomNotificationsSheet),
      (find.text('房间成员'), RoomMembersSheet),
    ]) {
      await t.tap(target);
      await t.pumpAndSettle();
      expect(
        find.ancestor(
          of: find.byType(sheet),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.color == const Color(0xFF133355),
          ),
        ),
        findsOneWidget,
      );
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    }
    await t.tap(_tab('片库'));
    await t.pumpAndSettle();
    checkDock('library');
    expect(_image('library_bg'), findsOneWidget);
    expect(
      t.widget<TextField>(find.byType(TextField)).decoration!.fillColor,
      const Color(0xFF112244),
    );
    expect(
      t.widget<Text>(find.text('电影')).style!.color,
      const Color(0xFFABCDEF),
    );
    await t.tap(_tab('片源'));
    await t.pumpAndSettle();
    checkDock('source');
    expect(_image('source_bg'), findsOneWidget);
    await t.tap(_tab('我的'));
    await t.pumpAndSettle();
    checkDock('mine');
    expect(_image('mine_bg'), findsOneWidget);
    final cover = find.byKey(const ValueKey('profile.cover'));
    expect(
      find.descendant(of: cover, matching: _image('profile_card_bg')),
      findsOneWidget,
    );
    final avatar = t.getRect(find.byType(UserAvatar));
    expect(avatar.size, const Size.square(72));
    expect(avatar.center.dy, t.getBottomLeft(cover).dy);
    expect(t.getCenter(_image('avatar_frame')), avatar.center);
    expect(t.getSize(_image('avatar_frame')).width, closeTo(86.4, .01));
    final hero = t.widget<Material>(
      find
          .descendant(
            of: find.byType(ProfileHero),
            matching: find.byType(Material),
          )
          .first,
    );
    expect(
      (hero.shape! as RoundedRectangleBorder).borderRadius,
      BorderRadius.circular(19),
    );
    expect(
      (hero.shape! as RoundedRectangleBorder).side.color,
      const Color(0xFF123ABC),
    );
    for (final key in ['album', 'history', 'favorites', 'room']) {
      final tile = t.widget<Material>(
        find.byKey(ValueKey('profile.shortcut.$key')),
      );
      expect(tile.color!.a, closeTo(.7, .01));
      expect(
        (tile.shape! as RoundedRectangleBorder).borderRadius,
        BorderRadius.circular(17),
      );
      expect(
        (tile.shape! as RoundedRectangleBorder).side,
        const BorderSide(color: Color(0xFF789ABC), width: 2),
      );
    }
    await t.tap(find.byTooltip('设置'));
    await t.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(_image('settings_bg'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('每日签到 · 星尘'), findsOneWidget);
    expect(find.text('+10 星尘'), findsOneWidget);
    await t.ensureVisible(find.text('装扮中心'));
    await t.pumpAndSettle();
    expect(find.text('海潮'), findsOneWidget);
    await t.tap(find.text('装扮中心'));
    await t.pumpAndSettle();
    expect(find.byType(ThemePackPage), findsOneWidget);
    expect(find.text('已安装'), findsOneWidget);
    expect(find.text('主题商店'), findsOneWidget);
    await t.tap(find.text('海潮').last);
    await t.pumpAndSettle();
    expect(find.text('潮起潮落'), findsOneWidget);
    Navigator.pop(t.element(find.text('潮起潮落')));
    await t.pumpAndSettle();
    await t.tap(find.text('恢复默认'));
    // The real store was initialized outside the fake clock in setUp.
    await t.runAsync(controller.initialize);
    await t.pumpAndSettle();
    expect(controller.activeId, isNull);
    expect(app().themeMode, ThemeMode.light);
    expect(app().theme, same(base));
    expect(app().darkTheme, same(baseDark));
    await t.pageBack();
    await t.pumpAndSettle();
    expect(find.text('默认主题'), findsOneWidget);
    expect(find.byType(ThemePackImage), findsNothing);
    expect(find.byIcon(Icons.person_outline), findsOneWidget);
    await t.tap(_tab('房间'));
    await t.pumpAndSettle();
    expect(find.byType(ThemePackImage), findsNothing);
    expect(t.getRect(find.text('房间成员')), roomBounds);
    expect(await pixels(t), original);
    expect(t.takeException(), isNull);
  });

  testWidgets('首页播放卡使用浅色主题墨字与柔光，深色主题和默认剧照分别使用对应遮罩', (t) async {
    auth.room.value = Room.parse({
      'id': 'DEMO',
      'name': '测试放映室',
      'files': [
        {'id': 'demo', 'title': '测试影片'},
      ],
      'playback': {'fileId': 'demo'},
    });
    await mount(t);
    Color? ink(String label) => t.widget<Text>(find.text(label)).style?.color;
    List<Color> scrim() {
      final box = t.widget<DecoratedBox>(
        find.byKey(const ValueKey('room.card.scrim')),
      );
      return ((box.decoration as BoxDecoration).gradient! as LinearGradient)
          .colors;
    }

    Color? dot() =>
        (t
                    .widget<Container>(
                      find.byKey(const ValueKey('room.card.statusDot')),
                    )
                    .decoration!
                as BoxDecoration)
            .color;
    const original = [Color(0x80081430), Color(0x52081430), Color(0xb0081430)];
    expect(scrim(), original);
    expect(ink('测试影片'), Colors.white);
    await t.runAsync(() async {
      final file = File('${temp.path}/light.zip');
      final png = await File('../themes/TEMPLATE/assets/wave.png')
          .readAsBytes();
      await file.writeAsBytes(
        makeZip(
          values: {
            'id': 'light_card',
            'mode': 'light',
            'assets': {'room_card_bg': 'card.png'},
            'colors': {
              'profileCardText': '#123456',
              'profileCardMuted': '#567890',
              'primary': '#223344',
              'surface': '#F1F2F3',
            },
          },
          extra: [ArchiveFile.bytes('card.png', png)],
        ),
      );
      await controller.importLocalZip(file.path);
    });
    await t.pumpAndSettle();
    expect(controller.activeId, 'light_card');
    expect(ink('测试影片'), const Color(0xff123456));
    expect(ink('已暂停'), const Color(0xff123456));
    expect(
      t.widgetList<Text>(find.text('测试放映室')).map((w) => w.style?.color),
      contains(const Color(0xff567890)),
    );
    expect(dot(), const Color(0xff223344));
    expect(scrim().first.a, 0);
    expect(scrim().last, const Color(0xfff1f2f3).withValues(alpha: .28));
    expect(scrim().every((c) => c.a <= .28), isTrue);
    auth.recovering.value = true;
    await t.pump();
    expect(dot(), const Color(0xff9ca3af));
    auth.recovering.value = false;
    await t.runAsync(() => controller.applyPack('tide'));
    await t.pumpAndSettle();
    expect(ink('测试影片'), Colors.white);
    expect(scrim(), const [
      Color(0x30081430),
      Color(0x1a081430),
      Color(0x7a081430),
    ]);
    await t.runAsync(controller.resetToDefault);
    await t.pumpAndSettle();
    expect(scrim(), original);
    expect(ink('测试影片'), Colors.white);
  });

  testWidgets('缺图回落原图标与共用背景，片源页切换和还原主题保留页面状态', (t) async {
    await mount(t);
    await t.runAsync(() => controller.applyPack('common'));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.meeting_room_outlined), findsOneWidget);
    expect(find.byType(ThemePackImage), findsNothing);
    for (final title in ['片库', '我的', '片源']) {
      await t.tap(_tab(title));
      await t.pumpAndSettle();
      expect(_image('other_bg'), findsOneWidget);
      if (title == '我的') {
        await t.tap(find.byTooltip('设置'));
        await t.pumpAndSettle();
        expect(_image('other_bg'), findsOneWidget);
        await t.pageBack();
        await t.pumpAndSettle();
      }
    }
    final state = t.state(find.byType(SourceTab));
    await t.runAsync(() => controller.applyPack('tide'));
    await t.pumpAndSettle();
    expect(_image('source_bg'), findsOneWidget);
    expect(_image('other_bg'), findsNothing);
    await t.runAsync(() => controller.resetToDefault());
    await t.pumpAndSettle();
    expect(find.byType(ThemePackImage), findsNothing);
    expect(t.state(find.byType(SourceTab)), same(state));
    expect(t.takeException(), isNull);
  });
}
