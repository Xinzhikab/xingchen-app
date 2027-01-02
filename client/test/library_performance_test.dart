import 'support/library_network_binding.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/artwork.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/local_metadata.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

class _Service extends Fake with LibraryNetworkBinding implements AuthService {
  @override
  String accountScope = 'alice';
  @override
  String cacheScope(Room room) => '$accountScope/${room.id}';
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => false;
  final operations = <String>[];
  @override
  Future<Map<String, dynamic>> libraryRequest(
    Room room,
    Map<String, dynamic> fields,
  ) async {
    operations.add(fields['op']);
    return {'items': []};
  }
}

class _Preferences extends Fake implements SharedPreferences {
  final matches = <String>[];
  @override
  Set<String> getKeys() => {};
  @override
  String? getString(String key) {
    if (!key.startsWith('match.')) return null;
    matches.add(key);
    return '{"year":2024}';
  }

  @override
  Future<bool> setString(String key, String value) async => true;
}

class _Store extends Fake implements LocalMetadata {
  final snapshots = <List<String?>>[];
  final reads = <String>[];
  final lookups = <String, Completer<Map?>>{};
  bool failSnapshot = false;
  int seedsRead = 0;
  @override
  Future<bool> migrated(String scope) async => true;
  @override
  Future<Map<String, Map>> seeds(String scope) async {
    seedsRead++;
    return {};
  }

  @override
  Future<Map<String, Map>> snapshot(
    String scope,
    Iterable<LibraryEntry> entries,
  ) async {
    snapshots.add(entries.map((e) => e.work).toList());
    if (failSnapshot) throw StateError('unavailable');
    return {};
  }

  @override
  Future<Map?> cached(String scope, LibraryEntry e) async {
    reads.add(e.work!);
    return null;
  }

  @override
  Future<Map?> resolve(
    String scope,
    LibraryEntry e, {
    bool force = false,
    required bool Function() current,
  }) => lookups.putIfAbsent(e.work!, Completer<Map?>.new).future;
}

Room _room(List<Map> files, {int generation = 1}) => Room.parse({
  'id': 'A',
  'generation': generation,
  'capabilities': {'libraryActivity': true},
  'files': files,
})!;

List<Map> _files() => [
  for (var i = 0; i < 1826; i++)
    {'id': 'file$i', 'work': 'w${i % 167}', 'title': '影片$i'},
];

