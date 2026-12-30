import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/live/bilibili_live_danmaku.dart';
import 'package:xingchen/live/live_http.dart';
import 'package:xingchen/live/douyu_live_danmaku.dart';
import 'package:xingchen/live/huya_live_danmaku.dart';
import 'package:xingchen/live/live_hub_page.dart';
import 'package:xingchen/live/live_site.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.reply);
  final Object Function(RequestOptions) reply;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final result = reply(options);
    if (result is ResponseBody) return result;
    if (result is int) return ResponseBody.fromString('', result);
    return ResponseBody.fromString(
      result is String ? result : jsonEncode(result),
      200,
    );
  }

  @override
  void close({bool force = false}) {}
}

Dio _mock(Object Function(RequestOptions) reply) =>
    Dio()..httpClientAdapter = _Adapter(reply);
Matcher _error(LiveError code) =>
    throwsA(isA<LiveException>().having((e) => e.code, 'code', code));

Json _play(String qn) {
  Json format(String ext) => {
    'format_name': ext,
    'codec': [
      {
        'current_qn': qn,
        'accept_qn': [10000, 250],
        'base_url': '/room.$ext',
        'url_info': [
          {'host': 'http://cdn.test', 'extra': '?order=1'},
          {'host': 'https://secure.test', 'extra': '?order=2&x=a%2Bb'},
          {'host': 'file:///tmp'},
          {'host': 'https://secure.test', 'extra': '?order=2&x=a%2Bb'},
        ],
      },
    ],
  };
  return {
    'data': {
      'playurl_info': {
        'playurl': {
          'g_qn_desc': [
            {'qn': 10000, 'desc': '原画'},
            {'qn': 250, 'desc': '超清'},
            {'qn': 80, 'desc': '流畅'},
          ],
          'stream': [
            {
              'format': [format('flv')],
            },
            {
              'format': [format('m3u8')],
            },
          ],
        },
      },
    },
  };
}

void _biliTests() {
  test('推荐、分区、关键词、短号转真实房间、画质及 HLS/FLV 多线路', () async {
    final calls = <RequestOptions>[];
    final row = {
      'roomid': 7,
      'uname': '主播',
      'title': '<em>游戏</em> &amp; 音乐',
      'cover': '//img.test/a',
      'online': 500,
      'area_v2_id': 3,
      'area_v2_name': '音乐',
      'area_v2_parent_id': 1,
    };
    final dio = _mock((r) {
      calls.add(r);
      return switch (r.uri.pathSegments.last) {
        'getRoomList' => {
          'data': {
            'count': 80,
            'list': [row],
          },
        },
        'type' => {
          'data': {
            'result': {
              'live_room': [row],
            },
            'numPages': 1,
          },
        },
        'room_init' => {
          'data': {'room_id': 789, 'live_status': 1},
        },
        'get_info' => {
          'data': {'title': '演出', 'description': '<p>简介</p>'},
        },
        'get_anchor_in_room' => {
          'data': {
            'info': {'uname': '歌手'},
          },
        },
        'getRoomPlayInfo' => _play(r.uri.queryParameters['qn']!),
        _ => 404,
      };
    });
    final site = LiveSiteRegistry.defaults(
      dio: dio,
      localHeaders: (uri) => {
        if (uri.path.endsWith('/getRoomPlayInfo'))
          'Cookie': 'local-only-marker',
      },
    )[LivePlatform.bilibili];
    final page = await site.getRecommendRooms();
    expect(page.hasMore, isTrue);
    final item = page.items.single;
    expect(
      [item.roomId, item.title, item.anchor, item.online, item.cover],
      ['7', '游戏 & 音乐', '主播', 500, 'https://img.test/a'],
    );
    await site.getRecommendRooms(page: 2, category: item.category);
    expect(calls.last.uri.queryParameters, containsPair('area_id', '3'));
    expect(calls.last.uri.queryParameters, containsPair('parent_area_id', '1'));
    final search = await site.searchRooms('音 乐');
    expect(calls.last.uri.queryParameters['keyword'], '音 乐');
    expect(search.items.single.title, item.title);
    expect(search.hasMore, isFalse);
    final room = await site.getRoomDetail('7');
    expect(
      [room.roomId, room.title, room.isLive, room.anchor, room.description],
      ['789', '演出', true, '歌手', '简介'],
    );
    expect(room.danmakuParams['id'], '789');
    expect(
      calls
          .where((r) => r.uri.path.endsWith('get_info'))
          .single
          .queryParameters['room_id'],
      '789',
    );
    final qualities = await site.getPlayQualities(room);
    expect(calls.last.uri.queryParameters['qn'], '10000');
    expect(qualities.map((q) => q.name), ['原画', '超清']);
    final result = await site.getPlayUrls(room, qualities.last);
    expect(calls.last.uri.queryParameters, containsPair('qn', '250'));
    expect(result.urls, [
      'https://secure.test/room.flv?order=2&x=a%2Bb',
      'https://secure.test/room.m3u8?order=2&x=a%2Bb',
      'http://cdn.test/room.flv?order=1',
      'http://cdn.test/room.m3u8?order=1',
    ]);
    for (final call in calls) {
      expect(
        call.headers.containsKey('Cookie'),
        call.path.endsWith('/getRoomPlayInfo'),
      );
      expect(call.followRedirects, isFalse);
    }
    expect(result.headers.containsKey('Cookie'), isFalse);
    expect(result.headers['Referer'], 'https://live.bilibili.com/');
    expect(result.headers['User-Agent'], isNotEmpty);
    expect(site.supportsDanmaku, isTrue);
    await site.createDanmakuClient(room)!.close();
  });

  test('访客画质降级时默认选可用清晰度，不误标原画', () async {
    final site = LiveSiteRegistry.defaults(
      dio: _mock((_) => _play('250')),
    )[LivePlatform.bilibili];
    const room = LiveRoomDetail(
      platform: LivePlatform.bilibili,
      roomId: '1',
      title: '',
      anchor: '',
      isLive: true,
    );
    expect((await site.getPlayQualities(room)).single.id, '250');
    await expectLater(
      site.getPlayUrls(room, const LivePlayQuality('10000', '原画')),
      _error(LiveError.unavailable),
    );
  });

  test('拒绝非 HTTP(S)、空主机、凭据、空白与畸形地址', () {
    for (final url in [
      'file:///a',
      'rtmp://cdn.test',
      'javascript:x',
      'https:///file',
      'https://x y',
      'https://a@b',
      '//a',
      'https://a:99999/x',
    ]) {
      expect(() => LivePlayUrl([url], {}), _error(LiveError.unavailable));
    }
  });

  test('播放头拒绝 CRLF、控制字符和非法字段名，合法头保留不可变副本', () {
    const lines = ['https://media.test/stream'];
    for (final control in [
      '\r',
      '\n',
      '\r\n',
      '\x00',
      '\t',
      '\x1f',
      '\x7f',
      '\x85',
      '\u2028',
    ]) {
      for (final fields in [
        {'X-Test${control}Field': 'ok'},
        {'Referer': 'https://media.test/${control}X-Test: injected'},
        {'User-Agent': 'agent$control'},
      ]) {
        expect(() => LivePlayUrl(lines, fields), _error(LiveError.format));
      }
    }
    for (final key in ['', 'Bad Name', 'Bad:Name']) {
      expect(() => LivePlayUrl(lines, {key: 'ok'}), _error(LiveError.format));
    }
    final headers = {
      'User-Agent': 'App/1.0 (Android)',
      'Referer': 'https://media.test/',
    };
    final source = LivePlayUrl(lines, headers);
    headers['Referer'] = 'changed';
    expect(source.headers['Referer'], 'https://media.test/');
    expect(() => source.headers.clear(), throwsUnsupportedError);
  });
}

