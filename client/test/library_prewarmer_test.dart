import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/artwork_cache.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/library_prewarmer.dart';
import 'package:xingchen/local_metadata.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/profile/avatar_cache.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/sources.dart';

const delay = Duration(milliseconds: 1500);
String url(int i) => 'https://image.tmdb.org/t/p/w342/$i.jpg';
ArtworkData pixel() =>
    (bytes: Uint8List(1), expires: DateTime.now().add(const Duration(days: 1)));
Room snapshot({String id = 'A', int generation = 1, int count = 30}) =>
    Room.parse({
      'id': id,
      'generation': generation,
      'files': [
        for (var i = 0; i < count; i++)
          {
            'id': 'file$i',
            'work': 'w$i',
            'workTitle': '影片$i',
            'poster': '/$i.jpg',
          },
        {'id': 'duplicate', 'work': 'w0'},
        {'id': 'channel', 'isLive': true},
        {'directory': true},
      ],
      'users': [
        {'username': 'alice', 'avatarUrl': 'a'},
      ],
    })!;

class _Store extends Fake implements LocalMetadata {
  final reads = <String>[];
  final requests = <String>[];
  final disk = <String, Map>{};
  Completer<void>? diskGate;
  Future<Map?> Function(LibraryEntry)? lookup;
  @override
  Future<Map> base(String scope, String work) async => const {};
  @override
  Future<Map?> cached(String scope, LibraryEntry e) async {
    reads.add(e.work!);
    if (diskGate != null) await diskGate!.future;
    return disk[e.work];
  }

  @override
  Future<Map?> resolve(
    String scope,
    LibraryEntry e, {
    bool force = false,
    required bool Function() current,
  }) async {
    if (!current() || force) throw StateError('Invalid background lookup');
    requests.add(e.work!);
    if (lookup != null) return lookup!(e);
    return {'title': '本机${e.work}'};
  }
}

class _Auth extends AuthService {
  _Auth() : super.forTest(const MethodChannel('test/warmup'));
  int driveCalls = 0;
  final activities = <MemberActivity>[];
  @override
  void reportMemberActivity(MemberActivity activity) =>
      activities.add(activity);
  @override
  String accountScope = 'alice';
  @override
  Uri get adminPage => Uri.https('room.invalid');
  @override
  String cacheScope(Room expected) => '$accountScope/${expected.id}';
  @override
  Future<void> restore() async {}
  @override
  Future<Map<String, dynamic>> driveRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) async {
    driveCalls++;
    return {};
  }
}

class _Avatars extends Fake implements AvatarCache {
  final urls = <String?>[];
  @override
  Future<void> syncMembers(
    Uri origin,
    Iterable<Map> members, {
    Iterable<Map> offlineMembers = const [],
    required bool Function() current,
  }) async {
    if (current()) {
      urls.addAll(
        [...members, ...offlineMembers].map((m) => m['avatarUrl'] as String?),
      );
    }
  }
}

