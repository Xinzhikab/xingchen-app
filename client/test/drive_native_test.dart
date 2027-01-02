import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/drive_player.dart';

class _Headless extends DrivePlayer {
  _Headless(super.uri);
  @override
  Future<void> attachOutput() async {
    final native = player.platform as NativePlayer;
    await native.setProperty('vo', 'null');
    await native.setProperty('vid', 'auto');
    await native.setProperty('ao', 'null');
  }
}

void main() {
  final sample = Platform.environment['XC_TEST_MEDIA'];
  test('libmpv 实际读取视频、起播和跳转', () async {
    MediaKit.ensureInitialized(libmpv: Platform.environment['XC_LIBMPV']);
    final c = _Headless(Uri.parse(sample!));
    addTearDown(c.dispose);
    await c.initialize().timeout(const Duration(seconds: 9));
    expect(c.value.size.width, greaterThan(0));
    await c.play();
    await c.player.stream.position
        .firstWhere((p) => p.inMilliseconds > 350)
        .timeout(const Duration(seconds: 5));
    expect(c.value.hasError, isFalse);
    await c.pause();
    await c.seekTo(const Duration(seconds: 3));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(c.value.position.inMilliseconds, greaterThan(2500));
  }, skip: sample == null);
}
