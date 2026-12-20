import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Reuse the installed preferences package's in-memory platform for fault injection.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/theme.dart';

List<SeriesGroup> fixtureGroups(int count) => List.generate(
  count,
  (i) => SeriesGroup(
    meta: SeriesMeta(
      id: 'local-$i',
      title: '真实路径测试$i',
      bookmarked: i == 0,
      year: i.isEven ? '2024' : '2025',
      tags: [i.isEven ? '剧情' : '喜剧'],
    ),
    episodes: [
      EpisodeMeta(
        seriesId: 'local-$i',
        quarkPath: '/synthetic/$i',
        episode: i + 1,
        lastWatchedAt: i + 100,
        watchedSeconds: 60,
        durationSeconds: 600,
      ),
    ],
  ),
);

Future<void> openLibrary(WidgetTester tester, List<SeriesGroup> groups) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: LibraryScreen(initialGroups: groups),
    ),
  );
  await tester.pumpAndSettle();
}

class _FailingResumeStore extends InMemorySharedPreferencesStore {
  _FailingResumeStore() : super.empty();
  bool fail = true;
  @override
  Future<bool> setValue(String type, String key, Object value) =>
      fail && key.contains('library.resume-hidden')
      ? Future.value(false)
      : super.setValue(type, key, value);
}

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('续看单横卡手动切换，全部页确认移除保留历史进度并重开恢复隐藏', (tester) async {
    final groups = fixtureGroups(3);
    await openLibrary(tester, groups);
    expect(find.byKey(const Key('library-resume-pager')), findsOneWidget);
    expect(find.text('第 3 集 · 1:00'), findsOneWidget);
    await tester.drag(
      find.byKey(const Key('library-resume-pager')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('第 2 集 · 1:00'), findsOneWidget);
    await tester.tap(find.byTooltip('全部续看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('resume-local:local-2')));
    await tester.pump();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保留观看历史和进度'), findsOneWidget);
    await tester.tap(find.text('取消').last);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 部'), findsOneWidget);
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();
    expect(groups.last.episodes.single.watchedSeconds, 60);
    await tester.pumpWidget(const SizedBox.shrink());
    await openLibrary(tester, groups);
    expect(find.text('第 2 集 · 1:00'), findsOneWidget);
    groups.last.episodes.single.lastWatchedAt++;
    await tester.pumpWidget(const SizedBox.shrink());
    await openLibrary(tester, groups);
    expect(find.text('第 3 集 · 1:00'), findsOneWidget);
  });

  testWidgets('长按先菜单，全量跨页收藏跳过已有收藏，撤销只还原新增', (tester) async {
    final groups = fixtureGroups(25);
    await openLibrary(tester, groups);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('catalog-local:local-1')),
    );
    await tester.longPress(find.byKey(const ValueKey('catalog-local:local-1')));
    await tester.pumpAndSettle();
    expect(find.text('加入片单'), findsOneWidget);
    expect(find.textContaining('已选'), findsNothing);
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 24 部'), findsOneWidget);
    await tester.tap(find.text('收藏所选 24 部'));
    await tester.pumpAndSettle();
    expect(find.text('撤销'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await openLibrary(tester, groups);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('catalog-local:local-1')),
    );
    await tester.longPress(find.byKey(const ValueKey('catalog-local:local-1')));
    await tester.pumpAndSettle();
    expect(find.text('加入收藏'), findsOneWidget);
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 24 部'), findsOneWidget);
  });

  testWidgets('筛选草稿关闭不生效，同列或跨列且，搜索和分类固定', (tester) async {
    await openLibrary(tester, fixtureGroups(25));
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('剧情'));
    await tester.tap(find.text('2025'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 0 部'), findsOneWidget);
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重置'));
    await tester.tap(find.byTooltip('放弃筛选修改'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 0 部'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.text('筛选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('喜剧'));
    await tester.tap(find.text('2025'));
    await tester.tap(find.text('2024'));
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 13 部'), findsOneWidget);
  });

  testWidgets('中文选词期间不刷新，提交后搜索，清空恢复分页和原位置', (tester) async {
    final groups = fixtureGroups(40);
    for (final g in groups) {
      g.episodes.single.lastWatchedAt = 0;
    }
    await openLibrary(tester, groups);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('catalog-local:local-25')),
      300,
      maxScrolls: 60,
      scrollable: _vertical(),
    );
    await tester.pumpAndSettle();
    final before = tester.state<ScrollableState>(_vertical()).position.pixels;
    expect(before, greaterThan(500));
    await tester.showKeyboard(find.byType(TextField));
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(
        text: '真实路径测试1',
        composing: TextRange(start: 0, end: 7),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('匹配 40 部'), findsOneWidget);
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: '真实路径测试1'),
    );
    await tester.pumpAndSettle();
    expect(find.text('匹配 11 部'), findsOneWidget);
    await tester.tap(find.byTooltip('清空关键词'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 40 部'), findsOneWidget);
    expect(
      tester.state<ScrollableState>(_vertical()).position.pixels,
      closeTo(before, 1),
    );
  });

  testWidgets('续看保存失败保留勾选和历史，允许原操作重试', (tester) async {
    final groups = fixtureGroups(2);
    await openLibrary(tester, groups);
    final previous = SharedPreferencesStorePlatform.instance;
    final store = _FailingResumeStore();
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferencesStorePlatform.instance = previous);
    await tester.tap(find.byTooltip('全部续看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('resume-local:local-1')));
    await tester.pump();
    Future<void> confirm() async {
      await tester.tap(find.text('移除'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认移除'));
      await tester.pumpAndSettle();
    }

    await confirm();
    expect(find.text('已选 1 部'), findsOneWidget);
    expect(find.text('移除保存失败，请重试'), findsOneWidget);
    expect(groups.last.episodes.single.watchedSeconds, 60);
    store.fail = false;
    await confirm();
    expect(find.byKey(const ValueKey('resume-local:local-1')), findsNothing);
    expect(groups.last.episodes.single.watchedSeconds, 60);
  });
}
