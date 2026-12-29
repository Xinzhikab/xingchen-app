import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/video_log.dart';

class _UploadAuth extends AuthService {
  _UploadAuth() : super.forTest(const MethodChannel('test/diagnostic-upload')) {
    sessionToken = 'fixture';
  }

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
    if (force) sent.response.completeError(const SocketException('closed'));
  }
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
