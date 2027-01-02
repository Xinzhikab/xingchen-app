import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/auth_service.dart' show NetworkLogController;
import 'package:xingchen/live/douyin_live_site.dart';
import 'package:xingchen/live/live_site.dart';

const _recommend = '/webcast/web/partition/detail/room/v2/';
const _enter = '/webcast/room/web/enter/';
const _search = '/aweme/v1/web/live/search/';
const _account = 'sessionid=fixture-account';
const _complete = '$_account; ttwid=fixture-account-visitor';
const _anonymous = 'ttwid=fixture-anonymous';

Object? _cookie(RequestOptions request) => request.headers.entries
    .where((entry) => entry.key.toLowerCase() == 'cookie')
    .firstOrNull
    ?.value;

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final FutureOr<ResponseBody> Function(RequestOptions) reply;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => reply(options);

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(Object body) =>
    ResponseBody.fromString(jsonEncode(body), 200);

ResponseBody _reply(RequestOptions request, {bool fallbackStream = false}) {
  switch (request.uri.path) {
    case '/':
      return ResponseBody.fromString(
        '<html>Live</html>',
        200,
        headers: {
          'set-cookie': ['$_anonymous; Secure; HttpOnly; Path=/'],
        },
      );
    case _recommend:
      return _json({
        'data': {'data': <Object>[]},
      });
    case _search:
      return _json({'data': <Object>[]});
    case _enter:
      return _json({
        'data': {
          'data': [
            {
              'id_str': '789',
              'status': 2,
              'stream_url': {
                if (fallbackStream)
                  'hls_pull_url': 'https://cdn.example/stream.m3u8'
                else
                  'hls_pull_url_map': {'hd': 'https://cdn.example/stream.m3u8'},
              },
            },
          ],
        },
      });
    case '/webcast/room/reflow/info/':
      return _json({
        'data': {
          'room': {'web_rid': '123'},
        },
      });
    default:
      fail(
        'Unexpected fixture request: ${request.uri.host}${request.uri.path}',
      );
  }
}

Dio _dio(FutureOr<ResponseBody> Function(RequestOptions) reply) =>
    Dio()..httpClientAdapter = _Adapter(reply);

