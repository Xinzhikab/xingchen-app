import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/pages/video/video_page.dart';
import 'package:xingchen/kazumi/pages/player/player_item.dart';

void main() {
  test('Kazumi 原版页面与播放器依赖可编译，控制栏资源可以加载', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(VideoPage.new, isA<Function>());
    expect(PlayerItem.new, isA<Function>());
    for (final file in [
      'danmaku_off.svg',
      'danmaku_setting.svg',
      'forward_80.png',
    ]) {
      expect(
        (await rootBundle.load('assets/images/$file')).lengthInBytes,
        greaterThan(0),
      );
    }
  });
}