class _Socket extends Stream<dynamic> implements WebSocket {
  final input = StreamController<dynamic>.broadcast();
  final sent = <List<int>>[];
  int closes = 0;
  @override
  void add(dynamic data) => sent.add(data as List<int>);
  @override
  Future<void> close([int? code, String? reason]) async {
    closes++;
    await input.close();
  }

  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// Redirect the HTTP upgrade to loopback while keeping the production dialer.
class _LoopbackHttpOverrides extends HttpOverrides {
  _LoopbackHttpOverrides(this.endpoint);
  final Uri endpoint;

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LoopbackHttpClient(super.createHttpClient(context), endpoint);
}

class _LoopbackHttpClient extends Fake implements HttpClient {
  _LoopbackHttpClient(this.delegate, this.endpoint);
  final HttpClient delegate;
  final Uri endpoint;

  @override
  set connectionTimeout(Duration? value) => delegate.connectionTimeout = value;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      delegate.openUrl(method, endpoint.replace(path: url.path));

  @override
  void close({bool force = false}) => delegate.close(force: force);
}

BilibiliLiveDanmaku _client([LiveSocketFactory? dial]) {
  final http = LiveHttp(
    'https://live.bilibili.com/',
    dio: _mock((r) {
      if (r.uri.path.endsWith('spi'))
        return {
          'data': {'b_3': 'guest-id'},
        };
      if (r.uri.path.endsWith('nav')) {
        return {
          'code': -101,
          'data': {
            'wbi_img': {
              'img_url': 'https://img.test/${'a' * 32}.png',
              'sub_url': 'https://img.test/${'b' * 32}.png',
            },
          },
        };
      }
      if (!r.uri.path.endsWith('getDanmuInfo') ||
          r.queryParameters['id'] != '789' ||
          r.queryParameters['w_rid'] == null) {
        return 400;
      }
      return {
        'data': {
          'token': 'fixture',
          'host_list': [
            {'host': 'broadcastlv.chat.bilibili.com', 'wss_port': 443},
          ],
        },
      };
    }),
  );
  return BilibiliLiveDanmaku(http, '789', socketFactory: dial);
}

Uint8List _chat(String text, {int version = 0}) => BilibiliFrames.packet(
  5,
  utf8.encode(
    jsonEncode({
      'cmd': 'DANMU_MSG:4:0',
      'info': [
        [0, 5, 25, 0x123456],
        text,
      ],
    }),
  ),
  version: version,
);

Uint8List _authReply() => BilibiliFrames.packet(8, utf8.encode('{"code":0}'));

void _danmakuTests() {
  for (final logged in [true, false]) {
    test('B站登录和游客的设备标识与真实房号在 HTTP 和 WS 一致 (登录=$logged)', () async {
      var spi = 0;
      final http = LiveHttp(
        'https://live.bilibili.com/',
        localHeaders: (uri) => {
          if (logged && uri.toString() == danmuInfoUrl)
            'Cookie': 'DedeUserID=42; buvid3=test-local',
        },
        dio: _mock((r) {
          if (r.uri.path.endsWith('nav')) return {'data': {}};
          if (r.uri.path.endsWith('spi')) {
            spi++;
            expect(r.headers.containsKey('Cookie'), isFalse);
            return {
              'data': {'b_3': 'test-guest'},
            };
          }
          expect(r.uri.path.endsWith('getDanmuInfo'), isTrue);
          expect(r.queryParameters['id'], '4567');
          expect(
            r.headers['Cookie'].toString().contains(
              logged ? 'buvid3=test-local' : 'buvid3=test-guest',
            ),
            isTrue,
          );
          return {
            'data': {
              'token': 'sample',
              'host_list': [
                {'host': 'a.chat.bilibili.com'},
              ],
            },
          };
        }),
      );
      final socket = _Socket();
      final client = BilibiliLiveDanmaku(
        http,
        '4567',
        socketFactory: (_) async => socket,
      );
      await client.connect();
      final body = jsonDecode(utf8.decode(socket.sent.single.sublist(16)));
      expect(spi, logged ? 0 : 1);
      expect(body['uid'], logged ? 42 : 0);
      expect(body['buvid'], logged ? 'test-local' : 'test-guest');
      expect(body['roomid'], 4567);
      await client.close();
    });
  }
  Uint8List dy(String text) {
    final frame = DouyuFrames.packet(text);
    ByteData.sublistView(frame).setUint16(8, 690, Endian.little);
    return frame;
  }

  List<int> binary(int tag, List<int> value) => [
    (tag << 4) | 13,
    0,
    0,
    value.length,
    ...value,
  ];
  List<int> hy(int cmd, List<int> data) => [0, cmd, ...binary(1, data)];
  final text = utf8.encode('虎牙弹幕');
  final notice = [
    0x0a,
    0x0c,
    0x0b,
    0x36,
    text.length,
    ...text,
    0x6a,
    2,
    0,
    0x12,
    0x34,
    0x56,
    0x0b,
  ];
  final push = hy(7, [0x0c, 0x11, 5, 0x78, ...binary(2, notice)]);
  final chat = dy('type@=chatmsg/txt@=斗鱼@S@A/col@=2/');
  test('斗鱼 STT 小端双长度、粘包和转义、坏长度与超限帧', () {
    final rows = DouyuFrames.decode([...dy('type@=mrkl/'), ...chat, ...chat])
        .toList();
    expect(rows.length, 2);
    expect(rows.first.text, '斗鱼/@');
    expect(rows.first.color, 0xff1e87f0);
    expect(DouyuFrames.decode(Uint8List.fromList(chat)..[4] = 0), isEmpty);
    expect(DouyuFrames.decode(chat.sublist(0, chat.length - 1)), isEmpty);
    expect(DouyuFrames.decode(Uint8List(DouyuFrames.limit + 1)), isEmpty);
  });
  test('虎牙 Tars 嵌套 1400 正文颜色、忽略其他推送、截断和深层帧', () {
    final row = HuyaFrames.decode(push).single;
    expect(row.text, '虎牙弹幕');
    expect(row.color, 0xff123456);
    expect(
      HuyaFrames.decode(hy(7, [0x11, 5, 0x79, ...binary(2, notice)])),
      isEmpty,
    );
    for (var i = 0; i < push.length; i++) {
      expect(HuyaFrames.decode(push.sublist(0, i)), isEmpty);
    }
    expect(HuyaFrames.decode(List.filled(1000, 10)), isEmpty);
    expect(HuyaFrames.decode(Uint8List(HuyaFrames.limit + 1)), isEmpty);
  });
  for (final huya in [true, false]) {
    testWidgets('直播注册、鉴权前不推送、心跳、无响应看门狗及关闭 (虎牙=$huya)', (t) async {
      final socket = _Socket();
      final client = huya
          ? HuyaLiveDanmaku(
              (_) async => (111, 222, 333),
              socketFactory: (_) async => socket,
            )
          : DouyuLiveDanmaku('99', socketFactory: (_) async => socket);
      final shown = <String>[];
      var failed = false;
      client.messages.listen(
        (e) => shown.add(e.text),
        onError: (Object e) => failed = true,
      );
      await client.connect();
      expect(
        socket.sent.single,
        huya
            ? HuyaFrames.register(111, 222, 333)
            : DouyuFrames.packet('type@=loginreq/roomid@=99/'),
      );
      socket.input.add(huya ? push : chat);
      socket.input.add(huya ? hy(2, [12]) : dy('type@=loginres/'));
      socket.input.add(huya ? push : chat);
      await t.pump();
      expect(shown, [huya ? '虎牙弹幕' : '斗鱼/@']);
      if (!huya)
        expect(
          socket.sent.last,
          DouyuFrames.packet('type@=joingroup/rid@=99/gid@=-9999/'),
        );
      await t.pump(Duration(seconds: huya ? 60 : 45));
      expect(
        socket.sent.last,
        huya ? HuyaFrames.heartbeat : DouyuFrames.packet('type@=mrkl/'),
      );
      await t.pump(const Duration(seconds: 80));
      expect(failed, isTrue);
      expect(client.closed, isTrue);
      expect(socket.closes, 1);
      expect(socket.input.hasListener, isFalse);
    });
  }

  test('生产 WebSocket 接收 4 MiB 帧并在底层关闭超限连接', () async {
    const limit = 4 * 1024 * 1024;
    const deadline = Duration(seconds: 5);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final incoming = server.transform(WebSocketTransformer()).first;
    final client = _client();
    addTearDown(client.close);
    final messages = StreamIterator(client.messages);
    addTearDown(messages.cancel);

    await HttpOverrides.runWithHttpOverrides(
      client.connect,
      _LoopbackHttpOverrides(Uri.http('127.0.0.1:${server.port}', '/')),
    );
    final peer = await incoming.timeout(deadline);
    addTearDown(peer.close);
    final peerClosed = peer.drain<void>();
    final chat = _chat('临界帧正常');
    peer.add(_authReply());
    peer.add(Uint8List(limit)..setAll(0, chat));
    expect(await messages.moveNext().timeout(deadline), isTrue);
    expect(messages.current.text, '临界帧正常');

    peer.add(Uint8List(limit + 1)..setAll(0, chat));
    await peerClosed.timeout(deadline);
    expect(peer.closeCode, WebSocketStatus.protocolError);
    expect(await messages.moveNext().timeout(deadline), isFalse);
  });

  test('原始包和解压结果均限制为 4 MiB，超限包中的有效前缀也不派发', () {
    const limit = 4 * 1024 * 1024;
    Uint8List padded(int size) {
      final chat = _chat('边界');
      return Uint8List(size)..setAll(0, chat);
    }

    Uint8List compressed(int size) =>
        BilibiliFrames.packet(5, zlib.encode(padded(size)), version: 2);
    expect(BilibiliFrames.decode(padded(limit + 1)), isEmpty);
    expect(BilibiliFrames.decode(compressed(limit)).single.text, '边界');
    expect(BilibiliFrames.decode(compressed(limit + 1)), isEmpty);
    final half = compressed(limit ~/ 2 + 1);
    expect(BilibiliFrames.decode([...half, ...half]).length, 1);
    final inner = compressed(limit);
    final nested = BilibiliFrames.packet(5, zlib.encode(inner), version: 2);
    expect(BilibiliFrames.decode(nested), isEmpty);
    expect(BilibiliFrames.decode(_chat('下一包')).single.text, '下一包');
  });

  test('跨多个输入块的 zlib 包可正常解码', () {
    final chat = _chat('跨块');
    final padded = Uint8List(24000)..setAll(0, chat);
    final compressed = ZLibEncoder(level: 0).convert(padded);
    expect(compressed.length, greaterThan(8192));
    final event = BilibiliFrames.packet(5, compressed, version: 2);
    expect(BilibiliFrames.decode(event).single.text, '跨块');
  });

  test('大端认证、心跳头，混合 raw/plain/zlib 嵌套和坏包', () {
    final auth = BilibiliFrames.auth(
      789,
      'fixture',
      uid: 123,
      buvid: 'local-id',
    );
    final header = ByteData.sublistView(auth);
    expect(
      [
        header.getUint32(0),
        header.getUint16(4),
        header.getUint16(6),
        header.getUint32(8),
        header.getUint32(12),
      ],
      [auth.length, 16, 1, 7, 1],
    );
    final body = jsonDecode(utf8.decode(auth.sublist(16)));
    expect(
      [
        body['roomid'],
        body['protover'],
        body['key'],
        body['uid'],
        body['buvid'],
      ],
      [789, 2, 'fixture', 123, 'local-id'],
    );
    expect(BilibiliFrames.heartbeat(), [
      0,
      0,
      0,
      16,
      0,
      16,
      0,
      1,
      0,
      0,
      0,
      2,
      0,
      0,
      0,
      1,
    ]);
    final compressed = BilibiliFrames.packet(
      5,
      zlib.encode([..._chat('甲'), ..._chat('乙', version: 1)]),
      version: 2,
    );
    final messages = BilibiliFrames.decode([
      ...BilibiliFrames.packet(5, [1, 2], version: 2),
      ...BilibiliFrames.packet(5, [255]),
      ...compressed,
      ..._chat('丙'),
      0,
      0,
    ]).toList();
    expect(messages.map((m) => m.text), ['甲', '乙', '丙']);
    expect(messages.first.type, LiveDanmakuType.top);
    expect(messages.first.color, 0xff123456);
    for (final data in [
      [0],
      List<int>.filled(16, 0),
      compressed.sublist(0, 19),
      BilibiliFrames.packet(5, zlib.encode(Uint8List(4194305)), version: 2),
      BilibiliFrames.packet(5, utf8.encode('{}')),
    ]) {
      expect(BilibiliFrames.decode(data), isEmpty);
    }
  });

  test('单次握手、30 秒心跳、关闭释放且不再发送', () async {
    late Timer heartbeat;
    late void Function(Timer) send;
    await runZoned(
      () async {
        final socket = _Socket();
        Uri? endpoint;
        final client = _client((uri) async {
          endpoint = uri;
          return socket;
        });
        final received = <String>[];
        var done = false;
        client.messages.listen(
          (m) => received.add(m.text),
          onDone: () => done = true,
        );
        final open = client.connect();
        expect(client.connect(), same(open));
        await open;
        expect(endpoint!.scheme, 'wss');
        expect(endpoint!.path, '/sub');
        expect(socket.sent.single[11], 7);
        socket.input.add(_authReply());
        socket.input.add(_chat('收到'));
        await Future<void>.delayed(Duration.zero);
        expect(received, ['收到']);
        expect(socket.sent, hasLength(1));
        send(heartbeat);
        expect(socket.sent.last, BilibiliFrames.heartbeat());
        await client.close();
        await client.close();
        expect(heartbeat.isActive, isFalse);
        send(heartbeat);
        expect(done, isTrue);
        expect(socket.input.hasListener, isFalse);
        expect(socket.closes, 1);
        expect(socket.sent, hasLength(2));
      },
      zoneSpecification: ZoneSpecification(
        createPeriodicTimer: (self, parent, zone, duration, cb) {
          expect(duration, const Duration(seconds: 30));
          send = cb;
          return heartbeat = parent.createPeriodicTimer(zone, duration, cb);
        },
      ),
    );
  });

  for (final authenticated in [false, true]) {
    testWidgets(
      authenticated ? '认证后仅有效回包重置 75 秒期限，超时关闭并取消心跳' : '非认证流量不能延长 10 秒认证期限',
      (tester) async {
        final socket = _Socket();
        final client = _client((_) async => socket);
        final errors = <LiveError>[];
        final messages = <String>[];
        var done = false;
        client.messages.listen(
          (m) => messages.add(m.text),
          onError: (Object error) => errors.add((error as LiveException).code),
          onDone: () => done = true,
        );
        final opening = client.connect();
        // Dio schedules zero-delay tasks. Advance the widget clock until the
        // mock handshake finishes before measuring either deadline.
        for (var i = 0; i < 20 && socket.sent.isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 1));
        }
        expect(socket.sent, hasLength(1));
        await opening;
        final heartbeat = BilibiliFrames.packet(3, [0, 0, 0, 1]);
        if (authenticated) {
          socket.input.add(_authReply());
          await tester.pump();
          await tester.pump(const Duration(seconds: 74));
          expect(socket.sent, hasLength(3));
          socket.input.add(heartbeat);
          await tester.pump();
          await tester.pump(const Duration(seconds: 74));
          expect(socket.closes, 0);
          socket.input.add(
            BilibiliFrames.packet(5, zlib.encode(_chat('正常')), version: 2),
          );
          await tester.pump();
          await tester.pump(const Duration(seconds: 74));
          expect(messages, ['正常']);
          socket.input.add([1, 2]);
          socket.input.add(BilibiliFrames.packet(3, []));
          socket.input.add(BilibiliFrames.packet(5, [0], version: 2));
        } else {
          await tester.pump(const Duration(seconds: 9));
          socket.input.add(heartbeat);
          socket.input.add(_chat('未认证'));
        }
        await tester.pump();
        expect(socket.closes, 0);
        await tester.pump(const Duration(seconds: 1));
        expect(socket.closes, 1);
        expect(done, isTrue);
        expect(errors, [LiveError.danmaku]);
        expect(socket.input.hasListener, isFalse);
        if (!authenticated) expect(messages, isEmpty);
        final sent = socket.sent.length;
        await tester.pump(const Duration(minutes: 2));
        expect(socket.sent, hasLength(sent));
        expect(socket.closes, 1);
      },
    );
  }

  test('握手期间切房，迟到的 Socket 也关闭且不认证', () async {
    final pending = Completer<WebSocket>();
    final started = Completer<void>();
    final client = _client((_) {
      started.complete();
      return pending.future;
    });
    final open = client.connect();
    await started.future;
    await client.close();
    final socket = _Socket();
    final sub = socket.input.stream.listen((_) {});
    pending.complete(socket);
    await open;
    expect(socket.closes, 1);
    expect(socket.sent, isEmpty);
    await sub.cancel();
  });

  test('最后一个订阅取消后释放连接，单个订阅取消不影响其他订阅', () async {
    final socket = _Socket();
    final client = _client((_) async => socket);
    final first = client.messages.listen((_) {});
    final last = client.messages.listen((_) {});
    await client.connect();
    await first.cancel();
    expect(socket.closes, 0);
    await last.cancel();
    await Future<void>.delayed(Duration.zero);
    expect(socket.closes, 1);
    await expectLater(client.connect(), _error(LiveError.danmaku));
  });

  test('服务端关闭后流结束且不自动重连', () async {
    final socket = _Socket();
    final client = _client((_) async => socket);
    final done = expectLater(client.messages, emitsDone);
    await client.connect();
    await socket.input.close();
    await done;
    await client.close();
    expect(socket.closes, 1);
    expect(socket.sent, hasLength(1));
  });

  test('认证被拒时抛统一错误并释放', () async {
    final socket = _Socket();
    final client = _client((_) async => socket);
    final done = expectLater(
      client.messages,
      emitsInOrder([
        emitsError(
          isA<LiveException>().having(
            (e) => e.code,
            'code',
            LiveError.verification,
          ),
        ),
        emitsDone,
      ]),
    );
    await client.connect();
    socket.input.add(BilibiliFrames.packet(8, utf8.encode('{"code":-1}')));
    await done;
    await client.close();
    expect(socket.closes, 1);
  });
}