void main() {
  test('推荐、详情、搜索均复用完整用户 Cookie，跳过首页且不缓存账户', () async {
    var cookie = _complete;
    final requests = <RequestOptions>[];
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (_) => {'Cookie': cookie},
    );

    await site.getRecommendRooms();
    await site.getRoomDetail('123');
    await site.searchRooms('音乐');
    expect(requests.map((request) => request.uri.path), [
      _recommend,
      _enter,
      _search,
    ]);
    expect(requests.map(_cookie), everyElement(_complete));
    expect(requests.every((request) => !request.followRedirects), isTrue);

    cookie = 'sessionid=fixture-next; ttwid=fixture-next-visitor';
    await site.searchRooms('音乐');
    expect(_cookie(requests.last), cookie);
  });

  test('不含 ttwid 的用户 Cookie 只在直播端点补拼匿名访客，搜索保留原值', () async {
    final requests = <RequestOptions>[];
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (_) => const {'Cookie': _account},
    );

    await Future.wait([site.getRecommendRooms(), site.getRoomDetail('123')]);
    await site.searchRooms('音乐');
    expect(requests.where((request) => request.uri.path == '/'), hasLength(1));
    for (final request in requests) {
      expect(_cookie(request), switch (request.uri.path) {
        '/' => null,
        _search => _account,
        _ => '$_account; $_anonymous',
      });
    }
  });

  test('匿名访客已缓存时优先使用账户 ttwid，且不重复补拼', () async {
    var headers = <String, String>{};
    final requests = <RequestOptions>[];
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (_) => headers,
    );
    await site.getRecommendRooms();
    headers = {'Cookie': _complete};
    await site.getRoomDetail('123');
    expect(_cookie(requests.last), _complete);
    expect(requests.where((request) => request.uri.path == '/'), hasLength(1));
  });

  test('回调按实际 API URL 读取，搜索账户不能替直播端点跳过访客初始化', () async {
    final requests = <RequestOptions>[];
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (url) => {
        if (url.host == 'www.douyin.com' && url.path == _search)
          'Cookie': _complete,
      },
    );
    await site.getRecommendRooms();
    await site.getRoomDetail('123');
    await site.searchRooms('音乐');
    expect(requests.map(_cookie), [null, _anonymous, _anonymous, _complete]);
  });

  for (final fallbackStream in [false, true]) {
    test('移动转房接口、首页与 CDN 不接收用户凭据（fallback=$fallbackStream）', () async {
      final requests = <RequestOptions>[];
      final site = DouyinLiveSite(
        dio: _dio((request) {
          requests.add(request);
          return _reply(request, fallbackStream: fallbackStream);
        }),
        // Deliberately broad callback: the site must enforce its own boundary.
        localHeaders: (_) => const {
          'Cookie': _account,
          'Authorization': 'fixture-other-header',
        },
      );
      final id = await site.resolveWebRid('789');
      final room = await site.getRoomDetail(id);
      final qualities = await site.getPlayQualities(room);
      final stream = await site.getPlayUrls(room, qualities.single);

      expect(requests.first.uri.host, 'webcast.amemv.com');
      expect(_cookie(requests.first), isNull);
      expect(_cookie(requests[1]), isNull);
      expect(_cookie(requests.last), '$_account; $_anonymous');
      expect(stream.urls, ['https://cdn.example/stream.m3u8']);
      expect(
        stream.headers.keys.map((key) => key.toLowerCase()),
        isNot(anyOf(contains('cookie'), contains('authorization'))),
      );
      expect(
        requests.any((request) => request.headers.containsKey('Authorization')),
        isFalse,
      );
    });
  }

  for (final initiallyComplete in [false, true]) {
    test('退登后回到匿名 ttwid 且搜索不携带账户（完整 Cookie=$initiallyComplete）', () async {
      var loggedIn = true;
      final requests = <RequestOptions>[];
      final site = DouyinLiveSite(
        dio: _dio((request) {
          requests.add(request);
          return _reply(request);
        }),
        localHeaders: (_) => {
          if (loggedIn) 'Cookie': initiallyComplete ? _complete : _account,
        },
      );
      await site.getRecommendRooms();
      loggedIn = false;
      await site.getRoomDetail('123');
      await site.searchRooms('音乐');
      await site.getRecommendRooms();

      expect(
        requests.where((request) => request.uri.path == '/'),
        hasLength(1),
      );
      expect(_cookie(requests[requests.length - 3]), _anonymous);
      expect(_cookie(requests[requests.length - 2]), isNull);
      expect(_cookie(requests.last), _anonymous);
    });
  }

  test('访客初始化期间退登不会发送之前的用户 Cookie', () async {
    var loggedIn = true;
    final started = Completer<void>();
    final resume = Completer<void>();
    final requests = <RequestOptions>[];
    final site = DouyinLiveSite(
      dio: _dio((request) async {
        requests.add(request);
        if (request.uri.path == '/') {
          started.complete();
          await resume.future;
        }
        return _reply(request);
      }),
      localHeaders: (_) => {if (loggedIn) 'Cookie': _account},
    );
    final pending = site.getRecommendRooms();
    await started.future;
    loggedIn = false;
    resume.complete();
    await pending;
    expect(requests.map(_cookie), [null, _anonymous]);
  });

  for (final entry in <String, String>{
    '空值': '',
    '空格': '   ',
    '回车': '$_complete\rInjected=fixture',
    '换行': '$_complete\nInjected=fixture',
    '制表符': '$_complete\t',
    'NUL': '$_complete\x00',
    'DEL': '$_complete\x7f',
    'C1': '$_complete\u0085',
  }.entries) {
    test('拒绝非法 Cookie：${entry.key}，直播回退匿名且搜索不带 Cookie', () async {
      final requests = <RequestOptions>[];
      final site = DouyinLiveSite(
        dio: _dio((request) {
          requests.add(request);
          return _reply(request);
        }),
        localHeaders: (_) => {'Cookie': entry.value},
      );
      await site.getRecommendRooms();
      await site.searchRooms('音乐');
      expect(requests.map(_cookie), [null, _anonymous, null]);
    });
  }

  test('相似键名与 Cookie 值里的 ttwid 子串不能跳过匿名初始化', () async {
    final requests = <RequestOptions>[];
    const cookie = 'not_ttwid=fixture; sessionid=prefix-ttwid=fixture';
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (_) => const {'Cookie': cookie},
    );
    await site.getRecommendRooms();
    expect(requests.map(_cookie), [null, '$cookie; $_anonymous']);
  });

  test('账户请求不跟随重定向，错误信息不暴露用户 Cookie', () async {
    final logs = NetworkLogController.instance;
    logs.clear();
    addTearDown(logs.clear);
    var requests = 0;
    final site = DouyinLiveSite(
      dio: _dio((request) {
        requests++;
        expect(request.followRedirects, isFalse);
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['https://cdn.example/stream.m3u8'],
          },
        );
      }),
      localHeaders: (_) => const {'Cookie': _complete},
    );
    await expectLater(
      site.getRecommendRooms(),
      throwsA(
        isA<LiveException>()
            .having((error) => error.code, 'code', LiveError.verification)
            .having(
              (error) => error.toString(),
              'message',
              isNot(contains(_account)),
            ),
      ),
    );
    expect(requests, 1);
    expect(logs.entries, isNotEmpty);
    expect(
      logs.entries.map((entry) => entry.message),
      everyElement(isNot(contains('fixture-account'))),
    );
  });

  test('注册表回调独立分发给 B 站与抖音，匿名默认调用保持兼容', () async {
    final requests = <RequestOptions>[];
    final biliCallbacks = <Uri>[];
    final douyinCallbacks = <Uri>[];
    final registry = LiveSiteRegistry.defaults(
      dio: _dio((request) {
        requests.add(request);
        if (request.uri.host == 'api.live.bilibili.com') {
          return _json({
            'data': {'list': <Object>[]},
          });
        }
        return _reply(request);
      }),
      localHeaders: (uri) {
        biliCallbacks.add(uri);
        return {'Cookie': 'SESSDATA=fixture-bili'};
      },
      douyinLocalHeaders: (uri) {
        douyinCallbacks.add(uri);
        return {'Cookie': _complete};
      },
    );
    await registry[LivePlatform.bilibili].getRecommendRooms();
    await registry[LivePlatform.douyin].getRecommendRooms();
    await registry[LivePlatform.douyin].searchRooms('音乐');
    expect(requests.map(_cookie), [
      'SESSDATA=fixture-bili',
      _complete,
      _complete,
    ]);
    expect(biliCallbacks.map((uri) => uri.host), ['api.live.bilibili.com']);
    expect(
      douyinCallbacks.map((uri) => uri.host),
      everyElement(anyOf('live.douyin.com', 'www.douyin.com')),
    );

    requests.clear();
    final anonymous = LiveSiteRegistry.defaults(
      dio: _dio((request) {
        requests.add(request);
        return _reply(request);
      }),
      localHeaders: (_) => fail('B站回调不能作为缺省的抖音回调'),
    );
    await anonymous[LivePlatform.douyin].getRecommendRooms();
    expect(requests.map(_cookie), [null, _anonymous]);
  });
}
