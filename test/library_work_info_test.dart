import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_work_info.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/theme.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/library_sources.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'source_v2_test.dart' show bind, resource;

void main() {
  test('繁简、大小写、全半角和多词归一化只影响搜索，不改原名', () {
    final meta = SeriesMeta.fromJson({
      'title': '龍與虎',
      'aliases': ['Ｔｏｒａｄｏｒａ', 'Ｔｏｒａｄｏｒａ', null],
    });
    expect(TitleQuery('龙　tora').matches(meta.title, meta.aliases), isTrue);
    expect(TitleQuery('影視 風雲').matches('影视风云', []), isTrue);
    expect(TitleQuery('星际').matches('星際旅行', []), isTrue);
    expect(meta.toJson()['title'], '龍與虎');
    expect(meta.aliases, hasLength(1));
  });
  test('本房按正式名和别名检索，文件名不替代作品名，缺源只留收藏', () async {
    SharedPreferences.setMockInitialValues({});
    final source = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'works': [
          {
            'uid': 'w1',
            'title': '星夜列车',
            'aliases': ['晚間快車'],
          },
          {'uid': 'w2', 'title': '失效片目'},
        ],
        'entries': [
          {...resource(), 'work': 'w1'},
        ],
      },
    );
    addTearDown(source.dispose);
    bind(source);
    final library = LibrarySources(source);
    addTearDown(library.dispose);
    library.bindIdentity('server', 'demo', 'A');
    await library.refresh();
    expect(library.displayTitle(library.search('星夜 快车').single), '星夜列车');
    expect(library.search('合成影片'), isEmpty);
    expect(library.search('失效片目'), isEmpty);
    await library.toggleFavorite(library.resources.last);
    expect(
      library.search('失效片目', favoritesOnly: true).single.unavailable,
      isTrue,
    );
  });
  testWidgets('搜索首词跨分类，手选分类无结果可切全部，清空退出后不残留关键词', (tester) async {
    final groups = [
      SeriesGroup(
        meta: SeriesMeta(id: 'a', title: '海岸', kind: 'movie'),
        episodes: [],
      ),
      SeriesGroup(
        meta: SeriesMeta(id: 'b', title: '星夜列車', aliases: ['快車']),
        episodes: [],
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(initialGroups: groups),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '星夜 快车');
    await tester.pumpAndSettle();
    expect(find.text('匹配 1 部'), findsOneWidget);
    expect(find.text('星夜列車'), findsOneWidget);
    await tester.tap(find.text('电影'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 0 部'), findsOneWidget);
    await tester.tap(find.text('切换到全部分类'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 1 部'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '找不到');
    await tester.pumpAndSettle();
    await tester.tap(find.text('清空关键词'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 2 部'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      isEmpty,
    );
  });
  test('时长按小时分钟显示，缺省字段和无效评分不作猜测', () {
    expect(filmRuntime(120), '2 小时');
    expect(filmRuntime(119), '1 小时 59 分钟');
    expect(filmRuntime(30), '30 分钟');
    expect(filmRuntime(0), '');
    final info = WorkInfo.fromRoom(
      {
        'rating': double.nan,
        'runtime': 98,
        'aliases': ['甲', null, '甲'],
        'cast': [],
      },
      movie: false,
      episodes: 5,
    );
    expect(info.summary, '共 5 集');
    expect(info.aliases, ['甲']);
    expect(info.rating, isNull);
  });
  test('正式名和别名可跨字段匹配，完整匹配优先且保持同级顺序', () {
    final q = TitleQuery(' Night  列车 ');
    expect(q.matches('星夜列车', ['Night Train']), isTrue);
    expect(q.matches('星夜列车', []), isFalse);
    expect(TitleQuery('星夜').rank(['星夜列车', '星夜', '星夜篇'], (s) => s), [
      '星夜',
      '星夜列车',
      '星夜篇',
    ]);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('资料面板首屏收起、演员横滑、房间失效不可继续查看 $scale', (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final gate = ValueNotifier(true);
      addTearDown(gate.dispose);
      final info = WorkInfo.fromRoom(
        {
          'year': 2026,
          'runtime': 108,
          'overview': '测试简介',
          'aliases': ['示例别名'],
          'director': '导演甲',
          'cast': List.generate(8, (i) => {'name': '演员$i'}),
          'rating': 8.4,
        },
        movie: true,
        episodes: 0,
      );
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: WorkSummary(
              info: info,
              listen: gate,
              allowed: () => gate.value,
            ),
          ),
        ),
      );
      expect(find.text('示例别名'), findsNothing);
      expect(find.textContaining('1 小时 48 分钟'), findsOneWidget);
      await tester.tap(find.text('测试简介'));
      await tester.pumpAndSettle();
      expect(find.text('示例别名'), findsOneWidget);
      expect(find.text('导演甲'), findsOneWidget);
      expect(find.byKey(const Key('cast-strip')), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('cast-strip')));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const Key('cast-strip')),
        const Offset(-160, 0),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      gate.value = false;
      await tester.pumpAndSettle();
      expect(find.text('示例别名'), findsNothing);
      gate.value = true;
      await tester.pumpAndSettle();
      expect(find.text('示例别名'), findsNothing);
    });
  }
  testWidgets('片库真实入口搜索、详情和返回保留搜索条件', (tester) async {
    final group = SeriesGroup(
      meta: SeriesMeta(
        id: 'sample',
        title: '海边来信',
        year: '2025',
        kind: 'movie',
      ),
      episodes: [
        EpisodeMeta(
          seriesId: 'sample',
          quarkPath: '/sample',
          durationSeconds: 6480,
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(initialGroups: [group]),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '海边 来信');
    await tester.pumpAndSettle();
    final result = find.text('海边来信').last;
    await tester.ensureVisible(result);
    await tester.pumpAndSettle();
    await tester.tap(result);
    await tester.pumpAndSettle();
    expect(find.textContaining('1 小时 48 分钟'), findsOneWidget);
    await tester.tap(find.text('暂无简介'));
    await tester.pumpAndSettle();
    expect(find.text('作品资料'), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('海边 来信'), findsOneWidget);
  });
}
