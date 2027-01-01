import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/diagnostic_error.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/party_source.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/video_log.dart';

class _UploadAuth extends AuthService {
  _UploadAuth() : super.forTest(const MethodChannel('test/diagnostic-upload')) {
    sessionToken = 'fixture';
  }

  @override
  bool canControl(Room room) => true;

  @override
  Uri? get adminPage => Uri.https('upload.example.test', '/admin');

  @override
  String? get accountScope => 'fixture-scope';
}

class _PendingClient extends Fake implements HttpClient {
  final request = Completer<HttpClientRequest>();
  final forcedCloses = <bool>[];

  @override
  set connectionTimeout(Duration? value) {}

  @override
  Future<HttpClientRequest> postUrl(Uri url) => request.future;

  @override
  void close({bool force = false}) => forcedCloses.add(force);
}

class _SentClient extends _PendingClient {
  final sent = _SentRequest();

  @override
  Future<HttpClientRequest> postUrl(Uri url) async => sent;

  @override
  void close({bool force = false}) {
    super.close(force: force);
    if (force && !sent.response.isCompleted)
      sent.response.completeError(const SocketException('closed'));
  }
}

class _Rejected extends Fake implements HttpClientResponse {
  @override
  int get statusCode => 413;
}

class _SentRequest extends Fake implements HttpClientRequest {
  final response = Completer<HttpClientResponse>();
  final sent = Completer<void>();
  @override
  final headers = _RequestHeaders();

  @override
  void write(Object? object) {}

  @override
  Future<HttpClientResponse> close() {
    sent.complete();
    return response.future;
  }
}

