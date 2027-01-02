import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/bilibili/bili_danmaku.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_service.dart';
import 'package:xingchen/bilibili/bili_watch_page.dart';
import 'package:xingchen/bilibili/bili_wbi.dart';

const bv = 'BV1xx411c7mD';
const secondBv = 'BV1xx411c7mE';
const spi = '/x/frontend/finger/spi';
const img = '7cd084941338484aae1ad9425b84077c';
const sub = '4932caff0ff746eab6f01bf08b70ac45';
const images = {
  'img_url': 'https://i0.hdslb.com/wbi/$img.png?x=1',
  'sub_url': 'https://i0.hdslb.com/wbi/$sub.png',
};
const xml = '''<?xml version="1.0"?><i>
<d p="2.5,5,25,16777215,0">上 &lt;A&gt; &amp; &#x661f;&#36784;</d>
<d p="0,4,25,16711680">底部</d><d p='1.1,1,25,0'><![CDATA[<文字>]]></d>
<d p="NaN,1,25,0">无效</d><d p="-1,1,25,0">无效</d>
<d p="1,1,25,0">未闭合<d p="1,7,25,0">脚本</d>
<d p="1,2,25,16777216">颜色异常</d><d p="1,2,25,15">  </d>
<d p="坏数据">异常</d><d p="4,6,25,42">最后</d></i>''';

ResponseBody api(Map data, {int code = 0}) =>
    ResponseBody.fromString(jsonEncode({'code': code, 'data': data}), 200);
ResponseBody redirect(String url) => ResponseBody.fromString(
  '',
  302,
  headers: {
    'location': [url],
  },
);

Map dash(String cid) => {
  'dash': {
    'video': [
      {'id': 64, 'codecs': 'av01.0', 'baseUrl': 'https://cdn.example/av1'},
      {
        'id': 64,
        'codecs': 'hev1.1',
        'base_url': 'https://cdn.example/$cid/hevc',
      },
      {'id': 80, 'codecs': 'hvc1.1', 'baseUrl': 'https://cdn.example/80/hevc'},
      {
        'id': 80,
        'codecs': 'avc1.0',
        'baseUrl': 'https://cdn.example/80/low',
        'bandwidth': 20,
      },
      {
        'id': 80,
        'codecid': 7,
        'codecs': 'avc1.640028',
        'baseUrl': 'https://cdn.example/$cid/avc?deadline=1&sign=local',
        'bandwidth': 40,
      },
      {'id': 120, 'base_url': 'file:///no'},
      {'id': 120, 'codecid': 7, 'baseUrl': 'https://cdn.example/missing'},
      {
        'id': 64,
        'codecs': 'avcFake',
        'codecid': 7,
        'baseUrl': 'https://cdn.example/fake',
      },
    ],
    'audio': [
      {'bandwidth': 64000, 'base_url': 'https://cdn.example/sound'},
      {'bandwidth': 192000, 'baseUrl': 'https://cdn.example/best'},
      {'bandwidth': 999999},
    ],
  },
  'accept_quality': [120, 80, 64],
  'accept_description': ['4K', '1080P', '720P'],
};

Map<String, Object> seasonDetail(int count, {bool multiPart = false}) => {
  'bvid': bv,
  'title': '合集样本',
  'owner': {'name': '作者'},
  'stat': {'view': 25000},
  'pages': [
    {'cid': 100, 'page': 1, 'part': '首集', 'duration': 45},
    if (multiPart) {'cid': 101, 'page': 2, 'part': '返航', 'duration': 50},
  ],
  'ugc_season': {
    'sections': [
      {
        'episodes': [
          {'bvid': '', 'cid': 1, 'title': '无效'},
          for (var i = 0; i < count; i++)
            {
              'bvid': i == 0 ? bv : secondBv,
              'cid': i + 100,
              'title': '合集第 ${i + 1} 集',
              'arc': {'duration': i + 110},
            },
        ],
      },
      {
        'episodes': [
          {'bvid': bv, 'cid': 100, 'title': '重复'},
        ],
      },
    ],
  },
};

