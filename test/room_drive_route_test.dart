import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/room_drive_route.dart';
import 'package:sw_app/session.dart';

class _Session extends AppSession {
  _Session() : super.forTesting() {
    baseUrl = 'https://synthetic.invalid';
    me = {'username': 'owner'};
    roomState = {
      'id': 'A',
      'ownerUsername': 'owner',
      'capabilities': {
        'drivePairing': true,
        'sourceV2': true,
        'roomModeration': true,
      },
    };
  }
  int? generation = 1;
  final calls = <String>[];
  Completer<Map<String, dynamic>>? delayed;
  @override
  bool get connected => generation != null;
  @override
  int? get roomGeneration => generation;
  @override
  bool get roomEventEnvelopeEnabled => true;
  @override
  bool get roomModerationEnabled => true;
  @override
  bool get sourceV2Enabled => true;
  void change(int? next) {
    generation = next;
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> sourceV2Post(
    String action, {
    Map<String, dynamic> body = const {},
  }) async {
    calls.add(body['op'] ?? body['action']);
    if (action == 'tmdb-key') return {'success': true, 'configured': true};
    if (delayed != null) return delayed!.future;
    return {
      'success': true,
      'drives': [
        {'name': '影库 $generation', 'drive': 'drive'},
      ],
    };
  }
}

void main() {
  testWidgets('同房重连重新获取网盘信息，不重放扫描或保留输入', (tester) async {
    final session = _Session();
    await tester.pumpWidget(MaterialApp(home: RoomDriveRoute(session)));
    await tester.pumpAndSettle();
    expect(find.text('影库 1'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    session.change(null);
    await tester.pump();
    expect(find.textContaining('重新连接'), findsWidgets);
    expect(find.text('影库 1'), findsNothing);
    session.change(2);
    await tester.pumpAndSettle();
    expect(find.text('影库 2'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(session.calls, ['list', 'list']);
  });

  testWidgets('从管理菜单打开的换绑操作只在首次进入时执行', (tester) async {
    final session = _Session();
    await tester.pumpWidget(
      MaterialApp(
        home: RoomDriveRoute(session, drive: 'drive', initialAction: 'replace'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('重新扫码换绑？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    session.change(null);
    await tester.pump();
    session.change(2);
    await tester.pumpAndSettle();
    expect(find.text('重新扫码换绑？'), findsNothing);
    expect(session.calls, ['list', 'list']);
  });

  testWidgets('同房换代时忽略旧列表，换房或失权不再发请求', (tester) async {
    final old = Completer<Map<String, dynamic>>();
    final session = _Session()..delayed = old;
    await tester.pumpWidget(MaterialApp(home: RoomDriveRoute(session)));
    session.delayed = null;
    session.change(2);
    await tester.pumpAndSettle();
    old.complete({
      'success': true,
      'drives': [
        {'name': '过期', 'drive': 'old'},
      ],
    });
    await tester.pumpAndSettle();
    expect(find.text('过期'), findsNothing);
    expect(find.text('影库 2'), findsOneWidget);
    final before = session.calls.length;
    session.roomState['id'] = 'B';
    session.change(3);
    await tester.pumpAndSettle();
    expect(find.textContaining('权限已变化'), findsOneWidget);
    session.roomState['id'] = 'A';
    session.me = {'username': 'someone'};
    session.change(4);
    await tester.pumpAndSettle();
    expect(find.textContaining('权限已变化'), findsOneWidget);
    expect(session.calls.length, before);
  });
}
