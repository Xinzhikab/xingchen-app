import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/artwork.dart';

void main() {
  testWidgets('房间播放卡按当前文件换片并清除空选择', (tester) async {
    Future<void> show(String id) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomHomePage(
            room: Room.parse({
              'id': 'A',
              'files': [
                {'id': 1, 'title': '甲'},
                {'id': 2, 'title': '乙'},
                {'title': '空'},
              ],
              'playback': {'fileId': id},
            }),
            isAuthenticated: true,
            onJoinRoom: () {},
            onCardTap: () {},
            onLogin: () {},
          ),
        ),
      ),
    );
    for (final id in ['1', '2']) {
      await show(id);
      expect(
        tester
            .widget<PlaybackArtwork>(find.byType(PlaybackArtwork))
            .entry
            .title,
        id == '1' ? '甲' : '乙',
      );
    }
    await show('');
    expect(find.byType(PlaybackArtwork), findsNothing);
  });
}
