import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_page.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

import 'fixtures.dart';

class _MemoryStore extends ThemePackStore {
  InstalledThemePack pack = InstalledThemePack(
    ThemePackManifest.fromJson({
      ...fields,
      'surfaces': {
        'cardRadius': 25,
        'cardOpacity': .6,
        'cardBorderColor': '#334455',
      },
    }),
    Directory('packs'),
    [],
    'digest',
  );
  String? active, imported;
  late final catalog = Completer<List<ThemeStoreItem>>();
  late final transfer = Completer<InstalledThemePack>();
  @override
  Future<List<InstalledThemePack>> installed() async => [];
  @override
  Future<String?> get activeId async => active;
  @override
  Future<void> setActive(String? id) async {
    active = id;
  }

  @override
  Future<InstalledThemePack> importFromZipFile(File file) async {
    imported = file.path;
    return pack;
  }

  @override
  Future<void> deletePack(String id) async {}
  @override
  Future<List<ThemeStoreItem>> fetchIndex() => catalog.future;
  @override
  Future<InstalledThemePack> downloadAndInstall(
    ThemeStoreItem item, {
    ValueChanged<double>? onProgress,
    ThemeDownload? download,
  }) {
    onProgress?.call(.5);
    return transfer.future;
  }
}

void main() {
  late _MemoryStore store;
  late ThemePackController c;
  setUp(() {
    store = _MemoryStore();
    c = ThemePackController(store: store);
  });
  tearDown(() => c.dispose());
  Future<void> show(WidgetTester t, {bool dark = false}) async {
    t.view.physicalSize = const Size(360, 800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    await t.pumpWidget(
      ThemePackScope(
        controller: c,
        child: MaterialApp(
          theme: dark ? ThemeData.dark() : ThemeData.light(),
          home: ThemePackPage(pickFile: () async => 'picked.xctheme'),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label);
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('未挂载 Scope 时安全返回原始页面、头像和默认底栏图标', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            expect(ThemePackScope.maybeOf(context), isNull);
            return const ThemePackBackground(
              slot: 'home_bg',
              child: ThemePackAvatarFrame(
                size: 48,
                child: ThemePackNavIcon(
                  slotOn: 'nav_room_on',
                  slotOff: 'nav_room_off',
                  selected: true,
                  fallback: Icon(Icons.home),
                ),
              ),
            );
          },
        ),
      ),
    );
    expect(find.byIcon(Icons.home), findsOneWidget);
    expect(find.byType(ThemePackImage), findsNothing);
  });
  testWidgets('浅色导入即用、覆盖、恢复、切换和删除', (t) async {
    await show(t);
    expect(find.text('星辰默认'), findsOneWidget);
    await tap(t, '本地导入 .zip');
    expect(store.imported, 'picked.xctheme');
    expect(find.text('海潮'), findsNWidgets(2));
    await tap(t, '槽位覆盖');
    final coverage = find.text('浅色 · 0/${themePackSlots.length}');
    expect(coverage, findsOneWidget);
    Navigator.pop(t.element(coverage));
    await t.pumpAndSettle();
    await tap(t, '恢复默认');
    expect(c.activeId, isNull);
    await tap(t, '使用');
    expect(c.activeId, 'tide');
    await t.tap(find.byTooltip('删除主题'));
    await t.pumpAndSettle();
    await tap(t, '删除');
    expect(find.text('还没有安装主题'), findsOneWidget);
    expect(c.activeId, isNull);
  });
  testWidgets('深色商店从加载过渡至官方空态', (t) async {
    await show(t, dark: true);
    await t.tap(find.text('主题商店'));
    await t.pump();
    expect(find.byType(LoadingIndicator), findsOneWidget);
    store.catalog.complete([]);
    await t.pumpAndSettle();
    expect(find.text('官方主题即将上架，也支持直接导入本地 .zip 主题包'), findsOneWidget);
  });
  testWidgets('商店展示、进度、下载后使用', (t) async {
    store.catalog.complete([item(makeZip())]);
    await show(t);
    await tap(t, '主题商店');
    expect(find.textContaining('工作室 · v1.0'), findsOneWidget);
    await t.tap(find.text('下载'));
    await t.pumpAndSettle();
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('取消'), findsOneWidget);
    store.transfer.complete(store.pack);
    await t.pumpAndSettle();
    await tap(t, '使用');
    expect(c.activeId, 'tide');
    expect(find.text('使用中'), findsOneWidget);
    final activeButton = find.ancestor(
      of: find.text('使用中'),
      matching: find.byType(FilledButton),
    );
    expect(activeButton, findsOneWidget);
    expect(t.getSize(activeButton).height, 40);
    final style = t.widget<FilledButton>(activeButton).style;
    expect(style?.backgroundColor?.resolve({WidgetState.disabled}), isNotNull);
    expect(style?.iconColor?.resolve({WidgetState.disabled}), isNotNull);
  });
  testWidgets('热切换时作用域刷新卡面', (t) async {
    await t.pumpWidget(
      ThemePackScope(
        controller: c,
        child: MaterialApp(
          home: Builder(
            builder: (context) => DecoratedBox(
              key: const Key('tile'),
              decoration: ThemePackSurfaceDecoration.of(
                context,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
    BoxDecoration box() =>
        t.widget<DecoratedBox>(find.byKey(const Key('tile'))).decoration
            as BoxDecoration;
    expect(box().border, isNull);
    await c.importLocalZip('import.zip');
    await t.pump();
    expect(box().border, isNotNull);
    expect(box().color!.a, closeTo(.6, .001));
    expect(box().borderRadius, BorderRadius.circular(25));
    await c.resetToDefault();
    await t.pump();
    expect(box().border, isNull);
  });
  testWidgets('键盘只压缩页面内容，页面与竖屏播放背景保持位置、尺寸和解码参数', (t) async {
    t.view.devicePixelRatio = 2;
    t.view.physicalSize = const Size(720, 1600);
    addTearDown(t.view.reset);
    const slots = [
      'home_bg',
      'other_bg',
      'library_bg',
      'source_bg',
      'mine_bg',
      'settings_bg',
      'player_bg',
      'chat_bg',
      'splash_bg',
    ];
    final temp = Directory.systemTemp.createTempSync('keyboard-background-');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/preview.png')
        .writeAsBytesSync(slotBitmaps['static.png']!);
    store.pack = InstalledThemePack(
      ThemePackManifest.fromJson({
        ...fields,
        'assets': {
          for (final slot in [...slots, 'home_header_bg']) slot: 'preview.png',
        },
      }),
      temp,
      ['preview.png'],
      'example',
    );
    await c.importLocalZip('example.zip');
    const content = ValueKey('content');
    final images = find.byType(Image);
    for (final resize in [true, false]) {
      for (final slot in slots) {
        await t.pumpWidget(
          ThemePackScope(
            controller: c,
            child: MaterialApp(
              home: Scaffold(
                resizeToAvoidBottomInset: resize,
                body: Column(
                  children: [
                    const ThemePackBackground(
                      slot: 'home_header_bg',
                      child: SizedBox(height: 160, width: double.infinity),
                    ),
                    Expanded(
                      child: ThemePackBackground(
                        slot: slot,
                        child: const SizedBox.expand(key: content),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        final before = t.getRect(images.last);
        final fullScreen = slot != 'player_bg' && slot != 'chat_bg';
        expect(before, Rect.fromLTWH(0, 160, 360, fullScreen ? 800 : 640));
        expect(
          find.ancestor(
            of: images.last,
            matching: find.byType(RepaintBoundary),
          ),
          findsWidgets,
        );
        final provider = t.widget<Image>(images.last).image as ResizeImage;
        expect(provider.height, fullScreen ? 1600 : 1280);
        for (final inset in [320.0, 600.0, 0.0]) {
          t.view.viewInsets = FakeViewPadding(bottom: inset);
          await t.pump();
          expect(t.getRect(images.last), before, reason: slot);
          expect(t.widget<Image>(images.last).image, provider);
          expect(t.getSize(images.first).height, 160);
          expect(
            t.getSize(find.byKey(content)).height,
            640 - (resize ? inset / 2 : 0),
          );
        }
      }
    }
  });

  testWidgets('全屏背景在父容器缩高且键盘 inset 未被消费时保持整屏裁剪', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 800);
    addTearDown(t.view.reset);
    final temp = Directory.systemTemp.createTempSync('full-screen-background-');
    addTearDown(() => temp.deleteSync(recursive: true));
    File('${temp.path}/preview.png')
        .writeAsBytesSync(slotBitmaps['static.png']!);
    const slots = [
      'home_bg',
      'other_bg',
      'library_bg',
      'source_bg',
      'mine_bg',
      'settings_bg',
      'splash_bg',
    ];
    store.pack = InstalledThemePack(
      ThemePackManifest.fromJson({
        ...fields,
        'assets': {for (final slot in slots) slot: 'preview.png'},
      }),
      temp,
      ['preview.png'],
      'synthetic',
    );
    await c.importLocalZip('synthetic.zip');
    for (final slot in slots) {
      ResizeImage? provider;
      Rect? rect;
      for (final inset in [0.0, 160.0, 320.0, 0.0]) {
        await t.pumpWidget(
          ThemePackScope(
            controller: c,
            child: MaterialApp(
              home: MediaQuery(
                data: MediaQueryData(
                  size: const Size(360, 800),
                  viewInsets: EdgeInsets.only(bottom: inset),
                ),
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: 360,
                    height: 800 - inset,
                    child: ThemePackBackground(
                      slot: slot,
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final image = find.byType(Image);
        provider ??= t.widget<Image>(image).image as ResizeImage;
        rect ??= t.getRect(image);
        expect(
          t.getRect(image),
          const Rect.fromLTWH(0, 0, 360, 800),
          reason: slot,
        );
        expect(t.getRect(image), rect);
        expect(t.widget<Image>(image).image, provider);
      }
    }
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('槽位图片随选中状态回落并按像素密度限制背景解码', (t) async {
    store.pack = InstalledThemePack(
      ThemePackManifest.fromJson({
        ...fields,
        'assets': {
          'other_bg': 'preview.png',
          'nav_room_on': 'assets/on.svg',
          'avatar_frame': 'assets/frame.svg',
        },
        'surfaces': {'otherBgFit': 'repeat'},
      }),
      Directory('../themes/TEMPLATE'),
      ['preview.png', 'assets/on.svg', 'assets/frame.svg'],
      'example',
    );
    await c.importLocalZip('example.zip');
    await t.pumpWidget(
      ThemePackScope(
        controller: c,
        child: const MaterialApp(
          home: ThemePackBackground(
            slot: 'library_bg',
            child: Center(
              child: ThemePackAvatarFrame(
                size: 48,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ThemePackNavIcon(
                      slotOn: 'nav_room_on',
                      slotOff: 'nav_room_off',
                      selected: true,
                      fallback: Icon(Icons.home),
                    ),
                    ThemePackNavIcon(
                      slotOn: 'nav_room_on',
                      slotOff: 'nav_room_off',
                      selected: false,
                      fallback: Icon(Icons.home_outlined),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(ThemePackImage), findsNWidgets(3));
    expect(find.byIcon(Icons.home_outlined), findsOneWidget);
    expect(find.byIcon(Icons.home), findsNothing);
    final image = t.widget<Image>(find.byType(Image));
    expect(image.repeat, ImageRepeat.repeat);
    expect((image.image as ResizeImage).width, lessThanOrEqualTo(2048));
    await t.pumpWidget(const SizedBox());
  });
}
