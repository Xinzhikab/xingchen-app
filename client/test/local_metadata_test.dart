import 'dart:async';
import 'dart:io';
import 'dart:ffi';

import 'package:sqlite3/open.dart' as sqlite;

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:xingchen/cupo_matching.dart';
import 'package:xingchen/douban.dart';
import 'package:xingchen/local_metadata.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/artwork.dart';
import 'package:xingchen/artwork_log.dart';

const poster = 'https://img1.doubanio.com/view/photo/l/public/p1.jpg';
const wide = 'https://img9.doubanio.com/view/photo/l/public/p2.jpg';
LibraryEntry entry([String work = 'w']) => LibraryEntry(
  [
    {'work': work, 'workTitle': '远方', 'title': '私人文件.mp4'},
  ],
  {'year': 2021},
);
Object reply(Uri u) {
  if (u.path.endsWith('weixin')) {
    return {
      'items': [
        for (final year in [2020, 2021])
          {
            'target_type': 'movie',
            'target': {
              'id': '$year',
              'year': year,
              'title': '远方',
              'pic': {'normal': poster},
            },
          },
      ],
    };
  }
  if (u.path.endsWith('photos')) {
    return {
      'photos': [
        for (final row in [(500, 700, poster), (1280, 720, wide)])
          {
            'image': {
              'large': {'width': row.$1, 'height': row.$2, 'url': row.$3},
            },
          },
      ],
    };
  }
  return {
    'id': '2021',
    'title': '远方',
    'intro': '一段旅程',
    'actors': [
      {
        'name': '演员甲',
        'pic': {'large': 'invalid', 'normal': poster},
      },
    ],
    'genres': ['动画'],
    'rating': {'value': 8.3},
    'durations': ['120分钟'],
  };
}