class _RequestHeaders extends Fake implements HttpHeaders {
  @override
  set contentType(ContentType? type) {}

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  PackageInfo.setMockInitialValues(
    appName: '星辰',
    packageName: 'top.syncwe.xingchen',
    version: '1.1.24',
    buildNumber: '140',
    buildSignature: '',
    installerStore: null,
  );
  setUp(RemoteDiagnostics.clearSessionLogs);
  tearDown(RemoteDiagnostics.clearSessionLogs);
  test('会话变更后，等待连接的诊断上传不会写入请求', () async {
    final client = _PendingClient();
    final auth = _UploadAuth();
    final upload = HttpOverrides.runZoned(
      () => RemoteDiagnostics.upload(auth),
      createHttpClient: (_) => client,
    );
    final expected = expectLater(
      upload,
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          '诊断会话已变化',
        ),
      ),
    );
    RemoteDiagnostics.clearSessionLogs();
    expect(client.forcedCloses, [true]);
    // Fake has no writable headers or body. Any attempt to send fails the test.
    client.request.complete(_UnwritableRequest());
    await expected;
    expect(client.forcedCloses, [true]);
  });

  test('413 非 JSON 响应不读取错误正文，仍能提示内容过大', () async {
    final client = _SentClient();
    final pending = HttpOverrides.runZoned(
      () => RemoteDiagnostics.upload(_UploadAuth()),
      createHttpClient: (_) => client,
    );
    await client.sent.sent.future;
    final check = expectLater(
      pending,
      throwsA(
        isA<DiagnosticUploadFailure>().having((e) => e.status, 'status', 413),
      ),
    );
    client.sent.response.complete(_Rejected());
    await check;
    expect(client.forcedCloses, [true]);
  });

  test('清空会话立即强制关闭所有已发出且仍在等待响应的诊断上传', () async {
    final auth = _UploadAuth();
    final clients = [_SentClient(), _SentClient()];
    final completions = [
      for (final client in clients)
        expectLater(
          HttpOverrides.runZoned(
            () => RemoteDiagnostics.upload(auth),
            createHttpClient: (_) => client,
          ),
          throwsStateError,
        ),
    ];
    await Future.wait(clients.map((c) => c.sent.sent.future));
    for (final client in clients) {
      expect(client.forcedCloses, isEmpty);
    }
    RemoteDiagnostics.clearSessionLogs();
    for (final client in clients) {
      expect(client.forcedCloses, [true]);
    }
    await Future.wait(completions);
    for (final client in clients) {
      expect(client.forcedCloses, [true]);
    }
  });
  test('网络片源概要标注 network 而非 bili', () {
    final auth = _UploadAuth();
    final source = PartySource.network(
      url: 'https://media.example/a.m3u8',
      title: '合成',
    );
    auth.room.value = Room.parse({
      'id': 'fixture',
      'playback': {
        'fileId': 'remote:${source.descriptor}',
        'remote': source.fields,
      },
    });
    final summary =
        (RemoteDiagnostics.build(auth: auth)['network'] as List).first;
    expect(summary['message'], contains('selection=network'));
  });
  test('概要首行包含安全环境字段，并保留每通道 60 条上限', () async {
    await RemoteDiagnostics.loadEnvironment();
    final auth = _UploadAuth();
    for (final (fileId, live, expected) in [
      (null, false, 'empty'),
      ('fixture-drive', false, 'drive'),
      ('fixture-live', true, 'live'),
      ('remote:bili://BV1234567890/1/1', false, 'bili'),
    ]) {
      auth.room.value = Room.parse({
        'id': 'private-room-name',
        'capabilities': {'sourceV2': true},
        'playback': {'fileId': fileId, 'isLive': live},
      });
      final summary =
          (RemoteDiagnostics.build(auth: auth)['network'] as List).first;
      expect(summary['level'], 'info');
      for (final value in [
        'version=1.1.24+140',
        'platform=${Platform.operatingSystem}',
        'role=owner',
        'selection=$expected',
        'sourceV2=true',
        'engine=${Platform.isAndroid ? 'Media3' : 'MPV'}',
        'biliLogin=false',
      ]) {
        expect(summary['message'], contains(value));
      }
      expect(summary['message'], isNot(contains('private-room-name')));
    }
    for (var i = 0; i < 80; i++) {
      NetworkLogController.instance.add('network $i');
      VideoLog.instance.add('playback $i');
      ArtworkLog.instance.add('artwork $i');
    }
    final snapshot = RemoteDiagnostics.build(auth: auth);
    for (final channel in ['network', 'playback', 'artwork']) {
      expect(snapshot[channel], hasLength(60));
      expect((snapshot[channel] as List).last['message'], '$channel 79');
    }
    expect((snapshot['network'] as List)[1]['message'], 'network 21');
  });

  test('UTF-8 与 JSON 转义后的快照不超过 60000 字节和字符', () {
    for (var i = 0; i < 80; i++) {
      final message = '编号$i ${'星🌟\u0000' * 100}';
      NetworkLogController.instance.add(message);
      VideoLog.instance.add(message);
      ArtworkLog.instance.add(message);
    }
    final payload = RemoteDiagnostics.encode();
    expect(utf8.encode(payload).length, lessThanOrEqualTo(60000));
    expect(payload.length, lessThanOrEqualTo(60000));
    final snapshot = jsonDecode(payload) as Map;
    expect(snapshot['schema'], 1);
    expect((snapshot['network'] as List).first['message'], startsWith('环境'));
    for (final channel in ['network', 'playback', 'artwork']) {
      expect((snapshot[channel] as List).last['message'], startsWith('编号79'));
    }
  });

  test('诊断上传失败区分体积、超时与登录，绝不回显异常内容', () {
    expect(
      RemoteDiagnostics.failureMessage(const DiagnosticUploadFailure(413)),
      contains('HTTP 413'),
    );
    expect(
      RemoteDiagnostics.failureMessage(TimeoutException('private')),
      contains('超时'),
    );
    expect(RemoteDiagnostics.failureMessage(StateError('未登录')), contains('登录'));
    expect(
      RemoteDiagnostics.failureMessage(const DiagnosticUploadFailure(401)),
      contains('登录'),
    );
    expect(
      RemoteDiagnostics.failureMessage(StateError('private')),
      isNot(contains('private')),
    );
  });

  test('选片提示和失败日志只使用已知类型、状态和错误码', () {
    expect(
      selectionErrorMessage(const SourceFailure('FORBIDDEN')),
      contains('权限'),
    );
    expect(
      selectionErrorMessage(TimeoutException('fixture-secret')),
      contains('超时'),
    );
    expect(
      selectionErrorMessage(const SourceFailure(null, status: 501)),
      contains('不支持'),
    );
    final network = NetworkLogController.instance;
    network.addFailure(
      'play-remote',
      const SourceFailure('FORBIDDEN', status: 403),
    );
    network.addFailure(
      'play-remote',
      const SourceFailure('FORBIDDEN', status: 403),
    );
    VideoLog.instance.addFailure(
      'playParty',
      const SourceFailure('FIXTURE_SECRET'),
    );
    expect(
      network.entries.single.message,
      contains('HTTP 403 · code=FORBIDDEN'),
    );
    expect(RemoteDiagnostics.encode(), isNot(contains('FIXTURE_SECRET')));
  });

  test('清除多种凭据、签名 URL 和裸查询参数', () {
    final network = NetworkLogController.instance;
    network.add('Cookie: arbitrary=fixture_1; SESSDATA=fixture_2,part,part');
    network.add(
      'SESSDATA=fixture_3,part,part; bili_jct=fixture_4; DedeUserID=fixture_5',
    );
    network.add(
      'media_ticket=fixture_6 sign="fixture_7 with spaces" access_key=fixture_8',
    );
    network.add('复现 /media?custom=fixture_9&key=fixture_10');
    network.add(
      'https://cdn.example.com/path(foo);id?sign=fixture_11&extra=fixture_12',
    );
    network.add(r'https:\/\/cdn.example.com/a?opaque=fixture_13%20suffix');
    network.add('//cdn.example.com/file?opaque=fixture_14');
    network.add('%68ttps%3A%2F%2Fcdn.example.com%2Ffile%3Fsign%3Dfixture_15');
    network.add(
      'https://fixture_16@cdn.example.com/fixture_17?arbitrary=fixture_18',
    );
    network.add('Set-Cookie: opaque=fixture_19; others=fixture_20');
    final payload = RemoteDiagnostics.encode();
    expect(payload, isNot(contains('fixture_')));
    expect(payload, isNot(contains('with spaces')));
    expect(payload, isNot(contains('suffix')));
    expect(payload, isNot(contains('part,part')));
    expect(payload, isNot(contains('cdn.example.com/')));
    expect(payload, contains('cdn.example.com'));
  });

  test('远程诊断只保留有限日志并脱敏凭据和 URL', () {
    final network = NetworkLogController.instance;
    final video = VideoLog.instance;
    final artwork = ArtworkLog.instance;
    network.clear();
    video.clear();
    artwork.clear();
    network.add('请求 https://example.com/path?a=token123');
    network.add('Authorization: Bearer abc123');
    video.add('打开媒体 https://cdn.example.com/video.mp4?auth_key=secret');
    final data = RemoteDiagnostics.build(
      network: network,
      playback: video,
      artwork: artwork,
      now: DateTime.utc(2026, 1, 1),
    );
    final text = jsonEncode(data);
    expect(text, isNot(contains('abc123')));
    expect(text, isNot(contains('secret')));
    expect(text, contains('example.com'));
    expect(text, isNot(contains('/path')));
    expect(data['schema'], 1);
    network.clear();
    video.clear();
    artwork.clear();
  });
}

class _UnwritableRequest extends Fake implements HttpClientRequest {}
