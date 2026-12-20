import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/screens/home.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/screens/profile.dart';
import 'package:sw_app/screens/watch_history.dart';
import 'package:sw_app/screens/year_review.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/widgets.dart' show CapsuleTabBar;

void main() {
  final s = AppSession.I;
  int favorites = 0;
  int resumed = 0;
  Future<void> open(
    WidgetTester tester, {
    bool couple = false,
    bool empty = false,
    double scale = 1,
  }) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    favorites = resumed = 0;
    s.roomState = {'id': 'DEMO', 'type': couple ? 'couple' : 'ordinary'};
    s.me = {'username': 'tester'};
    s.couplePartner = 'second';
    s.couplePartnerProfile = {'roomId': 'DEMO', 'online': true};
    s.history = [
      if (!empty)
        {
          'fileId': 'synthetic',
          'title': '入口测试片',
          'duration': 100,
          'progress': 40,
          'lastWatchTime': DateTime(2025, 8, 12).toIso8601String(),
        },
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: ProfileScreen(
            onLogout: () {},
            onChangeServer: () {},
            onFavorites: () => favorites++,
            onResume: (_) async {
              resumed++;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  testWidgets('从底栏我的两次进入收藏，已访问片库的搜索也能正确退出', (tester) async {
    SharedPreferences.setMockInitialValues({});
    s.roomState = {'id': 'DEMO', 'type': 'ordinary'};
    s.me = {'username': 'tester'};
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: HomeScreen(onLogout: () {}, onChangeServer: () {}),
      ),
    );
    await tester.pump();
    for (final entry in ['收藏', '我的收藏']) {
      await tester.tap(
        find.descendant(
          of: find.byType(CapsuleTabBar),
          matching: find.text('我的'),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(find.text(entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(LibraryScreen), findsOneWidget);
      final search = find.byKey(const Key('library-search'));
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(
        find.descendant(
          of: find.byType(LibraryScreen),
          matching: find.text('我的收藏'),
        ),
        findsOneWidget,
      );
      if (entry == '收藏') {
        await tester.tap(find.byTooltip('搜索片库'));
        await tester.pump();
        await tester.enterText(find.byType(TextField), '临时搜索');
        await tester.pump();
      }
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
  });
  for (final couple in [false, true]) {
    testWidgets('我的首屏个人记录、年度回顾、收藏可达，情侣记录独立 couple=$couple', (tester) async {
      await open(tester, couple: couple);
      expect(find.text('我们的记录'), couple ? findsOneWidget : findsNothing);
      expect(find.text('个人观影记录').hitTestable(), findsOneWidget);
      expect(find.text('年度回顾').hitTestable(), findsOneWidget);
      await tap(tester, find.text('个人观影记录'));
      expect(find.byType(WatchHistoryScreen), findsOneWidget);
      expect(find.text('入口测试片'), findsOneWidget);
      await back(tester);
      await tap(tester, find.text('年度回顾'));
      expect(find.byType(YearReview), findsOneWidget);
      await tap(tester, find.text('8 月 · 1 条'));
      await tap(
        tester,
        find.descendant(
          of: find.byType(YearReview),
          matching: find.text('入口测试片'),
        ),
      );
      expect(find.text('作品详情'), findsOneWidget);
      expect(resumed, 0);
      await back(tester);
      expect(find.byTooltip('返回年度统计'), findsOneWidget);
      await back(tester);
      expect(find.byType(WatchHistoryScreen), findsNothing);
      await tap(tester, find.text('收藏'));
      await tap(tester, find.text('我的收藏'));
      expect(favorites, 2);
      await tap(tester, find.text('看过'));
      expect(find.byType(WatchHistoryScreen), findsOneWidget);
    });
  }
  testWidgets('空记录和大字下入口稳定，年度回顾有空态且能关闭', (tester) async {
    await open(tester, empty: true, scale: 2);
    await tap(tester, find.text('年度回顾'));
    expect(find.text('暂无可按年份统计的观看记录'), findsOneWidget);
    await tap(tester, find.byType(CloseButton));
    await tap(tester, find.text('个人观影记录'));
    expect(find.text('还没有观看记录'), findsOneWidget);
    await tap(tester, find.byTooltip('历史操作'));
    await tap(tester, find.text('年度回顾'));
    expect(find.text('暂无可按年份统计的观看记录'), findsOneWidget);
  });
  testWidgets('从我的年度回顾明确点继续播放时只提交一次并关闭详情和面板', (tester) async {
    await open(tester);
    await tap(tester, find.text('年度回顾'));
    await tap(tester, find.text('8 月 · 1 条'));
    await tap(tester, find.text('入口测试片'));
    await tap(tester, find.text('继续播放'));
    expect(resumed, 1);
    expect(find.byType(YearReview), findsNothing);
    expect(find.text('个人观影记录'), findsOneWidget);
  });
}