void _siteTests() {
  for (final platform in [LivePlatform.douyu, LivePlatform.douyin]) {
    test('${platform.label} 请求路径、查询和 Referer 共用规范化房号，非法输入不发请求', () async {
      final calls = <RequestOptions>[];
      final site = LiveSiteRegistry.defaults(
        dio: _mock((r) {
          calls.add(r);
          return platform == LivePlatform.douyu
              ? {
                  'data': {'show_status': 0},
                }
              : {
                  'data': {
                    'data': [
                      {'status': 4},
                    ],
                  },
                };
        }),
      )[platform];
      for (final invalid in [
        '1\r\nX-Test: 1',
        '123\n',
        '\t123',
        '1\x002',
        '1%0d%0a',
        '1/2',
        '1?x=2',
        '1#x',
        '123456789012345678901',
      ]) {
        await expectLater(
          site.getRoomDetail(invalid),
          _error(LiveError.notFound),
        );
      }
      expect(calls, isEmpty);
      final detail = await site.getRoomDetail('  123  ');
      expect(detail.roomId, '123');
      if (platform == LivePlatform.douyin) {
        expect(calls, hasLength(2));
        expect(calls.first.uri.path, '/');
      } else {
        expect(calls, hasLength(1));
      }
      final call = calls.last;
      expect(call.headers['Referer'], 'https://${call.uri.host}/123');
      if (platform == LivePlatform.douyu) {
        expect(call.uri.pathSegments.last, '123');
      } else {
        expect(call.uri.queryParameters['web_rid'], '123');
      }
    });
  }
  test('虎牙推荐、搜索、两种协议与码率参数替换', () async {
    final site = LiveSiteRegistry.defaults(
      dio: _mock((r) {
        if (r.queryParameters['do'] == 'getLiveListByPage') {
          return {
            'status': 200,
            'data': {
              'datas': [
                {
                  'profileRoom': 1,
                  'nick': '主播',
                  'introduction': '对局',
                  'gid': 9,
                  'gameFullName': '游戏',
                },
              ],
            },
          };
        }
        if (r.queryParameters['do'] == 'getSearchContent') {
          return {
            'response': {
              '3': {
                'docs': [
                  {'room_id': '1', 'game_nick': '甲'},
                ],
              },
            },
          };
        }
        return {
          'status': 200,
          'data': {
            'liveStatus': 'ON',
            'liveData': {'profileRoom': 99, 'introduction': '标题', 'yyid': 999},
            'profileInfo': {'nick': '甲'},
            'stream': {
              'baseSteamInfoList': [
                {'lChannelId': 11, 'lSubChannelId': 22, 'lPresenterUid': 33},
              ],
              for (final kind in ['hls', 'flv'])
                kind: {
                  'multiLine': [
                    {'url': 'https://media.test/$kind?ratio=0&x=1'},
                    {'url': 'file:///local'},
                  ],
                  'rateArray': [
                    {'iBitRate': 800, 'sDisplayName': '流畅'},
                    {'iBitRate': 0, 'sDisplayName': '原画'},
                  ],
                },
            },
          },
        };
      }),
    )[LivePlatform.huya];
    expect((await site.getRecommendRooms()).items.single.category!.name, '游戏');
    expect((await site.searchRooms('甲')).items.single.anchor, '甲');
    final room = await site.getRoomDetail('1');
    expect(room.roomId, '99');
    final client = site.createDanmakuClient(room) as HuyaLiveDanmaku;
    expect(
      (await client.prepare()).registration,
      HuyaFrames.register(11, 22, 33),
    );
    await client.close();
    final qs = await site.getPlayQualities(room);
    expect(qs.last.name, '流畅');
    final urls = await site.getPlayUrls(room, qs.last);
    expect(urls.urls, [
      'https://media.test/hls?ratio=800&x=1',
      'https://media.test/flv?ratio=800&x=1',
    ]);
  });
  test('斗鱼目录、搜索、H5 多码率与地址拼接', () async {
    final calls = <RequestOptions>[];
    final site = LiveSiteRegistry.defaults(
      dio: _mock((r) {
        calls.add(r);
        if (r.path.contains('allpage')) {
          return {
            'data': {
              'rl': [
                {'rid': 1, 'rn': '直播', 'type': 1},
                {'type': 2},
              ],
              'pgcnt': 3,
            },
          };
        }
        if (r.path.contains('searchShow')) {
          return {
            'data': {
              'relateShow': [
                {'rid': 1, 'hot': '1.5万', 'nickName': '乙'},
              ],
            },
          };
        }
        if (r.path.contains('h5room')) {
          return {
            'error': 0,
            'data': {
              'room_id': 21,
              'room_name': '直播',
              'show_status': '1',
              'nickname': '乙',
            },
          };
        }
        return {
          'data': {
            'multirates': [
              {'rate': 2, 'name': '高清'},
              {'rate': 0, 'name': '原画'},
            ],
            'rtmp_url': 'https://stream.test/',
            'rtmp_live': 'room.flv',
          },
        };
      }),
    )[LivePlatform.douyu];
    expect((await site.getRecommendRooms()).items.single.title, '直播');
    expect((await site.searchRooms('乙')).items.single.online, 15000);
    final room = await site.getRoomDetail('1');
    final qs = await site.getPlayQualities(room);
    expect(qs.first.name, '原画');
    final urls = await site.getPlayUrls(room, qs.first);
    expect(urls.urls.single, 'https://stream.test/room.flv');
    expect(calls.last.path, endsWith('/21'));
    expect(calls.last.method, 'POST');
    expect(calls.last.data['rate'], '0');
  });

  test('抖音访客会话并发初始化，仅用于直播接口且不落盘或泄露', () async {
    SharedPreferences.setMockInitialValues({});
    NetworkLogController.instance.clear();
    final requests = <RequestOptions>[];
    final owner = {'nickname': '丙', 'web_rid': '88'};
    final data = {
      'owner': owner,
      'title': '晨间',
      'id_str': '1234',
      'status': 2,
      'stream_url': {
        'live_core_sdk_data': {
          'pull_data': {
            'options': {
              'qualities': [
                {'sdk_key': 'hd', 'name': '高清'},
              ],
            },
            'stream_data': jsonEncode({
              'data': {
                'hd': {
                  'main': {
                    'flv': 'http://cdn.test/a.flv',
                    'hls': 'https://cdn.test/a.m3u8',
                  },
                },
              },
            }),
          },
        },
        'hls_pull_url_map': {'sd': 'https://cdn.test/b.m3u8'},
      },
    };
    final sites = LiveSiteRegistry.defaults(
      dio: _mock((r) {
        requests.add(r);
        if (r.uri.host == 'live.douyin.com' && r.uri.path == '/') {
          return ResponseBody.fromString(
            '<html>Public live</html>',
            200,
            headers: {
              'set-cookie': [
                'unrelated=fixture-other; Path=/',
                'ttwid=fixture-visitor; Secure; HttpOnly; Path=/',
              ],
            },
          );
        }
        if (r.path.contains('partition')) {
          return {
            'data': {
              'data': [
                {'room': data, 'web_rid': '88'},
              ],
            },
          };
        }
        if (r.path.contains('search')) {
          return {
            'data': [
              {
                'lives': {'rawdata': jsonEncode(data)},
              },
            ],
          };
        }
        return {
          'data': {
            'data': [data],
          },
        };
      }),
    );
    final site = sites[LivePlatform.douyin];
    final (page, room) = await (
      site.getRecommendRooms(),
      site.getRoomDetail('88'),
    ).wait;
    expect(page.items.single.title, '晨间');
    expect((await site.searchRooms('丙')).items.single.roomId, '88');
    await site.getRoomDetail('88');
    expect(room.roomId, '1234');
    final qs = await site.getPlayQualities(room);
    expect(qs.map((q) => q.name), ['高清', 'sd']);
    final urls = await site.getPlayUrls(room, qs.first);
    expect(urls.urls, ['https://cdn.test/a.m3u8', 'http://cdn.test/a.flv']);
    expect(
      urls.headers.keys.map((key) => key.toLowerCase()),
      isNot(contains('cookie')),
    );
    expect(requests.where((r) => r.uri.path == '/'), hasLength(1));
    for (final request in requests) {
      expect(request.followRedirects, isFalse);
      final cookie = request.headers.entries
          .where((h) => h.key.toLowerCase() == 'cookie')
          .firstOrNull
          ?.value;
      expect(
        cookie,
        request.uri.host == 'live.douyin.com' && request.uri.path != '/'
            ? 'ttwid=fixture-visitor'
            : null,
      );
    }
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    expect(NetworkLogController.instance.entries, isEmpty);
  });

  test('抖音首页出现挑战时不请求 API，也不跟随重定向', () async {
    var requests = 0;
    for (final response in [
      ResponseBody.fromString(
        '<title>Verify</title>',
        200,
        headers: {
          'set-cookie': ['ttwid=fixture-visitor; Path=/'],
        },
      ),
      ResponseBody.fromString(
        '',
        302,
        headers: {
          'location': ['https://third-party.invalid/'],
        },
      ),
    ]) {
      final site = LiveSiteRegistry.defaults(
        dio: _mock((r) {
          requests++;
          expect(r.uri.path, '/');
          expect(
            r.headers.keys.map((key) => key.toLowerCase()),
            isNot(contains('cookie')),
          );
          expect(r.followRedirects, isFalse);
          return response;
        }),
      )[LivePlatform.douyin];
      await expectLater(
        site.getRecommendRooms(),
        _error(LiveError.verification),
      );
    }
    expect(requests, 2);
  });

  for (final p in LivePlatform.values) {
    test('${p.label} 未开播与弹幕能力', () async {
      final site = LiveSiteRegistry.defaults(
        dio: _mock(
          (_) => {
            'data': switch (p) {
              LivePlatform.bilibili => {
                'room_id': 123,
                'live_status': 0,
                'title': '休息',
              },
              LivePlatform.huya => {'liveStatus': 'OFF'},
              LivePlatform.douyu => {'show_status': 1, 'videoLoop': 1},
              LivePlatform.douyin => {
                'data': [
                  {'status': 4, 'id_str': '123'},
                ],
              },
            },
          },
        ),
      )[p];
      final room = await site.getRoomDetail('123');
      expect(room.isLive, isFalse);
      await expectLater(site.getPlayQualities(room), _error(LiveError.offline));
      await expectLater(
        site.getPlayUrls(room, const LivePlayQuality('0', '原画')),
        _error(LiveError.offline),
      );
      expect(site.supportsDanmaku, p != LivePlatform.douyin);
      if (p == LivePlatform.douyin) {
        expect(site.supportsDanmaku, isFalse);
        expect(site.createDanmakuClient(room), isNull);
      }
    });
    test('${p.label} 验证、异常响应与网络错误均可控且无重试', () async {
      var requests = 0;
      final site = LiveSiteRegistry.defaults(
        dio: _mock((r) {
          if (p == LivePlatform.douyin && r.uri.path == '/') {
            return ResponseBody.fromString(
              '<html>Public live</html>',
              200,
              headers: {
                'set-cookie': ['ttwid=fixture-visitor; Path=/'],
              },
            );
          }
          requests++;
          return switch (requests) {
            1 => 403,
            2 => {'code': -352, 'message': 'private'},
            3 => 'captcha',
            4 => '???',
            _ => 503,
          };
        }),
      )[p];
      await expectLater(
        site.getRecommendRooms(),
        _error(LiveError.verification),
      );
      await expectLater(
        site.searchRooms('test'),
        _error(LiveError.verification),
      );
      await expectLater(
        site.getRoomDetail('1'),
        _error(LiveError.verification),
      );
      await expectLater(site.getRoomDetail('1'), _error(LiveError.format));
      await expectLater(site.getRoomDetail('1'), _error(LiveError.network));
      expect(requests, 5);
      await expectLater(site.getRoomDetail('../1'), _error(LiveError.notFound));
      expect(requests, 5);
    });
  }
}