void main() {
  late _Service service;
  late _Preferences prefs;
  late _Store store;
  late LibraryMetadataCache cache;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    service = _Service();
    prefs = _Preferences();
    store = _Store();
    cache = LibraryMetadataCache(preferences: prefs, store: store);
  });

  Widget page(Room room) => MaterialApp(
    home: Scaffold(
      body: SourceTab(
        libraryCache: cache,
        service: service,
        library: true,
        preview: null,
        room: room,
        openLibrary: () {},
        openSources: () {},
        openRoom: () {},
      ),
    ),
  );

  testWidgets('键盘仅增加片库滚动留白，最后一行可滚到键盘上方', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 800);
    addTearDown(t.view.reset);
    final room = _room([
      for (var i = 0; i < 60; i++)
        {'id': 'file$i', 'work': 'work$i', 'title': '影片$i'},
    ]);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          resizeToAvoidBottomInset: false,
          body: SourceTab(
            libraryCache: cache,
            service: service,
            library: true,
            preview: null,
            room: room,
            openLibrary: () {},
            openSources: () {},
            openRoom: () {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    final scroll = find.byType(Scrollable).last;
    final position = t.state<ScrollableState>(scroll).position;
    final viewport = t.getRect(scroll);
    position.jumpTo(position.maxScrollExtent);
    await t.pumpAndSettle();
    final bottom = position.maxScrollExtent;
    final last = find.text('影片0');
    expect(last, findsOneWidget);
    final before = t.getRect(last);
    t.view.viewInsets = const FakeViewPadding(bottom: 320);
    await t.pumpAndSettle();
    expect(t.getRect(scroll), viewport);
    position.jumpTo(position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(position.maxScrollExtent - bottom, closeTo(320, .01));
    expect(t.getRect(last).bottom, closeTo(before.bottom - 320, .01));
    expect(t.getRect(last).bottom, lessThanOrEqualTo(480));
    expect(t.takeException(), isNull);
  });

  testWidgets('167 部切回只刷新历史，新增作品按键读取，账号切换重建缓存', (t) async {
    final files = _files();
    await t.pumpWidget(page(_room(files)));
    await t.pumpAndSettle();
    expect(store.snapshots.single, hasLength(167));
    expect(prefs.matches, hasLength(167));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(page(_room(_files())));
    await t.pumpAndSettle();
    expect(service.operations, ['history', 'history']);
    expect(store.snapshots, hasLength(1));
    expect(prefs.matches, hasLength(167));
    expect(store.reads, isEmpty);

    final extra = {'id': 'last', 'work': 'new', 'title': '新增'};
    await t.pumpWidget(page(_room([...files, extra])));
    await t.pumpAndSettle();
    expect(store.snapshots, hasLength(1));
    expect(store.seedsRead, 1);
    expect(store.reads, ['new']);
    expect(prefs.matches.skip(167), ['match.alice/A.new']);
    expect(find.text('新增'), findsOneWidget);

    await t.pumpWidget(page(_room(files)));
    await t.pumpAndSettle();
    expect(cache.corrections.containsKey('new'), isFalse);
    service.accountScope = 'bob';
    await t.pumpWidget(page(_room(files)));
    await t.pumpAndSettle();
    expect(store.snapshots, hasLength(2));
    expect(prefs.matches.last, startsWith('match.bob/'));
  });

  testWidgets('快照读取失败不标记完成，清空缓存后也可重新水合', (t) async {
    final room = _room([
      {'id': 'only', 'work': 'work', 'title': '片名'},
    ]);
    for (final fail in [true, false, false]) {
      store.failSnapshot = fail;
      await t.pumpWidget(page(room));
      await t.pumpAndSettle();
      await t.pumpWidget(const SizedBox());
    }
    expect(store.snapshots, hasLength(2));
    cache.clear();
    await t.pumpWidget(page(room));
    await t.pumpAndSettle();
    expect(store.snapshots, hasLength(3));
  });

  testWidgets('同步复用分组和条目，同长度替换和重连重新建索引', (t) async {
    final room = _room(_files());
    LibraryEntry first() => t.widget<Artwork>(find.byType(Artwork).first).entry;
    await t.pumpWidget(page(room));
    await t.pumpAndSettle();
    final original = first();
    final sync = room.apply('playback-sync', {
      'currentTime': 20,
    }, envelope: false);
    await t.pumpWidget(page(sync));
    await t.pumpAndSettle();
    expect(first(), same(original));
    expect(service.operations, ['history']);
    final changed = _files();
    changed[166] = {...changed[166], 'title': '改名'};
    await t.pumpWidget(page(_room(changed)));
    await t.pumpAndSettle();
    expect(find.text('改名'), findsOneWidget);
    final refreshed = first();
    await t.pumpWidget(page(_room(changed, generation: 2)));
    await t.pumpAndSettle();
    expect(first().files, isNot(same(refreshed.files)));
    expect(store.snapshots, hasLength(1));
  });

  testWidgets('横屏分屏与普通窗口均只构建视口附近海报', (t) async {
    addTearDown(() => t.binding.setSurfaceSize(null));
    final room = _room(_files());
    for (final height in [190.0, 340.0, 700.0]) {
      await t.pumpWidget(const SizedBox());
      await t.binding.setSurfaceSize(Size(780, height));
      await t.pumpWidget(page(room));
      await t.pumpAndSettle();
      final view = t.widget<CustomScrollView>(find.byType(CustomScrollView));
      expect(view.shrinkWrap, isFalse);
      expect(view.scrollCacheExtent, const ScrollCacheExtent.pixels(640));
      final posters = find.byType(Artwork, skipOffstage: false);
      expect(posters.evaluate().length, inInclusiveRange(1, 40));
      if (height < 420) {
        final vertical = t
            .widgetList<Scrollable>(find.byType(Scrollable))
            .where(
              (s) => axisDirectionToAxis(s.axisDirection) == Axis.vertical,
            );
        expect(vertical, hasLength(1));
        expect(
          find.descendant(
            of: find.byType(CustomScrollView),
            matching: find.text('片库'),
          ),
          findsOneWidget,
        );
        await t.drag(find.byType(CustomScrollView), const Offset(0, -500));
        await t.pumpAndSettle();
        expect(find.text('片库').hitTestable(), findsNothing);
        expect(posters.evaluate().length, inInclusiveRange(1, 40));
      }
    }
  });

  testWidgets('多张资料在 80ms 内合并刷新，嵌套内容相同不会触发重建', (t) async {
    final room = _room([
      for (final work in ['a', 'b', 'c'])
        {'id': work, 'work': work, 'workTitle': '原片$work'},
    ]);
    await t.pumpWidget(page(room));
    await t.pumpAndSettle();
    final view = find.byType(CustomScrollView);
    final before = t.widget(view);
    store.lookups['a']!.complete({'title': '新片A'});
    await t.pump();
    store.lookups['b']!.complete({'title': '新片B'});
    await t.pump(const Duration(milliseconds: 79));
    expect(t.widget(view), same(before));
    await t.pump(const Duration(milliseconds: 1));
    expect(find.text('新片A'), findsOneWidget);
    expect(find.text('新片B'), findsOneWidget);
    final after = t.widget(view);
    Map details() => {
      'cast': [
        {'name': '演员'},
      ],
    };
    cache.local['c'] = details();
    store.lookups['c']!.complete(details());
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.widget(view), same(after));
    await t.pumpWidget(const SizedBox());
    store.lookups.clear();
    await t.pumpWidget(page(room));
    await t.pumpAndSettle();
    expect(store.lookups, isEmpty);
    expect(find.text('新片A'), findsOneWidget);
  });
}
