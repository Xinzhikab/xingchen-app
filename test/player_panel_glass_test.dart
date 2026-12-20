import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/liquid_glass.dart' as prism;
import 'package:prism_ui/measure.dart' as prism;
import 'package:prism_ui/theme_data.dart' as prism;
import 'package:sw_app/player/player_panel_surface.dart';
import 'package:sw_app/player/player_settings_panel.dart';
import 'package:sw_app/player/player_seek_button.dart';
import 'package:sw_app/player/player_subtitle_sheets.dart';
import 'package:sw_app/player/video_scale_mode.dart';
import 'package:sw_app/theme.dart';

Widget host(Widget child, int mode, {double keyboard = 0}) => MaterialApp(
  builder: (context, content) => MediaQuery(
    data: MediaQuery.of(context).copyWith(
      viewInsets: EdgeInsets.only(bottom: keyboard),
      padding: const EdgeInsets.only(top: 24, right: 18, bottom: 12),
    ),
    child: prism.Theme(
      data: buildPrismTheme(dark: false),
      child: Builder(
        builder: (context) => prism.MeasureScope(
          measure: prism.Measure.of(context, 1),
          child: prism.LiquidGlassScope(
            enabled: mode > 0,
            quality: mode == 2
                ? prism.LiquidGlassQuality.ultra
                : prism.LiquidGlassQuality.standard,
            child: prism.LiquidGlassHost(enabled: mode > 0, child: content!),
          ),
        ),
      ),
    ),
  ),
  home: Scaffold(body: child),
);

void checkSurface(WidgetTester tester, int mode) {
  final surface = find.byType(PlayerPanelSurface);
  expect(surface, findsOneWidget);
  expect(
    find.descendant(of: surface, matching: find.byType(BackdropFilter)),
    findsNothing,
  );
  final glass = find.descendant(
    of: surface,
    matching: find.byType(prism.LiquidGlass),
  );
  if (mode == 0) {
    // Buttons can have their own fallback surfaces. Inspect the panel itself.
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: surface, matching: find.byType(DecoratedBox)).first,
    );
    expect((box.decoration as ShapeDecoration).color, const Color(0xFF121216));
    expect(glass, findsNothing);
  } else {
    final pane = tester.widget<prism.LiquidGlass>(glass.first);
    expect(pane.style.tint.computeLuminance(), lessThan(0.15));
    expect(
      prism.LiquidGlassScope.qualityOf(tester.element(glass.first)),
      mode == 2
          ? prism.LiquidGlassQuality.ultra
          : prism.LiquidGlassQuality.standard,
    );
  }
}

