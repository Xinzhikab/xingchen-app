import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/douyin/douyin_models.dart';
import 'package:xingchen/douyin/douyin_parser.dart';

import 'fixtures.dart';

void main() {
  test('全部官方视频格式、数字边界、带文案口令', () {
    for (final input in [
      videoId,
      videoUrl,
      '$videoUrl/',
      'https://www.douyin.com/?modal_id=$videoId',
      'https://m.douyin.com/share/video/$videoId/',
      'https://www.iesdouyin.com/share/video/$videoId/',
      '7.43 复制打开抖音，看看作品 $videoUrl 复制这条口令',
      '分享（$videoUrl）。',
    ]) {
      final parsed = parseDouyinInput(input);
      expect(parsed.kind, DouyinInputKind.videoId, reason: input);
      expect(parsed.value, videoId);
    }
    for (final id in ['1' * 15, '2' * 22]) {
      expect(parseDouyinInput(id).awemeId, id);
    }
    expect(parseDouyinInput('1' * 14).kind, DouyinInputKind.keyword);
    expect(parseDouyinInput('2' * 23).kind, DouyinInputKind.keyword);
  });
  test('短链、直播链、关键词、空白与恶意链接', () {
    final parsed = parseDouyinInput(
      '7.43 复制打开抖音 https://v.douyin.com/abc_12/ 口令',
    );
    expect(parsed.kind, DouyinInputKind.shortLink);
    expect(parsed.value, 'https://v.douyin.com/abc_12/');
    for (final host in ['live.douyin.com', 'webcast.amemv.com']) {
      expect(
        parseDouyinInput('分享 https://$host/123').kind,
        DouyinInputKind.liveLink,
      );
    }
    expect(parseDouyinInput('风景 星河').kind, DouyinInputKind.keyword);
    for (final text in [
      '',
      'https://douyin.com.evil.test/video/$videoId',
      'http://www.douyin.com/video/$videoId',
      'https://secret@www.douyin.com/video/$videoId',
      'file:///tmp/video',
      'https://www.douyin.com:444/video/$videoId',
      'https://www.douyin.com/video/123',
    ]) {
      expect(
        () => parseDouyinInput(text),
        throwsA(isA<DouyinException>()),
        reason: text,
      );
    }
  });
  test('严格 HTTPS 权限与域名后缀边界', () {
    for (final host in [
      'douyin.com',
      'www.douyin.com',
      'a.b.douyin.com',
      'iesdouyin.com',
      'www.iesdouyin.com',
    ]) {
      expect(isDouyinHttpsHost(Uri.parse('https://$host/')), isTrue);
    }
    for (final raw in [
      'http://douyin.com/',
      'https://evil-douyin.com/',
      'https://douyin.com.evil.test/',
      'https://douyin.com./',
      'https://name@douyin.com/',
      'https://douyin.com:8443/',
      'https://webcast.amemv.com/',
    ]) {
      expect(isDouyinHttpsHost(Uri.parse(raw)), isFalse);
    }
  });
}
