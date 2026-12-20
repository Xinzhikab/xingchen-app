import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/player/player_gesture_preferences.dart';
import 'package:sw_app/player/player_interaction_surface.dart';
import 'package:sw_app/player/player_room_danmaku_preferences.dart';
import 'package:sw_app/screens/room.dart';
import 'package:sw_app/screens/player/player_page.dart';
import 'package:sw_app/session.dart';

void main() {
  final s = AppSession.I;
  setUp(() {
    SharedPreferences.setMockInitialValues({
      PlayerGesturePreferences.storageKey: jsonEncode({
        'sensitivity': 2,
        'doubleTapSeconds': 25,
        'holdRate': 2.5,
      }),
    });
    s.roomState = {'id': 'SYNTHETIC', 'type': 'normal'};
    s.me = {'username': 'synthetic'};
    s.users = [];
    s.files = [];
    s.playback = {};
    s.chat = [];
    s.danmaku = [];
    s.socket = null;
    s.dio = null;
    s.baseUrl = '';
    s.sessionToken = null;
  });
  tearDown(() {
    s.roomState = {};
    s.me = {};
    s.chat = [];
    s.danmaku = [];
  });
  testWidgets(
    'room reentry applies persisted gesture settings to player; hold remains capability gated',
    (tester) async {
      for (var entry = 0; entry < 2; entry++) {
        await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 30));
        final page = tester.widget<PlayerPage>(find.byType(PlayerPage));
        expect(
          [
            page.interactionOptions!.sensitivity,
            page.interactionOptions!.doubleTapSeconds,
            page.interactionOptions!.holdRate,
          ],
          [entry == 0 ? 2 : 2.5, 25, 2.5],
        );
        expect(page.onTemporaryRateStart, isNull);
        await tester.tap(find.byTooltip('房间更多'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('房间设置'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        final label = find.text(entry == 0 ? '手势灵敏度 · 2.0' : '手势灵敏度 · 2.5');
        await tester.ensureVisible(label);
        await tester.pump();
        expect(label, findsOneWidget);
        if (entry == 0) {
          final section = find.ancestor(of: label, matching: find.byType(Column)).first;
          final slider = tester.widget<Slider>(find.descendant(of: section, matching: find.byType(Slider)).first);
          slider.onChanged!(2.5);
          await tester.pump();
          expect(tester.widget<PlayerPage>(find.byType(PlayerPage)).interactionOptions!.sensitivity, 2.5);
        }
        final rate = find.text('长按速率 · 2.5');
        await tester.ensureVisible(rate);
        await tester.pump();
        expect(find.textContaining('当前房间未提供临时倍速能力'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.pump();
      }
    },
  );

  testWidgets(
    'room fly toggle shares player/settings state; disabled messages remain in chat and never replay',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      PlayerPage page() => tester.widget<PlayerPage>(find.byType(PlayerPage));
      page().onDanmakuToggle();
      await tester.pump();
      expect(page().danmakuOn, isFalse);
      s.chat = [
        {
          'id': 'closed',
          'from': 'someone',
          'text': '关闭期间消息',
          'channel': 'chat-message',
        },
      ];
      // Synthetic event delivery through the existing session listener.
      // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
      s.notifyListeners();
      await tester.pump(const Duration(milliseconds: 100));
      page().onDanmakuToggle();
      await tester.pump();
      expect(page().danmakuOn, isTrue);
      expect(
        find.descendant(
          of: find.byType(PlayerPage),
          matching: find.text('关闭期间消息'),
        ),
        findsNothing,
      );
      expect(find.text('关闭期间消息'), findsOneWidget);
      s.danmaku = [{'id': 'fresh', 'from': 'someone',
        'text': '新开启消息', 'channel': 'danmaku'}];
      // ignore: invalid_use_of_visible_for_testing_member, invalid_use_of_protected_member
      s.notifyListeners();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.descendant(of: find.byType(PlayerPage), matching: find.text('新开启消息')), findsOneWidget);
      expect(find.descendant(of: find.byType(PlayerPage), matching: find.text('关闭期间消息')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(RoomDanmakuPreferences.storageKey), isTrue);
      // Turn off once more and reopen the page, proving the player consumes disk preference.
      page().onDanmakuToggle();
      await tester.pump();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pumpWidget(const MaterialApp(home: RoomScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(page().danmakuOn, isFalse);
      expect(s.chat.length, 1);
      expect(s.danmaku.length, 1);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'restored options drive real double tap, sensitivity and hold release, capability still blocks hold',
    (tester) async {
      final prefs = PlayerGesturePreferences();
      await prefs.load();
      final seeks = <double>[], rates = <double>[], drags = <double>[];
      Future<void> surface(bool capability) => tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 300,
              child: PlayerInteractionSurface(
                options: prefs.options,
                playbackRate: 1.25,
                temporaryRateEnabled: capability,
                onSeekStart: () {},
                onSeekUpdate: drags.add,
                onSeekEnd: (_) {},
                onSeekBy: seeks.add,
                onRate: rates.add,
                onBrightness: (_) {},
                onVolume: (_) {},
                onFullscreen: () {},
                onZoom: (_) {},
                onTap: () {},
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ),
      );
      await surface(true);
      final center = tester.getCenter(find.byType(PlayerInteractionSurface));
      await tester.tapAt(center + const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(center + const Offset(100, 0));
      await tester.pump(const Duration(milliseconds: 350));
      expect(seeks, [25]);
      final drag = await tester.startGesture(center);
      await drag.moveBy(const Offset(30, 0));
      await drag.moveBy(const Offset(40, 0));
      await drag.up();
      expect(drags.last, 80);
      final hold = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      expect(rates.last, 2.5);
      await hold.up();
      expect(rates.last, 1.25);
      await tester.pump(const Duration(milliseconds: 350));
      final count = rates.length;
      await surface(false);
      final blocked = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      await blocked.up();
      expect(rates.length, count);
      await tester.pumpWidget(const SizedBox());
      prefs.dispose();
    },
  );
}
