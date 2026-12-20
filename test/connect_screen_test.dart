import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/connect.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/widgets.dart';

void main() {
  late List<String> savedRecents;
  late String savedStatus;
  late String? savedLastError;

  setUp(() {
    savedRecents = List<String>.from(AppSession.I.recents);
    savedStatus = AppSession.I.status;
    savedLastError = AppSession.I.lastError;
    AppSession.I.recents = [
      'https://synthetic-one.test',
      'https://synthetic-two.test',
    ];
    AppSession.I.status = '';
    AppSession.I.lastError = null;
  });

  tearDown(() {
    AppSession.I.recents = savedRecents;
    AppSession.I.status = savedStatus;
    AppSession.I.lastError = savedLastError;
  });

  Widget wrap(Widget child) {
    return MaterialApp(home: child);
  }

  testWidgets('连接中多次点击最近连接卡片与主按钮只触发 1 次连接请求', (tester) async {
    final completer = Completer<bool>();
    final calledUrls = <String>[];
    var connectedCount = 0;

    await tester.pumpWidget(
      wrap(
        ConnectScreen(
          onConnected: () => connectedCount++,
          connectFn: (rawUrl) {
            calledUrls.add(rawUrl);
            AppSession.I.status = '正在连接服务器…';
            // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
            AppSession.I.notifyListeners();
            return completer.future;
          },
        ),
      ),
    );

    final firstRecent = find.text('https://synthetic-one.test').last;
    final secondRecent = find.text('https://synthetic-two.test');
    final connectButton = find.byType(PillButton);

    // 1. 首次点击「最近连接」卡片，发起第 1 次连接
    await tester.ensureVisible(firstRecent);
    await tester.tap(firstRecent);
    await tester.pump();
    expect(calledUrls, ['https://synthetic-one.test']);
    expect(find.text('正在连接服务器…'), findsOneWidget);

    // 2. 连接过程中疯狂连点最近连接卡片、另一条最近连接、主按钮、键盘提交
    await tester.tap(firstRecent, warnIfMissed: false);
    await tester.pump();
    await tester.ensureVisible(secondRecent);
    await tester.tap(secondRecent, warnIfMissed: false);
    await tester.pump();
    await tester.ensureVisible(connectButton);
    await tester.tap(connectButton, warnIfMissed: false);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    // 确认全程仍只触发 1 次连接请求
    expect(calledUrls.length, 1);
    expect(connectedCount, 0);

    // 3. 验证实时进度提示随 AppSession.I.status 更新
    AppSession.I.status = '正在建立实时通道…';
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    AppSession.I.notifyListeners();
    await tester.pump();
    expect(find.text('正在建立实时通道…'), findsOneWidget);

    AppSession.I.status = '主地址不通，正在切换备用线路…';
    // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
    AppSession.I.notifyListeners();
    await tester.pump();
    expect(find.text('主地址不通，正在切换备用线路…'), findsOneWidget);

    // 4. 握手完成：回调 onConnected，隐藏进度提示
    AppSession.I.status = '';
    completer.complete(true);
    await tester.pumpAndSettle();

    expect(connectedCount, 1);
    expect(find.text('主地址不通，正在切换备用线路…'), findsNothing);
  });

  testWidgets('连接失败显示错误，结束后恢复可点击并可再次发起连接', (tester) async {
    var attempt = 0;
    final completers = [Completer<bool>(), Completer<bool>()];
    final calledUrls = <String>[];
    var connectedCount = 0;

    await tester.pumpWidget(
      wrap(
        ConnectScreen(
          onConnected: () => connectedCount++,
          connectFn: (rawUrl) {
            calledUrls.add(rawUrl);
            final idx = attempt++;
            AppSession.I.status = '正在连接服务器…';
            // ignore: invalid_use_of_protected_member, invalid_use_of_visible_for_testing_member
            AppSession.I.notifyListeners();
            return completers[idx].future;
          },
        ),
      ),
    );

    final firstRecent = find.text('https://synthetic-one.test').last;
    final secondRecent = find.text('https://synthetic-two.test');

    // 1. 首次连接发起
    await tester.ensureVisible(firstRecent);
    await tester.tap(firstRecent);
    await tester.pump();
    expect(calledUrls, ['https://synthetic-one.test']);

    // 连接中「最近连接」卡片视觉降透明（opacity < 1）
    final recentOpacityFinder = find.ancestor(
      of: secondRecent,
      matching: find.byType(AnimatedOpacity),
    );
    expect(
      tester.widget<AnimatedOpacity>(recentOpacityFinder).opacity,
      lessThan(1.0),
    );

    // 2. 模拟连接失败
    AppSession.I.status = '';
    AppSession.I.lastError = '连接超时，请检查网络或隧道状态';
    completers[0].complete(false);
    await tester.pumpAndSettle();

    expect(connectedCount, 0);
    expect(find.text('连接超时，请检查网络或隧道状态'), findsOneWidget);

    // 恢复正常透明度
    expect(
      tester.widget<AnimatedOpacity>(recentOpacityFinder).opacity,
      equals(1.0),
    );

    // 3. 失败结束后恢复可点击，再点另一条「最近连接」可正常发起第 2 次连接
    await tester.ensureVisible(secondRecent);
    await tester.tap(secondRecent);
    await tester.pump();

    expect(calledUrls, [
      'https://synthetic-one.test',
      'https://synthetic-two.test',
    ]);
    // 再次连接时旧错误条已清空并展示进度提示
    expect(find.text('连接超时，请检查网络或隧道状态'), findsNothing);
    expect(find.text('正在连接服务器…'), findsOneWidget);

    AppSession.I.status = '';
    completers[1].complete(true);
    await tester.pumpAndSettle();

    expect(connectedCount, 1);
  });
}
