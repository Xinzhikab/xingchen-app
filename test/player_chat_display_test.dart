import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/player/player_chat_display.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  test('load cannot overwrite a user edit and rapid changes persist in order', () async {
    final preferences = ChatDisplayPreferences();
    final loading = preferences.load();
    final writes = [preferences.setAvatars(false), preferences.setAvatars(true),
      preferences.setNicknames(false)];
    await loading;
    await Future.wait(writes);
    final reloaded = ChatDisplayPreferences();
    await reloaded.load();
    expect([preferences.avatars, preferences.nicknames], [true, false]);
    expect([reloaded.avatars, reloaded.nicknames], [true, false]);
    preferences.dispose(); reloaded.dispose();
  });
  test(
    'defaults on, persists combinations and reloads without message storage',
    () async {
      final first = ChatDisplayPreferences();
      await first.load();
      expect(
        [first.avatars, first.nicknames, first.systemMessages],
        [true, true, true],
      );
      await first.setAvatars(false);
      await first.setNicknames(false);
      await first.setSystemMessages(false);
      final second = ChatDisplayPreferences();
      await second.load();
      expect(
        [second.avatars, second.nicknames, second.systemMessages],
        [false, false, false],
      );
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().where((k) => k.startsWith('chat_display.')).length,
        3,
      );
      first.dispose();
      second.dispose();
    },
  );
  test(
    'hidden routine notices never hide required operations or user chat',
    () async {
      final prefs = ChatDisplayPreferences();
      await prefs.setSystemMessages(false);
      expect(prefs.visible({'type': 'system', 'text': '成员进入房间'}), isFalse);
      for (final m in [
        {'type': 'system', 'text': '你已被禁言'},
        {'type': 'notice', 'text': '换片投票已发起'},
        {'type': 'announcement', 'text': '房间权限变化'},
        {'type': 'system', 'action': 'confirm', 'text': '请确认'},
        {'type': 'selection-vote', 'text': 'decision'},
        {'type': 'text', 'from': 'user', 'text': '成员进入房间'},
        {'channel': 'chat-message', 'from': 'system', 'text': '普通用户内容'},
        {'channel': 'danmaku', 'from': 'server', 'text': '普通弹幕内容'},
      ]) {
        expect(prefs.visible(m), isTrue);
      }
      prefs.dispose();
    },
  );
  testWidgets(
    'reusable panel has three accessible switches on narrow large text',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      final prefs = ChatDisplayPreferences();
      await prefs.load();
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.4)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: ChatDisplaySettings(preferences: prefs),
              ),
            ),
          ),
        ),
      );
      for (final title in ['聊天头像', '聊天昵称', '系统消息']) {
        expect(find.text(title), findsOneWidget);
        await tester.tap(find.text(title));
        await tester.pump();
      }
      expect(
        [prefs.avatars, prefs.nicknames, prefs.systemMessages],
        [false, false, false],
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      prefs.dispose();
    },
  );
}
