import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/video_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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
