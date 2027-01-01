import 'dart:ui' show Tristate;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/pages/video/episode_selection_panel.dart';
import 'package:xingchen/kazumi/modules/roads/road_module.dart';

void main() {
  for (final count in [3, 65]) {
    testWidgets('窄屏原版选集与定位 $count 集', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 360);
      addTearDown(t.view.reset);
      final key = GlobalKey<EpisodeSelectionPanelState>();
      final names = List.generate(count, (i) => '剧集编号 ${i + 1}');
      (int, int)? selected;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSelectionPanel(
              key: key,
              title: '旅程',
              roads: [Road(name: '房间', data: names, identifier: names)],
              selectedRoad: 0,
              selectedEpisode: count,
              downloads: const {},
              onEpisodeSelected: (episode, road) => selected = (episode, road),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      if (count == 3) {
        await t.tap(find.text(names.first));
        await t.pumpAndSettle();
        expect(selected, (1, 0));
      } else {
        key.currentState!.revealCurrentEpisode();
        await t.pumpAndSettle();
        expect(find.text(names.last).hitTestable(), findsOneWidget);
      }
      expect(t.takeException(), isNull);
    });
  }

  for (final size in [const Size(390, 700), const Size(320, 340)]) {
    testWidgets('多季直接切换，定位回播放季并滚到当前集 $size', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = size;
      addTearDown(t.view.reset);
      final roads = List.generate(15, (i) {
        final episodes = List.generate(
          i == 13 ? 97 : 3,
          (n) => i == 13 ? '第${n + 1}集' : '${i + 1}季第${n + 1}集',
        );
        return Road(name: '第 ${i + 1} 季', data: episodes, identifier: episodes);
      });
      (int, int)? selected;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeSelectionPanel(
              title: '旅程',
              roads: roads,
              selectedRoad: 13,
              selectedEpisode: 90,
              downloads: const {},
              onEpisodeSelected: (episode, road) => selected = (episode, road),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      Finder chip(int index) => find.descendant(
        of: find.byKey(ValueKey('road-tab-$index')),
        matching: find.byType(ChoiceChip),
      );
      expect(chip(13).hitTestable(), findsOneWidget);
      expect(t.widget<ChoiceChip>(chip(13)).selected, isTrue);
      final other = chip(14);
      await t.ensureVisible(other);
      await t.tap(other);
      await t.pumpAndSettle();
      expect(t.widget<ChoiceChip>(other).selected, isTrue);
      expect(t.widget<ChoiceChip>(chip(13)).selected, isFalse);
      expect(t.widget<ChoiceChip>(chip(13)).avatar, isA<Icon>());
      await t.tap(find.text('15季第2集'));
      expect(selected, (2, 14));
      await t.tap(find.byTooltip('定位当前集'));
      await t.pumpAndSettle();
      expect(chip(13).hitTestable(), findsOneWidget);
      expect(t.widget<ChoiceChip>(chip(13)).selected, isTrue);
      expect(find.text('第90集').hitTestable(), findsOneWidget);
      final semantics = t.ensureSemantics();
      final playing = find.byKey(const ValueKey('grid-ep-13-90'));
      expect(
        t.getSemantics(playing).flagsCollection.isSelected,
        Tristate.isTrue,
      );
      semantics.dispose();
      expect(t.takeException(), isNull);
    });
  }

  for (final brightness in Brightness.values) {
    testWidgets('选集工具栏仅在滚动重叠时显示表面底色与边框 $brightness', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(320, 340);
      addTearDown(t.view.reset);
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: EpisodeSelectionPanel(
              title: '旅程',
              roads: [
                Road(
                  name: '第一季',
                  data: List.generate(100, (i) => '第${i + 1}集'),
                  identifier: List.generate(100, (i) => '第${i + 1}集'),
                ),
              ],
              selectedRoad: 0,
              selectedEpisode: 1,
              downloads: const {},
              onEpisodeSelected: (_, _) {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final toolbar = find.byKey(const ValueKey('episode-pinned-toolbar'));
      BoxDecoration decoration() =>
          t
                  .widget<DecoratedBox>(
                    find.descendant(
                      of: toolbar,
                      matching: find.byType(DecoratedBox),
                    ),
                  )
                  .decoration
              as BoxDecoration;
      expect(decoration().color, Colors.transparent);
      expect(decoration().border, isNull);
      final colors = Theme.of(t.element(toolbar)).colorScheme;
      final list = find.byWidgetPredicate(
        (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
      );
      await t.drag(list, const Offset(0, -420));
      await t.pumpAndSettle();
      expect(t.state<ScrollableState>(list).position.pixels, greaterThan(0));
      expect(decoration().color, colors.surface);
      expect(decoration().color, isNot(Colors.transparent));
      expect(
        (decoration().border! as Border).bottom.color,
        colors.outlineVariant.withValues(alpha: 0.45),
      );
      // Returning to the top restores transparent wallpaper without a divider.
      await t.drag(list, const Offset(0, 1000));
      await t.pumpAndSettle();
      expect(decoration().color, Colors.transparent);
      expect(decoration().border, isNull);
    });
  }
}
