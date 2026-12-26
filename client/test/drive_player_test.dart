import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/drive_player.dart';

void main() {
  test('网盘直链使用独立内核，同源和直播保持原处理', () {
    expect(useDriveEngine('provider-direct'), isTrue);
    expect(useDriveEngine('authorized-direct', provider: 'openlist'), isTrue);
    expect(useDriveEngine('authorized-direct', provider: 'network'), isFalse);
    expect(useDriveEngine('provider-direct', live: true), isFalse);
    expect(useDriveEngine('same-origin'), isFalse);
    expect(useDriveEngine('licensed-public-direct'), isFalse);
    expect(driveConfig.bufferSize, 64 * 1024 * 1024);
  });
}
