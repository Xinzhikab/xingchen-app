import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/player_direct_ranges.dart';

void main() {
  late HttpServer origin;
  late HttpClient client;
  late Uri media;
  DirectRanges? reader;
  final bytes = Uint8List.fromList(List.generate(1800137, (n) => n % 251));
  late String mode;
  late int busy, peak, requests;
  late List<int> requestedOffsets;
  late Completer<void> release;
  setUp(() async {
    reader = null;
    busy = peak = requests = 0;
    requestedOffsets = [];
    mode = 'good';
    release = Completer();
    client = HttpClient();
    origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    media = Uri.parse(
      'http://127.0.0.1:${origin.port}/private.mp4?grant=not-for-player',
    );
    origin.listen((req) async {
      requests++;
      final res = req.response;
      final match = RegExp(r'^bytes=(\d+)-(\d+)$')
          .firstMatch(req.headers.value('range')!);
      final start = int.parse(match![1]!);
      final end = int.parse(match[2]!);
      requestedOffsets.add(start);
      if (end > 0 &&
          (mode == 'forbidden' ||
              mode == 'busy' ||
              (mode == 'transient' &&
                  start == 32768 &&
                  requestedOffsets.where((v) => v == start).length == 1))) {
        res.statusCode = mode == 'forbidden' ? 403 : 503;
        await res.close();
        return;
      }
      if (mode == 'ignore' || mode == 'redirect') {
        res.statusCode = mode == 'ignore' ? 200 : 302;
        res.headers.set('location', '/next');
        await res.close();
        return;
      }
      busy++;
      if (busy > peak) peak = busy;
      try {
        if (end > 0 && mode == 'block') await release.future;
        if (end > 0 && start == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        res.statusCode = 206;
        res.headers.set('content-type', 'video/mp4');
        if (mode != 'unversioned') {
          res.headers.set(
            'etag',
            mode == 'change' && end > 0 ? '"new"' : '"stable"',
          );
        }
        res.headers.set(
          'content-range',
          'bytes ${mode == 'wrong' ? 7 : start}-$end/${bytes.length}',
        );
        res.add(Uint8List.sublistView(bytes, start, end + 1));
        await res.close();
      } on IOException {
        // A seek or an invalidation closes the abandoned transfer.
      } finally {
        busy--;
      }
    });
  });
  tearDown(() async {
    if (!release.isCompleted) release.complete();
    reader?.close();
    client.close(force: true);
    await origin.close(force: true);
  });

  Future<Uri?> start() async {
    reader = DirectRanges();
    return reader!.prepare(media);
  }

  Future<HttpClientResponse> read(Uri url, [String? range]) async {
    final req = await client.getUrl(url);
    if (range != null) req.headers.set('range', range);
    return req.close();
  }

  test(
    'parallel reads arrive in byte order, support seek, tail and HEAD',
    () async {
      final url = (await start())!;
      expect(url.host, '127.0.0.1');
      expect(url.toString(), isNot(contains('private')));
      expect(url.query, isEmpty);
      final head = await (await client.headUrl(url)).close();
      expect(head.contentLength, bytes.length);
      await head.drain<void>();
      expect(requests, 1);
      final response = await read(url);
      expect(response.statusCode, 200);
      final data = await response.fold(
        BytesBuilder(),
        (b, item) => b..add(item),
      );
      expect(data.takeBytes(), bytes);
      expect(peak, inInclusiveRange(2, 6));
      final seek = await read(url, 'bytes=11001-280204');
      expect(seek.statusCode, 206);
      expect(seek.headers.value('content-range'), 'bytes 11001-280204/1800137');
      expect(
        await seek.expand((v) => v).toList(),
        bytes.sublist(11001, 280205),
      );
      expect(
        await (await read(url, 'bytes=-13')).expand((v) => v).toList(),
        bytes.sublist(bytes.length - 13),
      );
      expect((await read(url, 'bytes=1900000-')).statusCode, 416);
      expect((await read(url, 'bytes=0-1,3-5')).statusCode, 416);
      expect((await read(url.replace(path: '/other'))).statusCode, 404);
    },
  );

  for (final error in ['ignore', 'redirect', 'wrong']) {
    test('declines $error without following redirects or retrying', () async {
      mode = error;
      expect(await start(), isNull);
      expect(requests, 1);
    });
  }
  test(
    'overlapping seeks reuse validated bytes only within one grant',
    () async {
      final url = (await start())!;
      await (await read(url, 'bytes=0-1015807')).drain<void>();
      final initial = requests;
      for (final start in [0, 11001, 32768, 229369]) {
        final res = await read(url, 'bytes=$start-500000');
        expect(
          await res.expand((v) => v).toList(),
          bytes.sublist(start, 500001),
        );
      }
      expect(requests, initial);
      final partial = await read(url, 'bytes=980000-1050000');
      expect(
        await partial.expand((v) => v).toList(),
        bytes.sublist(980000, 1050001),
      );
      expect(requests, initial + 1);
      reader!.close();
      final fresh = (await start())!;
      await (await read(fresh, 'bytes=11001-12000')).drain<void>();
      expect(requests, initial + 3);
    },
  );

  test('a failed validator retires cached content', () async {
    final url = (await start())!;
    await (await read(url, 'bytes=0-32767')).drain<void>();
    mode = 'change';
    for (final range in ['bytes=100000-101000', 'bytes=0-32767']) {
      final response = await read(url, range);
      expect(response.statusCode, 502);
      await response.drain<void>();
    }
  });

  test(
    'without file validators repeated reads still reach the origin',
    () async {
      mode = 'unversioned';
      final url = (await start())!;
      for (var i = 0; i < 2; i++) {
        await (await read(url, 'bytes=800-999')).drain<void>();
      }
      expect(requests, 3);
    },
  );

  test(
    'a failed prefetch retries at the front without reopening the file',
    () async {
      mode = 'transient';
      final url = (await start())!;
      final response = await read(url, 'bytes=0-500000');
      expect(
        await response.expand((v) => v).toList(),
        bytes.sublist(0, 500001),
      );
      expect(requestedOffsets.where((v) => v == 32768), hasLength(2));
      expect(requestedOffsets.where((v) => v == 229376), hasLength(1));
      expect(reader!.failed, isFalse);
    },
  );

  test('seek supersedes a transient failure during retry backoff', () async {
    mode = 'busy';
    final url = (await start())!;
    final old = read(
      url,
      'bytes=1000-1200',
    ).then((r) => r.drain<void>()).catchError((Object _) {});
    while (!requestedOffsets.contains(1000)) {
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    mode = 'good';
    final res = await read(url, 'bytes=2000-2200');
    expect(await res.expand((v) => v).toList(), bytes.sublist(2000, 2201));
    await old;
    expect(requestedOffsets, [0, 1000, 2000]);
    expect(reader!.failed, isFalse);
  });

  for (final status in ['forbidden', 'busy']) {
    test('bounded retry for $status, no replay of a rejected grant', () async {
      mode = status;
      final url = (await start())!;
      final response = await read(url, 'bytes=0-1000');
      expect(response.statusCode, 502);
      await response.drain<void>();
      expect(requests, status == 'busy' ? 3 : 2);
    });
  }

  test('memory pressure evicts prior reads and limits prefetch', () async {
    final url = (await start())!;
    await (await read(url, 'bytes=0-2000')).drain<void>();
    reader!.reduceMemory();
    await (await read(url, 'bytes=0-2000')).drain<void>();
    expect(requests, 3);
    await (await read(url)).drain<void>();
    expect(peak, lessThanOrEqualTo(2));
  });

  test(
    'queue grows under demand, halves on failure and reserves foreground',
    () {
      final window = RangeReadWindow();
      expect(window.limit, 4);
      for (var i = 0; i < 20; i++) {
        window.delivered(const Duration(milliseconds: 250));
      }
      expect(window.limit, 6);
      window.congested();
      expect(window.limit, 3);
      for (var i = 0; i < 10; i++) {
        window.delivered(Duration.zero);
      }
      expect(window.limit, 2);
      window.reduceMemory();
      for (var i = 0; i < 20; i++) {
        window.delivered(const Duration(milliseconds: 250));
      }
      expect(window.limit, 2);
    },
  );

  test('a slow first block per parallel batch still grows the window', () {
    final window = RangeReadWindow();
    for (var batch = 0; batch < 4; batch++) {
      final size = window.limit;
      window.delivered(const Duration(milliseconds: 150));
      for (var i = 1; i < size; i++) {
        window.delivered(Duration.zero);
      }
    }
    expect(window.limit, 6);
  });

  test('bounded cache evicts the least recently used piece', () async {
    final url = (await start())!;
    Future<void> piece(int i) async {
      final start = (i + 1) * 2048;
      final res = await read(url, 'bytes=$start-${start + 1023}');
      expect(
        await res.expand((v) => v).toList(),
        bytes.sublist(start, start + 1024),
      );
    }

    for (var i = 0; i < 48; i++) {
      await piece(i);
    }
    await piece(0);
    await piece(48);
    await piece(0);
    expect(requests, 50);
    await piece(1);
    expect(requests, 51);
  });

  test(
    'a gap between two cached regions requests only missing bytes',
    () async {
      final url = (await start())!;
      for (final range in ['bytes=100-999', 'bytes=3000-4999']) {
        await (await read(url, range)).drain<void>();
      }
      final joined = await read(url, 'bytes=350-4111');
      expect(await joined.expand((v) => v).toList(), bytes.sublist(350, 4112));
      expect(requests, 4);
    },
  );
  test('never combines parts after a validator change', () async {
    mode = 'change';
    final url = (await start())!;
    final res = await read(url);
    expect(res.statusCode, 502);
    expect(reader!.failed, isTrue);
    await res.drain<void>();
  });
  test(
    'a seek replaces blocked prefetch without poisoning the new read',
    () async {
      mode = 'block';
      final url = (await start())!;
      final abandoned = read(url)
          .then((r) => r.drain<void>())
          .catchError((Object _) {});
      while (busy == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      mode = 'good';
      final seek = await read(url, 'bytes=1100010-');
      expect(await seek.expand((v) => v).toList(), bytes.sublist(1100010));
      release.complete();
      await abandoned;
      expect(reader!.failed, isFalse);
    },
  );
  test(
    'room invalidation aborts blocked reads and retires the old endpoint',
    () async {
      mode = 'block';
      final url = (await start())!;
      final pending = expectLater(
        read(url).then((r) => r.drain<void>()),
        throwsA(isA<IOException>()),
      );
      while (busy == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      reader!.close();
      release.complete();
      await pending;
      await expectLater(read(url), throwsA(isA<IOException>()));
    },
  );
}
