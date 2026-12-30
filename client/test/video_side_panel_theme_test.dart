import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/pages/player/room_chat_panel.dart';
import 'package:xingchen/kazumi/pages/video/video_page.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';
import 'package:xingchen/room.dart';

void main() {
  testWidgets('浅色主题横屏全屏侧边栏的聊天室背景使用局部深色表面', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(920, 360);
    addTearDown(tester.view.reset);
    final chat = RoomChatPanel(
      auth: AuthService.forTest(const MethodChannel('test/panel')),
      room: Room.parse({'id': 'TEST'})!,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: VideoSidePanel(
            fullscreen: true,
            disableAnimations: true,
            child: buildVideoTabSurface(child: chat),
          ),
        ),
      ),
    );
    final panel = find.byType(VideoSidePanel);
    expect(Theme.of(tester.element(panel)).brightness, Brightness.light);
    tester.state<VideoSidePanelState>(panel).toggle();
    await tester.pumpAndSettle();
    final surface = find.descendant(
      of: panel,
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && identical(w.child, chat),
      ),
    );
    final color = tester.widget<ColoredBox>(surface).color;
    expect(
      color,
      Theme.of(tester.element(find.byWidget(chat))).colorScheme.surface,
    );
    expect(ThemeData.estimateBrightnessForColor(color), Brightness.dark);
    expect(find.text('还没有聊天室消息'), findsOneWidget);
  });
}
