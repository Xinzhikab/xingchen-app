import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show bind, resource;

class _ActivitySource extends SourceV2Controller {
  _ActivitySource(SourceV2Post post) : super(post: post);
  @override
  bool get libraryActivity => true;
}

class _Fixture {
  _Fixture() {
    source = _ActivitySource(reply);
    bind(source);
    model = LibrarySources(source)
      ..bindIdentity('synthetic-server', 'alice', 'room-A');
  }
  late final SourceV2Controller source;
  late final LibrarySources model;
  int count = 25;
  int updated = 100;
  bool failRefresh = false;
  final favorites = <String>{'work-0'};
  final failures = <String>{};
  final writes = <String>[];
  Completer<Map<String, dynamic>>? pending;
  Future<Map<String, dynamic>> reply(
    String action,
    Map<String, dynamic> body,
  ) async {
    if (action == 'providers') return {'success': true, 'providers': []};
    if (action == 'list') {
      if (failRefresh) throw StateError('synthetic network failure');
      return {
        'success': true,
        'works': [
          for (var i = 0; i < count; i++)
            {
              'uid': 'work-$i',
              'title': '授权测试$i',
              'addedAt': i,
              'year': 2024,
              'genres': [i.isEven ? '剧情' : '喜剧'],
              'regions': ['中国大陆'],
              if (i.isEven) 'external': 'movie:$i',
              'aliases': ['别名$i'],
            },
        ],
        'entries': [
          for (var i = 0; i < count; i++)
            {
              ...resource(
                id: '${i.toRadixString(16).padLeft(8, '0')}-1234-1234-1234-123456789abc',
              ),
              'work': 'work-$i',
              'episodeId': 'episode-$i',
              'episode': i + 1,
              'season': '1',
            },
        ],
      };
    }
    final op = body['op'];
    if (op == 'favorite') {
      final id = body['work'] as String;
      writes.add('$id:${body['enabled']}');
      if (pending != null) return pending!.future;
      if (failures.remove(id)) return {'success': false};
      if (body['enabled'] == true) {
        favorites.add(id);
      } else {
        favorites.remove(id);
      }
      return {'success': true, 'favorite': body['enabled']};
    }
    final items = switch (op) {
      'favorites' => [
        for (final work in favorites) {'work': work},
      ],
      'history' || 'history-episodes' => [
        {
          'work': 'work-1',
          'episodeId': 'episode-1',
          'seconds': 80,
          'duration': 800,
          'updated': updated,
        },
      ],
      'updates' => [
        {
          'work': 'work-0',
          'notice': 'notice-1',
          'newEpisodes': ['ep-new'],
        },
      ],
      _ => <Map<String, dynamic>>[],
    };
    return {'success': true, 'items': items};
  }

  void dispose() {
    model.dispose();
    source.dispose();
  }
}

