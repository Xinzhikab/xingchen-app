import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/background_keepalive.dart';
import 'package:xingchen/settings_page.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/settings_keepalive');
  late BackgroundKeepAlive bridge;
  late Map<String, Object?> snapshot;
  late List<String> calls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    bridge = BackgroundKeepAlive(channel);
    calls = [];
    snapshot = {
      'running': true,
      'promoted': true,
      'userPaused': false,
      'notificationsEnabled': false,
      'ignoringBatteryOptimizations': false,
    };
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getStatus':
          return snapshot;
        case 'lastExitReason':
          return null;
        case 'pause':
        case 'resume':
          final on = call.method == 'resume';
          snapshot.addAll({'running': on, 'promoted': on, 'userPaused': !on});
      }
      return true;
    });
  });

  Future<void> open(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 640);
    addTearDown(tester.view.reset);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    bridge.observe(onForeground: (_) {}, onNetwork: (_) {});
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsPage(scope: null, room: null, keepAlive: bridge),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('后台保持连接'), findsOneWidget);
  }

  tearDown(() => bridge.stop());

  testWidgets('保活开关独立启停，显示真实运行和暂停状态', (tester) async {
    await open(tester);
    expect(find.text('运行中'), findsOneWidget);
    await tester.tap(find.text('后台保活服务'));
    await tester.pumpAndSettle();
    expect(find.textContaining('已手动暂停'), findsOneWidget);
    expect(calls, contains('pause'));
    expect(calls, isNot(contains('stop')));
    await tester.tap(find.text('后台保活服务'));
    await tester.pumpAndSettle();
    expect(calls, contains('resume'));
    expect(find.text('运行中'), findsOneWidget);
  });

  testWidgets('窄屏展示断连提示，跳转系统设置后自动刷新两项权限', (tester) async {
    await open(tester);
    expect(find.text('未开启'), findsOneWidget);
    expect(find.textContaining('约 45 秒可能断连'), findsOneWidget);
    for (final (row, method, field, label) in [
      ('系统通知权限', 'openNotificationSettings', 'notificationsEnabled', '已开启'),
      (
        '电池优化豁免',
        'openBatteryOptimizationSettings',
        'ignoringBatteryOptimizations',
        '已允许后台高耗电',
      ),
    ]) {
      await tester.tap(find.text(row));
      await tester.pump();
      expect(calls.last, method);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      snapshot[field] = true;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('系统拒绝和未知权限不显示为运行中或已授权', (tester) async {
    snapshot.addAll({
      'promoted': false,
      'lastFailure': 'securityException',
      'notificationsEnabled': null,
    });
    await open(tester);
    expect(find.textContaining('未运行'), findsOneWidget);
    expect(find.textContaining('无法读取'), findsOneWidget);
    expect(find.text('运行中'), findsNothing);
  });
}