void main() {
  testWidgets(
    'open panel preserves input, focus and scroll across Scope modes',
    (tester) async {
      EditableTextState? inputState;
      ScrollableState? listState;
      double? scrollOffset;
      for (final mode in [0, 1, 2, 0]) {
        await tester.pumpWidget(
          host(
            prism.Theme(
              data: buildPrismTheme(dark: true),
              child: Center(
                child: SizedBox(
                  width: 280,
                  height: 200,
                  child: PlayerPanelSurface(
                    shape: P.squircle(P.rSheet),
                    child: Column(
                      children: [
                        const TextField(),
                        Expanded(
                          child: ListView.builder(
                            key: const ValueKey('panel-list'),
                            itemExtent: 40,
                            itemCount: 30,
                            itemBuilder: (_, index) => Text('条目 $index'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            mode,
          ),
        );
        await tester.pump();
        checkSurface(tester, mode);
        final currentInput = tester.state<EditableTextState>(
          find.byType(EditableText),
        );
        final currentList = tester.state<ScrollableState>(
          find.descendant(
            of: find.byKey(const ValueKey('panel-list')),
            matching: find.byType(Scrollable),
          ),
        );
        if (inputState == null) {
          await tester.enterText(find.byType(TextField), '保留搜索词');
          await tester.drag(
            find.byKey(const ValueKey('panel-list')),
            const Offset(0, -160),
          );
          await tester.pumpAndSettle();
          inputState = currentInput;
          listState = currentList;
          scrollOffset = currentList.position.pixels;
          expect(scrollOffset, greaterThan(0));
        } else {
          expect(currentInput, same(inputState));
          expect(currentList, same(listState));
          expect(currentInput.widget.controller.text, '保留搜索词');
          expect(currentInput.widget.focusNode.hasFocus, isTrue);
          expect(currentList.position.pixels, scrollOffset);
        }
      }
    },
  );
  for (final mode in [0, 1, 2]) {
    testWidgets(
      'real seek buttons mode $mode preserve touch targets and callbacks',
      (tester) async {
        var backward = 0;
        var forward = 0;
        await tester.pumpWidget(
          host(
            Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PlayerSeekButton(
                    icon: Icons.fast_rewind_rounded,
                    label: '15s',
                    size: 44,
                    tooltip: '快退 15 秒',
                    onTap: () => backward++,
                  ),
                  PlayerSeekButton(
                    icon: Icons.fast_forward_rounded,
                    label: '15s',
                    size: 44,
                    tooltip: '快进 15 秒',
                    onTap: () => forward++,
                  ),
                ],
              ),
            ),
            mode,
          ),
        );
        await tester.pump();
        final buttons = find.byType(PlayerSeekButton);
        expect(tester.getSize(buttons.first), const Size(52, 52));
        expect(
          find.descendant(
            of: buttons.first,
            matching: find.byType(prism.LiquidGlass),
          ),
          mode == 0 ? findsNothing : findsOneWidget,
        );
        await tester.tapAt(
          tester.getTopLeft(buttons.first) + const Offset(1, 1),
        );
        await tester.tap(find.byTooltip('快进 15 秒'));
        expect([backward, forward], [1, 1]);
        expect(tester.takeException(), isNull);
      },
    );
    for (final size in [const Size(800, 400), const Size(280, 600)]) {
      testWidgets('settings mode $mode at $size keeps controls usable', (
        tester,
      ) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        var closed = 0;
        VideoScaleMode? selected;
        await tester.pumpWidget(
          host(
            PlayerSettingsPanel(
              scaleMode: VideoScaleMode.contain,
              onScaleMode: (value) => selected = value,
              qualityLabel: '自动',
              onQuality: () {},
              rateLabel: '1.0x',
              onRate: () {},
              danmakuOn: true,
              onDanmakuToggle: () {},
              onDanmakuSettings: () {},
              onTrack: () {},
              onSubtitle: () {},
              onInfo: () {},
              onScreenshot: () {},
              onClose: () => closed++,
              episodesBuilder: (_) => const Text('测试选集'),
            ),
            mode,
            keyboard: 60,
          ),
        );
        await tester.pumpAndSettle();
        checkSurface(tester, mode);
        final rect = tester.getRect(find.byType(PlayerPanelSurface));
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.bottom, size.height - 60);
        await tester.tap(find.text('拉伸'));
        expect(selected, VideoScaleMode.fill);
        await tester.ensureVisible(find.text('选集'));
        await tester.tap(find.text('选集'));
        await tester.pumpAndSettle();
        expect(find.text('测试选集'), findsOneWidget);
        await tester.tap(find.byTooltip('返回'));
        await tester.pumpAndSettle();
        expect(find.text('画面尺寸'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭'));
        expect(closed, 1);
        expect(tester.takeException(), isNull);
      });
    }
    for (final size in [
      const Size(800, 400),
      const Size(300, 640),
      const Size(320, 280),
    ]) {
      testWidgets(
        'adaptive subtitle mode $mode at $size avoids keyboard and closes',
        (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          double? offset;
          await tester.pumpWidget(
            host(
              Builder(
                builder: (context) => TextButton(
                  onPressed: () => showAdaptivePlayerPanel<void>(
                    context,
                    builder: (ctx) => SyncOffsetView(
                      subDelay: 0,
                      audioDelay: 0,
                      onChanged: ({sub, audio}) => offset = sub,
                      onClose: () => Navigator.pop(ctx),
                    ),
                  ),
                  child: const Text('打开'),
                ),
              ),
              mode,
              keyboard: 60,
            ),
          );
          await tester.tap(find.text('打开'));
          await tester.pumpAndSettle();
          checkSurface(tester, mode);
          final rect = tester.getRect(find.byType(PlayerPanelSurface));
          expect(rect.left, greaterThanOrEqualTo(0));
          expect(rect.right, lessThanOrEqualTo(size.width));
          expect(rect.bottom, lessThanOrEqualTo(size.height - 60));
          if (size.height > 300) {
            final step = find.text('+0.1s').first;
            await tester.ensureVisible(step);
            await tester.tap(step);
            expect(offset, 0.1);
          }
          await tester.tap(find.byIcon(Icons.close_rounded));
          await tester.pumpAndSettle();
          expect(find.byType(PlayerPanelSurface), findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