class MockHttp implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  FutureOr<ResponseBody>? Function(Uri uri)? overrideResponse;
  String cover = '';
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final uri = options.uri;
    final override = overrideResponse?.call(uri);
    if (override != null) return override;
    if (uri.host == 'b23.tv') {
      return redirect('https://www.bilibili.com/video/$bv?p=2');
    }
    return switch (uri.path) {
      spi => api({'b_3': 'guest-three', 'b_4': 'guest-four'}),
      '/x/web-interface/nav' => api({'wbi_img': images}, code: -101),
      '/x/web-interface/wbi/search/type' => api({
        'result': [
          {
            'bvid': bv,
            'author': '小星',
            'title': '<em class="keyword">星空</em> &amp; 海',
            'play': 23500,
            'duration': '03:05',
            'pic': cover,
          },
          {'bvid': 'bad'},
          null,
        ],
      }),
      '/x/web-interface/view' => api({
        'bvid': bv,
        'title': '一起看星空',
        'desc': '夜空漫游',
        'owner': {'name': '小星'},
        'pic': cover,
        'pages': [
          {'page': 1, 'part': '启程', 'cid': 101, 'duration': 65},
          {'page': 2, 'part': '返航', 'cid': 202, 'duration': 120},
        ],
      }),
      '/x/player/wbi/playurl' =>
        uri.queryParameters['fnval'] == '4048'
            ? api(dash(uri.queryParameters['cid']!))
            : api({
                'quality': 32,
                'format': 'mp4',
                'durl': [
                  {'url': 'https://cdn.example/movie.mp4'},
                ],
              }),
      '/101.xml' => ResponseBody.fromBytes(gzip.encode(utf8.encode(xml)), 200),
      _ => ResponseBody.fromString('', 404),
    };
  }

  @override
  void close({bool force = false}) {}
}

// Generate a large, highly compressible XML document without allocating the
// whole uncompressed fixture. The resulting size includes the XML tags.
Uint8List compressedXml(ZLibEncoder encoder, int size) {
  late Uint8List bytes;
  final sink = encoder.startChunkedConversion(
    ByteConversionSink.withCallback(
      (value) => bytes = Uint8List.fromList(value),
    ),
  );
  sink.add(utf8.encode('<i>'));
  final padding = Uint8List(65536)..fillRange(0, 65536, 32);
  for (var remaining = size - 7; remaining > 0; remaining -= padding.length) {
    sink.addSlice(padding, 0, remaining.clamp(0, padding.length), false);
  }
  sink.add(utf8.encode('</i>'));
  sink.close();
  return bytes;
}

Matcher limitError(String size) =>
    isA<BiliException>().having((e) => e.message, 'message', contains(size));

