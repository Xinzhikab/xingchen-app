import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/player_panel.dart';
import 'package:xingchen/room.dart';

void main() {
  testWidgets('窄屏按季选集、分段、同集换源、定位及房间成员', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 360);
    addTearDown(t.view.reset);
    final fileRows = [
      for (final i in List.generate(65, (i) => i))
        {
          'id': 'f$i',
          'work': 'w',
          'workTitle': '旅程',
          'season': i == 0 ? '00' : '01',
          'episode': i == 0 ? 1 : i,
          'title': '版本A$i',
        },
      {'id': 'b', 'work': 'w', 'season': '01', 'episode': 61, 'title': '版本B'},
    ];
    final room = Room.parse({
      'id': 'AB',
      'files': fileRows,
      'playback': {'fileId': 'f61'},
      'users': [
        {'username': '小星', 'isOwner': true},
      ],
    })!;
    Map? chosen;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerPanel(
            room: room,
            items: room.files,
            live: false,
            select: (file) => chosen = file,
          ),
        ),
      ),
    );
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    expect(find.text('共 64 集'), findsOneWidget);
    expect(find.text('61'), findsOneWidget);
    expect(find.text('2 版本'), findsOneWidget);
    await tap(find.text('61'));
    await tap(find.text('版本B'));
    expect(chosen?['id'], 'b');
    await tap(find.text('1–30'));
    expect(find.text('1'), findsOneWidget);
    await tap(find.byTooltip('切换季'));
    await tap(find.text('特别篇').last);
    expect(find.text('共 1 集'), findsOneWidget);
    await tap(find.byTooltip('定位当前集'));
    expect(find.text('61'), findsOneWidget);
    await tap(find.text('房间'));
    expect(find.text('小星'), findsOneWidget);
    expect(find.text('房主'), findsOneWidget);
  });
  testWidgets('定位当前集滚到长列表末尾', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(320, 300);
    addTearDown(t.view.reset);
    final room = Room.parse({
      'id': 'A',
      'playback': {'fileId': 'f30'},
      'files': [
        for (var i = 1; i <= 30; i++)
          {'id': 'f$i', 'episode': i, 'title': '第 $i 集'},
      ],
    })!;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PlayerPanel(
            room: room,
            items: room.files,
            live: false,
            select: (_) {},
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('切换为列表视图'));
    await t.pumpAndSettle();
    final target = find.byKey(const ValueKey(('pick', 'f30')));
    expect(t.getTopLeft(target).dy, greaterThan(300));
    await t.tap(find.byTooltip('定位当前集'));
    await t.pumpAndSettle();
    expect(t.getBottomRight(target).dy, lessThanOrEqualTo(300));
  });
}
