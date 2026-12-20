import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/player/player_room_danmaku_preferences.dart';

void main() {
  test(
    'room chat fly preference defaults on and persists only a boolean',
    () async {
      SharedPreferences.setMockInitialValues({});
      final first = RoomDanmakuPreferences();
      await first.load();
      expect(first.enabled, isTrue);
      await first.setEnabled(false);
      final second = RoomDanmakuPreferences();
      await second.load();
      expect(second.enabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys(), {RoomDanmakuPreferences.storageKey});
      first.dispose();
      second.dispose();
    },
  );
}