void main() {
  late BiliService service;
  late MockHttp http;
  setUp(() {
    http = MockHttp();
    service = BiliService(accountScope: 'a', adapter: http);
  });
  tearDown(() => service.close());

  test('BV / av / 网页 / 移动端与关键词', () async {
    expect((await service.parse(bv))!.bvid, bv);
    expect((await service.parse('av170001'))!.aid, 170001);
    expect(
      (await service.parse('https://www.bilibili.com/video/$bv/?p=3'))!.page,
      3,
    );
    final mobile = await service.parse(
      'https://m.bilibili.com/video/av170001?p=2',
    );
    expect((mobile!.aid, mobile.page), (170001, 2));
    expect((await service.parse('【标题】 $bv?p=2 复制观看'))!.page, 2);
    expect(
      (await service.parse('【标题】 https://www.bilibili.com/video/$bv'))!.bvid,
      bv,
    );
    expect(await service.parse('星空'), isNull);
    expect(http.requests, isEmpty);
  });
  test('分享短链仅手动跟随三次官方 HTTPS 跳转', () async {
    http.overrideResponse = (uri) => redirect(switch (uri.path) {
      '/v' => 'https://m.bilibili.com/a',
      '/a' => '/b',
      _ => '/video/$bv?p=3',
    });
    final id = await service.parse('【视频分享】 https://b23.tv/v，点击观看');
    expect((id!.bvid, id.page), (bv, 3));
    expect(http.requests, hasLength(3));
    expect(http.requests.every((r) => !r.followRedirects), isTrue);
    http.requests.clear();
    http.overrideResponse = (_) => redirect('https://m.bilibili.com/loop');
    await expectLater(
      service.parse('https://b23.tv/v'),
      throwsA(isA<BiliException>()),
    );
    expect(http.requests, hasLength(3));
  });
  test('拒绝跨域、用户信息、降级、非标准端口及伪造域名', () async {
    for (final target in [
      '//evil.example/video/$bv',
      'https://www.bilibili.com.evil.example/video/$bv',
      'https://evil.example@www.bilibili.com/video/$bv',
      'http://m.bilibili.com/video/$bv',
      'https://m.bilibili.com:8080/video/$bv',
      'https://b23.tv/again',
    ]) {
      http.requests.clear();
      http.overrideResponse = (_) => redirect(target);
      await expectLater(
        service.parse('https://b23.tv/x'),
        throwsA(isA<BiliException>()),
      );
      expect(http.requests.single.uri.host, 'b23.tv');
    }
  });
  test('WBI 固定向量、字符过滤、并发复用、过期刷新', () async {
    final key = BiliWbi.mixinKey(img, sub);
    expect(key, 'ea1db124af3c7062474693fa704f4ff8');
    expect(
      BiliWbi.sign({'foo': 114, 'bar': 514, 'baz': 1919810}, key, 1702204169),
      'bar=514&baz=1919810&foo=114&wts=1702204169&w_rid=6149fdadf571698ca7e6a567265cd0ee',
    );
    expect(
      BiliWbi.sign({'q': "a b!'()*星"}, key, 1),
      startsWith('q=a%20b%E6%98%9F&wts=1&'),
    );
    var now = DateTime.utc(2026), calls = 0;
    final wbi = BiliWbi(() async {
      calls++;
      return images;
    }, clock: () => now);
    await Future.wait([wbi.query({}), wbi.query({})]);
    expect(calls, 1);
    now = now.add(const Duration(hours: 2));
    await wbi.query({});
    expect(calls, 2);
  });
  test('搜索清理标题、时长与封面，签名失效后换 key 重试', () async {
    var first = true;
    http.cover = '//i0.hdslb.com/bfs/archive/abc.jpg?sign=temp';
    http.overrideResponse = (uri) {
      if (first && uri.path.endsWith('/type')) {
        first = false;
        return api({}, code: -403);
      }
      return null;
    };
    final item = (await service.search('星 空')).single;
    expect(
      (item.title, item.author, item.duration, item.playCount, item.bvid),
      ('星空 & 海', '小星', 185, 23500, bv),
    );
    expect(item.cover, 'https://i0.hdslb.com/bfs/archive/abc.jpg');
    expect(
      http.requests.where((r) => r.uri.path.endsWith('/nav')),
      hasLength(2),
    );
    final query = http.requests.last.uri.queryParameters;
    expect(query['keyword'], '星 空');
    expect(query['search_type'], 'video');
    expect(query['w_rid'], hasLength(32));
  });
  test('av 详情、分 P、实际 DASH 画质与音轨', () async {
    final detail = await service.detail(aid: 170001);
    expect(http.requests.last.uri.queryParameters['aid'], '170001');
    expect(
      (detail.bvid, detail.author, detail.description),
      (bv, '小星', '夜空漫游'),
    );
    final p = detail.pages.last;
    expect((p.cid, p.page, p.part, p.duration), (202, 2, '返航', 120));
    final sources = await service.playSources(bvid: bv, cid: p.cid);
    expect(http.requests.last.uri.queryParameters, containsPair('fourk', '1'));
    expect(
      http.requests.last.uri.queryParameters,
      containsPair('fnval', '4048'),
    );
    expect(sources.map((e) => e.quality), [80, 64]);
    expect(sources.map((e) => e.codec), ['AVC', 'HEVC']);
    expect(sources.first.videoUrl, contains('/202/avc?deadline=1&sign=local'));
    expect(sources.last.audioUrl, 'https://cdn.example/best');
    const desktop =
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
    expect(http.requests.last.headers['User-Agent'], desktop);
    expect(sources.last.headers, {
      'Referer': 'https://www.bilibili.com/video/$bv',
      'User-Agent': desktop,
    });
    expect(http.requests.last.uri.queryParameters['w_rid'], hasLength(32));
  });
  test('DASH 合并两个备用地址字段，优先官方 HTTPS，PCDN 仅兜底', () async {
    http.overrideResponse = (uri) => uri.queryParameters['fnval'] != '4048'
        ? null
        : api({
            'dash': {
              'video': [
                {
                  'id': 80,
                  'codecs': 'avc1.640028',
                  'baseUrl': 'https://mcdn.bilivideo.cn/video',
                  'base_url': 'https://bilivideo.com.foreign.invalid/video',
                  'url': 'https://szbdyd.com/video',
                  'backup_url': ['https://user:fixture@upos-a.bilivideo.com/v'],
                  'backupUrl': ['https://upos-a.bilivideo.com/video'],
                },
                {
                  'id': 64,
                  'codecs': 'avc1.640028',
                  'baseUrl': 'https://mcdn.bilivideo.cn/video-64',
                  'backup_url': ['https://cdn.example/video-64'],
                },
                {
                  'id': 32,
                  'codecs': 'avc1.640028',
                  'baseUrl': 'https://szbdyd.com/video-32',
                },
              ],
              'audio': [
                {
                  'base_url': 'https://mcdn.bilivideo.cn/audio',
                  'backup_url': ['//upos-b.akamaized.net/audio'],
                },
              ],
            },
          });
    final sources = await service.playSources(bvid: bv, cid: 101);
    expect(sources.map((source) => source.videoUrl), [
      'https://upos-a.bilivideo.com/video',
      'https://cdn.example/video-64',
      'https://szbdyd.com/video-32',
    ]);
    expect(
      sources.map((source) => source.audioUrl),
      everyElement('https://upos-b.akamaized.net/audio'),
    );
  });
  test('DASH 缺音频时请求 MP4 单流', () async {
    http.overrideResponse = (uri) => uri.queryParameters['fnval'] == '4048'
        ? api({
            'dash': {'audio': []},
          })
        : null;
    final source = (await service.playSources(bvid: bv, cid: 101)).single;
    expect(
      http.requests
          .where((r) => r.uri.path.endsWith('/playurl'))
          .map((r) => r.uri.queryParameters['fnval']),
      ['4048', '1'],
    );
    expect(source.isDash, isFalse);
    expect(source.videoUrl, endsWith('movie.mp4'));
    expect(source.audioUrl, isNull);
  });
  test('DASH 缺失、空白或未知 codecs 即使有 codecid 也降级到 MP4', () async {
    http.overrideResponse = (uri) {
      if (uri.queryParameters['fnval'] != '4048') return null;
      return api({
        'dash': {
          'audio': [
            {'baseUrl': 'https://cdn.example/audio'},
          ],
          'video': [
            for (final name in [
              null,
              '',
              '  ',
              'unknown',
              'avcFake.1',
              'mp4a.40.2',
            ])
              {
                'id': 80,
                'codecid': 7,
                'codecs': ?name,
                'baseUrl': 'https://cdn.example/video',
              },
          ],
        },
      });
    };
    final source = (await service.playSources(bvid: bv, cid: 101)).single;
    expect(
      http.requests
          .where((r) => r.uri.path.endsWith('/playurl'))
          .map((r) => r.uri.queryParameters['fnval']),
      ['4048', '1'],
    );
    expect(source.codec, 'MP4');
    expect(source.audioUrl, isNull);
    expect(source.videoUrl, endsWith('movie.mp4'));
  });
  test('弹幕 XML、gzip、raw deflate、zlib、畸形节点、模式与颜色', () async {
    final data = utf8.encode(xml);
    for (final bytes in [
      data,
      gzip.encode(data),
      zlib.encode(data),
      ZLibCodec(raw: true).encode(data),
    ]) {
      final items = BiliDanmaku.decode(bytes);
      expect(items.map((e) => e.timeSeconds), [0, 1.1, 2.5, 4]);
      expect(items[2].text, '上 <A> & 星辰');
      expect(items[1].text, '<文字>');
      expect(items[0].toCanvasItem().color.toARGB32(), 0xffff0000);
      expect(items.map((e) => e.toCanvasItem().type), [
        DanmakuItemType.bottom,
        DanmakuItemType.scroll,
        DanmakuItemType.top,
        DanmakuItemType.scroll,
      ]);
    }
    expect(await service.danmaku(101), hasLength(4));
    expect(http.requests.single.uri.host, 'comment.bilibili.com');
  });
  test('弹幕压缩头和 UTF-8 跨分块仍能解析', () async {
    final data = utf8.encode(xml);
    for (final bytes in [
      data,
      gzip.encode(data),
      zlib.encode(data),
      ZLibCodec(raw: true).encode(data),
    ]) {
      http.overrideResponse = (_) => ResponseBody(
        Stream.fromIterable(bytes.map((b) => Uint8List.fromList([b]))),
        200,
      );
      expect((await service.danmaku(101))[2].text, '上 <A> & 星辰');
    }
    expect(
      http.requests.every((r) => r.responseType == ResponseType.stream),
      isTrue,
    );
  });
  test('raw DEFLATE 的未压缩块也可带 78 01 前缀，跨块重试，兼容 deflate 两种封装', () async {
    final tail = utf8.encode(xml.substring(1));
    final bytes = [
      0x78,
      1,
      0,
      254,
      255,
      60,
      1,
      tail.length & 255,
      tail.length >> 8,
      255 - (tail.length & 255),
      255 - (tail.length >> 8),
      ...tail,
    ];
    for (final body in [bytes, zlib.encode(utf8.encode(xml))]) {
      for (final header in [null, 'deflate']) {
        http.overrideResponse = (_) => ResponseBody(
          Stream.fromIterable(body.map((b) => Uint8List.fromList([b]))),
          200,
          headers: {
            if (header != null) 'Content-Encoding': [header],
          },
        );
        expect(await service.danmaku(101), hasLength(4));
      }
    }
    expect(http.requests, hasLength(4));
  });
  test('原生 XML 属性顺序、混合 CDATA、实体、逆向及高级纯文字', () {
    final items = BiliDanmaku.parse('''<i><d id="2" p="1.25,6,25,12345" pool="1">&lt;<![CDATA[ &amp; ]]>大&#x661f;</d>
      <d p="0.125,7,25,16777215">[0,0,"1-1",4,"高级文字",0]</d>
      <d p="0,7,25,0">invalid</d><d p="0,8,25,0">code</d></i>''');
    expect(items.map((e) => e.text), ['高级文字', '< &amp; 大星']);
    expect(items.last.timeSeconds, 1.25);
    expect(items.last.color, 12345);
  });
  test('XML 非 200、损坏或空时按序匿名回退 list.so，成功后不再请求', () async {
    service.setCookie(accountScope: 'a', cookie: 'mock=local');
    for (final first in [
      ResponseBody.fromString('', 429),
      ResponseBody.fromString('bad data', 200),
      ResponseBody.fromString('<i/>', 200),
    ]) {
      http.requests.clear();
      http.overrideResponse = (uri) => uri.host == 'comment.bilibili.com'
          ? first
          : ResponseBody.fromBytes(
              zlib.encode(utf8.encode(xml)),
              200,
              headers: {
                'content-encoding': ['deflate'],
              },
            );
      expect(await service.danmaku(101), hasLength(4));
      expect(http.requests.map((r) => r.uri.toString()), [
        'https://comment.bilibili.com/101.xml',
        'https://api.bilibili.com/x/v1/dm/list.so?oid=101',
      ]);
      expect(
        http.requests.every(
          (r) =>
              !r.followRedirects &&
              !r.headers.keys.any((k) => k.toLowerCase() == 'cookie'),
        ),
        isTrue,
      );
    }
  });
  test('匿名分段读取毫秒时间，跳过未知字段，拒绝截断或溢出', () async {
    service.setCookie(accountScope: 'a', cookie: 'mock=local');
    final text = utf8.encode('星辰');
    final elem = [
      8,
      1,
      16,
      0xdc,
      0x0b,
      24,
      5,
      40,
      42,
      58,
      text.length,
      ...text,
      77,
      0,
      0,
      0,
      0,
    ];
    final bytes = Uint8List.fromList([10, elem.length, ...elem, 16, 0]);
    http.overrideResponse = (uri) => uri.path.endsWith('/seg.so')
        ? ResponseBody.fromBytes(bytes, 200)
        : ResponseBody.fromString('<i/>', 200);
    final row = (await service.danmaku(101, fallbackSegment: () => 2)).single;
    expect(
      (row.text, row.mode, row.color, row.timeSeconds),
      ('星辰', 5, 42, 1.5),
    );
    expect(
      http.requests.last.uri.toString(),
      'https://api.bilibili.com/x/v2/dm/web/seg.so?type=1&oid=101&segment_index=2',
    );
    expect(
      http.requests.every(
        (r) =>
            !r.followRedirects &&
            !r.headers.keys.any((k) => k.toLowerCase() == 'cookie'),
      ),
      isTrue,
    );
    for (final bad in [
      [10, 10, 1],
      [10, 1, 8],
      [10, ...List.filled(11, 255)],
      [0],
      [9, 2],
    ]) {
      expect(
        () => BiliDanmaku.parseSegment(Uint8List.fromList(bad)),
        throwsA(isA<BiliException>()),
      );
    }
  });
  test('空 XML 后分段失败会通知分段调用者重试', () async {
    http.overrideResponse = (uri) => uri.path.endsWith('/seg.so')
        ? ResponseBody.fromString('', 503)
        : ResponseBody.fromString('<i/>', 200);
    await expectLater(
      service.danmaku(101, fallbackSegment: () => 2),
      throwsA(isA<BiliException>()),
    );
  });
  test('主入口失败后关闭服务阻止继续拉取', () async {
    final pending = Completer<ResponseBody>();
    http.overrideResponse = (_) => pending.future;
    final request = service.danmaku(101);
    service.close();
    pending.complete(ResponseBody.fromString('', 500));
    await expectLater(request, throwsA(isA<BiliException>()));
    expect(http.requests, hasLength(1));
  });
  test('list.so 解压越界直接熔断，分段同样有传输、解压上限', () async {
    final bomb = compressedXml(zlib.encoder, BiliDanmaku.maxXmlBytes + 1);
    http.overrideResponse = (uri) => uri.host == 'comment.bilibili.com'
        ? ResponseBody.fromString('', 500)
        : ResponseBody.fromBytes(
            bomb,
            200,
            headers: {
              'Content-Encoding': ['deflate'],
            },
          );
    await expectLater(service.danmaku(101), throwsA(limitError('12 MiB')));
    expect(http.requests, hasLength(2));
    await expectLater(
      service.danmakuSegment(101, 2),
      throwsA(limitError('12 MiB')),
    );
    http.overrideResponse = (_) => ResponseBody.fromBytes(
      [],
      200,
      headers: {
        'Content-Length': ['4194305'],
      },
    );
    await expectLater(
      service.danmakuSegment(101, 2),
      throwsA(limitError('4 MiB')),
    );
  });
  test('弹幕 Content-Length 超限时取消订阅，不等正文', () async {
    var cancelled = false;
    final controller = StreamController<Uint8List>(
      onCancel: () {
        cancelled = true;
      },
    );
    addTearDown(controller.close);
    http.overrideResponse = (_) => ResponseBody(
      controller.stream,
      200,
      headers: {
        'content-length': ['4194305'],
      },
    );
    await expectLater(service.danmaku(101), throwsA(limitError('4 MiB')));
    expect(cancelled, isTrue);
  });
  test('无 Content-Length 时允许 4 MiB，超过一字节立即停止读取', () async {
    var cancelled = false, readTail = false;
    Stream<Uint8List> body({required bool overflow}) async* {
      final block = Uint8List(65536)..fillRange(0, 65536, 32);
      try {
        yield utf8.encode('<i>');
        for (var i = 0; i < 63; i++) {
          yield block;
        }
        yield Uint8List.sublistView(block, 7);
        yield utf8.encode('</i>');
        if (overflow) {
          yield Uint8List(1);
          readTail = true;
          yield block;
        }
      } finally {
        cancelled = true;
      }
    }

    http.overrideResponse = (_) => ResponseBody(body(overflow: false), 200);
    expect(await service.danmaku(101), isEmpty);
    cancelled = false;
    http.overrideResponse = (_) => ResponseBody(body(overflow: true), 200);
    await expectLater(service.danmaku(101), throwsA(limitError('4 MiB')));
    expect(cancelled, isTrue);
    expect(readTail, isFalse);
  });
  test('弹幕解压恰好 12 MiB 正常通过', () async {
    final bytes = compressedXml(gzip.encoder, 12 * 1024 * 1024);
    http.overrideResponse = (_) => ResponseBody.fromBytes(bytes, 200);
    expect(await service.danmaku(101), isEmpty);
  });
  for (final (name, encoder) in [
    ('gzip', gzip.encoder),
    ('zlib', zlib.encoder),
    ('raw deflate', ZLibEncoder(raw: true)),
  ]) {
    test('弹幕 $name 解压超过 12 MiB 一字节时中止上游', () async {
      final bytes = compressedXml(encoder, 12 * 1024 * 1024 + 1);
      expect(bytes.length, lessThan(4 * 1024 * 1024));
      var cancelled = false, readTail = false;
      Stream<Uint8List> body() async* {
        try {
          yield bytes;
          readTail = true;
          yield Uint8List(1);
        } finally {
          cancelled = true;
        }
      }

      http.overrideResponse = (_) => ResponseBody(body(), 200);
      await expectLater(service.danmaku(101), throwsA(limitError('12 MiB')));
      expect(cancelled, isTrue);
      expect(readTail, isFalse);
    });
  }
  test('房间载荷仅含白名单字段，忽略登录信息和个人直链', () {
    final payload = BiliWatchPayload.fromJson({
      'platform': 'bilibili',
      'bvid': bv,
      'cid': 101,
      'page': 1,
      'title': 'https://cdn.example/movie?sign=local',
      'cover': 'https://i2.hdslb.com/img.jpg?sign=local',
      'Cookie': 'private',
      'videoUrl': 'private',
      'audioUrl': 'private',
      'headers': {},
    });
    expect(jsonDecode(jsonEncode(payload)), {
      'platform': 'bilibili',
      'bvid': bv,
      'cid': 101,
      'page': 1,
      'title': bv,
      'cover': 'https://i2.hdslb.com/img.jpg',
    });
    expect(biliCover('https://cdn.example/play?sign=local'), isEmpty);
  });
  test('Cookie 隔离，匿名短链与弹幕，拒绝 API 自动跳转，异常不透传', () async {
    service.setCookie(accountScope: 'a', cookie: 'mock=local');
    expect(
      () => service.setCookie(accountScope: 'b', cookie: 'mock=other'),
      throwsA(isA<BiliException>()),
    );
    await service.parse('https://b23.tv/x');
    await service.danmaku(101);
    await service.search('星空');
    await service.detail(bvid: bv);
    await service.playSources(bvid: bv, cid: 101);
    final other = BiliService(accountScope: 'b', adapter: http);
    addTearDown(other.close);
    await other.detail(bvid: bv);
    final authenticated = http.requests
        .where(
          (r) =>
              (r.headers['Cookie'] as String?)?.contains('mock=local') == true,
        )
        .toList();
    expect(authenticated.map((r) => r.uri.origin).toSet(), {
      'https://api.bilibili.com',
    });
    expect(authenticated.map((r) => r.uri.path), [
      '/x/web-interface/nav',
      '/x/web-interface/wbi/search/type',
      '/x/web-interface/view',
      '/x/player/wbi/playurl',
    ]);
    expect(
      http.requests.take(3).every((r) => !r.headers.containsKey('Cookie')),
      isTrue,
    );
    expect(
      http.requests.last.headers['Cookie'],
      'buvid3=guest-three; buvid4=guest-four',
    );
    http.overrideResponse = (_) => redirect('https://example.org/');
    await expectLater(
      service.playSources(bvid: bv, cid: 101),
      throwsA(isA<BiliException>()),
    );
    expect(
      http.requests.every(
        (r) => !r.followRedirects && r.uri.host != 'example.org',
      ),
      isTrue,
    );
    http.overrideResponse = (_) => throw Exception('mock=local');
    await expectLater(
      service.playSources(bvid: bv, cid: 101),
      throwsA(predicate((e) => !e.toString().contains('mock=local'))),
    );
    service.close();
    await expectLater(service.search('x'), throwsA(isA<BiliException>()));
  });
  test('其他成员只根据房间元数据重新解析本机播放流', () async {
    final payload = BiliWatchPayload.fromJson({
      'platform': 'bilibili',
      'bvid': bv,
      'cid': 202,
      'page': 2,
      'title': '一起看星空',
      'cover': '',
      'videoUrl': 'https://example.org/x',
    });
    final sources = await service.playSources(
      bvid: payload.bvid,
      cid: payload.cid,
    );
    expect(sources.first.videoUrl, contains('/202/avc'));
    expect(http.requests.last.uri.queryParameters['cid'], '202');
    expect(jsonEncode(payload), isNot(contains('sign=')));
    expect(
      () => jsonEncode(
        BiliSelectionResult(payload: payload, source: sources.first),
      ),
      throwsA(isA<JsonUnsupportedObjectError>()),
    );
  });
  widgetTests(() => service, () => http);
}

