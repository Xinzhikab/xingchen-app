import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/details.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/playback.dart';

void main() {
  test('同步拒绝过期换集、旧时钟与切房事件', () {
    final r = Room.parse({
      'id': 'A',
      'generation': 1,
      'playback': {'revision': 2, 'selectionVersion': 1, 'serverTime': 100},
    })!;
    for (final data in [
      {'revision': 1},
      {'revision': 2, 'serverTime': 90},
      {'selectionVersion': 0, 'revision': 4},
      {'roomId': 'B', 'revision': 4},
    ]) {
      expect(r.apply('playback-sync', data, envelope: false), same(r));
    }
    expect(
      r.apply('playback-command', {
        'roomId': 'A',
        'generation': 1,
        'payload': {'revision': 3, 'playbackRate': 1.5},
      }, envelope: true).playback['playbackRate'],
      1.5,
    );
    expect(
      positionKey('a', {'id': 'v1', 'episodeId': 'e'}),
      positionKey('a', {'id': 'v2', 'episodeId': 'e'}),
    );
  });
  testWidgets('320 宽详情切季切集及版本', (t) async {
    await t.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final files = [
      for (final s in [1, 2])
        for (final e in [1, 2])
          for (final v in [1, 2])
            {
              'work': 'show',
              'season': s,
              'episode': e,
              'title': 'S${s}E${e}V$v',
              'priority': v * 50,
            },
    ];
    await t.pumpWidget(
      MaterialApp(
        home: WorkDetails(
          item: LibraryEntry(files, {'title': '旅途'}),
          room: Room.parse({'id': 'A'})!,
          favorite: null,
          label: '收藏',
          onPlay: () {},
        ),
      ),
    );
    for (final label in ['第 2 季', '第 2 集', '版本 1 · S2E2V1']) {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }
    expect(find.text('版本 2 · S2E2V2'), findsOneWidget);
    expect(find.text('首选'), findsOneWidget);
  });
}
