import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/profile.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/update_service.dart';

void main() {
  final s = AppSession.I;
  late Directory storage;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    storage = await Directory.systemTemp.createTemp('app05-self-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, (_) async => storage.path);
    SharedPreferences.setMockInitialValues({'update_auto_check': false});
    await UpdateService.I.ensureLoaded();
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(paths, null);
    await storage.delete(recursive: true);
  });
  setUp(() {
    s.me = {
      'username': 'synthetic-self',
      'displayName': '合成本人',
      'signature': '只展示已有签名',
      'email': 'private@example.invalid',
      'token': 'private-secret',
    };
  });
  tearDown(() { s.me = {}; });

  Widget page({double scale = 1}) => MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(body: ProfileScreen(onLogout: () {}, onChangeServer: () {})),
  );

  testWidgets('头像主动打开只读本人资料，关闭恢复并保留编辑和头像上传入口', (tester) async {
    await tester.pumpWidget(page());
    expect(find.text('本人资料'), findsNothing);
    await tester.tap(find.byTooltip('查看本人资料'));
    await tester.pumpAndSettle();
    expect(find.text('本人资料'), findsOneWidget);
    expect(find.text('synthetic-self'), findsOneWidget);
    expect(find.descendant(of: find.byType(BottomSheet),
      matching: find.text('只展示已有签名')), findsOneWidget);
    expect(find.textContaining('private'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(tester.widgetList<EditableText>(find.byType(EditableText)).every((e) => e.readOnly), isTrue);
    await tester.tap(find.byTooltip('关闭本人资料'));
    await tester.pumpAndSettle();
    expect(find.text('本人资料'), findsNothing);
    await tester.tap(find.byTooltip('个人资料'));
    await tester.pumpAndSettle();
    expect(find.text('更换头像'), findsOneWidget);
    expect(find.text('修改昵称'), findsOneWidget);
    expect(find.text('修改密码'), findsOneWidget);
  });

  testWidgets('空资料真实缺省且浮层关闭后可重新打开', (tester) async {
    s.me = {'username': 'synthetic-minimal'};
    await tester.pumpWidget(page());
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('查看本人资料'));
      await tester.pumpAndSettle();
      expect(find.text('synthetic-minimal'), findsNWidgets(2));
      expect(find.text('未填写'), findsNWidgets(2));
      await tester.tap(find.byTooltip('关闭本人资料'));
      await tester.pumpAndSettle();
    }
    expect(find.text('本人资料'), findsNothing);
  });

  for (final transition in ['account', 'logout', 'server']) {
    testWidgets('$transition 即时清空浮层旧身份，不回显旧资料', (tester) async {
      await tester.pumpWidget(page());
      await tester.tap(find.byTooltip('查看本人资料'));
      await tester.pumpAndSettle();
      if (transition == 'logout') {
        await s.logout();
      } else if (transition == 'account') {
        s.me = {'username': 'synthetic-next', 'displayName': '合成新账号'};
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        s.notifyListeners();
      } else {
        s.baseUrl = 'http://127.0.0.1:1';
        // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
        s.notifyListeners();
      }
      await tester.pumpAndSettle();
      final sheet = find.byType(BottomSheet);
      expect(find.descendant(of: sheet, matching: find.text('synthetic-self')), findsNothing);
      expect(find.descendant(of: sheet, matching: find.text('只展示已有签名')), findsNothing);
      expect(find.text('登录状态已变化，请关闭后重新查看'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭本人资料'));
      await tester.pumpAndSettle();
      expect(find.text('本人资料'), findsNothing);
      s.baseUrl = '';
    });
  }

  testWidgets('320宽两倍字长资料可滚动关闭，空字段无伪造', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    s.me = {'username': 'synthetic-${'long' * 30}', 'signature': '合成签名' * 70};
    await tester.pumpWidget(page(scale: 2));
    await tester.tap(find.byTooltip('查看本人资料'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('未填写'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('关闭本人资料'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('查看本人资料'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
