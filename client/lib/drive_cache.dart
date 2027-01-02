import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

// A drive ID identifies a saved binding. No QR flows, paths, file handles,
// login material or complete server responses belong in preferences.
class DriveCache {
  DriveCache(String scope, String room, bool owner)
    : key = 'room.drives.v1.${jsonEncode([scope, room, owner])}';
  final String key;
  static SharedPreferences? _store;
  static Future<bool> clearRoom(String scope, String room) async {
    final prefs = await SharedPreferences.getInstance();
    var cleared = false;
    try {
      var failed = false;
      for (final owner in [true, false]) {
        final key = DriveCache(scope, room, owner).key;
        if (prefs.containsKey(key) && !await prefs.remove(key)) failed = true;
      }
      cleared = !failed;
      return cleared;
    } finally {
      // remove() evicts the in-memory value before the platform acknowledges it.
      // Restore failed entries so the next attempt can actually retry them.
      if (!cleared) await prefs.reload();
    }
  }

  static Future<void> prepare() async {
    try {
      _store = await SharedPreferences.getInstance();
    } catch (_) {
      _store = null;
    }
  }

  static List<Map<String, dynamic>> parse(Object? raw) {
    if (raw is! List) throw const FormatException();
    return raw.map((d) {
      if (d is! Map || d['drive'] is! String || d['name'] is! String) {
        throw const FormatException();
      }
      return <String, dynamic>{
        'drive': d['drive'],
        'name': d['name'],
        'canBrowse': d['canBrowse'] == true,
        if (d['provider'] is String &&
            const {'quark', '115'}.contains(d['provider']))
          'provider': d['provider'],
        if (d['scanEveryHours'] is int) 'scanEveryHours': d['scanEveryHours'],
      };
    }).toList();
  }

  List<Map<String, dynamic>>? read() {
    try {
      final value = _store?.getString(key);
      return value == null ? null : parse(jsonDecode(value));
    } catch (_) {
      return null;
    }
  }

  Future<void> write(List<Map<String, dynamic>> drives) async {
    try {
      await _store?.setString(key, jsonEncode(parse(drives)));
    } catch (_) {
      /* Keep the current list in memory if local storage is unavailable. */
    }
  }
}
