import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/source_v2_session.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show bind, resource, resourceId;

class _DisconnectedSession extends AppSession {
  _DisconnectedSession() : super.forTesting() {
    me = {'username': 'synthetic'};
  }

  int attempts = 0;
  @override
  bool get roomEventEnvelopeEnabled => true;
  @override
  Future<void> ensureConnected() async {
    attempts++;
  }
}

void main() {
  testWidgets('断线时片库保留重连入口，恢复后重新显示片目，退出后隐藏', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final session = _DisconnectedSession();
    final source = SessionSourceV2Controller(session);
    final model = LibrarySources(source);
    addTearDown(source.dispose);
    addTearDown(model.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(initialGroups: const [], sources: model),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('本房授权片目'), findsOneWidget);
    await tester.ensureVisible(find.text('重新连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重新连接'));
    await tester.pumpAndSettle();
    expect(session.attempts, 1);
    bind(source);
    await tester.pumpAndSettle();
    expect(find.text('重新连接'), findsNothing);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    session.me = {};
    bind(source, enabled: false);
    await tester.pumpAndSettle();
    expect(find.text('本房授权片目'), findsNothing);
    expect(find.text('重新连接'), findsNothing);
  });

  test('同一作品多版本合并，失去资源后保留账号收藏且不跨账号泄漏', () async {
    SharedPreferences.setMockInitialValues({});
    var available = true;
    final source = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'works': [
          {'uid': 'work1', 'title': '示例'},
        ],
        'entries': available
            ? [
                for (final id in [
                  resourceId,
                  '12345678-1234-1234-1234-123456789aaa',
                ])
                  {...resource(id: id), 'work': 'work1', 'title': '示例'},
              ]
            : [],
      },
    );
    addTearDown(source.dispose);
    bind(source);
    final library = LibrarySources(source);
    addTearDown(library.dispose);
    library.bindIdentity('server', 'alice', 'A');
    await library.refresh();
    expect(library.resources.length, 2);
    expect(library.search('').length, 1);
    expect(await library.toggleFavorite(library.resources.first), isTrue);
    available = false;
    library.bindIdentity('server', 'alice', 'B');
    await library.refresh();
    expect(library.search('', favoritesOnly: true).single.unavailable, isTrue);
    library.bindIdentity('server', 'bob', 'B');
    await library.refresh();
    expect(library.favoriteCount, 0);
  });
  testWidgets('未协商总览保留旧四段，搜索仍可刷新并说明权限错误', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final source = SourceV2Controller(
      post: (_, _) async => {'success': false, 'code': 'FORBIDDEN'},
    );
    addTearDown(source.dispose);
    bind(source, enabled: false);
    final model = LibrarySources(source);
    addTearDown(model.dispose);
    model.bindIdentity('server', 'account', 'room');
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(
          initialGroups: [
            SeriesGroup(
              meta: SeriesMeta(id: 'legacy-saved', title: '原有收藏片目'),
              episodes: [],
            ),
          ],
          sources: model,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('我的片单'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('本房授权片目'), findsNothing);
    expect(find.text('本房收藏'), findsNothing);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.text('连接本房并刷新后查看授权片目'), findsNothing);
    expect(
      find.byKey(const ValueKey('favorite-local:legacy-saved')),
      findsOneWidget,
    );
    expect(find.text('暂无收藏，从上方分类发现内容'), findsNothing);
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('连接本房并刷新后查看授权片目'),
      -140,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('连接本房并刷新后查看授权片目'), findsOneWidget);
    bind(source);
    await model.refresh();
    await tester.pumpAndSettle();
    expect(find.text('当前无权读取本房片目'), findsOneWidget);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    if (find.byType(TextField).evaluate().isNotEmpty) {
      await tester.tap(find.byTooltip('搜索片库'));
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.text('我的片单'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.scrollUntilVisible(
      find.text('当前无权读取本房片目'),
      -140,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('当前无权读取本房片目'), findsOneWidget);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    expect(find.text('本房收藏'), findsNothing);
    bind(source, enabled: false);
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.text('当前无权读取本房片目'), findsNothing);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('favorite-local:legacy-saved')),
      140,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(
      find.byKey(const ValueKey('favorite-local:legacy-saved')),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source, enabled: false);
  });

  testWidgets('启用后总览只刷新一次，收藏只显项目不重复标题或空态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final source = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'entries': [resource()],
      },
    );
    addTearDown(source.dispose);
    bind(source);
    final model = LibrarySources(source);
    addTearDown(model.dispose);
    model.bindIdentity('server', 'account', 'room');
    await model.refresh();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: LibraryScreen(initialGroups: const [], sources: model),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('我的片单'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('我的收藏'), findsOneWidget);
    expect(find.text('本房收藏'), findsNothing);
    expect(find.text('暂无本房有效收藏'), findsNothing);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    await model.toggleFavorite(model.resources.single);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('authorized-favorite-$resourceId')),
      findsOneWidget,
    );
    expect(find.text('本房收藏'), findsNothing);
    expect(find.text('暂无收藏，从上方分类发现内容'), findsNothing);
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source, enabled: false);
  });

  testWidgets('大量资源总览限三项，收藏独立key，查看全部与片单可达', (tester) async {
    tester.view.physicalSize = const Size(320, 752);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final rows = List.generate(
      100,
      (i) => {
        ...resource(),
        'id':
            '${i.toRadixString(16).padLeft(8, '0')}-1234-1234-1234-123456789abc',
        'title': '本房资源$i',
      },
    );
    final source = SourceV2Controller(
      post: (_, _) async => {'success': true, 'entries': rows},
    );
    addTearDown(source.dispose);
    bind(source);
    final model = LibrarySources(source);
    addTearDown(model.dispose);
    model.bindIdentity('server', 'account', 'room');
    await model.refresh();
    await model.toggleFavorite(model.resources.first);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: LibraryScreen(initialGroups: const [], sources: model),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('本房授权片目'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate(
        (w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith(
              'authorized-catalog-',
            ),
      ),
      findsNWidgets(3),
    );
    await tester.scrollUntilVisible(
      find.text('我的片单'),
      160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(find.text('暂无收藏，从上方分类发现内容'), findsNothing);
    expect(
      find.byKey(ValueKey('authorized-favorite-${rows.first['id']}')),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('查看全部'),
      -160,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看全部'));
    await tester.pumpAndSettle();
    expect(find.text('匹配 100 部'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('authorized-catalog-${rows.last['id']}')),
      600,
      maxScrolls: 100,
      scrollable: find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .first,
    );
    expect(
      find.byKey(ValueKey('authorized-catalog-${rows.last['id']}')),
      findsOneWidget,
    );
    expect(find.byTooltip('刷新本房片目'), findsNothing);
    expect(find.byType(RefreshIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source, enabled: false);
  });
  testWidgets('新服本房片目搜索/收藏/详情投票可达，收藏定位与撤权清理', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final votes = <String>[];
    final source = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'entries': [
          resource(),
          {
            ...resource(id: '12345678-1234-1234-1234-123456789abd'),
            'directory': true,
          },
        ],
      },
      propose: (id, _) async {
        votes.add(id);
        return {'success': true};
      },
    );
    addTearDown(source.dispose);
    bind(source);
    final model = LibrarySources(source);
    addTearDown(model.dispose);
    model.bindIdentity('server', 'account', 'room');
    await model.refresh();
    Widget page({String? section}) => MaterialApp(
      theme: buildTheme(),
      home: LibraryScreen(
        initialGroups: const [],
        sources: model,
        initialSection: section,
      ),
    );
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜索片库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '合成影片');
    await tester.pumpAndSettle();
    final card = find.byKey(const ValueKey('authorized-catalog-$resourceId'));
    await tester.ensureVisible(card);
    expect(card, findsOneWidget);
    await tester.longPress(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('加入收藏'));
    await tester.pumpAndSettle();
    expect(model.favoriteCount, 1);
    expect(find.text('没有匹配的内容'), findsNothing);
    expect(find.text('暂无收藏'), findsNothing);
    await tester.ensureVisible(card);
    await tester.pumpAndSettle();
    await tester.tap(card);
    await tester.pumpAndSettle();
    await tester.tap(find.text('一起看'));
    await tester.pumpAndSettle();
    expect(votes, [resourceId]);
    bind(source, scope: 'same-room-new-generation');
    await tester.pumpAndSettle();
    expect(find.text('片目已失效，请重新选择'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source);
    await model.refresh();
    await tester.pumpWidget(page(section: 'favorites'));
    await tester.pumpAndSettle();
    expect(find.text('我的收藏'), findsOneWidget);
    final saved = find.byKey(const ValueKey('authorized-favorite-$resourceId'));
    await tester.ensureVisible(saved);
    await tester.longPress(saved);
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消收藏'));
    await tester.pumpAndSettle();
    expect(model.favoriteCount, 0);
    expect(find.text('暂无收藏'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source, enabled: false);
  });
  test('本房list成功可搜索收藏取消重开，仅持久化ID且跨账号房间隔离', () async {
    SharedPreferences.setMockInitialValues({});
    final source = SourceV2Controller(
      post: (_, _) async => {
        'success': true,
        'entries': [
          resource(),
          {
            ...resource(id: '12345678-1234-1234-1234-123456789abd'),
            'directory': true,
          },
        ],
      },
    );
    addTearDown(source.dispose);
    bind(source);
    var model = LibrarySources(source);
    model.bindIdentity('server', 'account', 'room');
    await model.refresh();
    expect(model.search('合成'), hasLength(1));
    expect(
      await model.toggleFavorite(
        SourceResource.fromJson({...resource(), 'directory': true}),
      ),
      isFalse,
    );
    expect(await model.toggleFavorite(model.resources.single), isTrue);
    expect(model.favoriteCount, 1);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList(model.storageKey!), [resourceId]);
    model.dispose();
    model = LibrarySources(source);
    model.bindIdentity('server', 'account', 'room');
    await model.refresh();
    expect(model.favoriteCount, 1);
    expect(await model.toggleFavorite(model.resources.single), isTrue);
    expect(model.favoriteCount, 0);
    model.bindIdentity('server', 'other', 'room');
    await model.refresh();
    expect(model.favoriteCount, 0);
    model.bindIdentity('server', 'account', 'other-room');
    await model.refresh();
    expect(model.favoriteCount, 0);
    model.bindIdentity('other-server', 'account', 'room');
    await model.refresh();
    expect(model.favoriteCount, 0);
    bind(source, enabled: false);
    expect(model.favoriteCount, isNull);
    bind(source);
    await model.refresh();
    expect(model.favoriteCount, 0);
    model.dispose();
  });
  test('挂起list切房/同房新代次拒旧回调，无权限拒收藏和目录提案', () async {
    SharedPreferences.setMockInitialValues({});
    final pending = Completer<Map<String, dynamic>>();
    var first = true;
    final source = SourceV2Controller(
      post: (_, _) => first
          ? (first = false, pending.future).$2
          : Future.value({'success': false, 'code': 'FORBIDDEN'}),
    );
    addTearDown(source.dispose);
    bind(source);
    final model = LibrarySources(source);
    addTearDown(model.dispose);
    model.bindIdentity('server', 'account', 'room');
    final request = model.refresh();
    await Future<void>.delayed(Duration.zero);
    bind(source, scope: 'room-new-generation');
    pending.complete({
      'success': true,
      'entries': [resource()],
    });
    await request;
    expect(model.resources, isEmpty);
    expect(model.favoriteCount, isNull);
    await model.refresh();
    expect(model.favoriteCount, isNull);
    expect(
      await model.toggleFavorite(SourceResource.fromJson(resource())),
      isFalse,
    );
  });
}
