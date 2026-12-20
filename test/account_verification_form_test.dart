import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/account_verification_form.dart';
import 'package:sw_app/screens/getting_started.dart';
import 'package:sw_app/widgets.dart';

Future<Map<String, dynamic>> request({
  required String username,
  required String email,
}) async => {'success': true};

Future<Map<String, dynamic>> reject({
  required String username,
  required String email,
  required String password,
  required String emailVerificationCode,
  String? registrationCode,
}) async => {'success': false, 'error': 'private server detail'};

Widget host({
  bool reset = false,
  AccountCodeRequest requestCode = request,
  AccountVerificationSubmit submit = reject,
  VoidCallback? onBack,
}) => MaterialApp(
  home: Scaffold(
    body: SingleChildScrollView(
      child: AccountVerificationForm(
        reset: reset,
        requestCode: requestCode,
        submit: submit,
        onBack: onBack ?? () {},
      ),
    ),
  ),
);

Finder field(int index) => find.byType(TextField).at(index);

Future<void> fill(
  WidgetTester tester, {
  bool code = true,
  bool invitation = false,
}) async {
  await tester.enterText(field(0), '测试_user');
  await tester.enterText(field(1), 'synthetic@example.invalid');
  if (code) await tester.enterText(field(2), '12345678');
  await tester.enterText(field(3), 'synthetic-password');
  if (invitation) await tester.enterText(field(4), 'a' * 64);
}

Future<void> press(WidgetTester tester, String label) async {
  final button = find.byWidgetPredicate(
    (widget) => widget is PillButton && widget.label == label,
  );
  await tester.pump(const Duration(milliseconds: 300));
  await tester.ensureVisible(button);
  await tester.pump(const Duration(milliseconds: 100));
  await tester.tap(button);
  await tester.pump();
}

