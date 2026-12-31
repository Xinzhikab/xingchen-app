import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/douban.dart';
import 'package:xingchen/artwork.dart';
import 'package:xingchen/artwork_cache.dart';
import 'package:xingchen/library_entry.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/room.dart';

final room = Room.parse({'id': 'A'})!;
ArtworkData pixel() => (
  bytes: base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
  ),
  expires: DateTime.now().add(const Duration(hours: 1)),
);

class _FixedScope extends Fake implements AuthService {
  _FixedScope(this.scope);
  final String scope;
  @override
  String cacheScope(Room expected) => scope;
}

ArtworkRequest request(
  String slot, {
  String scope = 'account-A/room-A',
  String work = 'show',
}) => ArtworkRequest(room, scope, work, slot, service: _FixedScope(scope));
LibraryEntry entry(
  String id, {
  String? poster,
  String? backdrop,
  String? thumb,
}) => LibraryEntry(
  [
    {'id': id, 'work': 'show', 'thumbnail': ?thumb},
  ],
  {'poster': ?poster, 'backdrop': ?backdrop},
);
Widget view(ArtworkCache cache, LibraryEntry item, String slot) => MaterialApp(
  home: Artwork(
    room: room,
    entry: item,
    slot: slot,
    cache: cache,
    fallback: const Text('等待'),
  ),
);

class _Membership extends Fake implements AuthService {
  int generation = 1;
  String account = 'a';
  @override
  String? cacheScope(Room r) => r.data['generation'] == generation
      ? '$account/${r.id}/${r.data['ownerUsername']}'
      : null;
}

Widget _gallery(
  _Membership service,
  ArtworkCache cache, {
  String id = 'A',
  String owner = 'owner',
}) {
  final snapshot = Room.parse({
    'id': id,
    'ownerUsername': owner,
    'generation': service.generation,
  })!;
  return MaterialApp(
    home: Column(
      children: [
        for (final slot in ['poster', 'playback'])
          Artwork(
            room: snapshot,
            service: service,
            entry: entry('1'),
            slot: slot,
            cache: cache,
            fallback: const Text('等待'),
          ),
      ],
    ),
  );
}

