import 'support/library_network_binding.dart';

import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';
import 'package:xingchen/watch_history.dart';

class _Membership extends Fake
    with LibraryNetworkBinding
    implements AuthService {
  static const origin = 'https://room.invalid';
  String user = 'alice';
  @override
  String get accountScope => jsonEncode([origin, user]);
  @override
  String cacheScope(Room room) =>
      jsonEncode([origin, user, room.id, room.data['ownerUsername']]);
  @override
  bool get canSearchAnime => false;
  @override
  bool get canManageDrive => false;

  final pending = <Completer<Map<String, dynamic>>>[];

  @override
  Future<Map<String, dynamic>> libraryRequest(
    Room room,
    Map<String, dynamic> fields,
  ) {
    if (fields['op'] != 'history') return Future.value({'items': []});
    expect(fields, {'op': 'history', 'scope': 'personal'});
    final completer = Completer<Map<String, dynamic>>();
    pending.add(completer);
    return completer.future;
  }
}

Room _room([String id = 'A', String owner = 'host']) => Room.parse({
  'id': id,
  'ownerUsername': owner,
  'capabilities': {'libraryActivity': true},
  'files': [
    {'id': 'file1', 'work': 'work1', 'title': '湖边'},
    {'id': 'file2', 'title': '日出'},
  ],
})!;

Map<String, dynamic> _response(int seconds) => {
  'items': [
    {
      'work': 'work1',
      'resourceId': 'file1',
      'episodeId': 'ep1',
      'seconds': seconds,
      'duration': 120,
      'token': 'fixture-private',
      'url': 'https://private.invalid/?token=fixture-private',
    },
    {'work': 'https://private.invalid/?token=fixture-private', 'seconds': 12},
    ...List.generate(35, (i) => {'work': 'extra-$i', 'seconds': i}),
  ],
};

void main() {
  late _Membership auth;
  late LibraryMetadataCache catalog;
  late SharedPreferences prefs;
  late WatchHistoryStore watchHistory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    watchHistory = WatchHistoryStore(preferences: () async => prefs);
    catalog = LibraryMetadataCache(
      preferences: prefs,
      watchHistory: watchHistory,
    );
    auth = _Membership();
  });

  Widget page(Room room) => MaterialApp(
    home: Scaffold(
      body: SourceTab(
        libraryCache: catalog,
        service: auth,
        library: true,
        preview: null,
        room: room,
        openLibrary: () {},
        openSources: () {},
        openRoom: () {},
      ),
    ),
  );

  testWidgets('切回片库与冷启动首帧显示本地历史，再后台同步', (t) async {
    final room = _room();
    final key = 'library.history.${auth.cacheScope(room)}';
    await t.pumpWidget(page(room));
    expect(auth.pending, hasLength(1));
    expect(find.text('继续观看'), findsNothing);
    auth.pending.first.complete(_response(61));
    await t.pumpAndSettle();
    expect(find.text('已观看 1 分 1 秒'), findsOneWidget);
    expect(catalog.history, hasLength(30));
    final raw = prefs.getString(key)!;
    expect(raw, isNot(contains('fixture-private')));
    expect((jsonDecode(raw) as List).first, {
      'work': 'work1',
      'resourceId': 'file1',
      'episodeId': 'ep1',
      'seconds': 61,
      'duration': 120,
    });

    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(page(room));
    expect(find.text('已观看 1 分 1 秒'), findsOneWidget);
    expect(auth.pending, hasLength(2));

    await t.pumpWidget(const SizedBox());
    catalog = LibraryMetadataCache(
      preferences: prefs,
      watchHistory: watchHistory,
    );
    await t.pumpWidget(page(room));
    expect(find.text('已观看 1 分 1 秒'), findsOneWidget);
    expect(auth.pending, hasLength(3));
    auth.pending.last.complete(_response(78));
    auth.pending[1].complete(_response(99));
    await t.pumpAndSettle();
    expect(find.text('已观看 1 分 18 秒'), findsOneWidget);
    expect(prefs.getString(key), contains('"seconds":78'));
  });

  testWidgets('账号、房间和房主独立，旧请求不能回写', (t) async {
    final first = _room();
    final key = 'library.history.${auth.cacheScope(first)}';
    await t.runAsync(
      () => prefs.setString(key, jsonEncode(_response(61)['items'])),
    );
    await t.pumpWidget(page(first));
    expect(find.text('继续观看'), findsOneWidget);

    await t.pumpWidget(page(_room('B')));
    expect(find.text('继续观看'), findsNothing);
    await t.pumpWidget(page(_room('A', 'other')));
    expect(find.text('继续观看'), findsNothing);
    auth.user = 'bob';
    await t.pumpWidget(page(first));
    expect(find.text('继续观看'), findsNothing);
    for (final request in auth.pending.take(3)) {
      request.complete(_response(92));
    }
    await t.pumpAndSettle();
    expect(catalog.history, isEmpty);
    expect(prefs.getKeys().where((key) => key.startsWith('library.history.')), [
      key,
    ]);
    auth.user = 'alice';
    await t.pumpWidget(page(first));
    expect(find.text('已观看 1 分 1 秒'), findsOneWidget);
  });

  testWidgets('播放器退出写入的本机进度在回到片库时立即生效', (t) async {
    final room = _room();
    final scope = auth.cacheScope(room);
    await t.runAsync(
      () => prefs.setString(
        'library.history.$scope',
        jsonEncode(_response(61)['items']),
      ),
    );
    await t.pumpWidget(page(room));
    expect(find.text('已观看 1 分 1 秒'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.runAsync(() async {
      final writer = WatchHistoryWriter(
        store: WatchHistoryStore(preferences: () async => prefs),
        accountScope: auth.accountScope,
        media: WatchMedia.forFile(
          cacheScope: scope,
          roomId: room.id,
          file: room.files.last,
        )!,
        isLive: false,
        isCurrent: () => true,
      );
      await writer.sample(
        positionMs: 27000,
        durationMs: 60000,
        ready: true,
        playing: false,
      );
      await writer.close();
    });
    expect(watchHistory.roomEntries(prefs, scope), hasLength(1));
    await t.pumpWidget(page(room));
    expect(find.text('已观看 0 分 27 秒'), findsOneWidget);
    auth.pending.last.complete(_response(63));
    await t.pumpAndSettle();
    expect(find.text('已观看 0 分 27 秒'), findsOneWidget);
    auth.user = 'bob';
    await t.pumpWidget(page(room));
    expect(find.text('继续观看'), findsNothing);
  });
}
