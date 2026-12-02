import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/session.dart';

void main() {
  test('learnMountAndPrefixFromPath aligns mount root and media prefix', () {
    final s = AppSession.I;
    s.quarkMountRoot = '';
    s.quarkMediaPrefix = '';

    s.learnMountAndPrefixFromPath(
      '/https:/pan.quark.cn/list#/list/all/abc-video/夸克自动转存测试/video/动漫/蜡笔小新/01.mp4',
    );

    expect(
      s.quarkMountRoot,
      '/https:/pan.quark.cn/list#/list/all/abc-video',
    );
    expect(s.quarkMediaPrefix, '夸克自动转存测试/video');
    expect(
      s.normalizeQuarkPath('/动漫/蜡笔小新/01.mp4'),
      '/https:/pan.quark.cn/list#/list/all/abc-video/夸克自动转存测试/video/动漫/蜡笔小新/01.mp4',
    );
  });
}