Finder vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;
Future<void> _showFixture(
  WidgetTester tester,
  _Fixture fixture, {
  String? section,
  double scale = 1,
  List<SeriesGroup> local = const [],
}) async {
  tester.view.physicalSize = const Size(320, 752);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await fixture.model.refresh();
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: LibraryScreen(
        sources: fixture.model,
        initialGroups: local,
        initialSection: section,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> select(WidgetTester tester, String work) async {
  final card = find.byKey(ValueKey('catalog-room:$work'));
  await tester.scrollUntilVisible(card, 150, scrollable: vertical());
  await tester.longPress(card);
  await tester.pumpAndSettle();
  await tester.tap(find.text('多选'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('已完成批量的撤销不覆盖另一端后来取消并重新收藏', (tester) async {
    final f = _Fixture()..count = 2;
    addTearDown(f.dispose);
    await _showFixture(tester, f);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    await select(tester, 'work-1');
    await tester.tap(find.text('收藏所选 1 部'));
    await tester.pumpAndSettle();
    final r = f.model.resources.firstWhere((r) => r.work == 'work-1');
    expect(await f.model.setFavorite(r, false), isTrue);
    expect(await f.model.setFavorite(r, true), isTrue);
    await tester.pumpAndSettle();
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(f.favorites, {'work-0', 'work-1'});
    expect(f.writes.where((s) => s == 'work-1:false'), hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  testWidgets('授权续看真实移除按房存ID和时间，另一房不隐藏且新观看自然恢复', (tester) async {
    final f = _Fixture()..count = 2;
    addTearDown(f.dispose);
    await _showFixture(tester, f);
    await tester.tap(find.byTooltip('全部续看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('resume-room:work-1')));
    await tester.pump();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();
    expect(find.text('暂无继续观看'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final keys = prefs
        .getKeys()
        .where((k) => k.startsWith('library.resume-hidden'))
        .toList();
    expect(keys, hasLength(1));
    expect(prefs.getString(keys.single), '{"room:work-1":100}');
    expect(f.model.historyRows.single['seconds'], 80);
    await tester.pageBack();
    await tester.pumpAndSettle();
    bind(f.source, scope: 'room-B');
    f.model.bindIdentity('synthetic-server', 'alice', 'room-B');
    await f.model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('第 2 集 · 1:20'), findsOneWidget);
    bind(f.source, scope: 'room-A');
    f.model.bindIdentity('synthetic-server', 'alice', 'room-A');
    await f.model.refresh();
    await tester.pumpAndSettle();
    expect(find.byTooltip('全部续看'), findsNothing);
    f.updated++;
    await f.model.loadHistory();
    await tester.pumpAndSettle();
    expect(find.text('第 2 集 · 1:20'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });
  testWidgets('授权真实续看读取历史，全部管理移除只存ID和更新时间，切房取消旧确认', (tester) async {
    final f = _Fixture();
    addTearDown(f.dispose);
    await _showFixture(tester, f);
    expect(find.text('第 2 集 · 1:20'), findsOneWidget);
    await tester.tap(find.byTooltip('全部续看'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('管理'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('resume-room:work-1')));
    await tester.pump();
    await tester.tap(find.text('移除'));
    await tester.pumpAndSettle();
    bind(f.source, scope: 'room-B');
    f.model.bindIdentity('synthetic-server', 'alice', 'room-B');
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认移除'));
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().where((k) => k.startsWith('library.resume-hidden')),
      isEmpty,
    );
    expect(find.text('暂无继续观看'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  testWidgets('真实活动接口部分失败仅重试失败项，撤销包含整批新增且保留既有收藏', (tester) async {
    final f = _Fixture()..count = 3;
    addTearDown(f.dispose);
    f.failures.add('work-1');
    await _showFixture(tester, f);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await select(tester, 'work-2');
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 2 部'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    await tester.tap(find.text('收藏所选 2 部'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 部'), findsOneWidget);
    expect(f.favorites, {'work-0', 'work-2'});
    await tester.tap(find.text('收藏所选 1 部'));
    await tester.pumpAndSettle();
    expect(f.writes.where((w) => w == 'work-2:true'), hasLength(1));
    expect(f.writes.where((w) => w == 'work-1:true'), hasLength(2));
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    expect(f.favorites, {'work-0'});
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  for (final newScope in ['room-B', 'room-A-new-generation']) {
    testWidgets('挂起真实批量写入切换$newScope后不继续写或撤销新房', (tester) async {
      final f = _Fixture()..count = 3;
      addTearDown(f.dispose);
      await _showFixture(tester, f);
      await tester.tap(find.byTooltip('搜索片库'));
      await tester.pumpAndSettle();
      await select(tester, 'work-2');
      await tester.tap(find.text('全选'));
      await tester.pump();
      final pending = Completer<Map<String, dynamic>>();
      f.pending = pending;
      await tester.tap(find.text('收藏所选 2 部'));
      await tester.pump();
      expect(f.writes, hasLength(1));
      bind(f.source, scope: newScope);
      await tester.pump();
      pending.complete({'success': true, 'favorite': true});
      await tester.pumpAndSettle();
      expect(f.writes, hasLength(1));
      expect(find.text('撤销'), findsNothing);
      expect(find.textContaining('已选'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      bind(f.source, enabled: false);
    });
  }

  testWidgets('收藏原位搜索和分类固定且不混入普通片目，仅看更新不混入本地', (tester) async {
    final f = _Fixture()..count = 3;
    addTearDown(f.dispose);
    final local = [
      SeriesGroup(
        meta: SeriesMeta(id: 'local', title: '本地收藏', bookmarked: true),
        episodes: [],
      ),
    ];
    await _showFixture(tester, f, section: 'favorites', local: local, scale: 2);
    expect(find.text('匹配 2 部'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '授权测试');
    await tester.pumpAndSettle();
    expect(find.text('匹配 1 部'), findsOneWidget);
    expect(find.text('我的收藏'), findsOneWidget);
    await tester.tap(find.text('电影'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 1 部'), findsOneWidget);
    expect(find.byKey(const ValueKey('favorite-room:work-2')), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    f.model.onlyUpdates = true;
    await tester.pumpAndSettle();
    expect(find.text('匹配 1 部'), findsOneWidget);
    expect(find.byKey(const ValueKey('favorite-local:local')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  testWidgets('浏览中新片等主动刷新，老片更新不插队，失败保留列表且固定筛选', (tester) async {
    final f = _Fixture()..count = 3;
    addTearDown(f.dispose);
    await _showFixture(tester, f);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 3 部'), findsOneWidget);
    f.count = 4;
    await f.model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('匹配 3 部'), findsOneWidget);
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('匹配 4 部'), findsOneWidget);
    final first = find.byKey(const ValueKey('catalog-room:work-3'));
    final old = find.byKey(const ValueKey('catalog-room:work-0'));
    expect(tester.getTopLeft(first).dy, lessThan(tester.getTopLeft(old).dy));
    f.failRefresh = true;
    await tester
        .widget<RefreshIndicator>(find.byType(RefreshIndicator))
        .onRefresh();
    await tester.pumpAndSettle();
    expect(find.text('匹配 4 部'), findsOneWidget);
    expect(find.text('刷新失败，保留原列表，请重试'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  testWidgets('全量匹配跨页全选，取消至零留多选，已有收藏不可勾选', (tester) async {
    final f = _Fixture();
    addTearDown(f.dispose);
    await _showFixture(tester, f);
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    await select(tester, 'work-24');
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 24 部'), findsOneWidget);
    await tester.tap(find.text('取消全选'));
    await tester.pump();
    expect(find.text('已选 0 部'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '收藏所选 0 部'))
          .onPressed,
      isNull,
    );
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('catalog-room:work-0')),
      400,
      scrollable: vertical(),
    );
    await tester.tap(find.byKey(const ValueKey('catalog-room:work-0')));
    await tester.pump();
    expect(find.text('已选 0 部'), findsOneWidget);
    expect(find.text('已收藏'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });

  testWidgets('本地详情复制公开片名且收藏回到真实列表', (tester) async {
    final copied = <String>[];
    const share = MethodChannel('top.syncwe.sw_app/share_title');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      share,
      (call) async => throw MissingPluginException(),
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        share,
        null,
      ),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final f = _Fixture()..count = 0;
    addTearDown(f.dispose);
    final g = SeriesGroup(
      meta: SeriesMeta(
        id: 'share',
        title: '公开测试片名',
        bookmarked: false,
        overview: '公开简介',
        aliases: ['测试别名'],
      ),
      episodes: [],
    );
    await _showFixture(tester, f, local: [g]);
    await tester.tap(find.byKey(const ValueKey('catalog-local:share')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('分享片名'));
    await tester.pumpAndSettle();
    expect(copied, ['公开测试片名']);
    await tester.tap(find.byTooltip('加入收藏'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消收藏'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('favorite-local:share')),
      150,
      scrollable: vertical(),
    );
    expect(find.byKey(const ValueKey('favorite-local:share')), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(f.source, enabled: false);
  });
}