void main() {
  test('后台预热命中磁盘，包括过期但可用海报，均不启动网络请求', () async {
    var network = 0;
    await HttpOverrides.runZoned(
      () async {
        for (final stale in [false, true]) {
          final data = pixel();
          final cache = ArtworkCache(
            readDisk: (_) async => (
              bytes: data.bytes,
              expires: stale ? DateTime.utc(2000) : data.expires,
            ),
          );
          final poster = ArtworkRequest(
            room,
            'A',
            'work',
            'https://image.tmdb.org/t/p/w342/p.jpg',
            warmupCurrent: () => true,
          );
          await cache.load(poster);
          expect(cache.peek(poster.key)?.bytes, same(data.bytes));
        }
      },
      createHttpClient: (_) {
        network++;
        throw StateError('unexpected network request');
      },
    );
    expect(network, 0);
  });

  testWidgets('异步海报首帧淡入 150ms，内存命中或关闭动画直接显示', (t) async {
    final cache = ArtworkCache(read: (_) async => pixel());
    final item = entry('1', poster: '/fade.jpg');
    await t.pumpWidget(view(cache, item, 'poster'));
    await t.pump();
    final finder = find.byType(Image);
    final builder = t.widget<Image>(finder).frameBuilder!;
    const picture = SizedBox(width: 40, height: 60);
    expect(builder(t.element(finder), picture, 0, true), same(picture));
    expect(builder(t.element(finder), picture, null, false), isA<Text>());
    final firstFrame = builder(t.element(finder), picture, 0, false);
    await t.pumpWidget(MaterialApp(home: firstFrame));
    await t.pump(const Duration(milliseconds: 75));
    expect(t.widget<Opacity>(find.byType(Opacity)).opacity, closeTo(.5, .01));
    await t.pump(const Duration(milliseconds: 75));
    expect(find.text('等待'), findsNothing);
    expect(find.byType(Opacity), findsNothing);
    await t.pumpWidget(view(cache, item, 'poster'));
    expect(t.widget<Image>(finder).frameBuilder, isNull);
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Artwork(
            room: room,
            entry: entry('2', poster: '/quiet.jpg'),
            slot: 'poster',
            cache: cache,
            fallback: const Text('等待'),
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.widget<Image>(finder).frameBuilder, isNull);
  });

  testWidgets('海报映射只合并变化，重复命中不延期也不重写', (t) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const key = 'artwork_url_aliases';
    final cache = ArtworkCache();
    String? resolve(String work, String? url) =>
        cache.resolve('A', work, 'poster', url);
    resolve('0', 'old');
    await t.pump(const Duration(seconds: 1));
    for (var i = 0; i < 30; i++) {
      resolve('$i', 'cover$i');
    }
    expect(resolve('0', null), 'cover0');
    await t.pump(const Duration(milliseconds: 1499));
    expect(prefs.containsKey(key), isFalse);
    expect(resolve('0', 'cover0'), 'cover0');
    await t.pump(const Duration(milliseconds: 1));
    final urls = jsonDecode(prefs.getString(key)!) as Map;
    expect(urls.length, 30);
    expect(urls.values.first, 'cover0');
    await prefs.remove(key);
    for (var i = 0; i < 30; i++) {
      resolve('$i', 'cover$i');
    }
    await t.pump(const Duration(seconds: 2));
    expect(prefs.containsKey(key), isFalse);
    resolve('0', 'corrected');
    await cache.flushUrls();
    expect(prefs.getString(key), contains('corrected'));
  });

  test('默认缓存可保留 167 部作品的海报', () async {
    final cache = ArtworkCache(read: (_) async => pixel());
    expect(cache.maxEntries, 256);
    expect(cache.maxBytes, 48 * 1024 * 1024);
    for (var i = 0; i < 167; i++) {
      await cache.load(request('poster', work: '$i'));
    }
    expect(cache.peek(request('poster', work: '0').key), isNotNull);
  });

  testWidgets('海报命中内存时跳过占位图并低成本无缝显示', (t) async {
    final cache = ArtworkCache(read: (_) async => pixel());
    final item = entry('1', poster: '/cached.jpg');
    await cache.load(request(item.poster(false)!));
    var builds = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Artwork(
          room: room,
          entry: item,
          slot: 'poster',
          cache: cache,
          fallback: Builder(
            builder: (_) {
              builds++;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    expect(builds, 0);
    final image = t.widget<Image>(find.byType(Image));
    expect(image.gaplessPlayback, isTrue);
    expect(image.filterQuality, FilterQuality.low);
  });

  testWidgets('旧海报解码错误的帧后回调不会写入新会话或触发重读', (t) async {
    var reads = 0;
    var removes = 0;
    final cache = ArtworkCache(
      read: (_) async {
        reads++;
        return pixel();
      },
      remove: (_) async => removes++,
    );
    await t.pumpWidget(
      view(cache, entry('1', poster: '/poster.jpg'), 'poster'),
    );
    await t.pump();
    final finder = find.byType(Image);
    final image = t.widget<Image>(finder);
    image.errorBuilder!(t.element(finder), StateError('fixture'), null);
    RemoteDiagnostics.clearSessionLogs();
    await t.pump();
    expect(ArtworkLog.instance.entries, isEmpty);
    expect(removes, 0);
    expect(reads, 1);
  });

  testWidgets('换会话清空日志后，旧海报请求的迟到失败不会写回', (t) async {
    final log = ArtworkLog.instance;
    log.clear();
    final pending = Completer<ArtworkData?>();
    final cache = ArtworkCache(read: (_) => pending.future);
    final loading = cache.load(request('poster'));
    final failure = expectLater(loading, throwsFormatException);
    log.clear();
    pending.completeError(const FormatException('fixture'));
    await failure;
    expect(log.entries, isEmpty);
  });

  testWidgets('豆瓣拒绝和旧磁盘缺图不重复，日志仅记录域名和状态', (t) async {
    final calls = <String>[];
    ArtworkLog.instance.clear();
    final cache = ArtworkCache(
      read: (r) async {
        calls.add(r.source);
        if (r.public) throw const MetadataFailure('private', statusCode: 403);
        return null;
      },
    );
    const url = 'https://img3.doubanio.com/view/photo/l/public/private.jpg';
    final item = LibraryEntry(
      [
        {'work': 'w'},
      ],
      {
        'poster': url,
        'artwork': ['cast0'],
      },
    );
    await t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            for (final slot in ['poster', 'poster', 'cast0'])
              Artwork(
                room: room,
                service: _FixedScope('s'),
                entry: item,
                slot: slot,
                cache: cache,
                fallback: const Text('等待'),
              ),
          ],
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    expect(calls, unorderedEquals([url, 'poster', 'backdrop', 'cast0']));
    final logs = ArtworkLog.instance.entries.map((e) => e.message).toList();
    expect(logs, [
      '海报开始请求 · img3.doubanio.com',
      '海报请求失败（HTTP 403） · img3.doubanio.com',
    ]);
  });
  testWidgets('同房间连续重连，已显示的海报和继续观看不退回占位图', (t) async {
    final service = _Membership();
    var reads = 0;
    final cache = ArtworkCache(
      read: (_) async {
        reads++;
        return pixel();
      },
      maxBytes: 1,
    );
    await t.pumpWidget(_gallery(service, cache));
    await t.pump();
    expect(find.byType(Image), findsNWidgets(2));
    final before = t
        .widgetList<Image>(find.byType(Image))
        .map((v) => v.image)
        .toList();
    for (var i = 0; i < 3; i++) {
      service.generation++;
      await t.pumpWidget(_gallery(service, cache));
      expect(find.text('等待'), findsNothing);
      expect(
        t.widgetList<Image>(find.byType(Image)).map((v) => v.image),
        before,
      );
    }
    expect(reads, 2);
  });
  testWidgets('切换房间、房主或账号不沿用之前的图片', (t) async {
    final service = _Membership();
    var reads = 0;
    final cache = ArtworkCache(
      read: (_) async {
        reads++;
        return pixel();
      },
    );
    Future<void> show(String id, String owner) async {
      await t.pumpWidget(_gallery(service, cache, id: id, owner: owner));
      expect(find.text('等待'), findsNWidgets(2));
      await t.pump();
      expect(find.byType(Image), findsNWidgets(2));
    }

    await show('A', 'one');
    await show('B', 'one');
    await show('B', 'two');
    service.account = 'b';
    await show('B', 'two');
    expect(reads, 8);
  });
  testWidgets('旧连接仍在取图时，新连接可以直接完成补图', (t) async {
    final service = _Membership();
    final wait = Completer<ArtworkData?>();
    final cache = ArtworkCache(
      read: (r) async => r.room.data['generation'] == 1 ? wait.future : pixel(),
    );
    await t.pumpWidget(_gallery(service, cache));
    expect(find.text('等待'), findsNWidgets(2));
    service.generation++;
    await t.pumpWidget(_gallery(service, cache));
    await t.pump();
    expect(find.byType(Image), findsNWidgets(2));
    wait.complete(null);
    await t.pump();
    expect(find.text('等待'), findsNothing);
  });
  test('新连接不等待旧请求，旧响应不覆盖新图或污染失败冷却', () async {
    final service = _Membership();
    ArtworkRequest current() {
      final r = Room.parse({'id': 'A', 'generation': service.generation})!;
      return ArtworkRequest(
        r,
        service.cacheScope(r),
        'show',
        'poster',
        service: service,
      );
    }

    final wait = Completer<ArtworkData?>();
    final fresh = pixel();
    final cache = ArtworkCache(
      read: (r) async => r.room.data['generation'] == 1 ? wait.future : fresh,
    );
    final old = current();
    final first = cache.load(old);
    service.generation++;
    final next = current();
    expect(old.key, next.key);
    expect((await cache.load(next))!.bytes, same(fresh.bytes));
    wait.complete(pixel());
    expect(await first, isNull);
    expect(await cache.load(old), isNull);
    expect(cache.peek(next.key)!.bytes, same(fresh.bytes));
    expect(cache.recentlyFailed(next.key), isFalse);
  });
  test('同一作品跨集复用，演员、房间、账号与作品分开', () async {
    var reads = 0;
    final cache = ArtworkCache(
      read: (_) async {
        reads++;
        return pixel();
      },
    );
    for (final n in ['1', '2']) {
      final item = entry(n);
      final source = playbackSources(item, item.files.first).first;
      await cache.load(request(source));
    }
    expect(reads, 1);
    for (final r in [
      request('poster'),
      request('cast0'),
      request('cast1'),
      request('backdrop', scope: 'account-B/room-A'),
      request('backdrop', scope: 'account-A/room-B'),
      request('backdrop', work: 'other'),
    ]) {
      expect(cache.peek(r.key), isNull);
      await cache.load(r);
    }
    expect(reads, 7);
    expect(ArtworkRequest(room, null, 'show', 'poster').allowed, isFalse);
  });
  test('首页缺元数据时使用同房间片库直链，缩略图按文件保留', () {
    final cache = ArtworkCache();
    addTearDown(cache.flushUrls);
    final series = entry(
      '1',
      backdrop: '/wide.jpg',
      poster: '/vertical.jpg',
      thumb: '/one.jpg',
    );
    final home = entry('2', thumb: '/two.jpg');
    List<String> sources(LibraryEntry e, String scope) =>
        playbackSources(e, e.files.first, cache: cache, scope: scope);
    final all = sources(series, 'A');
    expect(all.first, endsWith('/w780/wide.jpg'));
    final later = sources(home, 'A');
    expect(later.first, all.first);
    expect(later.join(), contains('/two.jpg'));
    expect(later.join(), isNot(contains('/one.jpg')));
    expect(sources(home, 'B').first, 'backdrop');
    expect(
      artworkSources(series, series.files.first, 'poster').first,
      endsWith('/w342/vertical.jpg'),
    );
  });
  test('并发只读一次，失败不占用队列，过期与容量淘汰', () async {
    final wait = Completer<ArtworkData?>();
    var reads = 0;
    final cache = ArtworkCache(
      maxEntries: 2,
      read: (r) async {
        reads++;
        if (reads == 1) return wait.future;
        if (r.source == 'bad') throw StateError('offline');
        if (r.source == 'old') {
          return (bytes: pixel().bytes, expires: DateTime(2000));
        }
        return pixel();
      },
    );
    final a = request('poster');
    final first = cache.load(a);
    final second = cache.load(a);
    expect(reads, 1);
    wait.complete(pixel());
    expect((await first)!.bytes, same((await second)!.bytes));
    await cache.load(request('cast0'));
    cache.peek(a.key);
    await cache.load(request('cast1'));
    expect(cache.peek(request('cast0').key), isNull);
    expect(cache.peek(a.key), isNotNull);
    await cache.load(request('old'));
    expect(cache.peek(request('old').key), isNull);
    for (var i = 0; i < 2; i++) {
      await expectLater(cache.load(request('bad')), throwsStateError);
    }
    expect(reads, 6);
  });
  test('损坏缓存删除完才重读，旧失败不会清除新内容', () async {
    final deleted = Completer<void>();
    int reads = 0, removes = 0;
    final cache = ArtworkCache(
      read: (_) async {
        reads++;
        return pixel();
      },
      remove: (_) async {
        removes++;
        await deleted.future;
      },
    );
    final r = request('poster');
    final data = (await cache.load(r))!;
    final clearing = cache.discard(r.key, data);
    final load = cache.load(r);
    expect(reads, 1);
    deleted.complete();
    await clearing;
    final next = await load;
    expect(reads, 2);
    await cache.discard(r.key, data);
    expect(removes, 1);
    expect(cache.peek(r.key)!.bytes, same(next!.bytes));
  });
  testWidgets('片库转详情首帧直接显示，修正图片后丢弃旧响应', (t) async {
    final delayed = Completer<ArtworkData?>();
    var reads = 0;
    final cache = ArtworkCache(
      read: (r) async {
        reads++;
        if (r.source.endsWith('old.jpg')) return delayed.future;
        return pixel();
      },
    );
    final item = entry('1', poster: '/new.jpg');
    await t.pumpWidget(view(cache, entry('1', poster: '/old.jpg'), 'poster'));
    await t.pumpWidget(view(cache, item, 'poster'));
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    delayed.complete(pixel());
    await t.pump();
    final first = t.widget<Image>(find.byType(Image)).image;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(view(cache, item, 'poster'));
    expect(find.text('等待'), findsNothing);
    expect(t.widget<Image>(find.byType(Image)).image, first);
    expect(reads, 2);
  });
  testWidgets('主图无结果才取缩略图，返回播放卡不再重复请求', (t) async {
    final delayed = Completer<ArtworkData?>();
    final requests = <String>[];
    final cache = ArtworkCache(
      read: (r) async {
        requests.add(r.source);
        if (r.source.endsWith('wide.jpg')) return delayed.future;
        return pixel();
      },
    );
    final item = entry(
      '1',
      backdrop: '/wide.jpg',
      thumb: '/frame.jpg',
      poster: '/poster.jpg',
    );
    await t.pumpWidget(view(cache, item, 'playback'));
    expect(requests, hasLength(1));
    delayed.complete(null);
    await t.pump();
    expect(requests, hasLength(2));
    expect(requests.last, endsWith('frame.jpg'));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(view(cache, item, 'playback'));
    expect(find.byType(Image), findsOneWidget);
    expect(requests, hasLength(2));
  });
  testWidgets('同一文件晚到的海报不替换缩略图，换集后独立选图', (t) async {
    final calls = <String>[];
    final cache = ArtworkCache(
      read: (r) async {
        calls.add(r.source);
        return pixel();
      },
    );
    final later = entry('1', backdrop: '/late.jpg', thumb: '/one.jpg');
    await t.pumpWidget(view(cache, entry('1', thumb: '/one.jpg'), 'playback'));
    await t.pump();
    await t.pumpWidget(view(cache, later, 'playback'));
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(view(cache, later, 'playback'));
    expect(calls, hasLength(1));
    expect(calls.first, endsWith('/one.jpg'));
    await t.pumpWidget(view(cache, entry('2', thumb: '/two.jpg'), 'playback'));
    await t.pump();
    expect(calls.last, endsWith('/two.jpg'));
  });
  test('内存预算限制且过大图片不常驻', () async {
    final cache = ArtworkCache(
      maxBytes: pixel().bytes.length,
      read: (_) async => pixel(),
    );
    await cache.load(request('poster'));
    await cache.load(request('backdrop'));
    expect(cache.peek(request('poster').key), isNull);
    expect(cache.peek(request('backdrop').key), isNotNull);
    final small = ArtworkCache(maxBytes: 1, read: (_) async => pixel());
    expect(await small.load(request('poster')), isNotNull);
    expect(small.peek(request('poster').key), isNull);
  });
  test('回前台清除失败冷却并通知图片重试', () {
    final cache = ArtworkCache();
    var count = 0;
    cache.retryEpoch.addListener(() => count++);
    cache.retryNow();
    expect(count, 1);
  });
  testWidgets('回到前台后当前片库原位恢复缺失图片', (t) async {
    var calls = 0;
    final cache = ArtworkCache(
      read: (_) async => ++calls == 1 ? null : pixel(),
    );
    await t.pumpWidget(
      view(cache, entry('1', poster: '/resume.jpg'), 'poster'),
    );
    await t.pump();
    expect(calls, 1);
    expect(find.text('等待'), findsOneWidget);
    ArtworkCache.shared.retryNow();
    await t.pump();
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(calls, 2);
  });

  testWidgets('海报和继续看同时失败后自动恢复并合并重试', (t) async {
    var calls = 0;
    final cache = ArtworkCache(
      read: (_) async {
        if (++calls == 1) throw StateError('offline');
        return pixel();
      },
    );
    final item = entry('1', poster: '/show.jpg');
    await t.pumpWidget(
      MaterialApp(
        home: Column(
          children: [
            for (final slot in ['poster', 'playback'])
              Artwork(
                room: room,
                entry: item,
                slot: slot,
                cache: cache,
                fallback: const Text('等待'),
              ),
          ],
        ),
      ),
    );
    await t.pump();
    expect(calls, 1);
    expect(find.text('等待'), findsNWidgets(2));
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(calls, 2);
    expect(find.byType(Image), findsNWidgets(2));
  });
  testWidgets('网络恢复时不等失败缓存过期，已出图的卡片不重载', (t) async {
    final recovery = AuthService.instance.recovering;
    addTearDown(() => recovery.value = false);
    recovery.value = true;
    var calls = 0;
    final cache = ArtworkCache(
      read: (_) async {
        calls++;
        return recovery.value ? null : pixel();
      },
    );
    await t.pumpWidget(view(cache, entry('1', poster: '/a.jpg'), 'poster'));
    await t.pump();
    expect(calls, 1);
    recovery.value = false;
    await t.pump();
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(calls, 2);
    recovery.value = true;
    recovery.value = false;
    await t.pump(const Duration(seconds: 3));
    expect(calls, 2);
  });
  testWidgets('确实缺图只补试一次，切走后取消等待', (t) async {
    var calls = 0;
    final cache = ArtworkCache(
      read: (_) async {
        calls++;
        return null;
      },
    );
    await t.pumpWidget(view(cache, entry('1', poster: '/a.jpg'), 'poster'));
    await t.pump();
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(minutes: 1));
    expect(calls, 2);
    await t.pumpWidget(view(cache, entry('2', poster: '/b.jpg'), 'poster'));
    await t.pump();
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    expect(calls, 3);
  });

  testWidgets('海报重试等待期间切换会话，组件仍挂载也不重试或写日志', (t) async {
    for (final switchedBeforeFailure in [true, false]) {
      final result = Completer<ArtworkData?>();
      var calls = 0;
      final cache = ArtworkCache(
        read: (_) {
          calls++;
          return result.future;
        },
      );
      await t.pumpWidget(view(cache, entry('1', poster: '/a.jpg'), 'poster'));
      await t.pump();
      expect(calls, 1);
      if (switchedBeforeFailure) RemoteDiagnostics.clearSessionLogs();
      result.completeError(StateError('offline'));
      await t.pump();
      if (!switchedBeforeFailure) RemoteDiagnostics.clearSessionLogs();

      await t.pump(const Duration(seconds: 3));
      expect(find.text('等待'), findsOneWidget);
      expect(calls, 1);
      expect(ArtworkLog.instance.entries, isEmpty);
      await t.pumpWidget(const SizedBox());
    }
  });

  testWidgets('只有横图时竖卡复用横图，主海报成功时不多请求', (t) async {
    final calls = <String>[];
    final cache = ArtworkCache(
      read: (r) async {
        calls.add(r.source);
        return pixel();
      },
    );
    await t.pumpWidget(
      view(cache, entry('1', backdrop: '/wide.jpg'), 'poster'),
    );
    await t.pump();
    expect(find.byType(Image), findsOneWidget);
    expect(calls.single, endsWith('wide.jpg'));
    await t.pumpWidget(
      view(
        cache,
        entry('2', poster: '/p.jpg', backdrop: '/other.jpg'),
        'poster',
      ),
    );
    await t.pump();
    expect(calls, hasLength(2));
    expect(calls.last, endsWith('p.jpg'));
  });
}
