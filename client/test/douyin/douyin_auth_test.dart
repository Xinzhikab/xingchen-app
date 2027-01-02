import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/douyin/douyin_auth.dart';
import 'package:xingchen/douyin/douyin_models.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('xingchen/douyin');
  late DouyinAuth auth;
  String? stored;
  bool failClear = false, failWrite = false;
  Completer<void>? readWait, writeWait;
  final calls = <String>[];
  setUp(() async {
    stored = null;
    failClear = failWrite = false;
    readWait = writeWait = null;
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'read':
          await readWait?.future;
          return stored;
        case 'write':
          await writeWait?.future;
          if (failWrite) throw PlatformException(code: 'FAIL');
          stored = call.arguments as String;
        case 'clear':
          if (failClear) throw PlatformException(code: 'FAIL');
          stored = null;
      }
      return null;
    });
    auth = DouyinAuth();
    await auth.bind('A');
  });
  tearDown(() {
    auth.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });
  test('仅加密槽保存白名单、昵称与账号；detach 可恢复同账号', () async {
    await auth.saveCookie(
      'sessionid=fixture; uid_tt=42; ignored=drop; msToken=safe; sid_tt=bad\nvalue',
      nickname: '星光',
    );
    final row = jsonDecode(stored!) as Map;
    expect(row['scope'], 'A');
    expect(row['nickname'], '星光');
    expect(row['values'], {
      'sessionid': 'fixture',
      'uid_tt': '42',
      'msToken': 'safe',
    });
    expect(auth.isLoggedIn, isTrue);
    auth.detach();
    expect(auth.available, isFalse);
    await auth.bind('A');
    expect(auth.nickname, '星光');
  });
  test('整段浏览器 Cookie 超过 8 KB 时仍仅保存核心白名单', () async {
    final raw = 'debug=${'x' * 16384}; sessionid=synthetic; ttwid=fixture';
    expect(utf8.encode(raw).length, greaterThan(8192));
    await auth.saveCookie(raw);
    expect((jsonDecode(stored!) as Map)['values'], {
      'sessionid': 'synthetic',
      'ttwid': 'fixture',
    });
    expect(auth.apiHeaders(Uri.parse(videoUrl)), {
      'Cookie': 'sessionid=synthetic; ttwid=fixture',
    });
    auth.detach();
    await auth.bind('A');
    expect(auth.isLoggedIn, isTrue);
    expect(
      auth.apiHeaders(Uri.parse(videoUrl))['Cookie'],
      'sessionid=synthetic; ttwid=fixture',
    );
  });
  test('原始输入上限按 UTF-8 字节计数且包含首尾空白', () async {
    const prefix = 'sessionid=synthetic; ignored=';
    final boundary = '$prefix${'x' * (65536 - prefix.length)}';
    expect(utf8.encode(boundary).length, 65536);
    await auth.saveCookie(boundary);
    final previous = stored;
    for (final raw in ['${boundary}x', ' $boundary', '$prefix${'占' * 22000}']) {
      await expectLater(
        auth.saveCookie(raw),
        throwsA(
          isA<DouyinException>().having(
            (e) => e.message,
            'message',
            '导入内容过长，请仅粘贴抖音 Cookie',
          ),
        ),
      );
      expect(stored, previous);
    }
  });
  test('JSON 对象仅读取 cookie/cookies 字符串，忽略所有其他字段', () async {
    for (final key in ['cookie', 'cookies']) {
      await auth.saveCookie(
        jsonEncode({
          key: 'sessionid=synthetic; msToken=safe==; ignored=discarded',
          'privateKey': 'synthetic-private-placeholder',
          'webProtect': 'synthetic-protect-placeholder',
          'ttwid': 'not-a-cookie-container',
        }),
      );
      expect((jsonDecode(stored!) as Map)['values'], {
        'sessionid': 'synthetic',
        'msToken': 'safe==',
      });
      for (final ignored in [
        'privateKey',
        'webProtect',
        'placeholder',
        'ttwid',
        'discarded',
      ]) {
        expect(stored, isNot(contains(ignored)));
      }
    }
    expect(
      DouyinAuth.parseCookie(
        jsonEncode({
          'cookie': 'sessionid=primary',
          'cookies': 'sessionid=secondary',
        }),
      ),
      {'sessionid': 'primary'},
    );
    expect(
      DouyinAuth.parseCookie(
        jsonEncode({'cookie': 42, 'cookies': 'ttwid=fallback'}),
      ),
      {'ttwid': 'fallback'},
    );
  });
  test('Cookie-Editor 数组及 cookies 数组仅保留合法字符串白名单项', () async {
    final entries = [
      {'name': 'sessionid', 'value': 'synthetic', 'privateKey': 'discarded'},
      {'name': 'msToken', 'value': 'safe==', 'domain': 'ignored.test'},
      {'name': 'ignored', 'value': 'discarded'},
      {'name': 'Sessionid', 'value': 'wrong-case'},
      {'name': 'sid_tt', 'value': 42},
      {'name': 42, 'value': 'not-a-name'},
      {'name': 'ttwid'},
      'sessionid=not-an-entry',
      null,
      for (final value in [
        '',
        'bad\rvalue',
        'bad\nvalue',
        'bad\u0000value',
        'bad\u007fvalue',
        'bad value',
        ' bad',
        'bad ',
        'bad\tvalue',
        'bad;value',
        'bad"value',
        r'bad\value',
        '非ASCII',
      ])
        {'name': 'sessionid', 'value': value},
    ];
    for (final data in [
      entries,
      {'cookies': entries},
    ]) {
      await auth.saveCookie(jsonEncode(data));
      expect((jsonDecode(stored!) as Map)['values'], {
        'sessionid': 'synthetic',
        'msToken': 'safe==',
      });
      expect(
        auth.apiHeaders(Uri.parse(videoUrl))['Cookie'],
        'sessionid=synthetic; msToken=safe==',
      );
      expect(stored, isNot(contains('discarded')));
      expect(stored, isNot(contains('ignored.test')));
    }
  });
  test('Cookie 请求头前缀大小写不敏感且仅剥离首个前缀', () async {
    for (final prefix in ['Cookie: ', 'cookie:', 'cOoKiE:  ']) {
      await auth.saveCookie(' \n${prefix}sessionid=synthetic; ttwid=fixture');
      expect((jsonDecode(stored!) as Map)['values'], {
        'sessionid': 'synthetic',
        'ttwid': 'fixture',
      });
    }
    expect(
      () => DouyinAuth.parseCookie('Cookie: Cookie: sessionid=synthetic'),
      throwsA(isA<DouyinException>()),
    );
  });
  test('纯文本与 JSON 字段一致拒绝尾部控制字符和空白，不修复值', () async {
    for (final suffix in ['\r\n', '\r', '\n', ' ', '\t']) {
      final cookie = 'sessionid=synthetic$suffix';
      for (final raw in [
        cookie,
        ' Cookie: $cookie',
        jsonEncode({'cookie': cookie}),
      ]) {
        await expectLater(
          auth.saveCookie(raw),
          throwsA(isA<DouyinException>()),
        );
        expect(stored, isNull);
      }
    }
  });
  test('美化 JSON 对象和数组允许容器外的合理空白', () async {
    for (final data in [
      {'cookie': 'sessionid=synthetic'},
      {'cookies': 'sessionid=synthetic'},
      [
        {'name': 'sessionid', 'value': 'synthetic'},
      ],
      {
        'cookies': [
          {'name': 'sessionid', 'value': 'synthetic'},
        ],
      },
    ]) {
      final json = const JsonEncoder.withIndent('  ').convert(data);
      await auth.saveCookie(' \r\n$json\n\t ');
      expect((jsonDecode(stored!) as Map)['values'], {
        'sessionid': 'synthetic',
      });
    }
  });
  test('JSON 解析错误使用友好提示，不能回退扫描或读取非容器字段', () async {
    for (final raw in [
      '{"cookie":"sessionid=synthetic",',
      '[{"name":"sessionid","value":"synthetic"}',
    ]) {
      await expectLater(
        auth.saveCookie(raw),
        throwsA(
          isA<DouyinException>().having(
            (e) => e.message,
            'message',
            '导入格式无效，请粘贴抖音 Cookie 或常见 JSON 导出内容',
          ),
        ),
      );
    }
    for (final data in [
      {'sessionid': 'synthetic'},
      {'privateKey': 'sessionid=synthetic'},
      {
        'cookie': {'sessionid': 'synthetic'},
      },
      {'cookies': 42},
      {
        'cookie': [
          {'name': 'sessionid', 'value': 'synthetic'},
        ],
      },
      [
        {'name': 'sessionid', 'value': true},
      ],
    ]) {
      await expectLater(
        auth.saveCookie(jsonEncode(data)),
        throwsA(isA<DouyinException>()),
      );
    }
    expect(stored, isNull);
  });
  test('拒绝缺失核心会话、控制字符、引号、反斜杠、空白及过滤后超长头', () async {
    for (final raw in [
      'foo=bar',
      'uid_tt=42',
      'sessionid=bad\r\nX: 1',
      'sessionid=bad\rvalue',
      'sessionid=bad\nvalue',
      'sessionid=bad\u0000value',
      'sessionid=bad\u007fvalue',
      'sessionid="quoted"',
      r'sessionid=bad\value',
      'sessionid=white space',
      'sessionid= leading',
      'sessionid=trailing ; ignored=x',
      'sessionid=bad\tvalue',
      'sessionid=${'x' * 8192}',
    ]) {
      await expectLater(auth.saveCookie(raw), throwsA(isA<DouyinException>()));
      await expectLater(
        auth.saveCookie(jsonEncode({'cookie': raw})),
        throwsA(isA<DouyinException>()),
      );
    }
    final values = DouyinAuth.parseCookie(
      'ttwid=ok; ignored=x; uid_tt=bad\u0000; msToken=good==; sessionid=bad\\value',
    );
    expect(values, {'ttwid': 'ok', 'msToken': 'good=='});
    expect(stored, isNull);
  });
  test('最终请求头允许恰好 8192 字节，所有导入格式均拒绝多一字节', () async {
    final value = 'x' * (8192 - 'sessionid='.length);
    await auth.saveCookie('sessionid=$value');
    expect(
      utf8.encode(auth.apiHeaders(Uri.parse(videoUrl))['Cookie']!).length,
      8192,
    );
    final previous = stored;
    for (final raw in [
      'sessionid=${value}x',
      jsonEncode({'cookie': 'sessionid=${value}x'}),
      jsonEncode([
        {'name': 'sessionid', 'value': '${value}x'},
      ]),
      'sessionid=$value; ttwid=fixture',
    ]) {
      await expectLater(
        auth.saveCookie(raw),
        throwsA(
          isA<DouyinException>().having(
            (e) => e.message,
            'message',
            'Cookie 不能超过 8192 字节',
          ),
        ),
      );
      expect(stored, previous);
    }
  });
  test('不对字段值进行 URL 解码或宽容修复', () {
    expect(DouyinAuth.parseCookie('sessionid=synthetic%2F%0D%0A%20+=='), {
      'sessionid': 'synthetic%2F%0D%0A%20+==',
    });
    expect(
      () => DouyinAuth.parseCookie('sessionid="synthetic"'),
      throwsA(isA<DouyinException>()),
    );
  });
  test('严格 Host + Path 白名单同时供视频与直播使用', () async {
    await auth.saveCookie('sessionid=fixture');
    final provider = auth.apiHeaders;
    for (final url in [
      'https://live.douyin.com/',
      'https://live.douyin.com/webcast/web/partition/detail/room/v2/',
      'https://live.douyin.com/webcast/room/web/enter/',
      'https://www.douyin.com/aweme/v1/web/live/search/',
      'https://www.douyin.com/aweme/v1/web/aweme/detail/',
      'https://www.douyin.com/aweme/v1/web/general/search/single/',
      'https://www.douyin.com/aweme/v1/web/search/item/',
      videoUrl,
      'https://www.iesdouyin.com/share/video/$videoId/',
    ]) {
      expect(provider(Uri.parse(url)), {
        'Cookie': 'sessionid=fixture',
      }, reason: url);
    }
    for (final url in [
      'https://www.douyin.com/',
      'https://v.douyin.com/abc/',
      'https://cdn.douyin.com/video/$videoId',
      'https://www.douyin.com/aweme/v1/web/aweme/detail/evil',
      'http://www.douyin.com/video/$videoId',
      'https://x@www.douyin.com/video/$videoId',
      'https://www.douyin.com:8443/video/$videoId',
      'https://evil.test/video/$videoId',
      'https://www.douyin.com/video/$videoId/extra',
      'https://www.douyin.com/aweme/v1/web/../private',
    ]) {
      expect(provider(Uri.parse(url)), isEmpty, reason: url);
    }
  });
  test('A→B→A 和 logout 立即撤销旧 header provider，并清空槽', () async {
    await auth.saveCookie('sessionid=fixture');
    final old = auth.apiHeaders, generation = auth.accountGeneration;
    final b = auth.bind('B');
    final a = auth.bind('A');
    expect(old(Uri.parse(videoUrl)), isEmpty);
    await Future.wait([b, a]);
    expect(stored, isNull);
    expect(auth.isLoggedIn, isFalse);
    expect(auth.accountGeneration, greaterThan(generation));
    await auth.saveCookie('sid_tt=fresh');
    expect(old(Uri.parse(videoUrl)), isEmpty);
    final fresh = auth.apiHeaders;
    await auth.logout();
    expect(fresh(Uri.parse(videoUrl)), isEmpty);
    expect(auth.available, isTrue);
    expect(stored, isNull);
    await auth.logout(detach: true);
    expect(auth.available, isFalse);
  });
  test('迟到读取、写入不会恢复旧账号；登出 clear 排在写入之后', () async {
    await auth.saveCookie('sessionid=fixture');
    auth.detach();
    readWait = Completer<void>();
    final first = auth.bind('A');
    await Future<void>.delayed(Duration.zero);
    final second = auth.bind('B');
    readWait!.complete();
    await Future.wait([first, second]);
    expect(auth.isLoggedIn, isFalse);
    expect(stored, isNull);
    writeWait = Completer<void>();
    final save = auth.saveCookie('sessionid=pending');
    final failed = expectLater(save, throwsA(isA<DouyinException>()));
    await Future<void>.delayed(Duration.zero);
    final logout = auth.logout();
    writeWait!.complete();
    await failed;
    await logout;
    expect(stored, isNull);
    expect(calls.last, 'clear');
  });
  test('加密存储失败关闭凭据，清理失败需成功重试后才可使用', () async {
    failWrite = true;
    await expectLater(
      auth.saveCookie('sessionid=fixture'),
      throwsA(isA<DouyinException>()),
    );
    expect(auth.isLoggedIn, isFalse);
    failWrite = false;
    await auth.saveCookie('sessionid=fixture');
    failClear = true;
    await expectLater(auth.logout(), throwsA(isA<DouyinException>()));
    expect(auth.available, isFalse);
    expect(auth.apiHeaders(Uri.parse(videoUrl)), isEmpty);
    failClear = false;
    await auth.bind('B');
    expect(auth.available, isTrue);
    expect(stored, isNull);
  });
  test('已保存其他账号资料与损坏槽不可复用', () async {
    await auth.saveCookie('sessionid=fixture');
    auth.detach();
    await auth.bind('B');
    expect(stored, isNull);
    expect(auth.isLoggedIn, isFalse);
    auth.detach();
    stored = '{invalid';
    await expectLater(auth.bind('B'), throwsA(isA<DouyinException>()));
    expect(auth.available, isFalse);
    await auth.bind('B');
    expect(stored, isNull);
    expect(auth.isLoggedIn, isFalse);
  });
}