void main() {
  if (Platform.isLinux) {
    sqlite.open.overrideFor(
      sqlite.OperatingSystem.linux,
      () => DynamicLibrary.open('libsqlite3.so.0'),
    );
  }
  sqfliteFfiInit();
  late Directory dir;
  late DateTime now;
  late List<Uri> requests;
  LocalMetadata open([MetadataJson? get]) => LocalMetadata(
    factory: databaseFactoryFfiNoIsolate,
    path: '${dir.path}/db',
    clock: () => now,
    provider: Douban(
      get:
          get ??
          (u) async {
            requests.add(u);
            return reply(u);
          },
    ),
  );
  bool current() => true;
  setUp(() async {
    now = DateTime.utc(2026);
    requests = [];
    dir = await Directory.systemTemp.createTemp('xc-metadata-');
    LocalMetadata.automatic = true;
  });
  tearDown(() async {
    LocalMetadata.automatic = true;
    await dir.delete(recursive: true);
  });
  test('缓存命中按会话、房间范围和作品去重，手动刷新仍可执行', () async {
    final store = open();
    addTearDown(() async => (await store.db).close());
    final log = ArtworkLog.instance..clear();
    addTearDown(log.clear);
    int hits() => log.entries.where((e) => e.message == '本地影视资料命中').length;
    for (final (scope, work) in [('a', 'w'), ('a', 'other'), ('b', 'w')]) {
      expect(
        await store.resolve(scope, entry(work), current: current),
        isNotNull,
      );
      final count = requests.length;
      for (var frame = 0; frame < 60; frame++) {
        expect(
          await store.resolve(scope, entry(work), current: current),
          isNotNull,
        );
      }
      expect(requests, hasLength(count));
    }
    expect(hits(), 3);
    final count = requests.length;
    await store.resolve('a', entry(), force: true, current: current);
    expect(requests.length, greaterThan(count));
    expect(hits(), 3);
    log.clear();
    await store.resolve('a', entry(), current: current);
    expect(hits(), 1);
  });

  test('迁移保留合法演员图，丢弃未授权地址', () async {
    final store = open();
    await store.seed('a', {
      'w': {'cast0': poster, 'cast1': 'https://invalid.example/photo.jpg'},
    });
    expect((await store.seeds('a'))['w'], {'cast0': poster});
    await (await store.db).close();
  });
  test('标题清洗、年份消歧、剧照筛选、演员图与并发去重', () async {
    expect(TitleCleaner.parse('远方 (2021) [4K]').cleanTitle, '远方');
    final store = open();
    final results = await Future.wait(
      List.generate(5, (_) => store.resolve('a', entry(), current: current)),
    );
    final data = results.first!;
    expect(requests.length, 3);
    expect(requests.first.queryParameters['q'], '远方');
    expect(requests.join(), isNot(contains('mp4')));
    expect(data['doubanId'], '2021');
    expect(data['rating'], 8.3);
    expect(data['runtime'], 120);
    expect(data['poster'], poster);
    expect(data['backdrop'], wide);
    expect(
      artworkSources(LibraryEntry(entry().files, data), {}, 'cast0').first,
      poster,
    );
    await (await store.db).close();
  });
  test('SQLite 冷启动、隔离账号与房间、过期遇到 418 保留旧数据并退避', () async {
    var store = open();
    await store.resolve('a/A', entry(), current: current);
    await (await store.db).close();
    var hits = 0;
    store = open((_) async {
      hits++;
      throw const MetadataFailure('HTTP 418');
    });
    expect(
      (await store.resolve('a/A', entry(), current: current))?['poster'],
      poster,
    );
    for (final other in ['a/B', 'b/A']) {
      expect(await store.cached(other, entry()), isNull);
    }
    expect((await store.snapshot('a/A', [entry()]))['w']?['poster'], poster);
    expect(hits, 0);
    now = now.add(const Duration(days: 31));
    for (var i = 0; i < 2; i++) {
      expect(
        (await store.resolve('a/A', entry(), current: current))?['overview'],
        '一段旅程',
      );
    }
    expect(hits, 1);
    now = now.add(const Duration(minutes: 11));
    await store.resolve('a/A', entry(), current: current);
    expect(hits, 2);
    await store.clear('a/A');
    expect(await store.cached('a/A', entry()), isNull);
    await (await store.db).close();
  });
  test('无匹配缓存三天，关闭自动补充不外发片名，手动刷新可用', () async {
    final store = open((uri) async {
      requests.add(uri);
      return uri.host == 'm.douban.com' ? {'items': []} : [];
    });
    LocalMetadata.automatic = false;
    await store.resolve('A', entry(), current: current);
    expect(requests, isEmpty);
    LocalMetadata.automatic = true;
    await store.resolve('A', entry(), current: current);
    await store.resolve('A', entry(), current: current);
    expect(requests.length, 2);
    now = now.add(const Duration(days: 4));
    await store.resolve('A', entry(), current: current);
    expect(requests.length, 4);
    await expectLater(
      store.resolve('A', entry(), force: true, current: current),
      throwsA(isA<MetadataFailure>()),
    );
    expect(requests.length, 6);
    await (await store.db).close();
  });
  test('旧房间请求完成时不能回填，迁移过滤播放字段', () async {
    final gate = Completer<void>(), started = Completer<void>();
    bool active = true;
    final store = open((u) async {
      requests.add(u);
      if (!started.isCompleted) started.complete();
      await gate.future;
      return reply(u);
    });
    final f = store.resolve('a', entry(), current: () => active);
    await started.future;
    active = false;
    gate.complete();
    expect(await f, isNull);
    expect(requests, hasLength(1));
    expect(await store.cached('a', entry()), isNull);
    await store.seed('a', {
      'w': {
        'title': '远方',
        'url': 'private',
        'path': 'private',
        'poster': poster,
      },
    });
    expect(await store.migrated('a'), isTrue);
    expect(await store.migrated('b'), isFalse);
    expect((await store.seeds('a'))['w'], {'title': '远方', 'poster': poster});
    await (await store.db).close();
  });
  test('非公开文件不外发，拒绝非白名单海报和带参数地址', () {
    expect(
      LocalMetadata.titleOf(
        LibraryEntry([
          {'work': 'w', 'title': '影片.mp4'},
        ], {}),
      ),
      isNull,
    );
    for (final x in [
      'http://img1.doubanio.com/view/photo.jpg',
      'https://img2.doubanio.com.invalid/view/photo.jpg',
      '$poster?session=x',
      'https://img1.doubanio.com:8443/view/photo.jpg',
    ]) {
      expect(LibraryEntry.artworkUrl(x, false), isNull);
    }
  });
}
