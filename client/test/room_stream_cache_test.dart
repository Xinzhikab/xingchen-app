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
        cache.resolve(key, origin: origin, fileId: 'a', load: () async => data);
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

  test('播放侧识别 403、410 与网络错误', () {
    for (final error in [
      'HTTP 403',
      'HTTP 410',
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
}
