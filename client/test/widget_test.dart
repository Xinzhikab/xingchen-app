import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sw_app/auth_service.dart';
import 'package:sw_app/main.dart';

Future<LoginResult> successfulLogin({
  required String serverUrl,
  required String username,
  required String password,
  required String roomId,
  required String roomPassword,
  required bool rememberAccount,
}) async => const LoginResult(success: true, token: 'test-token');

void main() {
  testWidgets('房间页点击进入房间后显示居中登录弹窗', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));

    expect(find.text('星际穿越'), findsOneWidget);
    expect(find.text('房间成员'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('进入房间'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('登录星辰'), findsOneWidget);
    expect(find.byType(ModalBarrier), findsAtLeastNWidgets(1));
  });

  testWidgets('登录成功后回到房间页', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));
    await tester.tap(find.text('进入房间'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('server-field')),
      'https://watch.example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-field')),
      'demo-user',
    );
    await tester.enterText(
      find.byKey(const ValueKey('password-field')),
      'demo-password',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsNothing);
    expect(find.text('星际穿越'), findsOneWidget);
  });

  testWidgets('点击我的页直接显示登录弹窗', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('登录星辰'), findsOneWidget);
  });

  testWidgets('登录失败时保留弹窗并显示错误', (tester) async {
    Future<LoginResult> failedLogin({
      required String serverUrl,
      required String username,
      required String password,
      required String roomId,
      required String roomPassword,
      required bool rememberAccount,
    }) async => const LoginResult(success: false, message: '账号或密码错误');

    await tester.pumpWidget(SwApp(loginAction: failedLogin));
    await tester.tap(find.text('进入房间'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('server-field')),
      'https://watch.example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-field')),
      'wrong-user',
    );
    await tester.enterText(
      find.byKey(const ValueKey('password-field')),
      'wrong-password',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('账号或密码错误'), findsOneWidget);
  });

  testWidgets('方向A首页包含四个快捷卡和悬浮底栏', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));

    expect(find.text('房间 203'), findsOneWidget);
    expect(find.text('观影相册'), findsOneWidget);
    expect(find.text('一起刷抖音'), findsOneWidget);
    expect(find.text('观影日历'), findsOneWidget);
    expect(find.text('片库'), findsOneWidget);
    expect(find.text('片源'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
  });
}
