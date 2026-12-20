import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/getting_started.dart';
import 'package:sw_app/smoke_config.dart';

Future<void> tapVisible(WidgetTester tester, String label) async {
  final target = find.text(label);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> openGuide(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const GettingStartedPage()),
            ),
            child: const Text('打开引导'),
          ),
        ),
      ),
    ),
  );
  await tapVisible(tester, '打开引导');
}

void main() {
  testWidgets('目录跳到指定步骤，取消目录不影响进度', (tester) async {
    await openGuide(tester);
    await tester.tap(find.byTooltip('引导目录'));
    await tester.pumpAndSettle();
    await tapVisible(tester, '调整聊天显示');
    expect(find.text('第 3 / 4 步'), findsOneWidget);
    await tester.tap(find.byTooltip('引导目录'));
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(8, 500));
    await tester.pumpAndSettle();
    expect(find.text('第 3 / 4 步'), findsOneWidget);
    await tapVisible(tester, '下一步');
    expect(find.text('收藏的范围'), findsOneWidget);
  });

  testWidgets('只显示当前构建可用的连接引导', (tester) async {
    await openGuide(tester);
    expect(find.textContaining('填入远程小测地址'),
        kRemoteSmoke ? findsOneWidget : findsNothing);
    expect(find.textContaining('填入本机小测地址'),
        kSmokeBuild && !kRemoteSmoke ? findsOneWidget : findsNothing);
    expect(find.textContaining('填写服务器地址'),
        kSmokeBuild ? findsNothing : findsOneWidget);
  });

  testWidgets('手动前后翻步，首步不能后退，末步可重新阅读', (tester) async {
    await openGuide(tester);
    expect(find.text('连接与入房'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '上一步'))
          .onPressed,
      isNull,
    );
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('第 1 / 4 步'), findsOneWidget);
    await tapVisible(tester, '下一步');
    expect(find.text('片库选片与投票'), findsOneWidget);
    await tapVisible(tester, '上一步');
    expect(find.text('第 1 / 4 步'), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tapVisible(tester, '下一步');
    }
    expect(find.text('收藏的范围'), findsOneWidget);
    expect(find.text('下一步'), findsNothing);
    await tapVisible(tester, '重新阅读');
    expect(find.text('第 1 / 4 步'), findsOneWidget);
  });

  testWidgets('中途跳过返回原页，再打开从第一步开始', (tester) async {
    await openGuide(tester);
    await tapVisible(tester, '下一步');
    await tapVisible(tester, '跳过');
    expect(find.text('打开引导'), findsOneWidget);
    expect(find.byType(GettingStartedPage), findsNothing);
    await tapVisible(tester, '打开引导');
    expect(find.text('第 1 / 4 步'), findsOneWidget);
  });

  testWidgets('完成返回原页，导航返回也安全退出', (tester) async {
    await openGuide(tester);
    for (var i = 0; i < 3; i++) {
      await tapVisible(tester, '下一步');
    }
    await tapVisible(tester, '完成');
    expect(find.text('打开引导'), findsOneWidget);
    await tapVisible(tester, '打开引导');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('打开引导'), findsOneWidget);
  });

  testWidgets('根路由跳过和完成不移除唯一页面', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: GettingStartedPage()));
    await tapVisible(tester, '跳过');
    expect(find.byType(GettingStartedPage), findsOneWidget);
    for (var i = 0; i < 3; i++) {
      await tapVisible(tester, '下一步');
    }
    await tapVisible(tester, '完成');
    expect(find.byType(GettingStartedPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final brightness in Brightness.values) {
    testWidgets('窄屏大字可滚动完成全部步骤：${brightness.name}', (tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final scheme = ColorScheme.fromSeed(
        seedColor: Colors.indigo,
        brightness: brightness,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2.5)),
            child: child!,
          ),
          home: const GettingStartedPage(),
        ),
      );
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(
        Theme.of(tester.element(find.byType(GettingStartedPage)))
            .colorScheme
            .brightness,
        brightness,
      );
      for (var i = 0; i < 3; i++) {
        expect(tester.takeException(), isNull);
        await tapVisible(tester, '下一步');
      }
      await tapVisible(tester, '重新阅读');
      expect(find.text('第 1 / 4 步'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