class _FakeSite extends LiveSite {
  _FakeSite(this.platform);
  @override
  final LivePlatform platform;
  final pages = <int>[];
  final details = <String>[];
  final words = <String>[];
  Completer<LiveRoomPage>? delayedList;
  Completer<LivePlayUrl>? delayedSource;

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async {
    pages.add(page);
    if (delayedList != null) return delayedList!.future;
    return LiveRoomPage(
      List.generate(
        10,
        (i) => LiveRoomItem(
          roomId: '$page$i',
          title: '${platform.label}${category?.name ?? "推荐"}$page-$i',
          anchor: '测试主播',
          online: 12345,
          category: const LiveCategory('9', '音乐'),
        ),
      ),
      hasMore: page < 2,
    );
  }

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) async {
    words.add(keyword);
    return LiveRoomPage([
      LiveRoomItem(roomId: '123', title: '找到$keyword', anchor: '测试主播'),
    ], hasMore: false);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    details.add(roomId);
    return LiveRoomDetail(
      platform: platform,
      roomId: roomId,
      isLive: roomId != '404',
      title: '房间$roomId',
      anchor: '测试主播',
    );
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualities(LiveRoomDetail room) async =>
      const [LivePlayQuality('hd', '高清'), LivePlayQuality('sd', '标清')];
  @override
  Future<LivePlayUrl> getPlayUrls(
    LiveRoomDetail room,
    LivePlayQuality quality,
  ) async {
    if (quality.id == 'hd' && delayedSource != null) {
      return delayedSource!.future;
    }
    return LivePlayUrl(
      [
        'https://media.test/${quality.id}.m3u8',
        'https://media.test/${quality.id}.flv',
      ],
      {'Referer': 'https://media.test/'},
    );
  }
}

