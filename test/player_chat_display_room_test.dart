import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/player/player_chat_display.dart';
import 'package:sw_app/screens/room.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/widgets.dart';

void main() {
  final session = AppSession.I;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session.roomState = {'id': 'SYNTHETIC', 'type': 'normal'};
    session.me = {'username': 'self', 'displayName': '合成自己'};
    session.users = [];
    session.files = [];
    session.playback = {};
    session.socket = null;
    session.dio = null;
    session.baseUrl = '';
    session.sessionToken = null;
    session.danmaku = [];
    session.chat = [
      {'id': 'a', 'from': 'other', 'fromName': '合成对方', 'text': '对方内容'},
      {'id': 'b', 'from': 'self', 'fromName': '合成自己', 'text': '自己内容'},
      {'id': 'c', 'type': 'system', 'text': '成员进入房间'},
      {'id': 'd', 'type': 'system', 'text': '你已被禁言'},
      {'id': 'e', 'type': 'notice', 'text': '换片投票待处理'},
      {'id': 'f', 'type': 'announcement', 'text': '房间权限已更新'},
    ];
  });
  tearDown(() {
    session.chat = [];
    session.danmaku = [];
    session.users = [];
    session.roomState = {};
    session.me = {};
  });

  testWidgets(
    'all eight persisted combinations affect actual rows only; no messages lost on reentry',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 900);
      addTearDown(tester.view.reset);
      final messages = session.chat
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
      for (var bits = 0; bits < 8; bits++) {
        final preferences = ChatDisplayPreferences();
        await preferences.setAvatars(bits & 1 != 0);
        await preferences.setNicknames(bits & 2 != 0);
        await preferences.setSystemMessages(bits & 4 != 0);
        preferences.dispose();
        await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byType(UserAvatar),
          bits & 1 != 0 ? findsNWidgets(2) : findsNothing,
        );
        expect(
          find.text('合成对方'),
          bits & 2 != 0 ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('合成自己'),
          bits & 2 != 0 ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('成员进入房间'),
          bits & 4 != 0 ? findsOneWidget : findsNothing,
        );
        for (final text in ['对方内容', '自己内容', '你已被禁言', '换片投票待处理', '房间权限已更新']) {
          expect(find.text(text), findsOneWidget);
        }
        expect(session.chat, messages);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    },
  );

  testWidgets(
    '320px chat settings entry toggles real avatar rows and preserves draft',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 752);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
      await tester.pump();
      await tester.enterText(find.byType(TextField), '未发送草稿');
      tester.testTextInput.hide();
      await tester.tap(find.byTooltip('房间更多'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('聊天显示'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ChatDisplaySettings), findsOneWidget);
      await tester.tap(find.text('聊天头像'));
      await tester.pump();
      // Close only the settings sheet, without leaving the room.
      Navigator.of(tester.element(find.byType(ChatDisplaySettings))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(UserAvatar), findsNothing);
      expect(find.text('未发送草稿'), findsOneWidget);
      expect(find.text('换片投票 ›'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'explicit user channels named system/server survive hidden notices and danmaku merge',
    (tester) async {
      SharedPreferences.setMockInitialValues({'chat_display.system': false});
      session.chat = [
        {
          'id': 'user-system',
          'channel': 'chat-message',
          'roomId': 'SYNTHETIC',
          'from': 'system',
          'text': '真实用户系统同名',
        },
        {'id': 'notice', 'type': 'system', 'text': '成员进入房间'},
      ];
      session.danmaku = [
        {
          'id': 'user-server',
          'channel': 'danmaku',
          'roomId': 'SYNTHETIC',
          'from': 'server',
          'text': '真实弹幕服务同名',
        },
      ];
      await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('真实用户系统同名'), findsOneWidget);
      expect(find.text('真实弹幕服务同名'), findsOneWidget);
      expect(find.text('成员进入房间'), findsNothing);
      expect(session.chat.length, 2);
      expect(session.danmaku.length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
