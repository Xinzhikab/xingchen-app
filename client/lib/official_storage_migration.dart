import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Older clients stored some local data under the smoke origin. Copy that
/// account's records to the shared scope without deleting the original data.
class OfficialStorageMigration {
  static final _running = <String, Future<void>>{};

  static Future<void> copyLegacyPreferences({
    required String username,
    required String legacyOrigin,
    required String canonicalOrigin,
  }) {
    final legacy = jsonEncode([legacyOrigin, username]);
    final canonical = jsonEncode([canonicalOrigin, username]);
    return _running.putIfAbsent(
      canonical,
      () => _copy(legacy, canonical).whenComplete(() {
        _running.remove(canonical);
      }),
    );
  }

  static Future<void> _copy(String legacy, String canonical) async {
    final prefs = await SharedPreferences.getInstance();
    final marker = 'official.storage.v1.$canonical';
    if (prefs.getBool(marker) == true) return;
    final previous = jsonDecode(legacy) as List;
    final next = jsonDecode(canonical) as List;

    String? translateScope(String raw) {
      final scope = jsonDecode(raw);
      if (scope is! List ||
          scope.length != 4 ||
          scope[0] != previous[0] ||
          scope[1] != previous[1]) {
        return null;
      }
      return jsonEncode([next[0], next[1], scope[2], scope[3]]);
    }

    final oldAlbum = 'watch.album.v1.${base64Url.encode(utf8.encode(legacy))}.';
    final newAlbum =
        'watch.album.v1.${base64Url.encode(utf8.encode(canonical))}.';
    final writes = <String, Object>{};
    for (final key in prefs.getKeys()) {
      Object? value = prefs.get(key);
      String? target;
      try {
        if (key == 'profile.local.v1.$legacy') {
          target = 'profile.local.v1.$canonical';
        } else if (key == 'play.resume.$legacy') {
          target = 'play.resume.$canonical';
        } else if (key.startsWith(oldAlbum)) {
          target = '$newAlbum${key.substring(oldAlbum.length)}';
        } else {
          for (final prefix in [
            'library.local.',
            'library.history.',
            'match.',
          ]) {
            if (!key.startsWith(prefix)) continue;
            final tail = key.substring(prefix.length);
            // Match keys append a work ID after the JSON scope.
            final split = prefix == 'match.' ? _listEnd(tail) : tail.length;
            if (split == 0) break;
            final scope = translateScope(tail.substring(0, split));
            if (scope != null) target = '$prefix$scope${tail.substring(split)}';
            break;
          }
          for (final prefix in [
            'watch.v1.',
            'watch.meta.v1.',
            'room.drives.v1.',
          ]) {
            if (!key.startsWith(prefix)) continue;
            final ids = jsonDecode(key.substring(prefix.length));
            if (ids is! List || ids.length != 3 || ids[0] is! String) break;
            final scope = translateScope(ids[0] as String);
            if (scope == null) break;
            final suffix = jsonEncode([scope, ids[1], ids[2]]);
            target = '$prefix$suffix';
            if (prefix != 'room.drives.v1.' && value is String) {
              final history = jsonDecode(value);
              if (history is! Map) break;
              value = jsonEncode({
                ...history,
                'key': 'watch.v1.$suffix',
                'cacheScope': scope,
              });
            }
            break;
          }
        }
      } on FormatException {
        continue;
      }
      if (target == null || value == null) continue;
      final incumbent = prefs.get(target);
      if (incumbent == null) {
        writes[target] = value;
      } else if (target.startsWith('library.local.') &&
          incumbent is List<String> &&
          value is List<String>) {
        writes[target] = {...incumbent, ...value}.toList();
      } else if (target.startsWith('watch.v1.') &&
          _watchedAt(value) > _watchedAt(incumbent)) {
        writes[target] = value;
      }
    }
    try {
      for (final entry in writes.entries) {
        final written = await switch (entry.value) {
          String value => prefs.setString(entry.key, value),
          bool value => prefs.setBool(entry.key, value),
          int value => prefs.setInt(entry.key, value),
          double value => prefs.setDouble(entry.key, value),
          List<String> value => prefs.setStringList(entry.key, value),
          _ => Future.value(false),
        };
        if (!written) throw StateError('本机数据迁移写入失败');
      }
      if (!await prefs.setBool(marker, true)) {
        throw StateError('本机数据迁移标记写入失败');
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
  }

  static int _watchedAt(Object value) {
    if (value is! String) return -1;
    try {
      final data = jsonDecode(value);
      if (data is Map && data['watchedAtMs'] is int) {
        return data['watchedAtMs'] as int;
      }
    } on FormatException {
      return -1;
    }
    return -1;
  }

  static int _listEnd(String value) {
    var inString = false, escaped = false;
    for (var i = 0; i < value.length; i++) {
      final char = value[i];
      if (escaped) {
        escaped = false;
      } else if (inString && char == r'\') {
        escaped = true;
      } else if (char == '"') {
        inString = !inString;
      } else if (!inString && char == ']') {
        return i + 1;
      }
    }
    return 0;
  }
}
