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
      final names = List.generate(count, (i) => '剧集编号 ' + (i + 1).toString());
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
}
