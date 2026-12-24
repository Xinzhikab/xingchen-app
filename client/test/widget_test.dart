import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sw_app/auth_service.dart';
import 'package:sw_app/main.dart';

void main() {
  testWidgets('真实登录参数提交后进入主界面', (tester) async {
    Map<String, Object?>? request;
    await tester.pumpWidget(
      SwApp(
        loginAction:
            ({
              required serverUrl,
              required username,
              required password,
              required roomId,
              required roomPassword,
              required rememberAccount,
            }) async {
              request = {
                'serverUrl': serverUrl,
                'username': username,
                'password': password,
                'roomId': roomId,
                'roomPassword': roomPassword,
                'rememberAccount': rememberAccount,
              };
              return const LoginResult(success: true, token: 'test-token');
            },
      ),
    );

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
    await tester.enterText(find.byKey(const ValueKey('room-field')), 'room-a');
    await tester.enterText(
      find.byKey(const ValueKey('room-password-field')),
      'room-secret',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(request, {
      'serverUrl': 'https://watch.example.com',
      'username': 'demo-user',
      'password': 'demo-password',
      'roomId': 'room-a',
      'roomPassword': 'room-secret',
      'rememberAccount': true,
    });
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('房间'), findsNWidgets(2));
  });

  testWidgets('登录失败时显示服务端错误且停留在登录页', (tester) async {
    await tester.pumpWidget(
      SwApp(
        loginAction: ({
          required serverUrl,
          required username,
          required password,
          required roomId,
          required roomPassword,
          required rememberAccount,
        }) async => const LoginResult(success: false, message: '账号或密码错误'),
      ),
    );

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

    expect(find.text('账号或密码错误'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('空表单会阻止请求', (tester) async {
    var called = false;
    await tester.pumpWidget(
      SwApp(
        loginAction:
            ({
              required serverUrl,
              required username,
              required password,
              required roomId,
              required roomPassword,
              required rememberAccount,
            }) async {
              called = true;
              return const LoginResult(success: true);
            },
      ),
    );

    await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
    await tester.tap(find.text('登录'));
    await tester.pump();

    expect(called, isFalse);
    expect(find.text('请输入服务器地址'), findsOneWidget);
    expect(find.text('请输入账号或邮箱'), findsOneWidget);
    expect(find.text('请输入密码'), findsOneWidget);
  });
}
