import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/sleep_timer_picker.dart';

void main() {
  testWidgets('自定义分钟拒绝越界和非整数，确认后才提交', (tester) async {
    int? minutes;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SleepTimerPicker(
            until: null,
            afterEpisode: false,
            onPick: (v) => minutes = v.minutes,
          ),
        ),
      ),
    );
    for (final value in ['0', '181', '1.5', 'abc', '']) {
      await tester.enterText(find.byType(TextField), value);
      await tester.tap(find.text('设定'));
      await tester.pump();
      expect(find.text('请输入 1 至 180 的整数'), findsOneWidget);
      expect(minutes, isNull);
    }
    await tester.enterText(find.byType(TextField), '27');
    await tester.tap(find.text('设定'));
    await tester.pump();
    expect(minutes, 27);
  });
  testWidgets('窄屏大字可滚动选择预设、片尾暂停或关闭', (tester) async {
    tester.view.physicalSize = const Size(320, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final calls = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2)),
            child: SleepTimerPicker(
              until: null,
              afterEpisode: true,
              onPick: (v) => calls.add('${v.minutes}/${v.afterEpisode}'),
            ),
          ),
        ),
      ),
    );
    for (final label in ['90 分钟后暂停', '播完本集后暂停', '关闭定时']) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pump();
    }
    expect(calls, ['90/false', '0/true', '0/false']);
    expect(tester.takeException(), isNull);
  });
}