void main() {
  for (final status in ['pending', 'active']) {
    testWidgets('注册 $status 清空凭据，主动查看引导且保留返回登录', (tester) async {
      var calls = 0;
      var backs = 0;
      await tester.pumpWidget(
        host(
          onBack: () => backs++,
          submit:
              ({
                required username,
                required email,
                required password,
                required emailVerificationCode,
                registrationCode,
              }) async {
                calls++;
                expect(username, '测试_user');
                expect(email, 'synthetic@example.invalid');
                expect(password, 'synthetic-password');
                expect(emailVerificationCode, '12345678');
                expect(registrationCode, status == 'active' ? 'a' * 64 : null);
                return {
                  'success': true,
                  'status': status,
                  'token': 'never retained',
                };
              },
        ),
      );
      await fill(tester, invitation: status == 'active');
      final controllers = tester
          .widgetList<TextField>(find.byType(TextField))
          .map((w) => w.controller!)
          .toList();
      expect(tester.widget<TextField>(field(3)).obscureText, isTrue);
      await press(tester, '提交注册');
      await tester.pumpAndSettle();
      expect(calls, 1);
      expect(backs, 0);
      expect(
        find.textContaining(status == 'pending' ? '等待管理员审批后' : '注册成功'),
        findsOneWidget,
      );
      expect(find.textContaining('never retained'), findsNothing);
      expect(controllers.every((c) => c.text.isEmpty), isTrue);
      expect(find.byType(GettingStartedPage), findsNothing);
      await press(tester, '查看新手引导');
      await tester.pumpAndSettle();
      expect(find.byType(GettingStartedPage), findsOneWidget);
      expect(backs, 0);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(
        find.textContaining(status == 'pending' ? '等待管理员审批后' : '注册成功'),
        findsOneWidget,
      );
      await press(tester, '返回登录');
      expect(backs, 1);
    });
  }

  testWidgets('无邮箱码即使有注册码也不提交', (tester) async {
    var calls = 0;
    await tester.pumpWidget(
      host(
        submit:
            ({
              required username,
              required email,
              required password,
              required emailVerificationCode,
              registrationCode,
            }) async {
              calls++;
              return {'success': true, 'status': 'active'};
            },
      ),
    );
    await fill(tester, code: false, invitation: true);
    await press(tester, '提交注册');
    expect(calls, 0);
    expect(find.text('请填写 8 位邮箱验证码'), findsOneWidget);
  });

  testWidgets('防重复提交，拒绝和异常固定文案，敏感输入立即清空', (tester) async {
    final response = Completer<Map<String, dynamic>>();
    var calls = 0;
    await tester.pumpWidget(
      host(
        submit:
            ({
              required username,
              required email,
              required password,
              required emailVerificationCode,
              registrationCode,
            }) {
              calls++;
              if (calls > 1) throw StateError('private exception');
              return response.future;
            },
      ),
    );
    await fill(tester, invitation: true);
    await press(tester, '提交注册');
    for (final index in [2, 3, 4]) {
      expect(tester.widget<TextField>(field(index)).controller!.text, isEmpty);
    }
    final button = tester.widget<PillButton>(
      find.byWidgetPredicate((w) => w is PillButton && w.label == '提交注册'),
    );
    expect(button.onTap, isNull);
    await press(tester, '提交注册');
    expect(calls, 1);
    response.complete({'success': false, 'message': 'private server detail'});
    await tester.pumpAndSettle();
    expect(find.text('操作未成功，请核对填写内容或稍后重试'), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    await fill(tester);
    await press(tester, '提交注册');
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(find.textContaining('private'), findsNothing);
    expect(tester.widget<TextField>(field(3)).controller!.text, isEmpty);
  });

  testWidgets('切换模式丢弃迟到提交且清空凭据', (tester) async {
    final response = Completer<Map<String, dynamic>>();
    Future<Map<String, dynamic>> submit({
      required String username,
      required String email,
      required String password,
      required String emailVerificationCode,
      String? registrationCode,
    }) => response.future;
    await tester.pumpWidget(host(submit: submit));
    await fill(tester, invitation: true);
    await press(tester, '提交注册');
    await tester.pumpWidget(host(reset: true, submit: submit));
    expect(find.byType(TextField), findsNWidgets(4));
    for (final widget in tester.widgetList<TextField>(find.byType(TextField))) {
      expect(widget.controller!.text, isEmpty);
    }
    response.complete({'success': true, 'status': 'active'});
    await tester.pumpAndSettle();
    expect(find.text('注册成功，请返回登录'), findsNothing);
    expect(find.text('重置密码'), findsOneWidget);
  });

  testWidgets('返回及卸载后迟到响应不更新界面', (tester) async {
    final response = Completer<Map<String, dynamic>>();
    var backs = 0;
    await tester.pumpWidget(
      host(
        onBack: () => backs++,
        requestCode: ({required username, required email}) => response.future,
      ),
    );
    await fill(tester);
    await press(tester, '申请邮箱验证码');
    await press(tester, '返回登录');
    expect(backs, 1);
    expect(tester.widget<TextField>(field(3)).controller!.text, isEmpty);
    await tester.pumpWidget(const SizedBox());
    response.completeError(StateError('private late error'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('找回申请成功拒绝异常使用相同隐私提示且防重复', (tester) async {
    for (final outcome in ['success', 'reject', 'throw']) {
      final response = Completer<Map<String, dynamic>>();
      var calls = 0;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        host(
          reset: true,
          requestCode: ({required username, required email}) {
            calls++;
            return response.future;
          },
        ),
      );
      await fill(tester);
      await press(tester, '申请邮箱验证码');
      await press(tester, '申请邮箱验证码');
      expect(calls, 1);
      if (outcome == 'throw') {
        response.completeError(StateError('private mail detail'));
      } else {
        response.complete({
          'success': outcome == 'success',
          'error': 'ACCOUNT_NOT_FOUND',
        });
      }
      await tester.pumpAndSettle();
      expect(find.text('若账号与邮箱匹配，将发送验证码，请检查邮箱后继续'), findsOneWidget);
      expect(find.textContaining('ACCOUNT_NOT_FOUND'), findsNothing);
      expect(find.textContaining('private'), findsNothing);
    }
  });

  testWidgets('找回成功不传注册码且不自动返回', (tester) async {
    var backs = 0;
    await tester.pumpWidget(
      host(
        reset: true,
        onBack: () => backs++,
        submit:
            ({
              required username,
              required email,
              required password,
              required emailVerificationCode,
              registrationCode,
            }) async {
              expect(registrationCode, isNull);
              return {'success': true};
            },
      ),
    );
    await fill(tester);
    await press(tester, '重置密码');
    await tester.pumpAndSettle();
    expect(find.text('密码已重置，请返回登录'), findsOneWidget);
    expect(find.text('查看新手引导'), findsNothing);
    expect(backs, 0);
  });

  testWidgets('服务端边界校验阻止无效账号邮箱密码和注册码', (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(host());
    await fill(tester);
    for (final name in ['constructor', 'toString', 'a-b', 'a' * 33]) {
      await tester.enterText(field(0), name);
      await press(tester, '申请邮箱验证码');
      expect(find.textContaining('账号须为'), findsOneWidget);
    }
    await tester.enterText(field(0), 'synthetic');
    await tester.enterText(field(1), 'bad-email');
    await press(tester, '申请邮箱验证码');
    expect(find.text('请填写有效邮箱'), findsOneWidget);
    await tester.enterText(field(1), 'synthetic@example.invalid');
    for (final password in ['short', 'a' * 257]) {
      await tester.enterText(field(3), password);
      await press(tester, '提交注册');
      expect(find.text('密码长度须为 8～256 字符'), findsOneWidget);
    }
    await tester.enterText(field(3), 'synthetic-password');
    await tester.enterText(field(4), 'invalid');
    await press(tester, '提交注册');
    expect(find.textContaining('注册码须为'), findsOneWidget);
  });

  testWidgets('窄屏及放大字体可滚动完成表单', (tester) async {
    tester.view.physicalSize = const Size(280, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
            child: SingleChildScrollView(
              child: AccountVerificationForm(
                reset: false,
                requestCode: request,
                submit: reject,
                onBack: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await fill(tester);
    await press(tester, '提交注册');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('返回登录'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('320宽两倍字体注册成功可反复查看引导，待审说明及返回保留', (tester) async {
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var backs = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: SingleChildScrollView(
              child: AccountVerificationForm(
                reset: false,
                requestCode: request,
                submit: ({
                  required username,
                  required email,
                  required password,
                  required emailVerificationCode,
                  registrationCode,
                }) async => {'success': true, 'status': 'pending'},
                onBack: () => backs++,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('查看新手引导'), findsNothing);
    await fill(tester);
    await press(tester, '提交注册');
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await press(tester, '查看新手引导');
      await tester.pumpAndSettle();
      expect(find.byType(GettingStartedPage), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.textContaining('等待管理员审批后'), findsOneWidget);
    }
    await press(tester, '返回登录');
    expect(backs, 1);
    expect(tester.takeException(), isNull);
  });
}
