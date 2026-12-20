import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/growth.dart';

Map<String, dynamic> reply(String name, {bool checkedIn = false}) => {
  'success': true,
  'profile': {'level': 1, 'xp': checkedIn ? 5 : 0, 'checkedIn': checkedIn},
  'ranking': [{'username': name, 'level': 1, 'xp': checkedIn ? 5 : 0}],
};

void main() {
  testWidgets('首次和两种刷新单次ranking同时更新成长与本人榜', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(MaterialApp(home: GrowthPage(scope: 'A', enabled: true,
      action: (a) async { calls.add(a); return reply('synthetic-${calls.length}'); })));
    await tester.pumpAndSettle();
    expect(calls, ['ranking']);
    expect(find.text('synthetic-1'), findsOneWidget);
    for (final label in ['刷新成长状态', '刷新榜单']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(calls, ['ranking', 'ranking', 'ranking']);
    expect(find.text('synthetic-3'), findsOneWidget);
  });

  testWidgets('签到防重入且确认后拉新榜，旧榜不冒充最新', (tester) async {
    final check = Completer<Map<String, dynamic>>();
    final calls = <String>[];
    var rankings = 0;
    await tester.pumpWidget(MaterialApp(home: GrowthPage(scope: 'A', enabled: true,
      action: (a) {
        calls.add(a);
        if (a == 'check-in') return check.future;
        return Future.value(reply('synthetic-${++rankings}', checkedIn: rankings > 1));
      })));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日签到'));
    await tester.pump();
    await tester.tap(find.text('每日签到'));
    expect(calls, ['ranking', 'check-in']);
    check.complete({'success': true, 'profile': {'level': 1, 'xp': 5, 'checkedIn': true}});
    await tester.pumpAndSettle();
    expect(calls, ['ranking', 'check-in', 'ranking']);
    expect(find.text('synthetic-2'), findsOneWidget);
    expect(find.text('今日已签到'), findsOneWidget);
  });

  testWidgets('profile-only和失败不是空榜，确认空数组才显示暂无榜单', (tester) async {
    var attempt = 0;
    await tester.pumpWidget(MaterialApp(home: GrowthPage(scope: 'A', enabled: true,
      action: (_) async => switch (++attempt) {
        1 => {'success': false},
        2 => {'success': true, 'profile': {'level': 1, 'xp': 0, 'checkedIn': false}},
        _ => {'success': true, 'ranking': <Map>[]},
      })));
    await tester.pumpAndSettle();
    expect(find.text('暂无可显示的本房榜单'), findsNothing);
    expect(find.text('榜单加载失败，请刷新重试'), findsOneWidget);
    await tester.tap(find.text('刷新榜单'));
    await tester.pumpAndSettle();
    expect(find.text('经验 0 XP'), findsOneWidget);
    expect(find.text('服务端暂未返回本房榜单'), findsOneWidget);
    await tester.tap(find.text('刷新榜单'));
    await tester.pumpAndSettle();
    expect(find.text('暂无可显示的本房榜单'), findsOneWidget);
  });

  testWidgets('切scope新榜单次ranking且旧签到迟到不继续请求或回写', (tester) async {
    final late = Completer<Map<String, dynamic>>();
    final calls = <String>[];
    Widget page(String scope) => MaterialApp(home: GrowthPage(scope: scope, enabled: true,
      action: (a) { calls.add('$scope:$a');
        return a == 'check-in' ? late.future : Future.value(reply('synthetic-$scope')); }));
    await tester.pumpWidget(page('A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日签到'));
    await tester.pumpWidget(page('B'));
    await tester.pumpAndSettle();
    late.complete(reply('old-A', checkedIn: true));
    await tester.pumpAndSettle();
    expect(calls, ['A:ranking', 'A:check-in', 'B:ranking']);
    expect(find.text('synthetic-B'), findsOneWidget);
    expect(find.text('old-A'), findsNothing);
  });

  testWidgets('签到确认但榜单刷新失败仍保留真实签到，失败不显示空榜且可重试', (tester) async {
    var rankings = 0;
    await tester.pumpWidget(MaterialApp(home: GrowthPage(scope: 'A', enabled: true,
      action: (a) async {
        if (a == 'check-in') {
          return {'success': true, 'profile': {'level': 1, 'xp': 5, 'checkedIn': true}};
        }
        if (++rankings == 2) throw StateError('private-failure');
        return reply('synthetic-$rankings', checkedIn: rankings > 1);
      })));
    await tester.pumpAndSettle();
    await tester.tap(find.text('每日签到'));
    await tester.pumpAndSettle();
    expect(find.text('今日已签到'), findsOneWidget);
    expect(find.text('经验 5 XP'), findsOneWidget);
    expect(find.text('榜单加载失败，请刷新重试'), findsOneWidget);
    expect(find.text('暂无可显示的本房榜单'), findsNothing);
    expect(find.textContaining('private-failure'), findsNothing);
    await tester.tap(find.text('刷新榜单'));
    await tester.pumpAndSettle();
    expect(find.text('synthetic-3'), findsOneWidget);
    expect(find.text('榜单加载失败，请刷新重试'), findsNothing);
  });

  testWidgets('进页加载不冒充空榜，退出后晚响应安全丢弃', (tester) async {
    final late = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(home: GrowthPage(scope: 'A', enabled: true,
      action: (_) => late.future)));
    expect(find.text('正在加载本房榜单…'), findsOneWidget);
    expect(find.text('暂无可显示的本房榜单'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    late.complete(reply('late-member'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
