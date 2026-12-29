import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Exercise a platform write returning false through the real preferences API.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/media3_bridge.dart';
import 'package:xingchen/main.dart';
import 'package:xingchen/playback.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/watch_album.dart';
import 'package:xingchen/watch_album_page.dart';
import 'package:xingchen/watch_history.dart';
import 'package:xingchen/watch_history_page.dart';

const alice = '["https://watch.invalid","alice"]';
const bob = '["https://watch.invalid","bob"]';
const aliceElsewhere = '["https://other.invalid","alice"]';
const file = {
  'id': 'file-1',
  'work': 'work-1',
  'episodeId': 'episode-1',
  'episode': 1,
  'episodeTitle': '相遇',
  'workTitle': '远行',
  'coverKey': 'cover-1',
};

String cache(String account, [String room = 'A', String owner = 'owner']) =>
    jsonEncode([...jsonDecode(account) as List, room, owner]);

WatchMedia media({
  String account = alice,
  String room = 'A',
  String owner = 'owner',
  Map data = file,
}) => WatchMedia.forFile(
  cacheScope: cache(account, room, owner),
  roomId: room,
  file: data,
)!;

WatchHistoryEntry entry(
  WatchMedia media,
  int milliseconds, {
  int position = 1455000,
  bool completed = false,
}) => WatchHistoryEntry(
  media: media,
  positionMs: position,
  durationMs: 5520000,
  watchedAtMs: milliseconds,
  completed: completed,
);

String photoName(int id) =>
    '12345678-1234-1234-1234-${id.toString().padLeft(12, '0')}.jpg';

WatchAlbumPhoto photo(int id, {String root = '/tmp', String title = '远行'}) =>
    WatchAlbumPhoto.capture(
      path: '$root/watch_album/${photoName(id)}',
      width: 1920,
      height: 1080,
      title: title,
      roomId: 'A',
      positionMs: 255000,
      createdAt: DateTime(2026, 12, 29, 0, id),
    );

class _HistoryWriteProbe extends InMemorySharedPreferencesStore {
  _HistoryWriteProbe(super.data) : super.withData();

  bool reject = false;
  final written = <String>[];

  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    written.add(key);
    return reject ? Future.value(false) : super.setValue(valueType, key, value);
  }
}

WatchAlbumExport activeExport() => WatchAlbumExport(() => true, null);

class _RoomAuth extends AuthService {
  _RoomAuth(this.scope)
    : super.forTest(const MethodChannel('test/watch-auth')) {
    room.value = Room.parse({
      'id': 'A',
      'ownerUsername': 'owner',
      'files': [
        {'id': 'initial'},
        file,
        {'id': 'live', 'isLive': true},
      ],
      'playback': {'fileId': 'initial', 'selectionVersion': 0, 'revision': 0},
    });
    signedIn.value = true;
  }

  String scope;
  @override
  String get accountScope => scope;
  @override
  String cacheScope(Room expected) => cache(scope, expected.id);
  @override
  bool canControl(Room r) => true;
  final commands = <Map<String, dynamic>>[];

