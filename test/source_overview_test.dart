import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/source_overview.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/screens/source_hub.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/app_theme_color.dart';

import 'source_v2_test.dart' show providerJson, bind;

Future<void> openDrive(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('source-config-drive')));
  await tester.pumpAndSettle();
}

Future<void> dragCard(WidgetTester tester, String from, String to) async {
  Offset center(String id) =>
      tester.getCenter(find.byKey(ValueKey('source-config-$id')));
  final gesture = await tester.startGesture(center(from));
  await tester.pump(const Duration(milliseconds: 650));
  await gesture.moveTo(center(to));
  await tester.pump();
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('挂起probe遇同scope撤权或切房均不回填，点击过期重验且失败不挂加载', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime.utc(2026);
    var probes = 0;
    var fail = false;
    var pending = Completer<Map<String, dynamic>>();
    final model = SourceV2Controller(
      now: () => now,
      post: (action, _) async {
        if (action == 'probe') {
          probes++;
          return pending.future;
        }
        if (fail) throw StateError('synthetic failure');
        return {
          'success': true,
          'providers': [providerJson()],
        };
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(controller: model)),
      ),
    );
    await tester.pumpAndSettle();
    await openDrive(tester);
    await tester.tap(find.text('测速'));
    await tester.pump();
    bind(model, owner: false);
    await tester.pumpAndSettle();
    pending.complete({
      'success': true,
      'reachable': true,
      'latencyMs': 99,
      'measurement': 'openlist-metadata',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('元数据响应 99'), findsNothing);
    expect(find.text('测速'), findsNothing);
    expect(sourceProbeState(model, 'drive'), SourceProbeState.denied);
    expect(find.textContaining('权限已变化'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    bind(model);
    await tester.pumpAndSettle();
    await openDrive(tester);
    pending = Completer<Map<String, dynamic>>();
    await tester.tap(find.text('测速'));
    await tester.pump();
    bind(model, scope: 'room-B');
    await tester.pumpAndSettle();
    pending.complete({
      'success': true,
      'reachable': true,
      'latencyMs': 88,
      'measurement': 'openlist-metadata',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('元数据响应 88'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openDrive(tester);
    // 不pump：旧按钮尚在树中，点击也必须以当前时钟重新校验。
    now = now.add(const Duration(minutes: 5));
    await tester.tap(find.text('测速'));
    await tester.pumpAndSettle();
    expect(probes, 2);
    expect(find.text('测速'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    fail = true;
    await tester.tap(find.byTooltip('刷新片源状态'));
    await tester.pumpAndSettle();
    expect(find.textContaining('部分数量暂不可用'), findsOneWidget);
    expect(find.text('正在确认来源状态'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('迟到持久化恢复不覆盖操作，写失败可重试，重开恢复布局顺序', (tester) async {
    SharedPreferences.setMockInitialValues({'source.cardGrid.v1': false});
    final oldPrefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({});
    final currentPrefs = await SharedPreferences.getInstance();
    final restore = Completer<SharedPreferences>();
    var first = true;
    var failing = false;
    Future<SharedPreferences> prefs() {
      if (first) {
        first = false;
        return restore.future;
      }
      return failing
          ? Future.error(StateError('synthetic storage failure'))
          : Future.value(currentPrefs);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(preferences: prefs)),
      ),
    );
    await dragCard(tester, 'drive', 'rules');
    restore.complete(oldPrefs);
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('网盘')).dx,
      greaterThan(tester.getCenter(find.text('规则')).dx),
    );
    failing = true;
    await dragCard(tester, 'drive', 'apps');
    expect(find.text('布局保存或读取失败，点击重试'), findsOneWidget);
    failing = false;
    await tester.tap(find.text('布局保存或读取失败，点击重试'));
    await tester.pumpAndSettle();
    expect(find.text('布局保存或读取失败，点击重试'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: SourceScreen(preferences: () async => currentPrefs),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(currentPrefs.getStringList(currentPrefs.getKeys().single), [
      'rules',
      'live',
      'apps',
      'drive',
    ]);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('source-config-rules'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const ValueKey('source-config-drive'))).dy,
      ),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('缺数据和权限不是未配；成功空枚举、授权、失效、过期各自显示', () async {
    var now = DateTime.utc(2026);
    var providers = <Map<String, dynamic>>[];
    final model = SourceV2Controller(
      now: () => now,
      post: (_, _) async => {'success': true, 'providers': providers},
    );
    addTearDown(model.dispose);
    expect(sourceOverview(model, 'drive').title, '状态未知');
    bind(model);
    expect(sourceOverview(model, 'drive').title, '状态未知');
    await model.loadProviders();
    expect(sourceOverview(model, 'drive').title, '未配置');
    providers = [providerJson()];
    await model.loadProviders();
    expect(sourceOverview(model, 'drive').title, '已配置');
    providers = [
      {...providerJson(), 'status': 'unavailable'},
    ];
    await model.loadProviders();
    expect(sourceOverview(model, 'drive').title, '存在失效来源');
    providers = [
      {
        ...providerJson(),
        'status': 'authorization-required',
        'configured': false,
      },
    ];
    await model.loadProviders();
    expect(sourceOverview(model, 'drive').title, '未配置');
    now = now.add(const Duration(minutes: 5));
    expect(sourceOverview(model, 'drive').title, '状态已过期');
    bind(model, scope: 'new-room');
    expect(sourceOverview(model, 'drive').title, '状态未知');
  });

  testWidgets('配置回返/切房自动更新，刷新清测速，过期禁测；布局与顺序持久化', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime.utc(2026);
    var reads = 0;
    final model = SourceV2Controller(
      now: () => now,
      post: (action, _) async {
        if (action == 'providers') {
          reads++;
          return {
            'success': true,
            'providers': [providerJson()],
          };
        }
        return {
          'success': true,
          'reachable': true,
          'latencyMs': 12,
          'measurement': 'openlist-metadata',
        };
      },
    );
    addTearDown(model.dispose);
    bind(model);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(controller: model)),
      ),
    );
    await tester.pumpAndSettle();
    expect(reads, 1);
    await openDrive(tester);
    await tester.tap(find.text('测速').first);
    await tester.pumpAndSettle();
    expect(find.text('片源配置与探测'), findsNothing);
    expect(find.textContaining('元数据响应 12'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('刷新片源状态'));
    await tester.pumpAndSettle();
    expect(find.textContaining('元数据响应 12'), findsNothing);
    expect(reads, 3);
    bind(model, scope: 'room-B');
    await tester.pumpAndSettle();
    expect(reads, 4);
    now = now.add(const Duration(minutes: 6));
    await tester.pump(const Duration(minutes: 1));
    expect(find.textContaining('状态已过期'), findsOneWidget);
    expect(find.text('测速'), findsNothing);
    await dragCard(tester, 'drive', 'apps');
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getStringList(
        prefs.getKeys().singleWhere(
          (key) => key.startsWith('source.order.v2.'),
        ),
      ),
      ['rules', 'live', 'apps', 'drive'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('320宽2倍字与关闭玻璃可滚动，分类紧凑入口在首屏', (tester) async {
    final previousGlass = AppThemeColor.liquidGlassMode;
    AppThemeColor.setLiquidGlassMode(AppLiquidGlassMode.none);
    addTearDown(() => AppThemeColor.setLiquidGlassMode(previousGlass));
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(320, 720),
            textScaler: TextScaler.linear(2),
          ),
          child: const Scaffold(body: SourceScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.drag(find.byType(ListView).first, const Offset(0, -550));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: MediaSourceEntries(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('网盘').hitTestable(), findsOneWidget);
    expect(find.text('App').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
