import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:xingchen/decorations/decoration_models.dart';
import 'package:xingchen/decorations/decoration_store.dart';

import 'decoration_fixtures.dart';

void main() {
  final index = Uri.parse('https://example.org/decorations/index.json');
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('decorations-store-');
  });
  tearDown(() => temp.delete(recursive: true));

  group('相对路径解析', () {
    test('剔除查询参数与片段，保持清单所在目录', () {
      final noisy = Uri.parse(
        'https://example.org/decorations/index.json?_ts=1',
      );
      expect(
        DecorationStore.resolveUrl(noisy, 'assets/a.png?v=2#x'),
        'https://example.org/decorations/assets/a.png',
      );
    });

    test('拒绝路径穿越、绝对路径、编码绕过与不安全协议', () {
      for (final bad in [
        '../secret.png',
        'assets/../../x.png',
        '/etc/passwd.png',
        'assets\\evil.png',
        'assets/%2e%2e/x.png',
        'assets/%2e%2e%2fx.png',
        'assets//x.png',
        'assets/.hidden.png',
        'http://evil.example/x.png',
        'ftp://evil.example/x.png',
        'https://user:pw@evil.example/x.png',
        'local:../x.png',
        'assets/readme.txt',
        '',
      ]) {
        expect(
          () => DecorationStore.resolveUrl(index, bad),
          throwsFormatException,
          reason: bad,
        );
      }
      expect(
        DecorationStore.resolveUrl(
          index,
          'https://cdn.example.org/a/b.png?x=1',
        ),
        'https://cdn.example.org/a/b.png',
      );
    });

    test('单个坏条目被跳过，重复 ID 只保留第一条', () {
      final items = DecorationStore.parseIndex(
        indexJson([
          indexRow(asset: 'assets/ok.png'),
          indexRow(id: 'frame:bad_path', asset: '../x.png'),
          indexRow(id: 'frame:bad_price', price: -5),
          indexRow(asset: 'assets/dup.png'),
          indexRow(id: 'card:fine', category: 'profileCard'),
        ]),
        index,
      );
      expect(items.map((i) => i.id), ['frame:test_ring', 'card:fine']);
      expect(
        items.first.assetUrl,
        'https://example.org/decorations/assets/ok.png',
      );
    });

    test('清单版本不符直接拒绝', () {
      expect(
        () =>
            DecorationStore.parseIndex('{"schemaVersion":2,"items":[]}', index),
        throwsFormatException,
      );
    });
  });

  group('清单拉取与缓存', () {
    test('带 no-cache 头与时间戳，缓存原文并以不含时间戳的地址解析素材', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          utf8.encode(indexJson([indexRow(asset: 'assets/a.png')])),
          200,
        );
      });
      final store = DecorationStore(
        root: temp,
        client: client,
        indexUrl: index,
        now: () => DateTime.fromMillisecondsSinceEpoch(1700000000123),
      );
      final items = await store.fetchIndex();
      expect(seen.headers['Cache-Control'], 'no-cache');
      expect(seen.url.queryParameters['_ts'], '1700000000123');
      expect(
        items.single.assetUrl,
        'https://example.org/decorations/assets/a.png',
      );
      expect(items.single.assetUrl, isNot(contains('_ts')));
      expect((await store.readCachedIndex())!.single.id, 'frame:test_ring');
    });

    test('断网时抛出异常但保留旧缓存', () async {
      final ok = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient(
          (_) async =>
              http.Response.bytes(utf8.encode(indexJson([indexRow()])), 200),
        ),
      );
      await ok.fetchIndex();
      final offline = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient((_) async => throw const SocketException('x')),
      );
      await expectLater(offline.fetchIndex(), throwsA(isA<SocketException>()));
      expect((await offline.readCachedIndex())!.length, 1);
    });

    test('无效清单不覆盖缓存，超大响应被拒绝', () async {
      final good = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient(
          (_) async =>
              http.Response.bytes(utf8.encode(indexJson([indexRow()])), 200),
        ),
      );
      await good.fetchIndex();
      final bad = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient(
          (_) async => http.Response('{"schemaVersion":9}', 200),
        ),
      );
      await expectLater(bad.fetchIndex(), throwsFormatException);
      expect((await good.readCachedIndex())!.single.id, 'frame:test_ring');
      final huge = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient(
          (_) async => http.Response('x' * (1024 * 1024 + 1), 200),
        ),
      );
      await expectLater(huge.fetchIndex(), throwsFormatException);
    });
  });

  group('素材下载与校验', () {
    DecorationItem item0({
      String? sha,
      int? size,
      String url = 'https://example.org/a.png',
    }) => DecorationItem(
      id: 'frame:test_ring',
      category: DecorationCategory.avatarFrame,
      name: '测试',
      assetUrl: url,
      sha256: sha,
      size: size,
    );

    test('校验大小与 SHA-256 后写入缓存，再次读取命中', () async {
      var downloads = 0;
      final store = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient((_) async {
          downloads++;
          return http.Response.bytes(tinyPng, 200);
        }),
      );
      final item = item0(sha: hex(tinyPng), size: tinyPng.length);
      expect(await store.cachedAsset(item), isNull);
      final file = await store.downloadAsset(item);
      expect(file.readAsBytesSync(), tinyPng);
      expect(file.path, contains(temp.path));
      expect(file.path, contains('frame_test_ring-'));
      expect((await store.cachedAsset(item))!.path, file.path);
      expect(downloads, 1);
    });

    test('摘要、大小、格式、动图与超大尺寸均被拒绝且不落盘', () async {
      Future<DecorationStore> storeWith(List<int> bytes) async =>
          DecorationStore(
            root: temp,
            indexUrl: index,
            client: MockClient((_) async => http.Response.bytes(bytes, 200)),
          );
      await expectLater(
        (await storeWith(tinyPng)).downloadAsset(item0(sha: 'a' * 64)),
        throwsFormatException,
      );
      await expectLater(
        (await storeWith(tinyPng))
            .downloadAsset(item0(size: tinyPng.length + 1)),
        throwsFormatException,
      );
      await expectLater(
        (await storeWith(
          utf8.encode('<html>not a png at all, but long enough to pass'),
        )).downloadAsset(item0()),
        throwsFormatException,
      );
      await expectLater(
        (await storeWith(fakePng(64, 64, animated: true)))
            .downloadAsset(item0()),
        throwsFormatException,
      );
      await expectLater(
        (await storeWith(fakePng(4096, 4096))).downloadAsset(item0()),
        throwsFormatException,
      );
      final assets = Directory('${temp.path}/assets');
      expect(!assets.existsSync() || assets.listSync().isEmpty, isTrue);
    });

    test('缓存文件被篡改后失效并删除', () async {
      final store = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient((_) async => http.Response.bytes(tinyPng, 200)),
      );
      final item = item0(sha: hex(tinyPng));
      final file = await store.downloadAsset(item);
      await file.writeAsBytes(fakePng(8, 8));
      expect(await store.cachedAsset(item), isNull);
      expect(file.existsSync(), isFalse);
    });

    test('HTTP 错误与超限响应报错', () async {
      final notFound = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient((_) async => http.Response('', 404)),
      );
      await expectLater(
        notFound.downloadAsset(item0()),
        throwsA(isA<HttpException>()),
      );
      final big = DecorationStore(
        root: temp,
        indexUrl: index,
        client: MockClient(
          (_) async => http.Response.bytes(List.filled(600 * 1024, 1), 200),
        ),
      );
      await expectLater(big.downloadAsset(item0()), throwsFormatException);
    });
  });

  test('PNG 头检查：返回尺寸，拒绝损坏文件', () {
    expect(inspectDecorationPng(fakePng(360, 360)).width, 360);
    expect(inspectDecorationPng(tinyPng).height, 1);
    expect(() => inspectDecorationPng(fakePng(0, 10)), throwsFormatException);
    expect(
      () => inspectDecorationPng(fakePng(2049, 10)),
      throwsFormatException,
    );
    expect(
      () => inspectDecorationPng(tinyPng.sublist(0, 20)),
      throwsFormatException,
    );
  });

  group('本地自定义导入（local: 前缀）', () {
    test('导入后以 local: 地址映射回缓存文件，拒绝路径穿越', () async {
      final store = DecorationStore(root: temp, indexUrl: index);
      final source = File('${temp.path}/mine.png')..writeAsBytesSync(tinyPng);
      final url = await store.importLocalAsset(source, name: '我的 框/1');
      expect(url, startsWith('local:'));
      expect(url, isNot(contains('/')));
      final file = await store.localFile(url);
      expect(file!.readAsBytesSync(), tinyPng);
      final item = DecorationItem(
        id: 'frame:mine',
        category: DecorationCategory.avatarFrame,
        name: '自制',
        assetUrl: url,
      );
      expect(item.isLocal, isTrue);
      expect((await store.cachedAsset(item))!.path, file.path);
      expect(await store.localFile('local:../../etc/passwd.png'), isNull);
      expect(await store.localFile('local:sub/a.png'), isNull);
      expect(await store.localFile('https://x/a.png'), isNull);
      await store.deleteLocalAsset(url);
      expect(await store.localFile(url), isNull);
    });

    test('非 PNG 或超大文件无法导入', () async {
      final store = DecorationStore(root: temp, indexUrl: index);
      final text = File('${temp.path}/a.png')..writeAsStringSync('hello');
      await expectLater(
        store.importLocalAsset(text, name: 'a'),
        throwsFormatException,
      );
      final big = File('${temp.path}/b.png')
        ..writeAsBytesSync(List.filled(600 * 1024, 0));
      await expectLater(
        store.importLocalAsset(big, name: 'b'),
        throwsFormatException,
      );
    });
  });
}
