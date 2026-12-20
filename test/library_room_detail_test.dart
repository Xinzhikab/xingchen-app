import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show bind, resource, resourceId, directoryId;

void main() {
  late SourceV2Controller source;
  late LibrarySources library;
  final votes = <String>[];
  final images = <String>[];
  const work = 'fixture';
  Future<void> open(
    WidgetTester tester,
    List<Map<String, dynamic>> rows, {
    bool series = false,
    double scale = 1,
    bool allow = true,
    bool missing = false,
    bool withPoster = false,
  }) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    votes.clear();
    images.clear();
    source = SourceV2Controller(
      post: (action, body) async {
        if (action == 'metadata') {
          images.add(body['slot'] as String);
          if (withPoster) {
            return {
              'success': true,
              'data': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII=',
            };
          }
          return {'success': false};
        }
        return {
          'success': true,
          'works': [
            {
              'uid': work,
              'title': '测试作品',
              'year': '2026',
              'external': series ? 'tv:1' : 'movie:1',
              'overview': '点此查看全文',
              'aliases': ['另一个片名'],
              'artwork': ['poster', 'backdrop'],
            },
          ],
          'entries': rows,
        };
      },
      propose: (id, _) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(source.dispose);
    bind(source, owner: false, canControl: allow);
    library = LibrarySources(source)..bindIdentity('server', 'user', 'A');
    addTearDown(library.dispose);
    await library.refresh();
    if (missing) await library.toggleFavorite(library.resources.single);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: LibraryScreen(
          initialGroups: const [],
          sources: library,
          initialSection: missing ? 'favorites' : null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (!missing) {
      await tester.tap(find.byTooltip('搜索片库'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '测试');
      await tester.pumpAndSettle();
    }
    final card = find.byKey(
      ValueKey(
        missing
            ? 'authorized-favorite-fixture'
            : 'authorized-catalog-$resourceId',
      ),
    );
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    expect(find.descendant(of: card, matching: find.text('装饰图')), findsNothing);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(const Key('title-poster')),
      ),
      withPoster ? findsNothing : findsOneWidget,
    );
    await tester.tap(card);
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.byKey(const Key('room-work-detail')), findsOneWidget);
    expect(votes, isEmpty);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final movie = {...resource(), 'work': work, 'episodeId': work};
  testWidgets('总览、搜索、详情和再次打开共用同一张授权海报', (tester) async {
    await open(tester, [movie], withPoster: true);
    expect(images.where((s) => s == 'poster'), hasLength(1));
    expect(images.where((s) => s == 'backdrop'), hasLength(1));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tap(
      tester,
      find.byKey(const ValueKey('authorized-catalog-$resourceId')),
    );
    expect(images, hasLength(2));
    bind(source, enabled: false);
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('授权电影进入独立页，换源和收藏不投票，返回保留搜索 $scale', (tester) async {
      await open(tester, [
        movie,
        {...movie, 'id': directoryId, 'provider': 'kazumi', 'title': '备选版本'},
      ], scale: scale);
      expect(images, containsAll(['poster', 'backdrop']));
      expect(find.textContaining('优先级'), findsNothing);
      expect(find.text('选集'), findsNothing);
      await tap(tester, find.byTooltip('收藏片目'));
      expect(library.favoriteCount, 1);
      await tap(tester, find.text('点此查看全文'));
      expect(find.text('另一个片名'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tap(tester, find.text('换源'));
      expect(find.byType(BottomSheet), findsOneWidget);
      await tap(tester, find.text('备选版本'));
      expect(find.byType(BottomSheet), findsNothing);
      expect(votes, isEmpty);
      await tap(tester, find.text('一起看'));
      expect(votes, [directoryId]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '测试',
      );
      bind(source, enabled: false);
    });
  }
  testWidgets('跨季和分段预选只更新选择，换源仅列该集，投票使用选中的版本', (tester) async {
    Map<String, dynamic> episode(int n, String season, String id) => {
      ...resource(id: id),
      'work': work,
      'season': season,
      'episode': n,
      'episodeId': '$season-$n',
      'title': '测试集 $n',
    };
    await open(tester, [
      episode(1, '01', resourceId),
      for (var i = 2; i <= 25; i++)
        episode(
          i,
          '01',
          '10000000-1234-1234-1234-${i.toString().padLeft(12, '0')}',
        ),
      {
        ...episode(25, '01', directoryId),
        'provider': 'kazumi',
        'title': '第25集备选',
      },
      episode(1, '00', '10000000-1234-1234-1234-123456789abc'),
    ], series: true);
    await tap(tester, find.text('第 1 季'));
    await tap(tester, find.text('特别篇').last);
    await tap(tester, find.text('特别篇'));
    await tap(tester, find.text('第 1 季').last);
    await tap(tester, find.text('第 25 集'));
    final cell = find.byKey(const ValueKey('episode-01-25'));
    final before = tester.getRect(cell);
    await tap(tester, cell);
    expect(tester.getRect(cell), before);
    await tap(tester, find.text('换源'));
    expect(find.text('测试集 1'), findsNothing);
    await tap(tester, find.text('第25集备选'));
    expect(votes, isEmpty);
    await tap(tester, find.text('发起投票'));
    expect(votes, [directoryId]);
    bind(source, enabled: false);
  });
  testWidgets('换源时切房立即隐藏旧片源，返回后不能用旧片目投票', (tester) async {
    await open(tester, [movie]);
    await tap(tester, find.text('换源'));
    expect(find.textContaining('优先级'), findsOneWidget);
    bind(source, owner: false, scope: 'B');
    await tester.pumpAndSettle();
    expect(find.textContaining('优先级'), findsNothing);
    expect(find.text('一起看'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('片目已失效，请重新选择'), findsOneWidget);
    expect(votes, isEmpty);
  });
  testWidgets('已有收藏缺源时可查看并取消收藏，不能投票', (tester) async {
    await open(tester, [], missing: true);
    expect(find.text('暂无片源'), findsOneWidget);
    expect(find.text('一起看'), findsNothing);
    await tap(tester, find.byTooltip('取消收藏'));
    expect(library.favoriteCount, 0);
    expect(votes, isEmpty);
    bind(source, enabled: false);
  });
  testWidgets('无控制权查看电影不提交提案', (tester) async {
    await open(tester, [movie], allow: false);
    await tap(tester, find.text('一起看'));
    expect(votes, isEmpty);
    bind(source, enabled: false);
  });
  testWidgets('两个未关联作品的授权文件不会互相成为备选片源', (tester) async {
    await open(tester, [
      {...resource(), 'title': '测试文件甲'},
      {...resource(id: directoryId), 'title': '测试文件乙'},
    ]);
    expect(images, isEmpty);
    await tap(tester, find.text('换源'));
    final sheet = find.byType(BottomSheet);
    expect(
      find.descendant(of: sheet, matching: find.text('测试文件甲')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('测试文件乙')),
      findsNothing,
    );
    bind(source, enabled: false);
    await tester.pumpAndSettle();
    expect(find.text('测试文件甲'), findsNothing);
    expect(votes, isEmpty);
  });
  testWidgets('两倍字号多集剧能取消预选，断线重连后旧资料不可见', (tester) async {
    await open(
      tester,
      [
        {...movie, 'season': '01', 'episode': 1, 'episodeId': 's1e1'},
        {
          ...movie,
          'id': directoryId,
          'season': '01',
          'episode': 2,
          'episodeId': 's1e2',
        },
      ],
      series: true,
      scale: 2,
    );
    await tap(tester, find.byKey(const ValueKey('episode-01-2')));
    await tap(tester, find.byKey(const ValueKey('episode-01-1')));
    await tap(tester, find.text('发起投票'));
    expect(votes, isEmpty);
    await tap(tester, find.text('点此查看全文'));
    expect(find.text('另一个片名'), findsOneWidget);
    bind(source, enabled: false);
    await tester.pumpAndSettle();
    bind(source, owner: false);
    await library.refresh();
    await tester.pumpAndSettle();
    expect(find.text('另一个片名'), findsNothing);
    expect(find.text('一起看'), findsNothing);
    bind(source, enabled: false);
  });
}
