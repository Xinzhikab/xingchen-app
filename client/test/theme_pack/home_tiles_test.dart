import 'dart:io';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/theme_pack/theme_pack_controller.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_scope.dart';
import 'package:xingchen/theme_pack/theme_pack_widgets.dart';

import 'fixtures.dart';

const _tiles = [
  (
    '房间成员',
    'members',
    Icons.group_outlined,
    'assets/on.svg',
    'assets/light/wave.png',
  ),
  (
    '观影相册',
    'album',
    Icons.photo_library_outlined,
    'assets/tile.png',
    'assets/dark/wave.png',
  ),
  ('直播', 'live', Icons.live_tv_outlined, 'assets/off.svg', 'preview.png'),
  (
    '观影日历',
    'calendar',
    Icons.event_available_outlined,
    'preview.png',
    'assets/tile.png',
  ),
];

class _TileController extends ThemePackController {
  _TileController(Map<String, String> assets)
    : manifest = ThemePackManifest.fromJson({
        ...fields,
        'assets': assets,
        'surfaces': {
          'cardRadius': 17,
          'cardBorderColor': '#345678',
          'cardBorderWidth': 2,
          'cardOpacity': .7,
          'homeBgFit': 'repeat',
        },
      }),
      files = {
        for (final path in assets.values)
          path: File('../themes/TEMPLATE/$path'),
      };

  final ThemePackManifest manifest;
  final Map<String, File> files;

  @override
  ResolvedThemePack resolve(Brightness brightness) =>
      manifest.resolve(brightness, files: files);
}

Finder _card(String title) => find
    .ancestor(
      of: find.text(title),
      matching: find.byWidgetPredicate(
        (w) => w is Material && w.shape is RoundedRectangleBorder,
      ),
    )
    .first;

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('首页四卡换肤保留布局和点击，缺图时回退 ($brightness)', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(360, 800);
      addTearDown(t.view.reset);
      var joins = 0;
      final home = MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: Scaffold(
          body: RoomHomePage(
            room: null,
            isAuthenticated: false,
            onJoinRoom: () => joins++,
            onCardTap: () {},
            onLogin: () {},
          ),
        ),
      );
      Future<void> mount(Map<String, String>? assets) async {
        final controller = assets == null
            ? ThemePackController()
            : _TileController(assets);
        addTearDown(controller.dispose);
        await t.pumpWidget(ThemePackScope(controller: controller, child: home));
        await t.pumpAndSettle();
      }

      void expectDefault() {
        for (final (title, _, icon, _, _) in _tiles) {
          final card = _card(title);
          final material = t.widget<Material>(card);
          expect(
            material.color,
            Theme.of(t.element(card)).colorScheme.surfaceContainerLow,
          );
          expect(
            (material.shape! as RoundedRectangleBorder).borderRadius,
            BorderRadius.circular(20),
          );
          expect(
            find.descendant(of: card, matching: find.byIcon(icon)),
            findsOneWidget,
          );
          expect(
            find.descendant(of: card, matching: find.byType(ThemePackImage)),
            findsNothing,
          );
        }
      }

      await mount(null);
      expectDefault();
      final bounds = {
        for (final tile in _tiles) tile.$1: t.getRect(find.text(tile.$1)),
      };
      const shared = 'assets/wave.png';
      await mount({
        'home_tile_bg': shared,
        for (final tile in _tiles) 'home_tile_${tile.$2}_bg': tile.$5,
        for (final tile in _tiles) 'home_tile_${tile.$2}_icon': tile.$4,
      });
      for (final (title, _, icon, path, background) in _tiles) {
        final card = _card(title);
        final material = t.widget<Material>(card);
        final shape = material.shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(17));
        expect(
          shape.side,
          const BorderSide(color: Color(0xff345678), width: 2),
        );
        expect(material.clipBehavior, Clip.antiAlias);
        expect(t.getRect(find.text(title)), bounds[title]);
        expect(
          find.descendant(of: card, matching: find.byIcon(icon)),
          findsNothing,
        );
        final images = find.descendant(
          of: card,
          matching: find.byType(ThemePackImage),
        );
        expect(images, findsNWidgets(2));
        final bg = t.widget<ThemePackImage>(images.first);
        expect(bg.file.path, endsWith('/$background'));
        expect(bg.fit, ThemePackFit.cover);
        expect(t.getRect(images.first), t.getRect(card));
        final opacity = find.ancestor(
          of: images.first,
          matching: find.byType(Opacity),
        );
        expect(t.widget<Opacity>(opacity.first).opacity, .7);
        final overlay = t.widget<DecoratedBox>(
          find
              .ancestor(of: images.first, matching: find.byType(DecoratedBox))
              .first,
        );
        expect(overlay.position, DecorationPosition.foreground);
        final gradient =
            (overlay.decoration as BoxDecoration).gradient! as LinearGradient;
        expect(gradient.end, Alignment.bottomLeft);
        expect(gradient.colors.last.a, greaterThan(gradient.colors.first.a));
        expect(
          gradient.colors.last.computeLuminance() > .5,
          brightness == Brightness.light,
        );
        final custom = t.widget<ThemePackImage>(images.last);
        expect(custom.file.path, endsWith('/$path'));
        expect(custom.fit, ThemePackFit.contain);
        final picture = find.descendant(
          of: images.last,
          matching: find.byType(path.endsWith('.svg') ? SvgPicture : Image),
        );
        expect(picture, findsOneWidget);
      }
      await t.tap(find.text('房间成员'));
      expect(joins, 1);
      await mount({'home_tile_bg': shared});
      for (final (title, _, icon, _, _) in _tiles) {
        final card = _card(title);
        final image = t.widget<ThemePackImage>(
          find.descendant(of: card, matching: find.byType(ThemePackImage)),
        );
        expect(image.file.path, endsWith('/$shared'));
        expect(
          find.descendant(of: card, matching: find.byIcon(icon)),
          findsOneWidget,
        );
      }
      await mount(null);
      expectDefault();
    });
  }
}
