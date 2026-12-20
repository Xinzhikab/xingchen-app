import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

class _Manager extends SourceV2Controller {
  _Manager({required super.post});
  @override
  bool get drivePairing => true;
}

void main() {
  testWidgets('重新登录先显示上次计数，静默刷新不移动卡片，切房不复用', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final gate = Completer<void>();
    var pass = 0;
    Future<void> login(String room) async {
      final model = _Manager(post: (action, body) async {
        if (action == 'providers') {
          if (++pass > 1) await gate.future;
          return {'success': true, 'providers': []};
        }
        return {'success': true, 'drives': List.generate(pass == 1 ? 3 : 1, (_) => {}), 'rules': []};
      })..bind(scope: room, enabled: true, owner: true);
      addTearDown(model.dispose);
      await tester.pumpWidget(MaterialApp(theme:buildTheme(),
        home: Scaffold(body:SourceScreen(key:ObjectKey(model),controller:model))));
      await tester.pumpAndSettle();
    }
    await login('A');
    expect(find.text('3 项'),findsOneWidget);
    await login('A');
    final card=find.byKey(const ValueKey('source-config-drive'));
    final top=tester.getTopLeft(card).dy;
    expect(find.text('3 项'),findsOneWidget);
    expect(find.text('正在确认来源状态'),findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('1 项'),findsOneWidget);
    expect(tester.getTopLeft(card).dy,top);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('只浏览四个子页后返回，不清空数量或重发请求', (tester) async {
    SharedPreferences.setMockInitialValues({});
    var requests = 0;
    final model = _Manager(
      post: (action, body) async {
        if (body['action'] != 'hidden') requests++;
        return {
          'success': true,
          'providers': [],
          'drives': [],
          'rules': [],
          'items': [],
        };
      },
    )..bind(scope: 'A', enabled: true, owner: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(controller: model)),
      ),
    );
    await tester.pumpAndSettle();
    for (final id in ['drive', 'rules', 'live', 'apps']) {
      await tester.tap(find.byKey(ValueKey('source-config-$id')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('0 项'), findsNWidgets(4));
      expect(requests, 3);
    }
    await tester.tap(find.byKey(const ValueKey('source-config-rules')));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.refresh_rounded).last);
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(requests, 7);
  });

  testWidgets('网盘和规则未返回时不报错，失败可重试，切房丢弃旧结果', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final slow = Completer<Map<String, dynamic>>();
    final late = Completer<Map<String, dynamic>>();
    var loads = 0;
    final model = _Manager(
      post: (action, body) async {
        if (action == 'providers') return {'success': true, 'providers': []};
        if (body['action'] == 'rules') return {'success': true, 'rules': []};
        loads++;
        if (loads == 1) return slow.future;
        if (loads == 3) return late.future;
        return {
          'success': true,
          'drives': [
            if (loads == 2) {'name': 'test'},
          ],
        };
      },
    )..bind(scope: 'A', enabled: true, owner: true);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(body: SourceScreen(controller: model)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('正在确认来源状态'), findsNothing);
    expect(find.textContaining('暂不可用'), findsNothing);
    slow.complete({'success': false, 'code': 'FORBIDDEN'});
    await tester.pumpAndSettle();
    expect(find.textContaining('暂不可用'), findsOneWidget);
    Future<void> reload() async {
      await tester.tap(find.byTooltip('刷新片源状态'));
      await tester.pumpAndSettle();
    }

    await reload();
    expect(find.text('1 项'), findsOneWidget);
    await reload();
    model.bind(scope: 'B', enabled: true, owner: true);
    await tester.pumpAndSettle();
    late.complete({
      'success': true,
      'drives': [{}, {}],
    });
    await tester.pumpAndSettle();
    expect(find.text('0 项'), findsNWidgets(4));
    expect(loads, 4);
  });
}
