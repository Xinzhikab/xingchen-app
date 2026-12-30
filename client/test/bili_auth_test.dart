import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/bilibili/bili_auth.dart';
import 'package:xingchen/bilibili/bili_account.dart';
import 'package:xingchen/bilibili/bili_models.dart';
import 'package:xingchen/bilibili/bili_qr.dart';
import 'package:xingchen/bilibili/bili_watch_page.dart';
import 'package:xingchen/live/live_hub_page.dart';
import 'package:xingchen/live/live_site.dart';

class _Api implements HttpClientAdapter {
  final paths = <String>[];
  int state = 86101;
  Completer<void>? wait;
  bool byRedirect = false;
  @override
  Future<ResponseBody> fetch(
    RequestOptions r,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    expect(r.followRedirects, isFalse);
    final path = r.uri.pathSegments.last;
    paths.add(path);
    final headers = <String, List<String>>{
      'content-type': ['application/json'],
    };
    if (path == 'nav') {
      expect(r.uri.host, 'api.bilibili.com');
      expect(r.headers.containsKey('Cookie'), isTrue);
      await wait?.future;
    } else {
      expect(r.uri.host, 'passport.bilibili.com');
      expect(r.headers.containsKey('Cookie'), isFalse);
    }
    if (path == 'poll' && !byRedirect) {
      headers['set-cookie'] = [
        'SESSDATA=fixture; Path=/; HttpOnly',
        'bili_jct=mock; Path=/',
        'DedeUserID=99; Path=/',
        'irrelevant=ignored',
      ];
    }
    final data = switch (path) {
      'generate' => {
        'url': 'https://passport.bilibili.com/test',
        'qrcode_key': 'fixture',
      },
      'poll' => {
        'code': state,
        if (byRedirect) 'url': 'https://www.bilibili.com/?SESSDATA=fixture&bili_jct=mock&DedeUserID=99',
      },
      'nav' => {'isLogin': true, 'mid': 99, 'uname': '星光'},
      _ => throw StateError('unexpected request'),
    };
    return ResponseBody.fromString(
      jsonEncode({'code': 0, 'data': data}),
      200,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

class _Site extends Fake implements LiveSite {
  _Site(this.platform);
  @override
  final LivePlatform platform;
  @override
  List<LiveCategory> get categories => [];
  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async => const LiveRoomPage([], hasMore: false);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const vault = MethodChannel('xingchen/bili');
  final play = Uri.https('api.bilibili.com', '/x/player/wbi/playurl');
  String? stored;
  bool clearFails = false;
  late _Api api;
  late BiliAuth auth;
  setUp(() async {
    api = _Api();
    auth = BiliAuth(adapter: api);
    stored = null;
    clearFails = false;
    messenger.setMockMethodCallHandler(vault, (call) async {
      if (call.method == 'read') return stored;
      if (call.method == 'write') stored = call.arguments;
      if (call.method == 'clear') {
        if (clearFails) throw PlatformException(code: 'CLEAR_FAILED');
        stored = null;
      }
      return null;
    });
    await auth.bind('one');
  });
  tearDown(() => messenger.setMockMethodCallHandler(vault, null));

  test('二维码与独立编码器的版本 8-L、掩码 0 字节矩阵一致', () {
    final matrix = biliQrMatrix('https://passport.bilibili.com/test');
    expect(
      sha256.convert([
        for (final row in matrix)
          for (final bit in row) bit ? 1 : 0,
      ]).toString(),
      '0cceddd442044ff32e6f9f4b4025cfd15db566d98efec2be93f17df458f3471f',
    );
    expect(() => biliQrMatrix('a' * 193), throwsFormatException);
  });

  for (final redirect in [false, true]) {
    test('扫码轮询、官方 API 白名单、恢复与换号隔离 (callback=$redirect)', () async {
      api.byRedirect = redirect;
      final qr = await auth.generate();
      expect(await auth.poll(qr), BiliPoll.waiting);
      api.state = 86090;
      expect(await auth.poll(qr), BiliPoll.scanned);
      api.state = 0;
      expect(await auth.poll(qr), BiliPoll.confirmed);
      expect(auth.nickname, '星光');
      expect(api.paths, ['generate', 'poll', 'poll', 'poll', 'nav']);
      final headers = auth.apiHeaders;
      expect(
        headers(play)['Cookie']!.split('; ').map((e) => e.split('=').first),
        ['SESSDATA', 'bili_jct', 'DedeUserID'],
      );
      for (final path in [
        '/x/player/wbi/playurl',
        '/x/web-interface/view',
        '/x/web-interface/wbi/search/type',
        '/x/web-interface/nav',
      ]) {
        expect(
          headers(Uri.https('api.bilibili.com:443', path, {'p': '1'})),
          headers(play),
        );
      }
      for (final path in [
        '/xlive/web-room/v2/index/getRoomPlayInfo',
        '/xlive/web-room/v1/index/getDanmuInfo',
      ]) {
        expect(
          headers(Uri.https('api.live.bilibili.com', path)).isNotEmpty,
          isTrue,
        );
      }
      for (final uri in [
        play.replace(host: 'api.bilibili.com.invalid'),
        play.replace(host: 'example.org'),
        play.replace(host: 'www.bilibili.com'),
        play.replace(userInfo: 'user'),
        play.replace(path: '/x/web-interface/nav/'),
        play.replace(path: '/x/frontend/finger/spi'),
        play.replace(scheme: 'http'),
        play.replace(host: 'cdn.bilivideo.com'),
        play.replace(port: 8443),
        play.replace(path: '/x/other'),
      ]) {
        expect(headers(uri).isEmpty, isTrue);
      }
      final restored = BiliAuth(adapter: api);
      await restored.bind('one');
      expect(restored.nickname, '星光');
      final other = BiliAuth(adapter: api);
      await other.bind('two');
      expect(other.nickname, isNull);
      expect(stored == null, isTrue);
      await auth.bind('two');
      await auth.manual('test-value');
      expect(headers(play).isEmpty, isTrue);
      expect(auth.apiHeaders(play).isNotEmpty, isTrue);
      await auth.logout();
      expect(stored == null, isTrue);
      expect(auth.apiHeaders(play).isEmpty, isTrue);
    });
  }

  test('同账号换房、备用入口、重启和重新登录保留本机绑定，主动退出删除', () async {
    const scope = '["https://xc-smoke.xzkb0703.xyz","one"]';
    await auth.bind(scope);
    await auth.manual('test-value');
    final gen = auth.accountGeneration;
    await auth.bind(scope);
    await auth.bind('["https://watch.xzkb0703.xyz","one"]');
    expect(auth.accountGeneration, gen);
    expect(auth.isLoggedIn, isTrue);
    final old = auth.apiHeaders;
    auth.detach();
    expect(old(play), isEmpty);
    expect(stored, isNotNull);
    final restored = BiliAuth(adapter: api);
    await restored.bind(scope);
    expect(restored.nickname, '星光');
    await restored.logout(detach: true);
    expect(stored, isNull);
  });

  test('清理失败立即清除内存 Cookie，并向上报告失败', () async {
    await auth.manual('test-value');
    expect(auth.apiHeaders(play), isNotEmpty);

    clearFails = true;
    await expectLater(auth.logout(detach: true), throwsA(isA<BiliException>()));
    expect(auth.nickname, isNull);
    expect(auth.apiHeaders(play), isEmpty);
    expect(auth.available, isFalse);
    expect(stored, isNotNull);
  });

  test('清理失败后再次绑定先重试清理，不恢复旧 Cookie', () async {
    await auth.manual('test-value');
    expect(auth.apiHeaders(play), isNotEmpty);

    clearFails = true;
    await expectLater(auth.bind('two'), throwsA(isA<BiliException>()));
    expect(auth.nickname, isNull);
    expect(auth.apiHeaders(play), isEmpty);
    expect(auth.available, isTrue);
    expect(stored, isNotNull);

    clearFails = false;
    await auth.bind('two');
    expect(stored, isNull);
    expect(auth.nickname, isNull);
    expect(auth.apiHeaders(play), isEmpty);
    await auth.manual('new-value');
    expect(auth.apiHeaders(play), isNotEmpty);
  });

  test('过期、输入异常、晚到的验证结果不能重新登录', () async {
    final qr = await auth.generate();
    api.state = 86038;
    expect(await auth.poll(qr), BiliPoll.expired);
    await expectLater(auth.manual('bad\nvalue'), throwsA(isA<BiliException>()));
    api.wait = Completer();
    final pending = auth.manual('fixture');
    while (!api.paths.contains('nav')) {
      await Future<void>.delayed(Duration.zero);
    }
    await auth.logout(detach: true);
    await auth.bind('one');
    api.wait!.complete();
    await expectLater(pending, throwsA(isA<BiliException>()));
    expect(stored == null, isTrue);
    expect(auth.nickname, isNull);
  });

  testWidgets('视频页扫码确认、直播页共享昵称并退出', (tester) async {
    auth = BiliAuth(adapter: api);
    await auth.bind('one');
    final service = auth.service();
    addTearDown(service.close);
    await tester.pumpWidget(
      MaterialApp(
        home: BiliWatchPage(
          service: service,
          auth: auth,
          onSelectVideo: (_) {},
        ),
      ),
    );
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
    expect(api.paths, ['generate']);
    expect(find.text('复制扫码链接'), findsOneWidget);
    expect(find.text('手动登录'), findsOneWidget);
    api.state = 0;
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('星光'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: LiveHubPage(
          auth: auth,
          registry: LiveSiteRegistry(LivePlatform.values.map(_Site.new)),
          onPlayLive: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(BiliAccount), findsOneWidget);
    expect(find.text('星光'), findsOneWidget);
    for (final platform in [
      LivePlatform.douyin,
      LivePlatform.huya,
      LivePlatform.douyu,
    ]) {
      await tester.tap(find.text(platform.label));
      await tester.pumpAndSettle();
      expect(find.byType(BiliAccount), findsNothing);
      expect(find.text('退出 B站登录'), findsNothing);
    }
    await tester.tap(find.text(LivePlatform.bilibili.label));
    await tester.pumpAndSettle();
    expect(find.byType(BiliAccount), findsOneWidget);
    expect(find.text('星光'), findsOneWidget);
    await tester.tap(find.text('退出 B站登录'));
    await tester.pumpAndSettle();
    expect(find.text('扫码登录解锁原画'), findsOneWidget);
  });
}
