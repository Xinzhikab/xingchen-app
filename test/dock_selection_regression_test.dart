import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/navigation_dock.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:sw_app/app_theme_color.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart';

void main() {
  for (final mode in AppLiquidGlassMode.values) {
    testWidgets('Dock has one moving selection, chrome stays fixed: ${mode.name}', (tester) async {
      AppThemeColor.nightMode = true;
      AppThemeColor.setPureBlack(false);
      addTearDown(() => AppThemeColor.nightMode = false);
      var selected = 0;
      Widget host(double width, TextDirection direction, double scale) => MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Directionality(
            textDirection: direction,
            child: prism.Theme(
              data: buildPrismTheme(dark: true),
              child: prism.LiquidGlassScope(
                enabled: mode.enabled,
                quality: mode.quality ?? prism.LiquidGlassQuality.standard,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: SizedBox(width: width, child: StatefulBuilder(
                    builder: (_, setState) => CapsuleTabBar(
                      index: selected,
                      onChanged: (value) => setState(() => selected = value),
                    ),
                  )),
                ),
              ),
            ),
          ),
        ),
      );
      Future<List<int>> chromePixels() async {
        final paint = tester.widgetList<CustomPaint>(find.byType(CustomPaint))
            .singleWhere((w) => w.foregroundPainter.runtimeType.toString() == '_DockChromePainter');
        final size = tester.getSize(find.byWidget(paint));
        final recorder = ui.PictureRecorder();
        paint.foregroundPainter!.paint(Canvas(recorder), size);
        final picture = recorder.endRecording();
        final image = await picture.toImage(size.width.ceil(), size.height.ceil());
        final bytes = (await image.toByteData())!.buffer.asUint8List().toList();
        image.dispose();
        picture.dispose();
        return bytes;
      }
      for (final size in [(360.0, TextDirection.ltr, 1.0), (320.0, TextDirection.rtl, 1.8)]) {
        await tester.pumpWidget(host(size.$1, size.$2, size.$3));
        await tester.pumpAndSettle();
        final before = await tester.runAsync(chromePixels);
        await tester.tap(find.text('我的').first);
        await tester.pumpAndSettle();
        expect(selected, 3);
        expect(tester.widget<prism.NavigationDock>(find.byType(prism.NavigationDock)).selectedIndex, 3);
        final after = await tester.runAsync(chromePixels);
        // Decorator must never paint its own differently positioned selection.
        expect(after, orderedEquals(before!));
        await tester.tap(find.text('片库').first);
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(tester.takeException(), isNull);
      }
    });
  }
}
