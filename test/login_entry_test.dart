import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/login.dart';
import 'package:sw_app/screens/account_verification_form.dart';
import 'package:sw_app/screens/admin_console.dart';
import 'package:sw_app/screens/password_reset.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/widgets.dart';

void main() {
  testWidgets('登录注册同页、找回独立、维护时管理员入口仍可达', (tester) async {
    final s = AppSession.I;
    final maintenance = s.maintenance;
    s.maintenance = true;
    addTearDown(() => s.maintenance = maintenance);
    await tester.pumpWidget(MaterialApp(home: LoginScreen(onLoggedIn: () {}, onChangeServer: () {})));
    await tester.ensureVisible(find.text('注册账号'));
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    expect(tester.widget<AccountVerificationForm>(find.byType(AccountVerificationForm)).reset, isFalse);
    await tester.ensureVisible(find.text('找回密码'));
    await tester.tap(find.text('找回密码'));
    await tester.pumpAndSettle();
    expect(find.byType(PasswordResetPage), findsOneWidget);
    expect(tester.widget<AccountVerificationForm>(find.byType(AccountVerificationForm)).reset, isTrue);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('独立管理员入口'));
    await tester.tap(find.text('独立管理员入口'));
    await tester.pumpAndSettle();
    expect(find.byType(AdminConsolePage), findsOneWidget);
    expect(find.text('管理员登录'), findsOneWidget);
    expect(find.text('封号'), findsNothing);
  });

  testWidgets('切服清空密码且旧登录成功不能驱动新服进入', (tester) async {
    final s = AppSession.I;
    final original = s.baseUrl;
    addTearDown(() => s.baseUrl = original);
    final result = Completer<Map<String, dynamic>>();
    var entered = 0;
    await tester.pumpWidget(MaterialApp(home: LoginScreen(onLoggedIn: () => entered++, onChangeServer: () {},
      loginFn: ({required username, required password, roomId = '', roomPassword = ''}) => result.future)));
    await tester.enterText(find.byType(TextField).at(0), 'synthetic');
    await tester.enterText(find.byType(TextField).at(1), 'synthetic-secret');
    await tester.ensureVisible(find.text('进入'));
    await tester.tap(find.text('进入'));
    await tester.pump();
    s.baseUrl = 'synthetic-next';
    s.adminSession.clear(); // 公开会话通知路径；合成无网络。
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).at(1)).controller!.text, isEmpty);
    result.complete({'success': true});
    await tester.pumpAndSettle();
    expect(entered, 0);
    expect(find.text('登录未成功，请核对账号、房间和访问权限后重试'), findsNothing);
  });

  testWidgets('未指定房号不发送房间密码，提交后清空且输入遮蔽', (tester) async {
    var calls = 0;
    await tester.pumpWidget(MaterialApp(home: LoginScreen(
      onLoggedIn: () {}, onChangeServer: () {},
      loginFn: ({required username, required password, roomId = '', roomPassword = ''}) async {
        calls++;
        expect(roomId, isEmpty);
        expect(roomPassword.isEmpty, isTrue);
        return {'success': false};
      },
    )));
    expect(find.textContaining('首次使用'), findsNothing);
    expect(find.textContaining('默认管理员'), findsNothing);
    await tester.enterText(find.byType(TextField).at(0), 'synthetic-user');
    await tester.enterText(find.byType(TextField).at(1), 'synthetic-account-password');
    await tester.enterText(find.byType(TextField).at(3), 'synthetic-unused-room-password');
    expect(tester.widget<TextField>(find.byType(TextField).at(3)).obscureText, isTrue);
    await tester.ensureVisible(find.text('进入'));
    await tester.tap(find.text('进入'));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(tester.widget<TextField>(find.byType(TextField).at(3)).controller!.text, isEmpty);
  });

  testWidgets('登录防重入，失败可重试，成功ACK后才进入', (tester) async {
    final results = [Completer<Map<String, dynamic>>(), Completer<Map<String, dynamic>>()];
    var calls = 0;
    var loggedIn = 0;
    await tester.pumpWidget(MaterialApp(home: LoginScreen(
      onLoggedIn: () => loggedIn++, onChangeServer: () {},
      loginFn: ({required username, required password, roomId = '', roomPassword = ''}) {
        expect(username, 'synthetic-user');
        expect(roomId, 'SYNTH_A');
        expect(roomPassword == (calls == 0 ? 'synthetic-room-password' : ''), isTrue);
        return results[calls++].future;
      },
    )));
    await tester.enterText(find.byType(TextField).at(0), 'synthetic-user');
    await tester.enterText(find.byType(TextField).at(1), 'synthetic-password');
    await tester.enterText(find.byType(TextField).at(2), 'SYNTH_A');
    await tester.enterText(find.byType(TextField).at(3), 'synthetic-room-password');
    await tester.ensureVisible(find.text('进入'));
    await tester.tap(find.text('进入'));
    await tester.pump();
    expect(tester.widget<TextField>(find.byType(TextField).at(3)).controller!.text, isEmpty);
    await tester.tap(find.byType(PillButton), warnIfMissed: false);
    expect(calls, 1);
    expect(loggedIn, 0);
    results.first.complete({'success': false, 'error': 'do not echo sensitive data'});
    await tester.pumpAndSettle();
    expect(find.textContaining('do not echo'), findsNothing);
    await tester.ensureVisible(find.text('进入'));
    await tester.tap(find.text('进入'));
    await tester.pump();
    results.last.complete({'success': true});
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(loggedIn, 1);
  });
}
