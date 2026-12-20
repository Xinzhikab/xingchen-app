import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/settings.dart';
import 'package:sw_app/screens/getting_started.dart';
import 'package:sw_app/smoke_config.dart';
import 'package:sw_app/update_service.dart';
import 'package:sw_app/widgets.dart';

void main() {
  late Directory storage;
  const paths = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    storage = await Directory.systemTemp.createTemp('app05-guide-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(paths, (_) async => storage.path);
    SharedPreferences.setMockInitialValues({'update_auto_check': false});
    await UpdateService.I.ensureLoaded();
  });
  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(paths, null);
    await storage.delete(recursive: true);
  });

  testWidgets('持续保持房间连接仅小测显示，默认关，关闭总开关后不再自动开启', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(platform: TargetPlatform.android),
      home: const SettingsScreen(),
    ));
    await tester.scrollUntilVisible(find.text('听视频后台音频'), 250,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    const title = '持续保持房间连接';
    expect(find.text(title), kSmokeBuild ? findsOneWidget : findsNothing);
    if (!kSmokeBuild) return;
    Finder toggle(String label) => find.descendant(
      of: find.ancestor(of: find.text(label), matching: find.byType(Row)).first,
      matching: find.byType(AppSwitch),
    );
    final persistent = toggle(title);
    final master = toggle('后台连接保护');
    expect(tester.widget<AppSwitch>(persistent).value, isFalse);
    for (final control in [persistent, master, master]) {
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
      expect(tester.widget<AppSwitch>(persistent).value, control == persistent);
      expect(tester.widget<AppSwitch>(persistent).onChanged != null,
          tester.widget<AppSwitch>(master).value);
    }
  });

  testWidgets('小测提供两次启动的本地日志入口，正式版保留原入口', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: SettingsScreen()));
    final tile = find.text(kSmokeBuild ? '本地诊断日志' : '上传诊断日志');
    await tester.scrollUntilVisible(tile, 350, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(tile.hitTestable(), findsOneWidget);
    if (!kSmokeBuild) return;
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(find.text('复制本次启动日志'), findsOneWidget);
    expect(find.text('复制上次启动日志'), findsOneWidget);
    expect(find.text('上传日志'), findsNothing);
  });

  for (final narrow in [false, true]) {
    testWidgets('设置新手引导实际路由可重复进入返回 narrow=$narrow', (tester) async {
      tester.view.physicalSize = Size(narrow ? 320 : 390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(narrow ? 2 : 1)), child: child!),
        home: const SettingsScreen(),
      ));
      final guide = find.byType(GettingStartedPage);
      expect(guide, findsNothing);
      for (var i = 0; i < 2; i++) {
        await tester.scrollUntilVisible(find.text('新手引导'), 350,
          scrollable: find.byType(Scrollable).first);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('新手引导'));
        await tester.pumpAndSettle();
        expect(find.text('新手引导').hitTestable(), findsOneWidget);
        await tester.tap(find.text('新手引导'));
        await tester.pumpAndSettle();
        expect(guide, findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byType(BackButton));
        await tester.pumpAndSettle();
        expect(guide, findsNothing);
        expect(find.text('设置'), findsOneWidget);
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
}
