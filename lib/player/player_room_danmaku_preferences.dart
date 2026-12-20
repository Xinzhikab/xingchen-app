import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Room chat fly display only; deliberately independent of live-source prefs.
class RoomDanmakuPreferences extends ChangeNotifier {
  static const storageKey = 'room_chat_fly.v1';
  bool _enabled = true;
  bool get enabled => _enabled;
  bool _edited = false;
  bool _disposed = false;
  Future<void> _writes = Future<void>.value();
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || _edited) return;
      final value = prefs.get(storageKey);
      _enabled = value is bool ? value : true;
      notifyListeners();
    } catch (_) {
      /* Storage unavailable: preserve current/default setting. */
    }
  }

  Future<void> setEnabled(bool value) {
    if (_disposed) return Future<void>.value();
    _edited = true;
    _enabled = value;
    notifyListeners();
    final write = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      if (!await prefs.setBool(storageKey, value)) {
        throw StateError('Room chat fly setting was not saved');
      }
    });
    _writes = write.catchError((Object _) {});
    return write;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
