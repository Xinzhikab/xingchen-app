import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/room_stream_cache.dart';

void main() {
  final origin = Uri.https('signal.invalid');
  const link = {'mode': 'provider-direct', 'url': 'https://media.invalid/a'};
  const other = {'mode': 'provider-direct', 'url': 'https://media.invalid/b'};
  late DateTime now;
  late RoomStreamCache cache;
  setUp(() {
    now = DateTime.utc(2026, 12, 31);
    cache = RoomStreamCache(() => now);
  });

  test('A→B→A 不等待旧 A，旧请求失效不污染重新选中的 A', () async {
    final old = Completer<Map<String, dynamic>>();
    final first = cache.resolve(
      'a',
      origin: origin,
      fileId: 'a',
      selectionVersion: 1,
      load: () => old.future,
    );
    final failed = expectLater(first, throwsStateError);
    await cache.resolve(
      'b',
      origin: origin,
      fileId: 'b',
      selectionVersion: 2,
      load: () async => other,
    );
    var started = false;
    final latest = cache.resolve(
      'a',
      origin: origin,
      fileId: 'a',
      selectionVersion: 3,
      load: () async {
        started = true;
        return link;
      },
    );
    await Future<void>.delayed(Duration.zero);
    expect(started, isTrue);
    expect(old.isCompleted, isFalse);
    old.completeError(StateError('STALE_REQUEST'));
    await failed;
    expect((await latest)['url'], link['url']);
    expect(
      (await cache.resolve(
        'a',
        origin: origin,
        fileId: 'a',
        selectionVersion: 3,
        load: () async => other,
      ))['url'],
      link['url'],
    );
  });

  test('共享请求报错仅有效选片重试一次，重试自身的异常仍上抛', () async {
    final pending = Completer<Map<String, dynamic>>();
    var calls = 0;
    Future<Map<String, dynamic>> play({bool current = true}) => cache.resolve(
      'a',
      origin: origin,
      fileId: 'a',
      selectionVersion: 5,
      checkCurrent: () {
        if (!current) throw StateError('selection changed');
      },
      load: () async {
        if (++calls == 1) return pending.future;
        throw const FormatException('foreground');
      },
    );
    final checks = [
      expectLater(play(), throwsStateError),
      expectLater(play(current: false), throwsStateError),
      expectLater(play(), throwsFormatException),
      expectLater(play(), throwsFormatException),
    ];
    pending.completeError(StateError('STALE_REQUEST'));
    await Future.wait(checks);
    expect(calls, 2);
  });

  testWidgets('预热卡住 6 秒后立即转前台，迟到预热不覆盖结果', (tester) async {
    final pending = Completer<Map<String, dynamic>>();
    final warming = cache.prewarm(
      'a',
      origin: origin,
      fileId: 'a',
      load: () => pending.future,
    );
    var calls = 0;
    final opening = cache.resolve(
      'a',
      origin: origin,
      fileId: 'a',
      selectionVersion: 2,
      load: () async {
        calls++;
        await Future<void>.delayed(const Duration(seconds: 21));
        return other;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(calls, 0);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 1);
    await warming;
    await tester.pump(const Duration(seconds: 21));
    expect((await opening)['url'], other['url']);
    pending.complete(link);
    await tester.pump();
    expect(
      (await cache.resolve(
        'a',
        origin: origin,
        fileId: 'a',
        selectionVersion: 2,
        load: () async => link,
      ))['url'],
      other['url'],
    );
  });

  test('预热与前台同时解析同一文件只发一条请求，完成后可再复用', () async {
    final stream = Completer<Map<String, dynamic>>();
    var calls = 0;
    final warming = cache.prewarm(
      ('room', 1, 'a'),
      origin: origin,
      fileId: 'a',
      load: () {
        calls++;
        return stream.future;
      },
    );
    Future<Map<String, dynamic>> play() => cache.resolve(
      ('room', 1, 'a'),
      origin: origin,
      selectionVersion: 1,
      fileId: 'a',
      load: () async {
        calls++;
        return other;
      },
    );
    final opening = play();
    stream.complete(link);
    await warming;
    expect((await opening)['url'], link['url']);
    expect((await play())['url'], link['url']);
    expect(calls, 1);
  });

  test('预热失败或返回非精确直链时保留正常解析及版本回退', () async {
    for (final response in <Map<String, dynamic>?>[
      null,
      {'mode': 'same-origin', 'url': '/media'},
      {...link, 'url': 'https://user:pass@media.invalid/a'},
      {...link, 'resourceId': 'wrong'},
      {...link, 'url': 'https://signal.invalid/a'},
      {...link, 'url': '//media.invalid/a'},
      {...link, 'refreshAt': 0},
    ]) {
      cache.clear();
      final pending = Completer<Map<String, dynamic>>();
      final warm = cache.prewarm(
        'a',
        origin: origin,
        fileId: 'a',
        load: () => pending.future,
      );
      var calls = 0;
      Future<Map<String, dynamic>> play() => cache.resolve(
        'a',
        origin: origin,
        selectionVersion: 1,
        fileId: 'a',
        load: () async {
          calls++;
          return {...other, 'resourceId': 'fallback', 'delayMs': -100};
        },
      );
      final foreground = [play(), play()];
      if (response == null) {
        pending.completeError(StateError('fixture'));
      } else {
        pending.complete(response);
      }
      await warm;
      final results = await Future.wait(foreground);
      expect(results.first['resourceId'], 'fallback');
      expect(results.last['delayMs'], -100);
      expect(calls, 1);
      await play();
      expect(calls, 2);
    }
  });

  test('切换会话和失效后重新解析，旧请求完成也不会写回', () async {
    final pending = Completer<Map<String, dynamic>>();
    final warm = cache.prewarm(
      ('one', 1, 'a'),
      origin: origin,
      fileId: 'a',
      load: () => pending.future,
    );
    await Future<void>.value();
    cache.clear();
    Future<Map<String, dynamic>> play(Object key, Map<String, dynamic> data) =>
        cache.resolve(
          key,
          origin: origin,
          selectionVersion: 1,
          fileId: 'a',
          load: () async => data,
        );
    expect((await play(('two', 2, 'a'), other))['url'], other['url']);
    pending.complete(link);
    await warm;
    expect((await play(('one', 1, 'a'), other))['url'], other['url']);
    cache.invalidate(('two', 2, 'a'));
    expect((await play(('two', 2, 'a'), link))['url'], link['url']);
  });

  test('缓存上限 16，过期与服务端刷新时间取较早者', () async {
    var calls = 0;
    Future<void> request(int key, {int? refreshAt}) async {
      await cache.resolve(
        key,
        origin: origin,
        selectionVersion: 1,
        fileId: '$key',
        load: () async {
          calls++;
          return {...link, 'refreshAt': ?refreshAt};
        },
      );
    }

    for (var i = 0; i < 16; i++) {
      await request(i);
    }
    await request(0);
    await request(16);
    await request(0);
    expect(calls, 17);
    await request(1, refreshAt: now.millisecondsSinceEpoch + 1000);
    expect(calls, 18);
    now = now.add(const Duration(seconds: 1));
    await request(1);
    expect(calls, 19);
    now = now.add(const Duration(seconds: 90));
    await request(0);
    expect(calls, 20);
  });

  test('播放侧识别 403、408、410、429 与网络错误', () {
    for (final error in [
      'HTTP 403',
      'HTTP 408 Request Timeout',
      'HTTP 408',
      'HTTP 410',
      'HTTP 429 Too Many Requests',
      'HTTP 502 Bad Gateway',
      '播放异常 · Media3 2001',
      'Failed to open media',
      const SocketException('fixture'),
      TimeoutException('fixture'),
    ]) {
      expect(roomStreamNeedsRefresh(error), isTrue);
    }
    expect(roomStreamNeedsRefresh('Media3 4005'), isFalse);
    expect(roomStreamNeedsRefresh('取消播放'), isFalse);
  });

  test('provider-direct 仅缓存合法 User-Agent，丢弃凭据和其他头', () async {
    final result = await cache.resolve(
      'ua',
      origin: origin,
      fileId: 'ua',
      selectionVersion: 1,
      load: () async => {
        'mode': 'provider-direct',
        'url': 'https://cdn.115cdn.net/file',
        'headers': {
          'user-agent': '  115Client/1.0  ',
          'Cookie': 'UID=secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://signal.invalid/',
          'Origin': 'https://signal.invalid',
        },
      },
    );
    expect(result['headers'], {'User-Agent': '115Client/1.0'});

    final rejected = await cache.resolve(
      'bad-ua',
      origin: origin,
      fileId: 'bad-ua',
      selectionVersion: 1,
      load: () async => {
        'mode': 'provider-direct',
        'url': 'https://cdn.115cdn.net/file',
        'headers': {'User-Agent': 'ok\nleak', 'Cookie': 'secret'},
      },
    );
    expect(rejected.containsKey('headers'), isFalse);

    final blankUa = await cache.resolve(
      'blank-ua',
      origin: origin,
      fileId: 'blank-ua',
      selectionVersion: 1,
      load: () async => {
        'mode': 'provider-direct',
        'url': 'https://cdn.115cdn.net/file',
        'headers': {'User-Agent': '   \t  ', 'Cookie': 'secret'},
      },
    );
    expect(blankUa.containsKey('headers'), isFalse);

    expect(providerDirectHeaders({'User-Agent': '   '}), isNull);
    expect(providerDirectHeaders({'User-Agent': '\r\n115Client/1.0'}), isNull);
    expect(
      providerDirectHeaders({'user-agent': ' 115Client/1.0 ', 'Cookie': 'x'}),
      {'User-Agent': '115Client/1.0'},
    );
  });

  test('provider-direct 未缓存路径与竞态分支仍保留合法 User-Agent 并剥离其他头', () async {
    // 1. Uncached path: resourceId mismatch (version fallback)
    final uncachedFallback = await cache.resolve(
      'uncached-fallback',
      origin: origin,
      fileId: 'expected-id',
      selectionVersion: 1,
      load: () async => {
        'mode': 'provider-direct',
        'url': 'https://cdn.115cdn.net/file',
        'resourceId': 'other-version-id',
        'headers': {
          'user-agent': ' 115Client/1.0 ',
          'Cookie': 'UID=secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://signal.invalid/',
          'Origin': 'https://signal.invalid',
        },
      },
    );
    expect(uncachedFallback['headers'], {'User-Agent': '115Client/1.0'});

    // 2. Uncached path: client clock skew (expiresAt <= now)
    final uncachedClockSkew = await cache.resolve(
      'uncached-skew',
      origin: origin,
      fileId: 'uncached-skew',
      selectionVersion: 1,
      load: () async => {
        'mode': 'provider-direct',
        'url': 'https://cdn.115cdn.net/file',
        'expiresAt': now.millisecondsSinceEpoch - 1000,
        'headers': {
          'User-Agent': '115Client/2.0',
          'Cookie': 'UID=secret',
          'Authorization': 'Bearer secret',
          'Referer': 'https://signal.invalid/',
          'Origin': 'https://signal.invalid',
        },
      },
    );
    expect(uncachedClockSkew['headers'], {'User-Agent': '115Client/2.0'});

    // 3. Concurrent/race path: invalidate() while foreground request is in flight
    final inflight = Completer<Map<String, dynamic>>();
    final pending = cache.resolve(
      'race-key',
      origin: origin,
      fileId: 'race-key',
      selectionVersion: 1,
      load: () => inflight.future,
    );
    await Future<void>.delayed(Duration.zero);
    cache.invalidate('race-key');
    inflight.complete({
      'mode': 'provider-direct',
      'url': 'https://cdn.115cdn.net/file',
      'headers': {
        'User-Agent': '115Client/3.0',
        'Cookie': 'UID=secret',
        'Authorization': 'Bearer secret',
        'Referer': 'https://signal.invalid/',
        'Origin': 'https://signal.invalid',
      },
    });
    final raced = await pending;
    expect(raced['headers'], {'User-Agent': '115Client/3.0'});
  });
}
