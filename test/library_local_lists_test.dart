import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/library_sources.dart';
import 'package:sw_app/screens/library.dart';
import 'package:sw_app/source_v2.dart';
import 'package:sw_app/theme.dart';

import 'source_v2_test.dart' show bind;

Finder _vertical() => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .first;
List<SeriesGroup> _groups() => [
  for (final id in ['a', 'b', 'c'])
    SeriesGroup(
      meta: SeriesMeta(
        id: id,
        title: '本地影片$id',
        aliases: [id == 'b' ? '星際快車' : '别名$id'],
        bookmarked: false,
      ),
      episodes: [],
    ),
];
Future<void> _open(
  WidgetTester tester,
  List<SeriesGroup> groups, {
  LibrarySources? model,
  double scale = 1,
  double width = 390,
}) async {
  tester.view.physicalSize = Size(width, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: LibraryScreen(initialGroups: groups, sources: model),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _membership(WidgetTester tester, String id) async {
  await tester.scrollUntilVisible(
    find.byKey(ValueKey('catalog-local:$id')),
    -150,
    scrollable: _vertical(),
  );
  await tester.longPress(find.byKey(ValueKey('catalog-local:$id')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('加入片单'));
  await tester.pumpAndSettle();
}

Future<void> _createMemberList(WidgetTester tester, String name) async {
  await tester.tap(find.text('新建本机片单'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byKey(const Key('local-list-name')), name);
  await tester.pump();
  await tester.tap(find.text('保存'));
  await tester.pumpAndSettle();
}

Future<void> _home(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('本机片单'),
    180,
    scrollable: _vertical(),
  );
  await tester.tap(find.text('本机片单'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('本机片单读取损坏后可在当前入口重试恢复', (tester) async {
    const key = 'library.local-lists.v1.local-device';
    SharedPreferences.setMockInitialValues({key: 'synthetic-invalid-json'});
    await _open(tester, _groups());
    await _home(tester);
    expect(find.text('本机片单读取失败，请重试'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, '[]');
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('还没有本机片单，点右上角新建'), findsOneWidget);
  });
  testWidgets('本地真实长按多片单改选，新建、重开、改名、添加移出撤销、详情和删除均可达', (tester) async {
    final groups = _groups();
    await _open(tester, groups);
    await _membership(tester, 'a');
    await _createMemberList(tester, '周末');
    await _createMemberList(tester, '珍藏');
    expect(find.text('确认更改 2 个片单'), findsOneWidget);
    await tester.tap(find.text('确认更改 2 个片单'));
    await tester.pumpAndSettle();
    await _membership(tester, 'a');
    expect(
      tester
          .widgetList<CheckboxListTile>(find.byType(CheckboxListTile))
          .where((w) => w.value == true),
      hasLength(2),
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, '周末'));
    await tester.pump();
    expect(find.text('待移除'), findsOneWidget);
    await tester.tap(find.widgetWithText(CheckboxListTile, '周末'));
    await tester.pump();
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, '周末'));
    await tester.pump();
    await tester.tap(find.text('确认更改 1 个片单'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
    await _open(tester, groups);
    await _home(tester);
    expect(find.text('1 部 · 仅此设备'), findsOneWidget);
    expect(find.text('0 部 · 仅此设备'), findsOneWidget);
    await tester.tap(find.byTooltip('管理本机片单').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('local-list-name')), '周末');
    await tester.pump();
    expect(find.text('同组已有同名片单'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存'))
          .onPressed,
      isNull,
    );
    await tester.enterText(find.byKey(const Key('local-list-name')), '重命名珍藏');
    await tester.pump();
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名珍藏'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-list-film-a')));
    await tester.pumpAndSettle();
    expect(find.byTooltip('分享片名'), findsOneWidget);
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('本机片单更多'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('添加影片'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '星际 快车');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('local-list-film-b')), findsOneWidget);
    expect(find.byKey(const ValueKey('local-list-film-a')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('local-list-film-b')));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('local-list-film-a')));
    await tester.pump();
    expect(find.text('添加 1 部'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('local-list-film-c')));
    await tester.pump();
    await tester.tap(find.text('添加 2 部'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('local-list-film-a')), findsOneWidget);
    await tester.longPress(find.byKey(const ValueKey('local-list-film-b')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全选'));
    await tester.pump();
    expect(find.text('已选 3 部'), findsOneWidget);
    await tester.tap(find.text('移出'));
    await tester.pumpAndSettle();
    expect(find.text('片单为空，从右上角更多添加影片'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await tester.pumpAndSettle();
    final cards = tester
        .widgetList<GestureDetector>(
          find.byWidgetPredicate(
            (w) =>
                w is GestureDetector &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.startsWith(
                  'local-list-film-',
                ),
          ),
        )
        .map((w) => (w.key! as ValueKey<String>).value)
        .toList();
    expect(cards, [
      'local-list-film-b',
      'local-list-film-c',
      'local-list-film-a',
    ]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('管理本机片单').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除片单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('重命名珍藏'), findsOneWidget);
    await tester.tap(find.byTooltip('管理本机片单').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除片单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除片单'));
    await tester.pumpAndSettle();
    expect(find.text('重命名珍藏'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    final value = prefs.getString(
      prefs.getKeys().singleWhere((k) => k.startsWith('library.local-lists')),
    )!;
    expect(value, contains('周末'));
    expect(value, isNot(contains('本地影片')));
    expect(value, isNot(contains('http')));
    expect(value, isNot(contains('星際')));
    final rows = jsonDecode(value) as List;
    expect((rows.single as Map).keys.toSet(), {'id', 'name', 'items'});
    expect(groups, hasLength(3));
    expect(tester.takeException(), isNull);
  });

  testWidgets('本机片单按账号房间隔离，切房后旧成员弹层和旧改名不能回填', (tester) async {
    var calls = 0;
    final source = SourceV2Controller(
      post: (_, _) async {
        calls++;
        return {'success': true, 'entries': []};
      },
    );
    bind(source, enabled: false);
    final model = LibrarySources(source)..bindIdentity('server', 'alice', 'A');
    addTearDown(model.dispose);
    addTearDown(source.dispose);
    final groups = _groups();
    await _open(tester, groups, model: model);
    await _membership(tester, 'a');
    await _createMemberList(tester, 'A房本机');
    await tester.tap(find.text('确认更改 1 个片单'));
    await tester.pumpAndSettle();
    await _membership(tester, 'b');
    model.bindIdentity('server', 'alice', 'B');
    await tester.pumpAndSettle();
    expect(find.text('A房本机'), findsNothing);
    expect(find.text('片单已变化，请返回'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _home(tester);
    expect(find.text('A房本机'), findsNothing);
    expect(find.text('还没有本机片单，点右上角新建'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    model.bindIdentity('server', 'alice', 'A');
    await tester.pumpAndSettle();
    await _home(tester);
    expect(find.text('A房本机'), findsOneWidget);
    bind(source, scope: 'A-new-generation', enabled: false);
    await tester.pumpAndSettle();
    expect(find.text('A房本机'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _home(tester);
    expect(find.text('A房本机'), findsOneWidget);
    await tester.tap(find.byTooltip('管理本机片单'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    model.bindIdentity('server', 'bob', 'A');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('local-list-name')), findsNothing);
    expect(find.text('片单已变化，请返回'), findsWidgets);
    expect(calls, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    bind(source, enabled: false);
  });

  testWidgets('320类窄屏两倍字号的本机片单添加和管理无溢出', (tester) async {
    await _open(tester, _groups(), scale: 2, width: 320);
    await _membership(tester, 'a');
    await _createMemberList(tester, '大字片单');
    await tester.tap(find.text('确认更改 1 个片单'));
    await tester.pumpAndSettle();
    await _home(tester);
    await tester.tap(find.text('大字片单'));
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('local-list-film-a')));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 部'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
