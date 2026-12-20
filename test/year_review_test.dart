import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/year_review.dart';
import 'package:sw_app/screens/watch_history.dart';

void main() {
  test('沿用观看历史的 92% 完播线，非有限进度不算完播', () {
    for (final progress in [91, 92, double.nan, double.infinity]) {
      final item = resolveHistoryItem({
        'fileId': 'local-example',
        'duration': 100,
        'progress': progress,
      });
      expect(item.isFinished, progress == 92);
    }
  });
  test('无效、溢出时间不参与回顾', () {
    for (final t in [
      double.nan,
      double.infinity,
      1e30,
      'NaN',
      '-1',
      'invalid',
    ]) {
      expect(parseHistoryTime(t), isNull);
    }
  });
  testWidgets('元旦也选最近有记录的年份，按作品去重，月份倒序且忽略缺失和未来时间', (tester) async {
    ReviewEntry row(DateTime? date, bool finished) => ReviewEntry(
      date: date,
      finished: finished,
      title: '样本',
      workKey: 'same',
      subtitle: '测试',
      onTap: () {},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YearReview(
            now: DateTime(2027, 1, 1, 12),
            entries: [
              row(DateTime(2026, 1, 1), false),
              row(DateTime(2026, 12, 31, 23, 59), true),
              row(null, true),
              row(DateTime(2027, 1, 1, 10), true),
              row(DateTime(2027, 1, 2), true),
            ],
          ),
        ),
      ),
    );
    expect(find.text('1 条记录 · 已看完 1 条 · 1 部作品'), findsOneWidget);
    expect(find.text('12 月 · 1 条'), findsNothing);
    await tester.tap(find.text('2026 年'));
    await tester.pumpAndSettle();
    expect(find.text('2 条记录 · 已看完 1 条 · 1 部作品'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('12 月 · 1 条')).dy,
      lessThan(tester.getTopLeft(find.text('1 月 · 1 条')).dy),
    );
  });
  testWidgets('无有效记录显示空态', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: YearReview(now: DateTime(2027), entries: const []),
        ),
      ),
    );
    expect(find.text('暂无可按年份统计的观看记录'), findsOneWidget);
  });
}
