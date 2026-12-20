import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/room_access_sheet.dart';

void main() {
  Future<Map<String, dynamic>> denied(Map<String, dynamic> _) async => {'success': false};
  Widget wrap({RoomAccessAction? join, RoomAccessAction? create,
    RoomAccessAction? share, bool owner = false, bool codes = true}) =>
      MaterialApp(home: Scaffold(body: RoomAccessSheet(rooms: const [],
        onJoin: join ?? denied, onCreate: create ?? denied,
        onShare: share ?? denied, isOwner: owner, supportsCodes: codes)));

  testWidgets('空输入拦截；进房码不改大小写，拒绝后可改房号重试', (tester) async {
    final inputs = <Map<String, dynamic>>[];
    await tester.pumpWidget(wrap(join: (input) async { inputs.add(input); return {'success': false}; }));
    await tester.tap(find.text('切换'));
    await tester.pump();
    expect(inputs, isEmpty);
    await tester.enterText(find.byType(TextField).at(1), 'Synthetic-Mixed');
    await tester.tap(find.text('切换'));
    await tester.pumpAndSettle();
    expect(inputs.single['inviteCode'] == 'Synthetic-Mixed', isTrue);
    expect(find.text('操作未成功，请核对房号、码类别、有效期和访问权限后重试'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(1), '');
    await tester.enterText(find.byType(TextField).first, 'synth_a');
    await tester.tap(find.text('切换'));
    await tester.pumpAndSettle();
    expect(inputs.last['roomId'], 'SYNTH_A');
  });

  for (final type in ['ordinary', 'couple']) {
    testWidgets('建 $type 必填建房码，连接中不重入，异常后可恢复', (tester) async {
      final done = Completer<Map<String, dynamic>>();
      var calls = 0;
      await tester.pumpWidget(wrap(create: (input) {
        calls++;
        expect(input['roomType'], type);
        expect(input['inviteCode'].toString().isNotEmpty, isTrue);
        return done.future;
      }));
      await tester.tap(find.text('建房'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('创建房间'));
      await tester.pump();
      expect(calls, 0);
      await tester.enterText(find.byType(TextField).first, '合成房');
      await tester.enterText(find.byType(TextField).last, 'synthetic-create');
      if (type == 'couple') await tester.tap(find.text('情侣房'));
      await tester.tap(find.text('创建房间'));
      await tester.pump();
      await tester.tap(find.text('处理中…'));
      expect(calls, 1);
      done.completeError(StateError('sensitive response must not appear'));
      await tester.pumpAndSettle();
      expect(find.text('操作失败，请稍后重试'), findsOneWidget);
      expect(find.textContaining('sensitive'), findsNothing);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    });
  }

  testWidgets('只有房主看到分享；无code不能显示假成功', (tester) async {
    await tester.pumpWidget(wrap());
    expect(find.text('生成一次性进房码'), findsNothing);
    await tester.pumpWidget(wrap(owner: true, share: (_) async => {'success': true}));
    await tester.tap(find.text('生成一次性进房码'));
    await tester.pumpAndSettle();
    expect(find.text('未收到有效分享码，请重试'), findsOneWidget);
    expect(find.text('复制进房码'), findsNothing);
  });

  testWidgets('旧协议只保留房号路径', (tester) async {
    await tester.pumpWidget(wrap(codes: false, owner: true));
    expect(find.text('建房'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('生成一次性进房码'), findsNothing);
  });

  testWidgets('房主仅在收到有效未过期进房码后提供复制', (tester) async {
    await tester.pumpWidget(wrap(owner: true, share: (_) async => {
      'success': true, 'code': 'synthetic-share', 'kind': 'join',
      'expiresAt': DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch,
    }));
    await tester.tap(find.text('生成一次性进房码'));
    await tester.pumpAndSettle();
    expect(find.text('复制进房码'), findsOneWidget);
    await tester.pumpWidget(wrap(owner: false));
    expect(find.text('复制进房码'), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
  });

  testWidgets('成功ACK才关闭加入浮层', (tester) async {
    final done = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) => Scaffold(
      body: TextButton(onPressed: () => showModalBottomSheet<void>(context: context,
        isScrollControlled: true, builder: (_) => RoomAccessSheet(
          rooms: const [], supportsCodes: true, isOwner: false,
          onJoin: (_) => done.future, onCreate: denied, onShare: denied,
        )), child: const Text('打开')),
    ))));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'SYNTH_A');
    await tester.tap(find.text('切换'));
    await tester.pump();
    expect(find.byType(RoomAccessSheet), findsOneWidget);
    done.complete({'success': true});
    await tester.pumpAndSettle();
    expect(find.byType(RoomAccessSheet), findsNothing);
  });
}
