import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/room.dart';
import 'package:sw_app/screens/player/player_page.dart';
import 'package:sw_app/session.dart';

void main() {
  final session = AppSession.I;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session.roomState = {'id': 'SYNTHETIC', 'type': 'normal'};
    session.me = {'username': 'synthetic'};
    session.files = [];
    session.playback = {};
    session.socket = null;
    session.dio = null;
    session.baseUrl = '';
    session.sessionToken = null;
  });
  tearDown(() {
    session.roomState = {};
    session.me = {};
  });
  for (final size in [const Size(360, 752), const Size(320, 640), const Size(800, 360)]) {
    testWidgets('reference room $size keeps empty state honest, tools reachable and draft intact', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
      await tester.pump();
      expect(find.text('房间聊天'), findsOneWidget);
      expect(find.text('发一句同步飘过画面'), findsNothing);
      expect(find.text('打个招呼'), findsNothing);
      expect(find.text('还没有消息，聊聊正在看的画面吧'), findsOneWidget);
      expect(find.text('💖'), findsNothing);
      if (size.width < size.height) {
        expect(tester.getSize(find.byType(PlayerPage)).height, closeTo(size.width * 9 / 16, .1));
        expect(tester.getTopLeft(find.text('房间聊天')).dy, greaterThan(size.width * 9 / 16));
      }
      expect(find.byTooltip('语音与视频'), findsOneWidget);
      expect(find.text('换片投票 ›'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '本机草稿');
      await tester.tap(find.byTooltip('表情与附件'));
      await tester.pump();
      expect(find.text('💖'), findsOneWidget);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      await tester.tap(find.byTooltip('收起表情与附件'));
      await tester.pump();
      expect(find.text('本机草稿'), findsOneWidget);
      expect(find.text('💖'), findsNothing);
      // Dismiss synthetic keyboard before opening a menu.
      tester.testTextInput.hide();
      await tester.pump();
      await tester.tap(find.byTooltip('播放工具'));
      // The uninitialized video has an intentional repeating loading ticker.
      // Advance the menu transition without waiting for playback to settle.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('播放设置'), findsOneWidget);
      expect(find.text('音轨'), findsOneWidget);
      expect(find.text('字幕'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}
