import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/growth.dart';

Widget page(String scope, Map<String, dynamic> Function(String) reply) =>
    MaterialApp(
      home: GrowthPage(
        scope: scope,
        enabled: true,
        action: (action) async => reply(action),
      ),
    );

Map<String, dynamic> result(int xp, {bool checked = false}) => {
  'success': true,
  'profile': {'level': xp ~/ 100 + 1, 'xp': xp, 'checkedIn': checked},
  'ranking': [],
};

void main() {
  testWidgets('320 宽双倍字体下升级提示和签到按钮可见且无溢出', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 840);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var checked = false;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: GrowthPage(
            scope: 'narrow',
            enabled: true,
            action: (action) async {
              if (action == 'check-in') checked = true;
              return result(checked ? 100 : 95, checked: checked);
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('每日签到'));
    await tester.tap(find.text('每日签到'));
    await tester.pumpAndSettle();
    expect(find.text('恭喜升至 2 级！'), findsOneWidget);
    expect(find.text('今日已签到'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('首次显示进度，手动刷新跨级只庆祝一次，换身份不沿用旧等级', (tester) async {
    var xp = 99;
    await tester.pumpWidget(page('A', (_) => result(xp)));
    await tester.pumpAndSettle();
    expect(find.text('距下一级还差 1 XP'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
    xp = 200;
    await tester.tap(find.text('刷新成长状态'));
    await tester.pumpAndSettle();
    expect(find.text('恭喜升至 3 级！'), findsOneWidget);
    expect(find.text('距下一级还差 100 XP'), findsOneWidget);
    await tester.tap(find.text('刷新成长状态'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
    await tester.pumpWidget(page('B', (_) => result(410)));
    await tester.pumpAndSettle();
    expect(find.text('距下一级还差 90 XP'), findsOneWidget);
    expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
  });

  testWidgets('签到升级后自动刷新保留庆祝，榜单失败也不撤销已确认的升级', (tester) async {
    for (final fail in [false, true]) {
      var checked = false;
      await tester.pumpWidget(
        page('scope-$fail', (action) {
          if (action == 'check-in') checked = true;
          if (checked && fail && action == 'ranking') return {'success': false};
          return result(checked ? 100 : 95, checked: checked);
        }),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('每日签到'));
      await tester.pumpAndSettle();
      expect(find.text('恭喜升至 2 级！'), findsOneWidget);
      expect(find.text('签到已确认'), findsOneWidget);
      expect(find.byIcon(Icons.emoji_events_rounded), findsOneWidget);
    }
  });

  testWidgets('不完整或不一致的资料不预测进度，不触发庆祝', (tester) async {
    var reply = result(99);
    await tester.pumpWidget(page('A', (_) => reply));
    await tester.pumpAndSettle();
    for (final xp in [null, -1, '100', 1]) {
      reply = {
        'success': true,
        'profile': {'xp': xp, 'level': 2},
        'ranking': [],
      };
      await tester.tap(find.text('刷新成长状态'));
      await tester.pumpAndSettle();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.emoji_events_rounded), findsNothing);
    }
  });
}