Future<void> _show(
  WidgetTester tester,
  List<_FakeSite> sites,
  List<LivePlaybackRequest> requests, {
  Size size = const Size(390, 800),
  Brightness brightness = Brightness.light,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: LiveHubPage(
        registry: LiveSiteRegistry(sites),
        onPlayLive: requests.add,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _submit(WidgetTester tester, String input) async {
  await tester.enterText(find.byType(TextField), input);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, String label) async {
  final finder = find.text(label);
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void _widgetTests() {
  for (final brightness in Brightness.values) {
    testWidgets('800×360 $brightness 切换、搜索、选择画质及线路、房号直达与未开播', (tester) async {
      final sites = LivePlatform.values.map(_FakeSite.new).toList();
      final requests = <LivePlaybackRequest>[];
      await _show(
        tester,
        sites,
        requests,
        size: const Size(800, 360),
        brightness: brightness,
      );
      expect(find.text('B站推荐1-0'), findsOneWidget);
      for (final label in ['虎牙', '斗鱼', '抖音']) {
        await _tap(tester, label);
        expect(find.text('$label推荐1-0'), findsOneWidget);
      }
      await _submit(tester, '星辰');
      expect(sites.last.words, ['星辰']);
      await _tap(tester, '找到星辰');
      expect(find.text('清晰度与线路选择'), findsOneWidget);
      await _tap(tester, '标清');
      await _tap(tester, '线路 2 · FLV');
      await _tap(tester, '开始播放');
      final request = requests.single;
      expect(request.room.platform, LivePlatform.douyin);
      expect(request.quality.id, 'sd');
      expect(request.url, 'https://media.test/sd.flv');
      expect(request.headers['Referer'], 'https://media.test/');
      await _submit(tester, ' 6789 ');
      expect(find.text('房间6789'), findsOneWidget);
      expect(sites.last.details, ['123', '6789']);
      expect(sites.last.words, ['星辰']);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await _submit(tester, '404');
      expect(find.textContaining('暂未开播'), findsOneWidget);
      expect(find.text('开始播放'), findsNothing);
      expect(requests, hasLength(1));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('分区切换、下拉刷新和滚动分页', (tester) async {
    final site = _FakeSite(LivePlatform.bilibili);
    await _show(tester, [site], []);
    await _tap(tester, '音乐');
    expect(find.text('B站音乐1-0'), findsOneWidget);
    final scroll = find.byType(CustomScrollView);
    await tester.drag(scroll, const Offset(0, 450));
    await tester.pumpAndSettle();
    expect(site.pages, [1, 1, 1]);
    await tester.drag(scroll, const Offset(0, -1000));
    await tester.pumpAndSettle();
    expect(site.pages, [1, 1, 1, 2]);
    expect(find.text('B站音乐2-0'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('旧平台晚到的列表和上一个画质的线路不会覆盖新选择', (tester) async {
    final stale = _FakeSite(LivePlatform.bilibili)..delayedList = Completer();
    final active = _FakeSite(LivePlatform.huya)..delayedSource = Completer();
    final requests = <LivePlaybackRequest>[];
    await tester.pumpWidget(
      MaterialApp(
        home: LiveHubPage(
          registry: LiveSiteRegistry([stale, active]),
          onPlayLive: requests.add,
        ),
      ),
    );
    await tester.tap(find.text('虎牙'));
    await tester.pump();
    stale.delayedList!.complete(const LiveRoomPage([], hasMore: false));
    await tester.pumpAndSettle();
    await tester.tap(find.text('虎牙推荐1-0'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('标清'));
    await tester.pumpAndSettle();
    active.delayedSource!.complete(LivePlayUrl(['https://stale.test/old'], {}));
    await tester.pumpAndSettle();
    await _tap(tester, '开始播放');
    expect(requests.single.url, 'https://media.test/sd.m3u8');
    expect(tester.takeException(), isNull);
  });
}

void main() {
  _biliTests();
  _danmakuTests();
  _siteTests();
  _widgetTests();
}
