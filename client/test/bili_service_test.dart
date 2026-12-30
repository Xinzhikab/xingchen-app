import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_service.dart';

import 'bilibili_watch_test.dart'
    show MockHttp, api, bv, secondBv, seasonDetail, spi;

const view = '/x/web-interface/view';
const risk = 'B 站暂时触发风控(412)，请稍后重试或检查 B 站登录';

void main() {
  late MockHttp http;
  late BiliService service;

  setUp(() {
    http = MockHttp();
    service = BiliService(accountScope: 'test', adapter: http);
  });
  tearDown(() => service.close());

  String? sentCookie(RequestOptions r) => r.headers['Cookie'] as String?;
  List<String> paths() => http.requests.map((r) => r.uri.path).toList();

  test('游客并发请求复用一次 spi，仅把访客键带到许可 API', () async {
    final pending = Completer<ResponseBody>();
    final requested = Completer<void>();
    http.overrideResponse = (uri) {
      if (uri.path != spi) return null;
      requested.complete();
      return pending.future;
    };
    final a = service.detail(bvid: bv);
    final b = service.search('龙与虎');
    await requested.future;
    expect(paths(), [spi]);
    final finger = http.requests.single;
    expect(finger.uri.origin, 'https://api.bilibili.com');
    expect(finger.followRedirects, isFalse);
    expect(sentCookie(finger), isNull);
    pending.complete(api({'b_3': 'guest-three', 'b_4': 'guest-four'}));
    await a;
    await b;
    expect(http.requests.skip(1).map(sentCookie).toSet(), {
      'buvid3=guest-three; buvid4=guest-four',
    });
    await service.parse('https://b23.tv/example');
    await service.danmaku(101);
    expect(http.requests.skip(http.requests.length - 2).map(sentCookie), [
      null,
      null,
    ]);
    expect(paths().where((p) => p == spi), hasLength(1));

    service.close();
    final fresh = BiliService(adapter: http);
    addTearDown(fresh.close);
    await fresh.detail(bvid: bv);
    expect(paths().where((p) => p == spi), hasLength(2));
  });

  test('登录态缺少任一访客键时补齐，已有键保持原值', () async {
    for (final (cookie, expected) in [
      (
        'SESSDATA=fixture',
        'SESSDATA=fixture; buvid3=guest-three; buvid4=guest-four',
      ),
      (
        'SESSDATA=fixture; buvid4=own-four',
        'SESSDATA=fixture; buvid4=own-four; buvid3=guest-three',
      ),
      (
        'SESSDATA=fixture; buvid3=own-three',
        'SESSDATA=fixture; buvid3=own-three; buvid4=guest-four',
      ),
      (
        'SESSDATA=fixture; buvid3=own-three; buvid4=own-four',
        'SESSDATA=fixture; buvid3=own-three; buvid4=own-four',
      ),
    ]) {
      final providerCalls = <Uri>[];
      final client = BiliService(
        adapter: http,
        localHeaders: (uri) {
          providerCalls.add(uri);
          return {'Cookie': cookie};
        },
      );
      http.requests.clear();
      await client.detail(bvid: bv);
      expect(providerCalls.map((uri) => uri.path).toSet(), {view});
      expect(sentCookie(http.requests.last), expected);
      expect(
        paths(),
        cookie.contains('buvid3') && cookie.contains('buvid4')
            ? [view]
            : [spi, view],
      );
      if (paths().first == spi) expect(sentCookie(http.requests.first), isNull);
      client.close();
    }
  });

  for (final stillBlocked in [true, false]) {
    test('请求没带 buvid3，HTTP 412 只刷新一次 (仍拦截=$stillBlocked)', () async {
      var fingerprints = 0;
      var views = 0;
      http.overrideResponse = (uri) {
        if (uri.path == spi) {
          return ++fingerprints == 1
              ? api({'b_3': 'invalid;injection=1', 'b_4': 'bad\nvalue'})
              : api({'b_3': 'retry-three', 'b_4': 'retry-four'});
        }
        if (uri.path == view && (++views == 1 || stillBlocked)) {
          return ResponseBody.fromString('<html>blocked</html>', 412);
        }
        return null;
      };
      if (stillBlocked) {
        await expectLater(
          service.detail(bvid: bv),
          throwsA(
            isA<BiliException>()
                .having((e) => e.code, 'code', 412)
                .having((e) => e.message, 'message', risk),
          ),
        );
      } else {
        expect((await service.detail(bvid: bv)).bvid, bv);
      }
      expect(paths(), [spi, view, spi, view]);
      expect(http.requests.map(sentCookie), [
        null,
        null,
        null,
        'buvid3=retry-three; buvid4=retry-four',
      ]);
    });
  }

  test('已有 buvid3 的 412 不重复请求，对 WBI nav 保留中文诊断', () async {
    http.overrideResponse = (uri) =>
        uri.path.endsWith('/nav') ? ResponseBody.fromString('', 412) : null;
    await expectLater(
      service.search('龙与虎'),
      throwsA(isA<BiliException>().having((e) => e.message, 'message', risk)),
    );
    expect(paths(), [spi, '/x/web-interface/nav']);
  });

  test('合集按栏目顺序展开并去重，保留独立 BV、CID、标题、时长', () async {
    http.overrideResponse = (uri) =>
        uri.path == view ? api(seasonDetail(3)) : null;
    final detail = await service.detail(bvid: bv);
    expect(detail.playCount, 25000);
    expect(detail.usesSeason, isTrue);
    expect(
      detail.episodes.map((e) => (e.bvid, e.cid, e.page, e.title, e.duration)),
      [
        (bv, 100, 1, '合集第 1 集', 110),
        (secondBv, 101, 1, '合集第 2 集', 111),
        (secondBv, 102, 1, '合集第 3 集', 112),
      ],
    );
  });

  test('保留有效分区标题与出现顺序，多分区包含当前多 P', () async {
    final sample = seasonDetail(2, multiPart: true);
    final sections = (sample['ugc_season'] as Map)['sections'] as List;
    final ugc = sample['ugc_season'] as Map;
    sample['ugc_season'] = {
      ...ugc,
      'sections': [
        {...sections[0] as Map, 'title': '第九季'},
        {
          'title': '第十季',
          'episodes': [
            ...sections[1]['episodes'] as List,
            {
              'bvid': secondBv,
              'page': {'cid': 110, 'page': 2},
              'title': '下一季',
            },
          ],
        },
      ],
    };
    http.overrideResponse = (uri) => uri.path == view ? api(sample) : null;
    final detail = await service.detail(bvid: bv);
    expect(detail.usesSeason, isTrue);
    expect(detail.episodeSections.map((s) => s.title), ['第九季', '第十季']);
    expect(detail.episodeSections.last.episodes.single.page, 2);
    expect(detail.episodes.any((e) => e.matches(bv, 101)), isTrue);
  });

  test('同视频有多 P 和合集时，两组都解析，选集优先使用多 P', () async {
    http.overrideResponse = (uri) =>
        uri.path == view ? api(seasonDetail(3, multiPart: true)) : null;
    final detail = await service.detail(bvid: bv);
    expect(detail.seasonEpisodes, hasLength(3));
    expect(detail.usesSeason, isFalse);
    expect(detail.episodes.map((e) => (e.bvid, e.cid, e.page, e.title)), [
      (bv, 100, 1, 'P1 · 首集'),
      (bv, 101, 2, 'P2 · 返航'),
    ]);
  });
}
