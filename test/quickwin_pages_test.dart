import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/room_management.dart';
import 'package:sw_app/screens/growth.dart';

void main() {
  testWidgets('房管不能授撤或管理房主自己，拒绝后可重试', (tester) async {
    var requests = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: RoomManagementPage(
          scope: 'A',
          enabled: true,
          username: 'moderator',
          room: const {
            'owner': 'owner',
            'marqueeEnabled': true,
            'marqueeText': '合成公告',
          },
          users: const [
            {'username': 'owner', 'isOwner': true},
            {'username': 'moderator', 'isRoomAdmin': true},
            {'username': 'member'},
          ],
          action: (action, {username, text}) async {
            requests++;
            return {'success': false};
          },
        ),
      ),
    );
    expect(find.text('合成公告'), findsOneWidget);
    expect(find.text('授予房管'), findsNothing);
    expect(find.text('禁言'), findsOneWidget);
    await tester.tap(find.text('禁言'));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(find.text('操作未成功，请核对权限后重试'), findsOneWidget);
    await tester.tap(find.text('禁言'));
    await tester.pumpAndSettle();
    expect(requests, 2);
  });

  testWidgets('成长签到只有ACK成功后更新，重复点击不会伪增等级', (tester) async {
    var checks = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: GrowthPage(
          scope: 'A',
          enabled: true,
          action: (action) async {
            if (action == 'check-in') checks++;
            return {
              'success': true,
              'profile': {
                'level': 1,
                'xp': checks * 5,
                'checkedIn': checks > 0,
              },
              'ranking': <Map<String, dynamic>>[],
            };
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日签到'));
    await tester.pumpAndSettle();
    expect(checks, 1);
    expect(find.text('今日已签到'), findsOneWidget);
  });

  testWidgets('房主授撤与踢人明确目标确认，切房或角色改变后不发旧请求', (tester) async {
    final calls = <String>[];
    Widget page(String scope, {bool allowed = true, bool manager = false}) =>
        MaterialApp(
          home: RoomManagementPage(
            scope: scope,
            enabled: allowed,
            username: 'owner',
            room: const {'ownerUsername': 'owner'},
            users: [
              {'username': 'owner', 'isOwner': true},
              {'username': 'member', 'isRoomAdmin': manager},
            ],
            action: (action, {username, text}) async {
              calls.add('$action:$username');
              return {'success': true};
            },
          ),
        );
    await tester.pumpWidget(page('A'));
    await tester.tap(find.text('授予房管'));
    await tester.pumpAndSettle();
    expect(find.textContaining('目标：member'), findsOneWidget);
    expect(calls, isEmpty);
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(calls, ['grant:member']);
    await tester.pumpWidget(page('A', manager: true));
    await tester.tap(find.text('撤销房管'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(calls, ['grant:member', 'revoke:member']);
    await tester.tap(find.text('移出房间'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(page('B', allowed: false));
    await tester.tap(find.text('确认'));
    await tester.pumpAndSettle();
    expect(calls.length, 2);
    expect(find.text('发布公告'), findsNothing);
    expect(find.text('移出房间'), findsNothing);
  });

  testWidgets('公告发布不伪改快照，普通成员仍可阅读且旧房ACK不回写', (tester) async {
    final reply = Completer<Map<String, dynamic>>();
    var sent = '';
    Widget page(String scope, bool enabled) => MaterialApp(
      home: RoomManagementPage(
        scope: scope,
        enabled: enabled,
        username: 'owner',
        room: const {
          'ownerUsername': 'owner',
          'marqueeEnabled': true,
          'marqueeText': '已确认公告',
        },
        users: const [],
        action: (action, {username, text}) {
          sent = text ?? '';
          return reply.future;
        },
      ),
    );
    await tester.pumpWidget(page('A', true));
    await tester.enterText(find.byType(TextField), '待确认公告');
    await tester.tap(find.text('发布公告'));
    await tester.pump();
    expect(sent, '待确认公告');
    expect(find.text('已确认公告'), findsOneWidget);
    expect(find.text('操作已确认'), findsNothing);
    await tester.pumpWidget(page('B', false));
    reply.complete({'success': true});
    await tester.pumpAndSettle();
    expect(find.text('操作已确认'), findsNothing);
    expect(find.text('已确认公告'), findsOneWidget);
    expect(find.text('发布公告'), findsNothing);
  });

  testWidgets('成长请求拒绝后可重试且不假签到，撤权清空旧房数据', (tester) async {
    var attempts = 0;
    Future<Map<String, dynamic>> action(String action) async {
      if (action == 'check-in' && ++attempts == 1) return {'success': false};
      return {
        'success': true,
        'profile': {'level': 2, 'xp': 105, 'checkedIn': attempts > 1},
        'ranking': [
          {'username': 'synthetic-A-member', 'level': 2, 'xp': 105},
        ],
      };
    }

    Widget page(bool enabled) => MaterialApp(
      home: GrowthPage(scope: 'A', enabled: enabled, action: action),
    );
    await tester.pumpWidget(page(true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日签到'));
    await tester.pumpAndSettle();
    expect(find.text('请求未成功，请重试'), findsOneWidget);
    expect(find.text('经验 105 XP'), findsOneWidget);
    expect(find.text('今日已签到'), findsNothing);
    await tester.tap(find.text('每日签到'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('今日已签到'), findsOneWidget);
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-A-member'), findsNothing);
    expect(find.text('经验 105 XP'), findsNothing);
    expect(find.text('当前房间尚未支持成长'), findsOneWidget);
  });

  testWidgets('成长跨房迟到响应不能覆盖新房本房榜', (tester) async {
    final late = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(
      MaterialApp(
        home: GrowthPage(scope: 'A', enabled: true, action: (_) => late.future),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GrowthPage(
          scope: 'B',
          enabled: true,
          action: (_) async => {
            'success': true,
            'profile': {'level': 1, 'xp': 0, 'checkedIn': false},
            'ranking': [
              {'username': 'synthetic-B-member', 'level': 1, 'xp': 0},
            ],
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    late.complete({
      'success': true,
      'profile': {'level': 8, 'xp': 700, 'checkedIn': true},
      'ranking': [
        {'username': 'synthetic-A-member', 'level': 8, 'xp': 700},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('synthetic-A-member'), findsNothing);
    expect(find.text('synthetic-B-member'), findsOneWidget);
    expect(find.text('等级 1'), findsOneWidget);
  });
}
