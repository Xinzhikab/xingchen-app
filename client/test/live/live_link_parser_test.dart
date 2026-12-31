import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/live/douyin_live_site.dart';
import 'package:xingchen/live/huya_live_site.dart';
import 'package:xingchen/live/live_http.dart';
import 'package:xingchen/live/live_link_parser.dart';
import 'package:xingchen/live/live_site.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final ResponseBody Function(RequestOptions) reply;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => reply(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  const bili = LivePlatform.bilibili;
  const huya = LivePlatform.huya;
  const douyu = LivePlatform.douyu;
  const douyin = LivePlatform.douyin;

  final direct = LiveLinkParser(redirect: (_) => fail('直链不应发送网络请求'));
  for (final (text, platform, id) in [
    ('https://live.bilibili.com/21452505?broadcast_type=0', bili, '21452505'),
    ('分享【https://live.bilibili.com/h5/42/】', bili, '42'),
    ('快来！https://live.bilibili.com/blanc/23#room。', bili, '23'),
    ('https://m.huya.com/660000', huya, '660000'),
    ('分享 https://live.douyin.com/123🔥', douyin, '123'),
    ('虎牙直播 https://www.huya.com/abcXYZ?from=share', huya, 'abcXYZ'),
    ('http://huya.com/A1b2/', huya, 'A1b2'),
    ('https://www.douyu.com/99999', douyu, '99999'),
    ('m.douyu.com/123?share=1', douyu, '123'),
    ('看这里（https://www.douyu.com/topic/xxx?x=1&rid=99999）', douyu, '99999'),
    ('【抖音直播间】\nhttps://live.douyin.com/123456789/快来看', douyin, '123456789'),
    ('https://webcast.amemv.com/webcast/reflow/789?web_rid=123', douyin, '123'),
    ('https://live.douyin.com/?roomId=123&webRid=456', douyin, '456'),
  ]) {
    test('提取 ${platform.label} 房号 $id', () async {
      final result = await direct.resolve(LiveLinkParser.extract(text)!);
      expect(result.platform, platform);
      expect(result.roomId, id);
      expect(result.isBroadcastId, isFalse);
    });
  }

  test('房号和主播关键词留给原搜索逻辑', () {
    for (final word in ['', '42', 'abc', '主播123', 'A.B', '街头音乐现场']) {
      expect(LiveLinkParser.extract(word), isNull);
    }
  });

  test('非法域名、路径和房号都不能作为直播间或被请求', () async {
    for (final url in [
      'https://example.org/123',
      'https://live.bilibili.com.example.org/42',
      'https://www.bilibili.com/video/42',
      'https://live.bilibili.com/1/2',
      'https://www.huya.com/ab%2Fcd',
      'https://www.huya.com/abc%0a',
      'https://m.huya.com/123456789012345678901',
      'https://www.douyu.com/topic/news?rid=abc',
      'https://live.douyin.com/invalid',
      'https://bad@b23.tv/code',
      'https://b23.tv:9000/code',
      'ftp://b23.tv/code',
    ]) {
      await expectLater(
        direct.resolve(LiveLinkParser.extract(url)!),
        throwsA(isA<LiveLinkException>()),
        reason: url,
      );
    }
  });

  test('B站短链每跳只读 Location，不携带身份信息或转发响应 Cookie', () async {
    final visited = <Uri>[];
    final parser = LiveLinkParser(
      redirect: (uri) => LiveHttp.redirect(
        uri,
        adapter: _Adapter((request) {
          visited.add(request.uri);
          expect(request.followRedirects, isFalse);
          expect(request.maxRedirects, 0);
          expect(request.responseType, ResponseType.stream);
          expect(
            request.headers.keys.map((key) => key.toLowerCase()),
            isNot(anyOf(contains('cookie'), contains('authorization'))),
          );
          return ResponseBody.fromString(
            '',
            visited.length == 1 ? 302 : 307,
            headers: {
              'location': [
                visited.length == 1
                    ? '/next'
                    : 'https://live.bilibili.com/h5/543?from=app',
              ],
              'set-cookie': ['example=ignored'],
            },
          );
        }),
      ),
    );
    final link = await parser.resolve('http://b23.tv/first');
    expect(visited.map((uri) => uri.toString()), [
      'https://b23.tv/first',
      'https://b23.tv/next',
    ]);
    expect(link.platform, bili);
    expect(link.roomId, '543');
  });

  test('虎牙分享短链重定向到字母短号', () async {
    final parser = LiveLinkParser(redirect: (_) async => '//m.huya.com/Stars');
    final link = await parser.resolve('https://s.huya.com/abc');
    expect(link.platform, huya);
    expect(link.roomId, 'Stars');
  });

  test('抖音短链与移动分享区分场次 ID 和网页房号', () async {
    const raw = '【xxx的抖音直播间】正在直播 https://v.douyin.com/abcd/ 复制打开抖音';
    final parser = LiveLinkParser(
      redirect: (uri) async {
        expect(uri.toString(), 'https://v.douyin.com/abcd/');
        return 'https://webcast.amemv.com/webcast/reflow/7312345678901234567/?from=app';
      },
    );
    final link = await parser.resolve(LiveLinkParser.extract(raw)!);
    expect(link.platform, douyin);
    expect(link.roomId, '7312345678901234567');
    expect(link.isBroadcastId, isTrue);
    final mobile = await direct.resolve(
      'https://webcast.amemv.com/douyin/webcast/reflow/123/',
    );
    expect(mobile.roomId, '123');
    expect(mobile.isBroadcastId, isTrue);
    for (final key in ['roomId', 'room_id', 'room_id_str']) {
      final result = await direct.resolve('https://webcast.amemv.com/?$key=42');
      expect(result.roomId, '42');
      expect(result.isBroadcastId, isTrue);
    }
  });

  test('短链拒绝越站、降级、非标端口和用户信息，不再发送请求', () async {
    for (final next in [
      'https://b23.tv.example.org/x',
      'https://live.douyin.com/123',
      'https://v.douyin.com/link/',
      'http://live.bilibili.com/123',
      'https://live.bilibili.com:8443/123',
      'https://user@live.bilibili.com/123',
      'https://www.bilibili.com/video/BV123',
      'https://b23.tv/first',
      '',
      null,
    ]) {
      var count = 0;
      final parser = LiveLinkParser(
        redirect: (_) async {
          count++;
          return next;
        },
      );
      await expectLater(
        parser.resolve('https://b23.tv/first'),
        throwsA(isA<LiveLinkException>()),
      );
      expect(count, 1, reason: next);
    }
  });

  test('短链最多发三次请求', () async {
    var calls = 0;
    final parser = LiveLinkParser(redirect: (_) async => '/${++calls}');
    await expectLater(
      parser.resolve('https://b23.tv/start'),
      throwsA(isA<LiveLinkException>()),
    );
    expect(calls, 3);
  });

  test('虎牙字母短号请求详情并返回数字房号', () async {
    final dio = Dio()
      ..httpClientAdapter = _Adapter((request) {
        expect(request.uri.queryParameters['roomid'], 'ABC12');
        return ResponseBody.fromString(
          jsonEncode({
            'data': {
              'liveStatus': 'OFF',
              'profileInfo': {'profileRoom': 660000},
            },
          }),
          200,
        );
      });
    final site = HuyaLiveSite(dio: dio);
    expect((await site.getRoomDetail('ABC12')).roomId, '660000');
    await expectLater(site.getRoomDetail('a/b'), throwsA(isA<LiveException>()));
  });

  test('抖音移动分享只用场次号换取 web_rid，后续按网页房号取详情', () async {
    final paths = <String>[];
    final dio = Dio()
      ..httpClientAdapter = _Adapter((request) {
        paths.add(request.uri.path);
        if (request.uri.host == 'webcast.amemv.com') {
          expect(request.uri.queryParameters['room_id'], '789');
          expect(request.headers['Cookie'], isNull);
          return ResponseBody.fromString(
            jsonEncode({
              'data': {
                'room': {
                  'owner': {'web_rid': '321'},
                },
              },
            }),
            200,
          );
        }
        if (request.uri.path == '/') return ResponseBody.fromString('', 200);
        expect(request.uri.queryParameters['web_rid'], '321');
        return ResponseBody.fromString(
          jsonEncode({
            'data': {
              'data': [
                {'status': 2, 'id_str': '789'},
              ],
            },
          }),
          200,
        );
      });
    final site = DouyinLiveSite(dio: dio);
    final id = await site.resolveWebRid('789');
    expect(id, '321');
    expect((await site.getRoomDetail(id)).roomId, '789');
    expect(paths, [
      '/webcast/room/reflow/info/',
      '/',
      '/webcast/room/web/enter/',
    ]);
  });
}