  @override
  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    if (event == 'select-file') {
      room.value = r.apply('playback-state', {
        'fileId': fields['fileId'],
        'selectionVersion': r.selection + 1,
        'revision': (r.playback['revision'] as int) + 1,
        'currentTime': 0,
        'isPlaying': false,
      }, envelope: false);
    } else if (event == 'playback-command') {
      commands.add(fields);
    }
    return {'success': true};
  }
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late WatchHistoryStore history;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    history = WatchHistoryStore();
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    // A singleton's storage queue may already contain work scheduled by a
    // regular test or a real platform callback.
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  tearDown(() => history.dispose());

  test('watch.v1 兼容原有秒数键，真实采样每 10 秒写回并在暂停和退房补写', () async {
    final key = positionKey(cache(alice), file);
    expect(
      key,
      'watch.v1.${jsonEncode([cache(alice), 'work-1', 'episode-1'])}',
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(key, 45.125);
    expect(await history.resumeSeconds(alice, cache(alice), file), 45.125);
    var now = 100000;
    var active = true;
    final writer = WatchHistoryWriter(
      store: history,
      accountScope: alice,
      media: media(),
      isLive: false,
      isCurrent: () => active,
      nowMs: () => now,
    );
    Future<void> sample(int ms, {bool paused = false}) => writer.sample(
      positionMs: ms,
      durationMs: 90000,
      ready: true,
      playing: !paused,
      paused: paused,
    );
    await sample(1000);
    now += 9999;
    await sample(10999);
    expect(await history.resumeSeconds(alice, cache(alice), file), 1);
    now++;
    await sample(11123);
    expect(await history.resumeSeconds(alice, cache(alice), file), 11.123);
    now += 500;
    await sample(11623, paused: true);
    expect(await history.resumeSeconds(alice, cache(alice), file), 11.623);
    now += 1000;
    await sample(12623);
    expect(await history.resumeSeconds(alice, cache(alice), file), 11.623);

    active = false; // Room has already published its next selection.
    await sample(84000, paused: true);
    await writer.close();
    await sample(85000, paused: true);
    expect(await history.resumeSeconds(alice, cache(alice), file), 12.623);
    final saved = (await history.entries(alice)).single;
    expect(saved.media.coverKey, 'cover-1');
    expect(saved.media.episodeNumber, 1);
    expect(saved.media.episodeTitle, '相遇');
    expect(saved.positionMs, 12623);
    expect(saved.durationMs, 90000);
    expect(saved.watchedAtMs, now);
  });

  test('直播、零时长、未就绪和失效会话不写进度，播放完成保留已看完', () async {
    var active = true;
    WatchHistoryWriter writer(bool live) => WatchHistoryWriter(
      store: history,
      accountScope: alice,
      media: media(),
      isLive: live,
      isCurrent: () => active,
    );
    Future<void> sample(
      WatchHistoryWriter writer, {
      int duration = 90000,
      bool ready = true,
      bool completed = false,
    }) => writer.sample(
      positionMs: 12345,
      durationMs: duration,
      ready: ready,
      playing: !completed,
      completed: completed,
    );
    final live = writer(true);
    await sample(live);
    await live.close();
    final vod = writer(false);
    await sample(vod, ready: false);
    await sample(vod, duration: 0);
    active = false;
    await sample(vod);
    expect(await history.entries(alice), isEmpty);
    active = true;
    await sample(vod);
    expect(await history.resumeSeconds(alice, cache(alice), file), 12.345);
    await sample(vod, completed: true);
    final finished = (await history.entries(alice)).single;
    expect(finished.completed, isTrue);
    expect(finished.positionMs, 90000);
    expect(await history.resumeSeconds(alice, cache(alice), file), isNull);
    expect(
      jsonDecode(
        (await SharedPreferences.getInstance()).getString(finished.media.key)!,
      ),
      containsPair('completed', true),
    );
  });

  test('选片自动续播读取最新写回，尊重用户设置并跳过直播', () async {
    final auth = _RoomAuth(alice);
    final writer = WatchHistoryWriter(
      store: WatchHistoryStore.instance,
      accountScope: alice,
      media: media(),
      isLive: false,
      isCurrent: () => true,
    );
    await writer.sample(
      positionMs: 27289,
      durationMs: 90000,
      ready: true,
      playing: true,
    );
    final original = auth.room.value!;
    await playFile(original, file, service: auth);
    expect(auth.commands.last['currentTime'], 27.289);
    expect(auth.commands.last['action'], 'play');
    auth.room.value = original;
    await PlaybackPreferences(alice).save(false);
    await playFile(original, file, service: auth);
    expect(auth.commands.last, isNot(contains('currentTime')));
    auth.room.value = original;
    await PlaybackPreferences(alice).save(true);
    await playFile(original, original.files.last, service: auth, resumeAt: 10);
    expect(auth.commands.last, isNot(contains('currentTime')));
  });

  test('时间线按作品分集去重倒序，删除与清空严格限制在账号和服务器内', () async {
    final old = entry(media(), 1000);
    final recent = entry(media(room: 'B'), 3000);
    final different = entry(
      media(data: {...file, 'episodeId': 'episode-2', 'id': 'file-2'}),
      2000,
    );
    final otherAccount = entry(media(account: bob), 4000);
    final otherServer = entry(media(account: aliceElsewhere), 5000);
    for (final row in [old, recent, different]) {
      await history.save(alice, row);
    }
    await history.save(bob, otherAccount);
    await history.save(aliceElsewhere, otherServer);
    // A late write cannot replace the newest record for its original key.
    await history.save(alice, entry(media(room: 'B'), 10, position: 200));
    await history.save(bob, recent);
    expect((await history.entries(alice)).map((row) => row.media.key), [
      recent.media.key,
      different.media.key,
    ]);
    expect(await history.resumeSeconds(alice, cache(bob), file), isNull);
    expect(
      await history.resumeSeconds(alice, cache(alice, 'A', 'new-owner'), file),
      isNull,
    );
    await history.delete(bob, recent);
    await history.delete(alice, recent);
    expect(await history.resumeSeconds(alice, cache(alice), file), 1455);
    expect(await history.resumeSeconds(alice, cache(alice, 'B'), file), isNull);
    expect((await history.entries(alice)).map((row) => row.media.key), [
      different.media.key,
      old.media.key,
    ]);
    final prefs = await SharedPreferences.getInstance();
    final legacy = positionKey(cache(alice, 'C'), {'id': 'legacy'});
    await prefs.setDouble(legacy, 12);
    await history.clear(alice);
    expect(prefs.containsKey(legacy), isFalse);
    expect(await history.entries(alice), isEmpty);
    expect(
      (await history.entries(bob)).single.media.key,
      otherAccount.media.key,
    );
    expect(
      (await history.entries(aliceElsewhere)).single.media.key,
      otherServer.media.key,
    );
  });

  test('作品、分集与文件 ID 一致编码并保留旧秒数兼容，不落盘原链接', () async {
    final opaque = {
      ...file,
      'id': 'https://watch.invalid/source?signature=private-id',
      'work': '作品?signature=private-work',
      'episodeId': '分集?signature=private-episode',
      'coverKey': 'https://watch.invalid/cover?signature=private-cover',
    };
    final scope = cache(alice);
    final key = positionKey(scope, opaque);
    final legacy =
        'watch.v1.${jsonEncode([scope, opaque['work'], opaque['episodeId']])}';
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(legacy, 9);
    final selected = media(data: opaque);
    expect(key, selected.key);
    expect(selected.matchesFile(opaque), isTrue);
    expect(await history.resumeSeconds(alice, scope, opaque), 9);
    expect(
      positionKey(scope, {...opaque, 'episodeId': '分集?signature=other'}),
      isNot(key),
    );
    await history.save(alice, entry(selected, 2000, position: 9999));
    expect(await history.resumeSeconds(alice, scope, opaque), 9.999);
    expect(
      (await history.entries(alice)).single.media.matchesFile(opaque),
      isTrue,
    );
    expect(prefs.getString(key), isNot(contains('signature=')));
    await history.delete(alice, (await history.entries(alice)).single);
    expect(prefs.containsKey(legacy), isFalse);
    expect(await history.resumeSeconds(alice, scope, opaque), isNull);
  });

  test('旧已完成元数据不会遮蔽续播，失败单次写入不污染缓存', () async {
    final selected = media();
    final key = selected.key;
    final oldMetadata = 'watch.meta.v1.${key.substring('watch.v1.'.length)}';
    final completed = entry(selected, 1000, position: 5520000, completed: true);
    SharedPreferences.setMockInitialValues({});
    final platform = _HistoryWriteProbe({
      'flutter.$key': 24.125,
      'flutter.$oldMetadata': jsonEncode(completed.toJson()),
    });
    SharedPreferencesStorePlatform.instance = platform;
    final prefs = await SharedPreferences.getInstance();
    expect(await history.resumeSeconds(alice, cache(alice), file), 24.125);
    expect((await history.entries(alice)).single.completed, isFalse);
    final replay = entry(selected, 3000, position: 36100);
    await history.save(alice, replay);
    expect(platform.written, ['flutter.$key']);
    expect(prefs.getString(oldMetadata), isNotNull);
    expect(await history.resumeSeconds(alice, cache(alice), file), 36.1);
    await history.save(alice, entry(selected, 4000, completed: true));
    expect(await history.resumeSeconds(alice, cache(alice), file), isNull);
    platform.written.clear();
    platform.reject = true;
    await expectLater(
      history.save(alice, entry(selected, 5000, position: 14000)),
      throwsStateError,
    );
    expect(platform.written, ['flutter.$key']);
    expect((await history.entries(alice)).single.completed, isTrue);
    expect(await history.resumeSeconds(alice, cache(alice), file), isNull);
    platform.reject = false;
    await history.save(alice, entry(selected, 5000, position: 14000));
    expect((await history.entries(alice)).single.completed, isFalse);
    expect(await history.resumeSeconds(alice, cache(alice), file), 14);
  });

  test('相册仅在当前账号读写、配文更新、按时间倒序并删除本地照片', () async {
    final temp = Directory.systemTemp.createTempSync('watch-album-test');
    addTearDown(() => temp.deleteSync(recursive: true));
    Directory('${temp.path}/watch_album').createSync();
    final exported = <(String, String)>[];
    final album = WatchAlbumStore(
      deleteFrame: (path) async => File(path).deleteSync(),
      saveToGallery: (path, name, _) async => exported.add((path, name)),
    );
    addTearDown(album.dispose);
    final first = photo(1, root: temp.path, title: '远行?signature=private');
    final second = photo(
      2,
      root: temp.path,
      title: 'https://link.invalid/media?signature=private',
    );
    final other = photo(3, root: temp.path, title: '另一段旅程');
    final obsolete = photo(4, root: temp.path);
    File(first.path).writeAsBytesSync([0, 1]);
    await album.add(alice, first);
    await album.add(alice, second);
    await album.add(bob, other);
    expect(await album.add(alice, obsolete, isCurrent: () => false), isFalse);
    await expectLater(album.add(bob, first), throwsStateError);
    expect((await album.photos(alice)).map((p) => p.title), ['未命名影片', '远行']);
    expect(await album.count(bob), 1);
    expect(await album.count(aliceElsewhere), 0);
    expect(await album.photo(bob, first.id), isNull);
    await album.editCaption(bob, first.id, '不可见');
    expect((await album.photo(alice, first.id))?.caption, isEmpty);
    await album.editCaption(alice, first.id, '  我记得这一幕  ');
    expect((await album.photo(alice, first.id))?.caption, '我记得这一幕');
    await expectLater(
      album.saveToGallery(bob, first.id, export: activeExport()),
      throwsStateError,
    );
    await album.saveToGallery(alice, first.id, export: activeExport());
    expect(exported, [(first.path, 'Xingchen-${first.createdAtMs}.jpg')]);
    await album.delete(bob, first.id);
    expect(File(first.path).existsSync(), isTrue);
    await album.delete(alice, first.id);
    expect(File(first.path).existsSync(), isFalse);
    expect(await album.count(alice), 1);
    expect(await album.count(bob), 1);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getKeys().map(prefs.get).join(),
      isNot(contains('signature=')),
    );
    expect(
      media(data: {...file, 'workTitle': 'https://link.invalid/file?secret'})
          .title,
      '未命名影片',
    );
  });

  test('清空相册只删除当前账号文件，单个删除失败可重试且不阻挡其他照片', () async {
    final temp = Directory.systemTemp.createTempSync('watch-album-clear');
    addTearDown(() => temp.deleteSync(recursive: true));
    Directory('${temp.path}/watch_album').createSync();
    final first = photo(1, root: temp.path);
    final second = photo(2, root: temp.path);
    final other = photo(3, root: temp.path);
    var fileLocked = true;
    final album = WatchAlbumStore(
      deleteFrame: (path) async {
        if (path == first.path && fileLocked) {
          throw const FileSystemException('锁定');
        }
        File(path).deleteSync();
      },
    );
    addTearDown(album.dispose);
    for (final item in [first, second, other]) {
      File(item.path).writeAsBytesSync([1]);
      await album.add(item == other ? bob : alice, item);
    }
    await expectLater(album.clear(alice), throwsA(isA<FileSystemException>()));
    expect((await album.photos(alice)).single.id, first.id);
    expect(File(second.path).existsSync(), isFalse);
    expect(File(other.path).existsSync(), isTrue);
    fileLocked = false;
    await album.clear(alice, isCurrent: () => false);
    expect(File(first.path).existsSync(), isTrue);
    await album.clear(alice);
    expect(await album.count(alice), 0);
    expect(File(first.path).existsSync(), isFalse);
    expect(await album.count(bob), 1);
  });

  test('等待本地队列的导出在登出重登后不可恢复', () async {
    final account = ValueNotifier<String?>(alice);
    addTearDown(account.dispose);
    final deleting = Completer<void>();
    final started = Completer<void>();
    var exports = 0;
    final album = WatchAlbumStore(
      deleteFrame: (_) {
        started.complete();
        return deleting.future;
      },
      saveToGallery: (_, _, _) async => exports++,
    );
    addTearDown(album.dispose);
    final first = photo(1);
    final second = photo(2);
    await album.add(alice, first);
    await album.add(alice, second);
    final deletingFirst = album.delete(alice, first.id);
    await started.future;
    final action = album.saveToGallery(
      alice,
      second.id,
      export: WatchAlbumExport(() => account.value == alice, account),
    );
    final outcome = expectLater(action, throwsStateError);
    account.value = null;
    account.value = alice;
    deleting.complete();
    await deletingFirst;
    await outcome;
    expect(exports, 0);
  });

  test('原生发布成功才确认导出，发布错误时明确请求回滚', () async {
    final messenger = binding.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    var rejectPublish = false;
    messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, (
      call,
    ) async {
      calls.add(call);
      if (call.method == 'publishExport' && rejectPublish) {
        throw PlatformException(code: 'ALBUM_IO');
      }
      return null;
    });
    addTearDown(
      () =>
          messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, null),
    );
    final album = WatchAlbumStore();
    addTearDown(album.dispose);
    final picture = photo(1);
    await album.add(alice, picture);

    await album.saveToGallery(alice, picture.id, export: activeExport());
    expect(calls.map((call) => call.method), [
      'saveToGallery',
      'publishExport',
      'finishExport',
      'releaseExport',
    ]);
    expect(calls.first.arguments, containsPair('path', picture.path));

    calls.clear();
    rejectPublish = true;
    await expectLater(
      album.saveToGallery(alice, picture.id, export: activeExport()),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'ALBUM_IO'),
      ),
    );
    expect(calls.map((call) => call.method), [
      'saveToGallery',
      'publishExport',
      'cancelExport',
    ]);
  });

  for (final phase in ['saveToGallery', 'publishExport', 'finishExport']) {
    test('系统导出在 $phase 期间登出时取消，不确认旧账号照片', () async {
      final messenger = binding.defaultBinaryMessenger;
      final commands = <MethodCall>[];
      final blocked = Completer<void>();
      final reached = Completer<void>();
      final cancelled = Completer<void>();
      final nativeUris = <String, String>{};
      messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, (
        call,
      ) async {
        commands.add(call);
        final id = (call.arguments as Map)['exportId'] as String;
        if (call.method == 'saveToGallery') {
          nativeUris[id] = 'content://fixture/1';
        }
        if (call.method == phase) {
          reached.complete();
          await blocked.future;
        } else if (call.method == 'cancelExport') {
          expect(nativeUris.remove(id), 'content://fixture/1');
          cancelled.complete();
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(
          WatchAlbumPlatform.channel,
          null,
        ),
      );
      final account = ValueNotifier<String?>(alice);
      final album = WatchAlbumStore();
      addTearDown(account.dispose);
      addTearDown(album.dispose);
      final picture = photo(1);
      await album.add(alice, picture);
      final export = WatchAlbumExport(() => account.value == alice, account);
      final outcome = expectLater(
        album.saveToGallery(alice, picture.id, export: export),
        throwsStateError,
      );
      await reached.future;
      account.value = null;
      account.value = alice;
      await cancelled.future;
      blocked.complete();
      await outcome;
      expect(nativeUris, isEmpty);
      expect(commands.map((c) => c.method), [
        'saveToGallery',
        if (phase != 'saveToGallery') 'publishExport',
        if (phase == 'finishExport') 'finishExport',
        'cancelExport',
      ]);
      expect(commands.map((c) => (c.arguments as Map)['exportId']).toSet(), {
        export.id,
      });
    });
  }

  testWidgets('清空观影相册须确认，切换账号会使旧确认失效', (t) async {
    final account = ValueNotifier<String?>(alice);
    final deleted = <String>[];
    final album = WatchAlbumStore(
      deleteFrame: (path) async => deleted.add(path),
    );
    addTearDown(account.dispose);
    addTearDown(album.dispose);
    final first = photo(1);
    await t.runAsync(() async {
      await album.add(alice, first);
      await album.add(bob, photo(2));
    });
    Widget page() => MaterialApp(
      home: WatchAlbumPage(
        accountScope: alice,
        accountChanges: account,
        isAccountCurrent: () => account.value == alice,
        store: album,
      ),
    );
    await t.pumpWidget(page());
    await settle(t);
    await t.tap(find.byTooltip('清空相册'));
    await settle(t);
    expect(find.text('清空观影相册？'), findsOneWidget);
    expect(deleted, isEmpty);
    account.value = null;
    account.value = alice;
    await settle(t);
    await t.tap(find.text('清空'));
    await settle(t);
    expect(deleted, isEmpty);
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(page());
    await settle(t);
    await t.tap(find.byTooltip('清空相册'));
    await settle(t);
    await t.tap(find.text('清空'));
    await settle(t);
    expect(deleted, [first.path]);
    expect(find.text('0 张照片'), findsOneWidget);
    expect(await t.runAsync(() => album.count(bob)), 1);
  });

  testWidgets('房间首页实时显示照片数、打开相册并在换账号时隐藏旧内容', (t) async {
    final auth = _RoomAuth(alice)..room.value = null;
    final album = WatchAlbumStore.instance;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomHomePage(
            room: null,
            watchAuth: auth,
            isAuthenticated: true,
            onJoinRoom: () {},
            onCardTap: () {},
            onLogin: () {},
          ),
        ),
      ),
    );
    await settle(t);
    expect(find.text('记录精彩瞬间'), findsOneWidget);
    expect(find.text('2 张照片'), findsNothing);
    await t.runAsync(() async {
      for (final id in [1, 2, 3]) {
        await album.add(alice, photo(id));
      }
    });
    await settle(t);
    expect(find.text('3 张照片'), findsOneWidget);
    await t.tap(find.text('观影相册'));
    await settle(t);
    expect(find.byType(WatchAlbumPage), findsOneWidget);
    expect(find.text('3 张照片'), findsOneWidget);
    auth.scope = bob;
    auth.signedIn.value = false;
    await settle(t);
    expect(find.text('远行'), findsNothing);
    expect(find.text('在放映室播放时点击截图，即可记录精彩瞬间'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('首页历史入口可定位并续播当前房间影片', (t) async {
    final auth = _RoomAuth(alice);
    var opened = 0;
    await t.runAsync(
      () => WatchHistoryStore.instance.save(alice, entry(media(), 3000)),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RoomHomePage(
            room: null,
            watchAuth: auth,
            isAuthenticated: true,
            onJoinRoom: () {},
            onCardTap: () => opened++,
            onLogin: () {},
          ),
        ),
      ),
    );
    await t.tap(find.byTooltip('观影历史'));
    await settle(t);
    expect(find.byType(WatchHistoryPage), findsOneWidget);
    await t.pump();
    expect(
      find.text('已看 24:15 / 1:32:00'),
      findsOneWidget,
      reason: t
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .join(' | '),
    );
    await t.tap(find.byTooltip('继续播放'));
    await settle(t);
    expect(auth.commands.last['currentTime'], 1455);
    expect(auth.room.value?.playback['fileId'], file['id']);
    expect(opened, 1);
  });

  for (final brightness in Brightness.values) {
    testWidgets('矮横屏 ${brightness.name} 可滚动历史并确认清空，无布局溢出', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(640, 240);
      addTearDown(t.view.reset);
      await t.runAsync(() async {
        for (var i = 0; i < 10; i++) {
          await history.save(
            alice,
            entry(
              media(
                data: {
                  ...file,
                  'id': 'file-$i',
                  'episodeId': 'ep-$i',
                  'workTitle': '影片 $i',
                },
              ),
              i,
            ),
          );
        }
      });
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: WatchHistoryPage(accountScope: alice, store: history),
        ),
      );
      await settle(t);
      expect(find.text('影片 9'), findsOneWidget);
      await t.tap(find.byTooltip('删除记录').first);
      await settle(t);
      expect((await t.runAsync(() => history.entries(alice)))!.length, 9);
      await t.scrollUntilVisible(find.text('影片 0'), 90);
      await t.tap(find.byTooltip('清空历史'));
      await settle(t);
      expect(find.text('清空观影历史？'), findsOneWidget);
      expect((await t.runAsync(() => history.entries(alice)))!.length, 9);
      await t.ensureVisible(find.text('清空'));
      await t.tap(find.text('清空'));
      await settle(t);
      expect(await t.runAsync(() => history.entries(alice)), isEmpty);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('矮横屏可打开全屏照片、编辑配文、导出并确认删除', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(640, 240);
    addTearDown(t.view.reset);
    final deleted = <String>[];
    final exported = <String>[];
    final album = WatchAlbumStore(
      deleteFrame: (path) async => deleted.add(path),
      saveToGallery: (path, _, _) async => exported.add(path),
    );
    addTearDown(album.dispose);
    final image = photo(7);
    await t.runAsync(() async {
      for (final id in [1, 2, 3, 4, 5, 6]) {
        await album.add(alice, photo(id, title: '电影 $id'));
      }
      await album.add(alice, image);
    });
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: WatchAlbumPage(accountScope: alice, store: album),
      ),
    );
    await settle(t);
    expect(find.text('7 张照片'), findsOneWidget);
    await t.ensureVisible(find.text('远行'));
    await settle(t);
    await t.tap(find.text('远行'));
    await settle(t);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await t.tap(find.byTooltip('照片操作'));
    await settle(t);
    await t.tap(find.text('编辑配文'));
    await settle(t);
    await t.enterText(find.byType(TextField), '星光');
    await t.ensureVisible(find.text('保存配文'));
    await t.tap(find.text('保存配文'));
    await settle(t);
    expect(
      (await t.runAsync(() => album.photo(alice, image.id)))?.caption,
      '星光',
    );
    await t.tap(find.byTooltip('保存到手机相册'));
    await settle(t);
    expect(exported, [image.path]);
    await t.tap(find.byTooltip('照片操作'));
    await settle(t);
    await t.tap(find.text('删除照片'));
    await settle(t);
    expect(find.text('删除这张照片？'), findsOneWidget);
    expect(deleted, isEmpty);
    await t.ensureVisible(find.text('删除'));
    await t.tap(find.text('删除'));
    await settle(t);
    expect(deleted, [image.path]);
    expect(await t.runAsync(() => album.count(alice)), 6);
    expect(t.takeException(), isNull);
  });

  testWidgets('Media3 截图需有效首帧，过期请求清理文件且不使播放器报错', (t) async {
    final messenger = binding.defaultBinaryMessenger;
    final events = MethodChannel(Media3Bridge.events.name);
    final calls = <MethodCall>[];
    final deleted = <String>[];
    Completer<Map<String, Object>>? pending;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, (
      call,
    ) async {
      deleted.add((call.arguments as Map)['path'] as String);
      return null;
    });
    messenger.setMockMethodCallHandler(Media3Bridge.methods, (call) async {
      calls.add(call);
      if (call.method == 'captureFrame') {
        if (pending != null) return pending.future;
        throw PlatformException(code: 'CAPTURE_NOT_READY');
      }
      return null;
    });
    final errors = <String>[];
    final bridge = Media3Bridge(
      ownerId: Media3Bridge.newOwner(),
      generation: 1,
      speed: 1,
      params: const PlaybackInitParams(
        videoUrl: 'https://watch.invalid/film',
        offset: 0,
        isLocalPlayback: false,
        bangumiId: 0,
        pluginName: '星辰',
        episode: 1,
        danmakuEpisodeNumber: 1,
        httpHeaders: {},
        episodeTitle: '',
        currentRoad: 0,
        adBlockerEnabled: false,
        referer: '',
        pageUrl: '',
        useMedia3: true,
      ),
      onEvent: (_) {},
      onFailure: errors.add,
    );
    addTearDown(() async {
      await bridge.dispose();
      messenger.setMockMethodCallHandler(events, null);
      messenger.setMockMethodCallHandler(Media3Bridge.methods, null);
      messenger.setMockMethodCallHandler(WatchAlbumPlatform.channel, null);
    });
    await bridge.attach(42, 'contain');
    expect(await bridge.captureFrame(), isNull);
    expect(calls.where((call) => call.method == 'captureFrame'), isEmpty);
    void emit(int sequence, String type, {required bool valid}) {
      messenger.handlePlatformMessage(
        events.name,
        const StandardMethodCodec().encodeSuccessEnvelope({
          ...bridge.identity,
          'viewId': 42,
          'seq': sequence,
          'surfaceEpoch': sequence == 3 ? 2 : 1,
          'type': type,
          'valid': valid,
          'ready': true,
          'hasVideo': true,
        }),
        null,
      );
    }

    emit(1, 'surfaceReset', valid: true);
    emit(2, 'firstFrame', valid: true);
    await t.pump();
    await expectLater(bridge.captureFrame(), throwsA(isA<PlatformException>()));
    expect(errors, isEmpty);
    pending = Completer();
    final capture = bridge.captureFrame();
    emit(3, 'surfaceReset', valid: false);
    await t.pump();
    pending.complete({
      'path': photo(1).path,
      'width': 1920,
      'height': 1080,
      'positionMs': 255000,
    });
    expect(await capture, isNull);
    expect(deleted, [photo(1).path]);
    expect(calls.last.arguments, bridge.identity);
  });
}
