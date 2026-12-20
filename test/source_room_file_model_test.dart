import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/source_v2.dart';

void main() {
  final hex = List.filled(64, 'a').join();
  final localFile = <String, dynamic>{
    'id': hex,
    'provider': 'local-smoke',
    'title': '合成文件',
    'directory': false,
    'isLive': false,
    'syncOnly': false,
  };

  test('仅普通local-smoke合成文件接受小写64hex，UUID保持兼容', () {
    expect(SourceResource.fromJson(localFile).id, hex);
    for (final provider in ['local-smoke', 'openlist', 'hongguo-app']) {
      expect(
        SourceResource.fromJson({
          ...localFile,
          'provider': provider,
          'id': '12345678-1234-1234-1234-123456789abc',
        }).provider,
        provider,
      );
    }
  });

  test('64hex例外拒绝其他provider、目录、直播、同步及宽松布尔', () {
    for (final provider in ['openlist', 'hongguo-app', 'local-Smoke', '']) {
      expect(
        () => SourceResource.fromJson({...localFile, 'provider': provider}),
        throwsFormatException,
      );
    }
    for (final field in ['directory', 'isLive', 'syncOnly']) {
      for (final value in [true, null, 'false', 0]) {
        expect(
          () => SourceResource.fromJson({...localFile, field: value}),
          throwsFormatException,
        );
      }
    }
    for (final id in [
      hex.toUpperCase(),
      hex.substring(1),
      '${hex}a',
      '${hex.substring(1)}g',
      ' $hex',
      '/$hex',
    ]) {
      expect(
        () => SourceResource.fromJson({...localFile, 'id': id}),
        throwsFormatException,
      );
    }
  });

  test('通用授权解析拒绝same-origin/room-file及相对URL，不自动构造房间票据', () {
    final now = DateTime.utc(2026, 12, 18);
    for (final mode in ['same-origin', 'room-file']) {
      for (final url in [
        '/media/file',
        'https://server.example.invalid/media/file',
      ]) {
        expect(
          () => SourcePlaybackAuthorization.fromJson({
            'mode': mode,
            'url': url,
            'expiresAt': now
                .add(const Duration(seconds: 60))
                .millisecondsSinceEpoch,
          }, now),
          throwsFormatException,
        );
      }
    }
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        'mode': 'authorized-direct',
        'url': '/media/file',
        'expiresAt': now
            .add(const Duration(seconds: 60))
            .millisecondsSinceEpoch,
      }, now),
      throwsFormatException,
    );
    expect(
      () => SourcePlaybackAuthorization.fromJson({
        'mode': 'licensed-public-direct',
        'url': '/media/file',
        'expiresAt': null,
        'revocable': false,
      }, now),
      throwsFormatException,
    );
  });
}
