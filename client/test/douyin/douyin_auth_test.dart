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
  test('拒绝缺失核心会话、控制字符、引号、超长输入；过滤注入字段', () async {
    for (final raw in [
      'foo=bar',
      'uid_tt=42',
      'sessionid=bad\r\nX: 1',
      'sessionid="quoted"',
      'sessionid=white space',
      'sessionid=${'x' * 8192}',
    ]) {
      await expectLater(auth.saveCookie(raw), throwsA(isA<DouyinException>()));
    }
    final values = DouyinAuth.parseCookie(
      'ttwid=ok; ignored=x; uid_tt=bad\u0000; msToken=good==; sessionid=bad\\value',
    );
    expect(values, {'ttwid': 'ok', 'msToken': 'good=='});
    expect(stored, isNull);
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
