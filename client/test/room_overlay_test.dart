import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/room_danmaku.dart';
import 'package:xingchen/kazumi/services/platform/display_mode_service.dart';
import 'package:canvas_danmaku/models/danmaku_content_item.dart';

void main() {
  final messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  const channel = MethodChannel('xingchen/room');
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(SystemChannels.platform, null);
  });
  test('全屏隐藏，退出恢复星辰系统栏', () async {
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'setPlayerFullscreen');
      calls.add(call.arguments);
      return true;
    });
    await DisplayModeService.applyAndroidBars(true);
    await DisplayModeService.applyAndroidBars(false);
    expect(calls, [true, false]);
  });
  test('旧 Android 使用沉浸模式并恢复', () async {
    final modes = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async => false);
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      modes.add(call.arguments);
      return null;
    });
    await DisplayModeService.applyAndroidBars(true);
    await DisplayModeService.applyAndroidBars(false);
    expect(modes, ['SystemUiMode.immersiveSticky', 'SystemUiMode.edgeToEdge']);
  });
  test('弹幕区分聊天和视频，排除跨房跨集和重连重复事件', () {
    final feed = RoomDanmaku();
    final event = {
      'roomId': 'A',
      'text': '你好',
      'selectionVersion': 1,
      'fileId': 'v',
      'messageId': 'a',
    };
    expect(feed.accept(event, 'B', 1, 'v'), isNull);
    expect(feed.accept(event, 'A', 2, 'v'), isNull);
    expect(feed.accept(event, 'A', 1, 'z'), isNull);
    expect(feed.accept(event, 'A', 1, 'v')!.type, DanmakuItemType.scroll);
    expect(feed.accept({...event, '_clientSequence': 81}, 'A', 1, 'v'), isNull);
    expect(
      feed
          .accept(
            {...event, 'messageId': 'b', 'destination': 'chat'},
            'A',
            1,
            'v',
          )!
          .type,
      DanmakuItemType.bottom,
    );
    for (int i = 0; i < 200; i++) {
      expect(feed.accept({...event, 'messageId': i}, 'A', 1, 'v'), isNotNull);
    }
  });
}
