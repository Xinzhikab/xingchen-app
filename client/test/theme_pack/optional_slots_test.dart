import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

import 'fixtures.dart';

const slots = [
  ThemeAssetSlot.playerLoading,
  ThemeAssetSlot.chatBg,
  ThemeAssetSlot.emptyState,
  ThemeAssetSlot.splashBg,
];

class _Controller extends ThemePackController {
  _Controller(this.pack);
  bool restored = true;
  final ResolvedThemePack pack;
  void signal() => notifyListeners();
  @override
  bool get ready => restored;
  @override
  Future<void> initialize() async {}
  @override
  ResolvedThemePack resolve(Brightness brightness) => pack;
}

void main() {
  late Directory temp;
  late ThemePackStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    temp = await Directory.systemTemp.createTemp('optional-theme-slots-');
    store = ThemePackStore(root: Directory('${temp.path}/installed'));
  });
  tearDown(() async => temp.delete(recursive: true));

  test(
    '35 slots, exact fallback boundary, variants and GIF path whitelist',
    () {
      expect(themePackSlots, hasLength(35));
      final manifest = ThemePackManifest.fromJson({
        ...fields,
        'assets': {'other_bg': 'other.png'},
      });
      final resolved = manifest.resolve(
        Brightness.light,
        files: {'other.png': File('other.png')},
      );
      for (final slot in slots) {
        expect(resolved.asset(slot), isNull);
        for (final variant in ['light', 'dark']) {
          final m = ThemePackManifest.fromJson({
            ...fields,
            'assets': {
              variant: {slot: 'variant.png'},
            },
          });
          expect(
            m
                .resolve(
                  Brightness.values.byName(variant),
                  files: {'variant.png': File('variant.png')},
                )
                .asset(slot)
                ?.path,
            'variant.png',
          );
        }
      }
      expect(() => checkThemePath('a.gif'), throwsFormatException);
      expect(checkThemePath('a.GIF', allowAnimated: true), 'a.GIF');
      for (final slot in slots.skip(1)) {
        expect(
          () => ThemePackManifest.fromJson({
            ...fields,
            'assets': {slot: 'a.gif'},
          }),
          throwsFormatException,
        );
      }
    },
  );

  for (final ext in ['gif', 'webp', 'png']) {
    test(
      '$ext only loading including variants; reject sharing, preview and unreferenced',
      () async {
        final bytes = slotBitmaps[ext]!;
        Future<InstalledThemePack> install(
          Map<String, dynamic> assets, {
          String? preview,
        }) => store.importFromZipBytes(
          makeZip(
            values: {'assets': assets, 'preview': ?preview},
            extra: [ArchiveFile.bytes('animation.$ext', bytes)],
          ),
        );
        for (final variant in [null, 'light', 'dark']) {
          final assets = <String, dynamic>{
            if (variant == null)
              'player_loading': 'animation.$ext'
            else
              variant: {'player_loading': 'animation.$ext'},
          };
          final pack = await install(assets);
          expect(pack.manifest.animationOnlyPaths, contains('animation.$ext'));
          expect((await store.installed()).single.id, pack.id);
          for (final slot in slots.skip(1)) {
            await expectLater(
              install({...assets, slot: 'animation.$ext'}),
              throwsFormatException,
            );
            await expectLater(
              install({slot: 'animation.$ext'}),
              throwsFormatException,
            );
          }
        }
        await expectLater(install({}), throwsFormatException);
        await expectLater(
          install({
            'player_loading': 'animation.$ext',
          }, preview: 'animation.$ext'),
          throwsFormatException,
        );
        await expectLater(
          install({
            'player_loading': 'animation.$ext',
            'dark': {'chat_bg': 'animation.$ext'},
          }),
          throwsFormatException,
        );
      },
    );
  }

  test(
    'implicit light/dark references cannot lend permission to static slots',
    () async {
      final bytes = slotBitmaps['png']!;
      Future<InstalledThemePack> install(Map<String, dynamic> assets) =>
          store.importFromZipBytes(
            makeZip(
              values: {'assets': assets},
              extra: [ArchiveFile.bytes('light/a.png', bytes)],
            ),
          );
      final pack = await install({'player_loading': 'a.png'});
      expect(
        pack.manifest
            .resolve(Brightness.light, files: pack.files)
            .asset('player_loading'),
        isNotNull,
      );
      await expectLater(
        install({'player_loading': 'a.png', 'chat_bg': 'a.png'}),
        throwsFormatException,
      );
      await expectLater(
        install({'player_loading': 'light/a.png', 'chat_bg': 'a.png'}),
        throwsFormatException,
      );
    },
  );

  test('all new static slots and bounded GIF/APNG/WebP headers', () async {
    final pack = await store.importFromZipBytes(
      makeZip(
        values: {
          'assets': {for (final slot in slots) slot: 'static.png'},
        },
        extra: [ArchiveFile.bytes('static.png', slotBitmaps['static.png']!)],
      ),
    );
    expect(
      pack.manifest.resolve(Brightness.dark, files: pack.files).assets.keys,
      unorderedEquals(slots),
    );
    for (final ext in ['gif', 'webp', 'png']) {
      final bad = Uint8List.fromList(slotBitmaps[ext]!);
      if (ext == 'gif') {
        bad[6] = 1;
        bad[7] = 0x10; // 4097 width
      } else if (ext == 'webp') {
        bad[24] = 0;
        bad[25] = 0x10; // VP8X canvas width 4097
      } else {
        bad[18] = 0x10;
        bad[19] = 1; // IHDR width 4097
      }
      await expectLater(
        store.importFromZipBytes(
          makeZip(
            values: {
              'assets': {'player_loading': 'bad.$ext'},
            },
            extra: [ArchiveFile.bytes('bad.$ext', bad)],
          ),
        ),
        throwsFormatException,
      );
    }
    for (final bad in [
      Uint8List.fromList('notGIF89a'.codeUnits),
      slotBitmaps['png']!.sublist(0, slotBitmaps['png']!.length - 12),
    ]) {
      final ext = bad.length < 13 ? 'gif' : 'png';
      await expectLater(
        store.importFromZipBytes(
          makeZip(
            values: {
              'assets': {'player_loading': 'bad.$ext'},
            },
            extra: [ArchiveFile.bytes('bad.$ext', bad)],
          ),
        ),
        throwsFormatException,
      );
    }
  });

  _Controller controller(Map<String, String> assets) {
    final files = <String, File>{};
    for (final path in assets.values) {
      final f = File('${temp.path}/$path');
      if (path.endsWith('.svg')) {
        f.writeAsStringSync(
          '<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><path d="M0 0h4v4H0z" fill="red"/></svg>',
        );
      } else {
        f.writeAsBytesSync(
          path.startsWith('bad') ? [0] : slotBitmaps[path.split('.').last]!,
        );
      }
      files[path] = f;
    }
    final c = _Controller(
      ThemePackManifest.fromJson({...fields, 'assets': assets})
          .resolve(Brightness.light, files: files),
    );
    addTearDown(c.dispose);
    return c;
  }

  Widget shell(_Controller c, Widget child, {bool reduced = false}) =>
      ThemePackScope(
        controller: c,
        child: MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: Scaffold(body: Center(child: child)),
          ),
        ),
      );

  testWidgets(
    'loading uses unresized animation codec and hides LoadingIndicator',
    (t) async {
      final c = controller({'player_loading': 'spinner.gif'});
      await t.pumpWidget(
        shell(c, const ThemePackPlayerLoading(fallback: LoadingIndicator())),
      );
      expect(find.byType(LoadingIndicator), findsNothing);
      final image = t.widget<Image>(find.byType(Image));
      expect(image.image, isA<FileImage>());
      expect(image.image, isNot(isA<ResizeImage>()));
      expect(image.gaplessPlayback, isTrue);
      expect(image.fit, BoxFit.contain);
      await t.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('loading SVG, empty illustration and exact no-pack fallbacks', (
    t,
  ) async {
    final c = controller({
      'player_loading': 'loading.svg',
      'empty_state': 'empty.svg',
    });
    await t.pumpWidget(
      shell(
        c,
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ThemePackPlayerLoading(fallback: Text('loading fallback')),
            ThemePackEmptyIllustration(fallback: Icon(Icons.inbox)),
          ],
        ),
      ),
    );
    expect(find.byType(SvgPicture), findsNWidgets(2));
    expect(find.text('loading fallback'), findsNothing);
    expect(find.byIcon(Icons.inbox), findsNothing);
    final empty = controller({});
    await t.pumpWidget(
      shell(
        empty,
        const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ThemePackPlayerLoading(fallback: Text('loading fallback')),
            ThemePackEmptyIllustration(fallback: Icon(Icons.inbox)),
          ],
        ),
      ),
    );
    expect(find.text('loading fallback'), findsOneWidget);
    expect(find.byIcon(Icons.inbox), findsOneWidget);
    await t.pumpAndSettle();
  });

  testWidgets('broken loading and empty bitmaps render their fallback', (
    t,
  ) async {
    final c = controller({
      'player_loading': 'bad.gif',
      'empty_state': 'bad.png',
    });
    await t.runAsync(() async {
      await t.pumpWidget(
        shell(
          c,
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ThemePackPlayerLoading(fallback: Text('loading fallback')),
              ThemePackEmptyIllustration(fallback: Text('empty fallback')),
            ],
          ),
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 80));
    });
    await t.pumpAndSettle();
    expect(find.text('loading fallback'), findsOneWidget);
    expect(find.text('empty fallback'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('chat background has scrim and keeps content usable', (t) async {
    final c = controller({'chat_bg': 'chat.svg'});
    await t.pumpWidget(
      shell(
        c,
        const SizedBox(
          width: 300,
          height: 400,
          child: ThemePackBackground(
            slot: ThemeAssetSlot.chatBg,
            child: Text('聊天内容'),
          ),
        ),
      ),
    );
    expect(find.byType(ThemePackImage), findsOneWidget);
    expect(find.text('聊天内容'), findsOneWidget);
    final image = find.byType(ThemePackImage);
    expect(
      find.ancestor(
        of: image,
        matching: find.byWidgetPredicate(
          (w) => w is IgnorePointer && w.ignoring,
        ),
      ),
      findsOneWidget,
    );
    await t.pumpWidget(
      shell(
        controller({}),
        const ThemePackBackground(
          slot: ThemeAssetSlot.chatBg,
          child: Text('聊天内容'),
        ),
      ),
    );
    expect(find.byType(ThemePackImage), findsNothing);
  });

  for (final mode in ['normal', 'reduced', 'skip', 'dispose']) {
    testWidgets('splash $mode renders once, settles without timers', (t) async {
      final c = controller({'splash_bg': 'splash.svg'});
      await t.pumpWidget(
        shell(
          c,
          const ThemePackSplashOverlay(child: Text('app')),
          reduced: mode == 'reduced',
        ),
      );
      expect(find.byType(ThemePackImage), findsOneWidget);
      if (mode == 'normal') {
        await t.pump(const Duration(milliseconds: 899));
        expect(find.byType(ThemePackImage), findsOneWidget);
        await t.pump(const Duration(milliseconds: 141));
        expect(
          t
              .widget<FadeTransition>(find.byType(FadeTransition).last)
              .opacity
              .value,
          inExclusiveRange(0, 1),
        );
      } else if (mode == 'skip') {
        await t.tap(find.bySemanticsLabel('启动页，点击跳过'));
      } else if (mode == 'dispose') {
        await t.pumpWidget(const SizedBox.shrink());
      }
      await t.pumpAndSettle();
      expect(find.byType(ThemePackImage), findsNothing);
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('SwApp without splash never mounts overlay or schedules frames', (
    t,
  ) async {
    final c = controller({});
    await t.pumpWidget(SwApp(themePackController: c));
    await t.pumpAndSettle();
    expect(find.byType(ThemePackSplashOverlay), findsNothing);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets(
    'SwApp cold-start splash settles and theme updates never replay it',
    (t) async {
      final c = controller({'splash_bg': 'splash.svg'});
      await t.pumpWidget(SwApp(themePackController: c));
      expect(find.byType(ThemePackSplashOverlay), findsOneWidget);
      final main = t.state(find.byType(MainPage));
      await t.pumpAndSettle();
      expect(find.bySemanticsLabel('启动页，点击跳过'), findsNothing);
      c.signal();
      await t.pumpAndSettle();
      expect(find.byType(ThemePackSplashOverlay), findsNothing);
      expect(t.state(find.byType(MainPage)), same(main));
      expect(t.binding.hasScheduledFrame, isFalse);
    },
  );
  testWidgets('restoring startup theme preserves the mounted Navigator', (
    t,
  ) async {
    final c = controller({'splash_bg': 'splash.svg'})..restored = false;
    await t.pumpWidget(SwApp(themePackController: c));
    expect(find.byType(ThemePackSplashOverlay), findsNothing);
    final main = t.state(find.byType(MainPage));
    c.restored = true;
    c.signal();
    await t.pump();
    expect(find.byType(ThemePackSplashOverlay), findsOneWidget);
    expect(t.state(find.byType(MainPage)), same(main));
    await t.pumpAndSettle();
    expect(find.byType(ThemePackSplashOverlay), findsNothing);
    expect(t.state(find.byType(MainPage)), same(main));
  });
}
