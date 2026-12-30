import 'dart:async';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/app_update.dart';
import 'package:xingchen/app_update_dialog.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/main.dart';

Future<LoginResult> successfulLogin({
  required String serverUrl,
  required String username,
  required String password,
  required String roomId,
  required String roomPassword,
}) async => const LoginResult(success: true, token: 'test-token');

Future<LoginResult> successfulRoomLogin({
  required String serverUrl,
  required String username,
  required String password,
  required String roomId,
  required String roomPassword,
}) async =>
    const LoginResult(success: true, token: 'test-token', room: {'id': '203'});

Future<LoginResult> successfulAccountAction({
  required AccountActionKind kind,
  required String serverUrl,
  required String username,
  required String email,
  required String password,
  required String verificationCode,
  required String inviteCode,
}) async => LoginResult(
  success: true,
  status: kind == AccountActionKind.register ? 'pending' : null,
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('启动时点击登录等待本机会话读完，连续点击只打开一次', (tester) async {
    const channel = MethodChannel('xingchen/session');
    final messenger = tester.binding.defaultBinaryMessenger;
    final read = Completer<String?>();
    messenger.setMockMethodCallHandler(channel, (call) {
      expect(call.method, 'read');
      return read.future;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const SwApp());
    await tester.tap(find.text('未加入房间'));
    await tester.pump();
    expect(find.byType(LoginDialog), findsNothing);
    await tester.tap(find.text('未加入房间'));
    read.complete(null);
    await tester.pumpAndSettle();
    expect(find.byType(LoginDialog), findsOneWidget);
    expect(find.text('下次自动登录'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(LoginDialog), findsNothing);
  });

  test('网络日志状态由连接事件控制，不被业务警告覆盖', () {
    final logs = NetworkLogController.instance;
    logs.clear();
    logs.setConnected(true);
    logs.add('登录被服务端拒绝', level: NetworkLogLevel.warning);

    expect(logs.connected, isTrue);

    logs.setConnected(false);
    expect(logs.connected, isFalse);
  });

  testWidgets('房间页点击进入房间后显示居中登录弹窗', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));

    expect(find.text('未加入房间'), findsOneWidget);
    expect(find.text('房间成员'), findsOneWidget);
    expect(find.text('加入房间'), findsOneWidget);
    expect(find.text('进入房间'), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('登录星辰'), findsOneWidget);
    expect(find.byType(ModalBarrier), findsAtLeastNWidgets(1));
  });

  testWidgets('登录成功后回到房间页', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));
    await tester.tap(find.text('未加入房间'));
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
    expect(find.text('未加入房间'), findsOneWidget);
  });

  testWidgets('无房号忽略旧房间，红点卡片提示无效操作，重开仅恢复账号和地址', (tester) async {
    SharedPreferences.setMockInitialValues({'syncwatch_room_id': '203'});
    Finder field(String name) => find.byKey(ValueKey('$name-field'));
    String value(String name) =>
        tester.widget<TextFormField>(field(name)).controller!.text;
    Finder dot(Color color) => find.byWidgetPredicate(
      (w) =>
          w is Container &&
          w.decoration is BoxDecoration &&
          (w.decoration as BoxDecoration).color == color,
    );
    Future<void> reopen() async {
      await tester.pumpWidget(const SizedBox());
      await (await SharedPreferences.getInstance()).reload();
      await tester.pumpWidget(const SwApp(loginAction: successfulRoomLogin));
      expect(dot(const Color(0xFFFFC857)), findsOneWidget);
      await tester.tap(find.text('未加入房间'));
      await tester.pumpAndSettle();
    }

    Future<void> submit() async {
      await tester.enterText(field('password'), 'demo-password');
      final button = find.widgetWithText(FilledButton, '登录');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await reopen();
    expect(value('room'), isEmpty);
    await tester.enterText(field('server'), 'https://watch.example.com');
    await tester.enterText(field('account'), 'demo-user');
    await submit();
    expect(find.text('加入房间'), findsOneWidget);
    expect(dot(const Color(0xFFFF5252)), findsOneWidget);
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();
    expect(find.text('无效操作，请先加入房间'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('加入房间'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await reopen();
    expect(value('account'), 'demo-user');
    expect(value('server'), 'https://watch.example.com');
    expect(value('password'), isEmpty);
    expect(value('room'), isEmpty);
    await tester.ensureVisible(find.text('记住账号'));
    await tester.tap(find.text('记住账号'));
    await tester.pumpAndSettle();
    await submit();
    await reopen();
    expect(value('account'), isEmpty);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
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
    }) async => const LoginResult(success: false, message: '账号或密码错误');

    await tester.pumpWidget(SwApp(loginAction: failedLogin));
    await tester.tap(find.text('未加入房间'));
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

  testWidgets('常规尺寸首页无需滚动即可看到四个快捷卡和悬浮底栏', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));

    expect(find.text('加入房间'), findsOneWidget);
    for (final title in ['房间成员', '观影相册', '直播', '观影日历']) {
      expect(find.text(title).hitTestable(), findsOneWidget);
    }
    expect(find.text('片库'), findsOneWidget);
    expect(find.text('片源'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    final scroll = Scrollable.of(tester.element(find.text('观影日历')));
    expect(scroll.position.maxScrollExtent, 0);
  });

  testWidgets('未登录点击右上角通知会打开登录弹窗', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));

    await tester.tap(find.byTooltip('登录查看通知'));
    await tester.pumpAndSettle();

    expect(find.byType(Dialog), findsOneWidget);
    expect(find.text('登录星辰'), findsOneWidget);
  });

  testWidgets('必填校验提示显示在输入框内', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();
    final server = find.byKey(const ValueKey('server-field'));
    expect(
      tester.widget<TextFormField>(server).controller!.text,
      const String.fromEnvironment(
        'SYNCWATCH_SERVER_URL',
        defaultValue: 'https://watch.xin0703.xyz',
      ),
    );
    await tester.enterText(server, '');
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.text('请输入服务器地址'), findsOneWidget);
    expect(find.text('请输入账号或邮箱'), findsOneWidget);
    expect(find.text('请输入密码'), findsOneWidget);
    expect(find.text('登录失败，请稍后重试'), findsNothing);
  });

  testWidgets('注册和找回密码在同一登录弹窗内切换', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulLogin));
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.widgetWithText(TextButton, '找回密码'));
    await tester.tap(find.widgetWithText(TextButton, '找回密码'));
    await tester.pumpAndSettle();
    expect(find.text('找回密码'), findsOneWidget);
    expect(find.byKey(const ValueKey('email-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('verification-field')), findsOneWidget);
    await tester.tap(find.text('返回登录'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.widgetWithText(TextButton, '注册账号'));
    await tester.tap(find.widgetWithText(TextButton, '注册账号'));
    await tester.pumpAndSettle();
    expect(find.text('注册星辰账号'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('confirm-password-field')),
      findsOneWidget,
    );
    expect(find.text('返回登录'), findsOneWidget);
  });

  testWidgets('注册流程发送验证码并提示待审核状态', (tester) async {
    await tester.pumpWidget(
      SwApp(
        loginAction: successfulLogin,
        accountAction: successfulAccountAction,
      ),
    );
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('注册账号'));
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const ValueKey('server-field')),
      'https://watch.example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-action-username-field')),
      'new_user',
    );
    await tester.enterText(
      find.byKey(const ValueKey('email-field')),
      'new@example.com',
    );
    await tester.ensureVisible(find.text('发送验证码'));
    await tester.tap(find.text('发送验证码'));
    await tester.pumpAndSettle();

    expect(find.textContaining('重新发送'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('account-action-password-field')),
      'secret-password',
    );
    await tester.enterText(
      find.byKey(const ValueKey('confirm-password-field')),
      'secret-password',
    );
    await tester.enterText(
      find.byKey(const ValueKey('verification-field')),
      '12345678',
    );
    await tester.tap(find.text('提交注册'));
    await tester.pumpAndSettle();

    expect(find.text('登录星辰'), findsOneWidget);
    expect(find.text('注册申请已提交，请等待审核后登录'), findsOneWidget);
  });

  testWidgets('注册前校验用户名和邮箱格式', (tester) async {
    await tester.pumpWidget(
      SwApp(
        loginAction: successfulLogin,
        accountAction: successfulAccountAction,
      ),
    );
    await tester.tap(find.text('未加入房间'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('注册账号'));
    await tester.tap(find.text('注册账号'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('server-field')),
      'https://watch.example.com',
    );
    await tester.enterText(
      find.byKey(const ValueKey('account-action-username-field')),
      'bad-user!',
    );
    await tester.enterText(
      find.byKey(const ValueKey('email-field')),
      'invalid-email',
    );
    await tester.ensureVisible(find.text('发送验证码'));
    await tester.tap(find.text('发送验证码'));
    await tester.pumpAndSettle();

    expect(find.text('用户名需为 1-32 位字母、数字、下划线或中文'), findsOneWidget);
    expect(find.text('请输入有效的邮箱地址'), findsOneWidget);
  });

  testWidgets('进入放映室立即移除更新弹窗，保留其他弹窗', (tester) async {
    await tester.pumpWidget(const SwApp(loginAction: successfulRoomLogin));

    await tester.tap(find.text('未加入房间'));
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
    await tester.enterText(find.byKey(const ValueKey('room-field')), '203');
    await tester.ensureVisible(find.widgetWithText(FilledButton, '登录'));
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();

    expect(find.text('已加入房间'), findsOneWidget);
    final home = find.byType(RoomHomePage);
    final openPlayer = tester.widget<RoomHomePage>(home).onCardTap;
    final result = UpdateCheck(UpdateVersion.parse('1.1.20', 136)!, null);
    final update = showAppUpdateDialog(tester.element(home), result: result);
    await tester.pumpAndSettle();
    expect(find.byType(AppUpdateDialog), findsOneWidget);
    final unrelated = showDialog<void>(
      context: tester.element(find.byType(AppUpdateDialog)),
      builder: (_) => const AlertDialog(title: Text('保留此弹窗')),
    );
    await tester.pumpAndSettle();
    // An asynchronous selection holds the same callback before the dialog opens.
    openPlayer();
    await tester.pump();
    expect(find.byType(AppUpdateDialog, skipOffstage: false), findsNothing);
    expect(find.byType(RoomPlayerPage, skipOffstage: false), findsOneWidget);
    expect(find.text('保留此弹窗'), findsOneWidget);
    await tester.pumpAndSettle();
    await update;
    await showAppUpdateDialog(
      tester.element(find.text('保留此弹窗')),
      result: result,
    );
    await tester.pump();
    expect(find.byType(AppUpdateDialog, skipOffstage: false), findsNothing);
    Navigator.of(tester.element(find.text('保留此弹窗'))).pop();
    await tester.pumpAndSettle();
    await unrelated;
    expect(find.byType(RoomPlayerPage), findsOneWidget);
    expect(find.byKey(const Key('network-float')), findsNothing);
  });
}
