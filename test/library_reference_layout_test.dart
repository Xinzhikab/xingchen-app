import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/screens/source.dart';
import 'package:sw_app/screens/source_hub.dart';
import 'package:sw_app/screens/source_discovery.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('真实记录投影单行横卡，搜索保留续看，收藏和总览可达', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final groups = List.generate(
      3,
      (i) => SeriesGroup(
        meta: SeriesMeta(id: 'fixture-$i', title: '合成片$i'),
        episodes: [
          EpisodeMeta(
            seriesId: 'fixture-$i',
            quarkPath: '/fixture/$i',
            lastWatchedAt: i < 2 ? i + 1 : 0,
            durationSeconds: 100,
            watchedSeconds: 12,
          ),
        ],
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(initialGroups: groups),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-resume-pager')), findsOneWidget);
    expect(find.text('装饰图'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const Key('library-resume-pager')),
        matching: find.byKey(const Key('title-poster')),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('我的收藏'),
      150,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('我的收藏'), findsOneWidget);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '合成片1');
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('catalog-local:fixture-1')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('catalog-local:fixture-0')), findsNothing);
    expect(find.byKey(const Key('library-resume-pager')), findsOneWidget);
    expect(find.text('合成片0'), findsNothing);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('我的收藏'),
      150,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('我的收藏'), findsOneWidget);
    await tester.tap(find.text('全部 ›').last);
    await tester.pumpAndSettle();
    expect(find.byTooltip('返回片库总览'), findsOneWidget);
    await tester.tap(find.byTooltip('返回片库总览'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('我的收藏'),
      150,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('我的收藏'), findsOneWidget);
  });
  testWidgets('从我的进入收藏不受之前搜索标签或多选影响', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final groups = [
      for (final name in ['甲', '乙'])
        SeriesGroup(
          meta: SeriesMeta(id: name, title: '测试$name', tags: [name]),
          episodes: [],
        ),
    ];
    Future<void> show(String? section) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: LibraryScreen(initialGroups: groups, initialSection: section),
        ),
      );
      await tester.pumpAndSettle();
    }

    await show(null);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('甲'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('测试乙'), findsNothing);
    await tester.ensureVisible(find.text('测试甲'));
    await tester.pumpAndSettle();
    await tester.longPress(find.text('测试甲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 部'), findsOneWidget);
    await show('favorites');
    expect(find.text('已选 1 部'), findsNothing);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    expect(find.text('测试甲'), findsOneWidget);
    expect(find.text('测试乙'), findsOneWidget);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('320宽/$scale字：真实空片库保留原稿四段骨架、搜索和分类可达', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(320, 752);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(320, 752),
              textScaler: TextScaler.linear(scale),
            ),
            child: const LibraryScreen(initialGroups: []),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('继续观看'), findsOneWidget);
      expect(find.byType(MediaSourceEntries), findsNothing);
      expect(find.byType(ContentChannels), findsOneWidget);
      expect(find.text('从第一部开始'), findsOneWidget);
      expect(find.byTooltip('全部续看'), findsNothing);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.byTooltip('搜索片库'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.byTooltip('搜索片库'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('我的片单'),
        140,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .first,
      );
      expect(find.text('我的收藏'), findsOneWidget);
      expect(find.text('房间片单尚未接入'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('片源默认两列，四个分类独立玻璃卡片', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(body: SourceScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换网格'), findsNothing);
    final first = tester.getTopLeft(
      find.byKey(const ValueKey('source-config-drive')),
    );
    final second = tester.getTopLeft(
      find.byKey(const ValueKey('source-config-rules')),
    );
    expect(first.dx, lessThan(second.dx));
    expect(first.dy, second.dy);
    expect(find.byType(SourceCategoryIcon), findsNWidgets(4));
    expect(find.byTooltip('切换列表'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
