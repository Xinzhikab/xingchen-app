import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/connect.dart';
import 'package:sw_app/session.dart';

void main() {
  testWidgets('小测地址显式预填且不自动发起连接', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: ConnectScreen(
      onConnected: () {}, connectFn: (_) async { calls++; return false; },
    )));
    await tester.ensureVisible(find.text('填入本机小测地址'));
    await tester.tap(find.text('填入本机小测地址'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'http://127.0.0.1:18212');
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
    expect(calls, 0);
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(calls, 1);
  });

  testWidgets('不预选历史服务器；远端明文地址未授权时拒绝且不进入登录', (tester) async {
    final s = AppSession.I;
    final recents = s.recents;
    final error = s.lastError;
    s.recents = ['https://synthetic-previous.test'];
    addTearDown(() { s.recents = recents; s.lastError = error; });
    var connected = 0;
    await tester.pumpWidget(MaterialApp(home: ConnectScreen(onConnected: () => connected++)));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isFalse);
    await tester.enterText(find.byType(TextField), 'http://synthetic-new.test');
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(connected, 0);
    expect(find.textContaining('请使用 HTTPS 地址'), findsOneWidget);
  });

  testWidgets('异常不回显敏感内容且按钮可重试', (tester) async {
    var calls = 0;
    var connected = 0;
    await tester.pumpWidget(MaterialApp(home: ConnectScreen(
      onConnected: () => connected++, connectFn: (_) async {
        calls++;
        if (calls == 1) throw StateError('synthetic sensitive exception');
        return true;
      },
    )));
    await tester.enterText(find.byType(TextField), 'https://synthetic-new.test');
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sensitive'), findsNothing);
    expect(find.text('连接失败，请检查地址后重试'), findsOneWidget);
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(connected, 1);
  });
}