void widgetTests(BiliService Function() service, MockHttp Function() http) {
  late List<BiliSelectionResult> selected;
  Future<void> mount(
    WidgetTester tester, {
    bool landscape = false,
    BiliService? active,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = landscape
        ? const Size(800, 360)
        : const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    selected = [];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xff356ae6),
            brightness: landscape ? Brightness.dark : Brightness.light,
          ),
        ),
        home: BiliWatchPage(
          service: active ?? service(),
          onSelectVideo: selected.add,
        ),
      ),
    );
  }

  Future<void> submit(WidgetTester tester, String value) async {
    await tester.enterText(find.byType(TextField), value);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.pumpAndSettle();
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  for (final landscape in [false, true]) {
    testWidgets('搜索、选 P 与画质、回调 ${landscape ? '800×360 深色' : '390×844 浅色'}', (
      tester,
    ) async {
      await mount(tester, landscape: landscape);
      await submit(tester, '星空');
      expect(find.text('2.4万 次播放'), findsOneWidget);
      expect(find.text('03:05'), findsOneWidget);
      await tap(tester, '星空 & 海');
      expect(find.text('DASH 音视频 · AVC'), findsOneWidget);
      await tap(tester, 'P2 · 返航');
      await tap(tester, '720P · HEVC');
      expect(find.text('DASH 音视频 · HEVC'), findsOneWidget);
      await tap(tester, '一起看');
      final result = selected.single;
      expect(
        (result.payload.cid, result.payload.page, result.source.quality),
        (202, 2, 64),
      );
      expect(result.source.videoUrl, endsWith('/202/hevc'));
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('500 集合集按需构建，画质始终可见，全列表可切到末尾', (tester) async {
    http().overrideResponse = (uri) =>
        uri.path.endsWith('/view') ? api(seasonDetail(500)) : null;
    await mount(tester);
    final field = tester.widget<TextField>(find.byType(TextField));
    final border = field.decoration!.border! as OutlineInputBorder;
    expect(border.borderRadius, BorderRadius.circular(24));
    await tester.enterText(find.byType(TextField), '旧关键词');
    await tester.pump();
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(field.controller!.text, isEmpty);
    await tester.enterText(find.byType(TextField), bv);
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('合集 · 第 1 / 500 集'), findsOneWidget);
    expect(find.text('播放画质').hitTestable(), findsOneWidget);
    expect(find.byType(ChoiceChip).evaluate().length, lessThan(20));
    await tap(tester, '全部选集');
    final list = tester.widget<ListView>(
      find.descendant(
        of: find.byType(Scrollbar),
        matching: find.byType(ListView),
      ),
    );
    expect(list.childrenDelegate.estimatedChildCount, 500);
    list.controller!.jumpTo(list.controller!.position.maxScrollExtent);
    await tester.pumpAndSettle();
    await tap(tester, '合集第 500 集');
    expect(find.text('合集 · 第 500 / 500 集'), findsOneWidget);
    expect(find.text('播放画质').hitTestable(), findsOneWidget);
    await tap(tester, '一起看');
    expect(
      (
        selected.single.payload.bvid,
        selected.single.payload.cid,
        selected.single.payload.page,
      ),
      (secondBv, 599, 1),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('粘贴短链直达 P2，MP4 标识与回调', (tester) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? {'text': '分享 https://b23.tv/abc'}
          : null,
    );
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    http().overrideResponse = (uri) =>
        uri.queryParameters['fnval'] == '4048' ? api({}) : null;
    await mount(tester, landscape: true);
    await tester.tap(find.byTooltip('粘贴并解析'));
    await tester.pumpAndSettle();
    expect(find.text('标准 MP4'), findsOneWidget);
    await tap(tester, '一起看');
    expect(selected.single.payload.cid, 202);
    expect(selected.single.source.audioUrl, isNull);
    expect(http().requests.any((r) => r.uri.path.endsWith('/type')), isFalse);
    expect(tester.takeException(), isNull);
  });
  testWidgets('分 P 请求失败时不可提交，重试恢复', (tester) async {
    http().overrideResponse = (uri) =>
        uri.path.endsWith('playurl') ? api({}) : null;
    await mount(tester);
    await submit(tester, 'https://www.bilibili.com/video/$bv?p=2');
    expect(find.text('当前分 P 没有可用的播放流'), findsOneWidget);
    await tap(tester, '一起看');
    expect(selected, isEmpty);
    http().overrideResponse = null;
    await tap(tester, '重试');
    await tap(tester, '一起看');
    expect(selected.single.payload.page, 2);
  });
  testWidgets('切换分 P 后丢弃旧请求，替换账号清除选择', (tester) async {
    final delayed = Completer<ResponseBody>();
    http().overrideResponse = (uri) =>
        uri.queryParameters['cid'] == '202' ? delayed.future : null;
    await mount(tester);
    await submit(tester, bv);
    await tester.tap(find.text('P2 · 返航'));
    await tester.pump();
    await tester.tap(find.text('一起看'));
    expect(selected, isEmpty);
    await tester.tap(find.text('P1 · 启程'));
    await tester.pump();
    delayed.complete(api(dash('202')));
    await tester.pumpAndSettle();
    await tap(tester, '一起看');
    expect(selected.single.source.videoUrl, contains('/101/'));
    await submit(tester, 'av170001');
    final other = BiliService(accountScope: 'b', adapter: MockHttp());
    addTearDown(other.close);
    await mount(tester, active: other);
    await tester.pumpAndSettle();
    expect(find.text('一起看'), findsNothing);
    expect(find.text('av170001'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
