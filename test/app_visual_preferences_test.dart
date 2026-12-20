import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart';

Widget _host(Widget child, {bool dark = true, bool contrast = false, bool glass = false}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(highContrast: contrast, disableAnimations: true),
        child: prism.Theme(
          data: buildPrismTheme(dark: dark),
          child: prism.LiquidGlassScope(enabled: glass, child: Center(child: child)),
        ),
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    AppThemeColor.setCoupleAccentMode(AppCoupleAccentMode.accents);
    AppThemeColor.setPureBlack(false);
    AppThemeColor.nightMode = false;
  });
  tearDown(() {
    AppThemeColor.setCoupleAccentMode(AppCoupleAccentMode.accents);
    AppThemeColor.setPureBlack(false);
    AppThemeColor.nightMode = false;
  });

  test('default, invalid values and cold restoration preserve persisted choice', () async {
    final defaults = AppVisualPreferences.forTesting();
    await defaults.load();
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.accents);
    expect(AppCoupleAccentMode.fromName('legacy'), AppCoupleAccentMode.accents);
    await defaults.setCoupleAccentMode(AppCoupleAccentMode.expanded);
    AppThemeColor.setCoupleAccentMode(AppCoupleAccentMode.none);
    await AppVisualPreferences.forTesting().load();
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.expanded);
    expect(AppCoupleAccentMode.values.map((e) => e.label), ['关闭', '点缀', '扩展']);
  });

  test('rapid edits refresh immediately, persist in order and beat pending load', () async {
    final preferences = AppVisualPreferences.forTesting();
    final load = preferences.load();
    final revision = AppThemeColor.revision.value;
    final first = preferences.setCoupleAccentMode(AppCoupleAccentMode.expanded);
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.expanded);
    expect(AppThemeColor.revision.value, greaterThan(revision));
    final second = preferences.setCoupleAccentMode(AppCoupleAccentMode.none);
    await Future.wait([load, first, second]);
    expect(AppThemeColor.coupleAccentMode, AppCoupleAccentMode.none);
    expect((await SharedPreferences.getInstance()).getString('couple_accent_mode'), 'none');
    expect(P.couple, P.primary);
    expect(P.coupleContainer, P.surface);
    expect(D.bg, Colors.black);
  });

  for (final dark in [false, true]) {
    testWidgets('couple surface reacts live with local theme dark=$dark', (tester) async {
      final preferences = AppVisualPreferences.forTesting();
      await tester.pumpWidget(_host(
        const AppCoupleSurface(child: Text('合成关系模块')),
        dark: dark,
      ));
      Color cardColor() => tester.widget<AppSquircleCard>(find.byType(AppSquircleCard)).color!;
      final accents = cardColor();
      await preferences.setCoupleAccentMode(AppCoupleAccentMode.expanded);
      await tester.pump();
      final expanded = cardColor();
      expect(expanded, isNot(accents));
      await preferences.setCoupleAccentMode(AppCoupleAccentMode.none);
      await tester.pump();
      expect(cardColor(), accents);
      final cs = buildPrismTheme(dark: dark).colorScheme;
      expect(DefaultTextStyle.of(tester.element(find.text('合成关系模块'))).style.color, cs.onSurface);
      final light = expanded.computeLuminance();
      final ink = cs.onSurface.computeLuminance();
      final values = [light, ink]..sort();
      expect((values.last + 0.05) / (values.first + 0.05), greaterThan(4.5));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('starfield follows light/dark and pure black without consuming taps', (tester) async {
    final key = GlobalKey();
    var taps = 0;
    Future<Color> pixel({required bool dark, bool contrast = false}) async {
      await tester.pumpWidget(_host(
        RepaintBoundary(
          key: key,
          child: SizedBox(width: 200, height: 300, child: AppStarfieldBackground(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => taps++,
              child: const SizedBox.expand(),
            ),
          )),
        ), dark: dark, contrast: contrast,
      ));
      await tester.pumpAndSettle();
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final color = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        final color = Color.fromARGB(bytes!.getUint8(3), bytes.getUint8(0), bytes.getUint8(1), bytes.getUint8(2));
        image.dispose();
        return color;
      });
      return color!;
    }
    final light = await pixel(dark: false);
    final dark = await pixel(dark: true);
    expect(light.computeLuminance(), greaterThan(dark.computeLuminance()));
    AppThemeColor.setPureBlack(true);
    expect(await pixel(dark: true), Colors.black);
    AppThemeColor.setPureBlack(false);
    expect(await pixel(dark: true, contrast: true), Colors.black);
    await tester.tap(find.byType(AppStarfieldBackground));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('high contrast glass uses solid fallback even with enabled scope', (tester) async {
    await tester.pumpWidget(_host(
      const AppGlassSurface(child: SizedBox(width: 80, height: 40)),
      contrast: true, glass: true,
    ));
    await tester.pumpAndSettle();
    expect(find.byType(prism.LiquidGlass), findsNothing);
    expect(find.byType(DecoratedBox), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
