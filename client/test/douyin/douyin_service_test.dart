import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/auth_service.dart' show NetworkLogController;
import 'package:xingchen/douyin/douyin_models.dart';
import 'package:xingchen/douyin/douyin_service.dart';
import 'package:xingchen/video_log.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('分享页 ROUTER_DATA / RENDER_DATA 与详情 JSON 完整解析', () async {
    final video = videoJson();
    final fixtures = [
      routerPage(video),
      '<script id="RENDER_DATA">${Uri.encodeComponent(jsonEncode({
        'aweme': {'detail': video},
      }))}</script>',
      '<script id="_ROUTER_DATA">${jsonEncode({'aweme_detail': video})}</script>',
    ];
    for (final html in fixtures) {
      final adapter = FakeAdapter((_) => body(html));
      final service = DouyinService(
        adapter: adapter,
        localHeaders: (_) => {'Cookie': 'sessionid=fixture'},
      );
      final detail = await service.fetchVideoDetail(videoId);
      expect(detail.title, '合成作品');
      expect(detail.author, '合成作者');
      expect(detail.durationSec, 16);
      expect(detail.cover, 'https://image.example/cover.jpg');
      expect(detail.sources, hasLength(4));
      expect(
        detail.sources.map((s) => s.url),
        contains('https://media.example/play/video.mp4'),
      );
      expect(detail.sources.every((s) => s.url.startsWith('https://')), isTrue);
      expect(detail.sources.where((s) => s.bitrate == 2000), hasLength(2));
      final request = adapter.requests.single;
      expect(request.followRedirects, isFalse);
      expect(request.headers['Cookie'], 'sessionid=fixture');
      expect(request.headers['User-Agent'], contains('iPhone'));
      final party = service.toPartySource(detail, detail.sources.first);
      expect(party.networkUrl, detail.sources.first.url);
      expect(party.networkReferer, 'https://www.douyin.com/');
      expect(jsonEncode(party.fields), isNot(contains('sessionid')));
      service.close();
    }
  });
  test('分享页无直链/HTML 拦截/解析失败后携本机 Cookie 回退详情', () async {
    for (final share in [
      '<html>验证</html>',
      routerPage(videoJson(sources: false)),
      '<script id="RENDER_DATA">%invalid</script>',
    ]) {
      final adapter = FakeAdapter(
        (r) => r.uri.host == 'www.iesdouyin.com'
            ? body(share)
            : body({'aweme_detail': videoJson()}),
      );
      final service = DouyinService(
        adapter: adapter,
        localHeaders: (_) => {'Cookie': 'ttwid=fixture'},
      );
      final detail = await service.fetchVideoDetail(videoId);
      expect(detail.sources, isNotEmpty);
      expect(adapter.requests, hasLength(2));
      expect(adapter.requests.last.uri.queryParameters['aweme_id'], videoId);
      expect(
        adapter.requests.every((r) => r.headers['Cookie'] == 'ttwid=fixture'),
        isTrue,
      );
      service.close();
    }
  });
  test('短链逐跳校验、相对跳转、HEAD 不支持时 GET、无需 Cookie', () async {
    final adapter = FakeAdapter((r) {
      expect(r.headers.containsKey('Cookie'), isFalse);
      expect(r.followRedirects, isFalse);
      if (r.method == 'HEAD' && r.uri.path == '/start') {
        return body('', status: 405);
      }
      return r.uri.path == '/start' ? redirect('/next') : redirect(videoUrl);
    });
    final service = DouyinService(
      adapter: adapter,
      localHeaders: (_) => {'Cookie': 'must-not-leak'},
    );
    expect(
      await service.resolveShortLink('https://v.douyin.com/start'),
      videoId,
    );
    expect(adapter.requests.map((r) => r.method), ['HEAD', 'GET', 'HEAD']);
    service.close();
  });
  test('拒绝越域、降级、凭据、非标准端口、循环与超过五跳；直播给明确提示', () async {
    for (final destination in [
      'https://evil.test/private',
      'http://www.douyin.com/video/$videoId',
      'https://secret@www.douyin.com/video/$videoId',
      'https://www.douyin.com:8443/video/$videoId',
      'https://v.douyin.com/start',
      'https://live.douyin.com/123',
      'https://webcast.amemv.com/123',
    ]) {
      final adapter = FakeAdapter((_) => redirect(destination));
      final service = DouyinService(adapter: adapter);
      await expectLater(
        service.resolveShortLink('https://v.douyin.com/start'),
        throwsA(
          isA<DouyinException>().having(
            (e) => e.message,
            'message',
            destination.contains('live.') || destination.contains('webcast.')
                ? douyinLiveLinkMessage
                : isNot(contains('secret')),
          ),
        ),
      );
      expect(adapter.requests, hasLength(1));
      service.close();
    }
    var hop = 0;
    final adapter = FakeAdapter(
      (_) => redirect('https://v.douyin.com/${++hop}'),
    );
    final service = DouyinService(adapter: adapter);
    await expectLater(
      service.resolveShortLink('https://v.douyin.com/start'),
      throwsA(isA<DouyinException>()),
    );
    expect(adapter.requests, hasLength(5));
    service.close();
  });
  test('搜索需登录、正常列表去重与风控提示，不信任服务端错误正文', () async {
    final adapter = FakeAdapter(
      (_) => body({
        'status_code': 0,
        'data': [
          {'aweme_info': videoJson()},
          {'aweme_info': videoJson()},
          {'aweme_info': videoJson(id: otherId)},
        ],
      }),
    );
    final guest = DouyinService(adapter: adapter);
    await expectLater(
      guest.searchVideos('风景'),
      throwsA(
        isA<DouyinException>().having(
          (e) => e.message,
          'hint',
          contains('Cookie'),
        ),
      ),
    );
    expect(adapter.requests, isEmpty);
    final service = DouyinService(
      adapter: adapter,
      localHeaders: (_) => {'Cookie': 'fixture'},
    );
    expect((await service.searchVideos('风景')).map((r) => r.awemeId), [
      videoId,
      otherId,
    ]);
    expect(adapter.requests.single.uri.queryParameters['keyword'], '风景');
    guest.close();
    service.close();
    for (final response in [
      body({'status_code': 9, 'status_msg': 'sessionid=hidden'}),
      body('<html>risk</html>'),
      body('', status: 403),
    ]) {
      final api = FakeAdapter((_) => response);
      final client = DouyinService(
        adapter: api,
        localHeaders: (_) => {'Cookie': 'fixture'},
      );
      await expectLater(
        client.searchVideos('风景'),
        throwsA(
          isA<DouyinException>().having(
            (e) => e.message,
            'sanitized',
            isNot(contains('hidden')),
          ),
        ),
      );
      client.close();
    }
  });
  test('异常与诊断完全脱敏；账号过期与关闭后迟到结果不得发布', () async {
    VideoLog.instance.clear();
    NetworkLogController.instance.clear();
    const secret = 'sessionid=PRIVATE-SYNTHETIC';
    final adapter = FakeAdapter(
      (r) => throw DioException(
        requestOptions: r,
        message: '$secret https://secret.example/?cookie=$secret',
      ),
    );
    final service = DouyinService(
      adapter: adapter,
      localHeaders: (_) => {'Cookie': secret},
    );
    await expectLater(
      service.fetchVideoDetail(videoId),
      throwsA(
        isA<DouyinException>().having(
          (e) => e.message,
          'sanitized',
          isNot(contains(secret)),
        ),
      ),
    );
    expect(VideoLog.instance.entries, isNotEmpty);
    expect(
      VideoLog.instance.entries.map((e) => e.message).join(),
      isNot(contains(secret)),
    );
    expect(
      NetworkLogController.instance.entries.map((e) => e.message).join(),
      isNot(contains('secret.example')),
    );
    service.close();
    final pending = Completer<ResponseBody>(), started = Completer<void>();
    var current = true;
    final delayed = FakeAdapter((_) {
      started.complete();
      return pending.future;
    });
    final scoped = DouyinService(adapter: delayed, isCurrent: () => current);
    final future = scoped.fetchVideoDetail(videoId);
    final failed = expectLater(future, throwsA(isA<DouyinException>()));
    await started.future;
    current = false;
    pending.complete(body(routerPage(videoJson())));
    await failed;
    expect(delayed.requests, hasLength(1));
    scoped.close();
    await expectLater(
      scoped.fetchVideoDetail(videoId),
      throwsA(isA<DouyinException>()),
    );
  });
  test('只接受指定作品，非法媒体 URL 不进入播放源', () {
    expect(
      DouyinService.parseDetailJson({
        'aweme_detail': videoJson(id: otherId),
      }, videoId),
      isNull,
    );
    final video = videoJson(sources: false);
    video['video'] = {
      'play_addr': {
        'url_list': [
          'file:///tmp/no',
          'http://192.168.1.1/no',
          'https://user:password@cdn.example/no',
          'javascript:alert(1)',
          'https://cdn.example/video.mp4?sessionid=synthetic',
        ],
      },
    };
    expect(DouyinService.parseDetailJson(video, videoId)!.sources, isEmpty);
    final privateTitle = videoJson()..['desc'] = 'sessionid=synthetic-private';
    expect(DouyinService.parseDetailJson(privateTitle, videoId)!.title, '抖音作品');
    expect(
      DouyinService.parseSharePage(
        '<script>window._ROUTER_DATA = {"desc":"{broken"</script>',
        videoId,
      ),
      isNull,
    );
  });
}