void main() {
  late _Store store;
  late ArtworkCache artwork;
  late LibraryMetadataCache catalog;
  late LibraryPrewarmer warmer;
  late List<String> posters;
  late Future<ArtworkData?> Function(ArtworkRequest) read;
  void start(Room room, [String scope = 'alice/A']) =>
      warmer.sync(room, scope, current: () => true);
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalMetadata.automatic = true;
    store = _Store();
    posters = [];
    catalog = LibraryMetadataCache(store: store);
    read = (_) async => pixel();
    artwork = ArtworkCache(
      read: (request) {
        posters.add(request.key);
        return read(request);
      },
    );
    warmer = LibraryPrewarmer(catalog, artwork: artwork);
  });
  tearDown(() {
    warmer.cancel();
    LocalMetadata.automatic = true;
  });

  testWidgets('延迟 1.5 秒，播放同步不重置计时，只预热倒序前 24 部作品', (t) async {
    final room = snapshot();
    start(room);
    await t.pump(const Duration(milliseconds: 1499));
    expect(store.reads, isEmpty);
    expect(posters, isEmpty);
    start(room.apply('playback-sync', {'currentTime': 5}, envelope: false));
    await t.pump(const Duration(milliseconds: 1));
    final expected = List.generate(24, (i) => 29 - i);
    expect(store.reads, expected.map((i) => 'w$i'));
    expect(store.requests, store.reads);
    expect(posters, expected.map(url));
    expect(catalog.local['w29']?['title'], '本机w29');
    expect(catalog.local, hasLength(24));
  });

  testWidgets('SQLite 与海报内存已命中时不请求，关闭自动匹配仍补齐海报', (t) async {
    final room = snapshot(count: 2);
    store.disk['w0'] = {'title': '本机资料', 'poster': '/7.jpg'};
    store.disk['w1'] = {'title': '已有'};
    for (final i in [1, 7]) {
      await artwork.load(ArtworkRequest(room, null, null, url(i)));
    }
    posters.clear();
    start(room);
    await t.pump(delay);
    expect(posters, isEmpty);
    expect(store.requests, isEmpty);
    expect(catalog.local['w0']?['title'], '本机资料');
    LocalMetadata.automatic = false;
    start(snapshot(count: 3));
    await t.pump(delay);
    expect(posters, [url(2)]);
    expect(store.requests, isEmpty);
  });

  testWidgets('后台期间 SQLite 返回也暂停合并，回前台续跑', (t) async {
    store.diskGate = Completer<void>();
    store.disk['w1'] = {'title': '已有'};
    start(snapshot(count: 2));
    await t.pump(delay);
    expect(store.reads, ['w1']);
    warmer.paused = true;
    store.diskGate!.complete();
    await t.pump();
    expect(catalog.local, isEmpty);
    expect(posters, isEmpty);
    expect(store.requests, isEmpty);
    warmer.paused = false;
    await t.pump();
    expect(catalog.local['w1']?['title'], '已有');
    expect(store.requests, ['w0']);
    expect(posters, [url(1), url(0)]);
  });

  testWidgets('元数据与海报独立限流，暂停不派新任务，恢复后拾回未完成项', (t) async {
    final gate = Completer<void>();
    store.lookup = (e) async {
      await gate.future;
      return {'title': e.title};
    };
    read = (_) async {
      await gate.future;
      return pixel();
    };
    start(snapshot(count: 5));
    await t.pump(delay);
    expect(store.requests, ['w4']);
    expect(posters, [url(4), url(3)]);
    warmer.paused = true;
    gate.complete();
    await t.pump();
    expect(catalog.local, isEmpty);
    expect(artwork.peek(url(4)), isNull);
    expect(store.requests, hasLength(1));
    expect(posters, hasLength(2));
    warmer.paused = false;
    await t.pump();
    expect(catalog.local, hasLength(5));
    expect(posters.toSet(), hasLength(5));
  });

  for (final change in ['切房', '切号', '重连', '退出']) {
    testWidgets('$change 取消队列并丢弃旧响应', (t) async {
      final gate = Completer<void>();
      store.lookup = (e) async {
        await gate.future;
        return {'title': '过期'};
      };
      read = (_) async {
        await gate.future;
        return pixel();
      };
      start(snapshot(count: 4));
      await t.pump(delay);
      switch (change) {
        case '切房':
          start(snapshot(id: 'B'), 'alice/B');
        case '切号':
          start(snapshot(), 'bob/A');
        case '重连':
          start(snapshot(generation: 2));
        case '退出':
          warmer.sync(null, null, current: () => false);
      }
      gate.complete();
      await t.pump();
      expect(catalog.local, isEmpty);
      expect(artwork.peek(url(3)), isNull);
      expect(store.requests, hasLength(1));
      expect(posters, hasLength(2));
      warmer.cancel();
    });
  }

  testWidgets('恢复会话和成员换图同步，播放和后台分别阻止预热，不刷新网盘', (t) async {
    final auth = _Auth()..signedIn.value = true;
    final avatars = _Avatars();
    auth.room.value = snapshot(count: 2);
    await t.pumpWidget(
      MaterialApp(
        home: MainPage(auth: auth, prewarmer: warmer, avatars: avatars),
      ),
    );
    expect(avatars.urls, ['a']);
    auth.room.value = auth.room.value!.apply('users-list', [
      {'username': 'alice', 'avatarUrl': 'b'},
    ], envelope: false);
    await t.pump();
    expect(avatars.urls, ['a', 'b']);
    auth.room.value = auth.room.value!.apply('users', {
      'offlineMembers': [
        {'username': 'bob', 'avatarUrl': 'c'},
      ],
    }, envelope: false);
    await t.pump();
    expect(avatars.urls, ['a', 'b', 'b', 'c']);
    final home = t.widget<RoomHomePage>(find.byType(RoomHomePage));
    expect(home.room!.members.single['avatarUrl'], 'b');
    home.onCardTap();
    await t.pump(delay);
    expect(store.reads, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    t.widget<RoomPlayerPage>(find.byType(RoomPlayerPage)).onBack();
    await t.pump(delay);
    expect(store.reads, isEmpty);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(store.reads, ['w1', 'w0']);
    expect(auth.activities, [
      MemberActivity.home,
      MemberActivity.watching,
      MemberActivity.home,
    ]);
    expect(auth.driveCalls, 0);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.byType(LoadingIndicator), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    auth.signedIn.value = false;
    await t.pump();
    expect(catalog.local, isEmpty);
    await t.pumpWidget(const SizedBox());
  });
}
