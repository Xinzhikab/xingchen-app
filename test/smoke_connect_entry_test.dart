import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/connect.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/smoke_config.dart';

void main() {
  testWidgets('小测空输入不连历史服务器，只接受显式本机地址', (tester) async {
    final session = AppSession.I;
    final recents = session.recents;
    session.recents = ['https://synthetic-previous.test'];
    addTearDown(() => session.recents = recents);
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: ConnectScreen(
      onConnected: () {},
      connectFn: (value) async {
        calls++;
        expect(value == kSmokeServerUrl, isTrue);
        return false;
      },
    )));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    expect(calls, 0);
    expect(find.text('最近连接'), findsNothing);
    await tester.enterText(find.byType(TextField), 'https://synthetic-previous.test');
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('小测包仅连接本机小测地址'), findsOneWidget);
    await tester.ensureVisible(find.text('填入本机小测地址'));
    await tester.tap(find.text('填入本机小测地址'));
    await tester.pump();
    expect(calls, 0);
    await tester.ensureVisible(find.text('连接'));
    await tester.tap(find.text('连接'));
    await tester.pumpAndSettle();
    expect(calls, 1);
  }, skip: !kSmokeBuild || kRemoteSmoke);
}
