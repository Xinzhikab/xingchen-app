import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Stores only opaque fingerprints in least-to-most-recent order.
class PlaybackCodecHints {
  static String? roomScope(String? cacheScope, Object? generation) =>
      cacheScope == null || generation is! int
      ? null
      : jsonEncode([cacheScope, generation]);

  static final shared = PlaybackCodecHints();
  static const _preference = 'playbackSoftwareHints.v1';
  static const _capacity = 120;
  static final _fingerprint = RegExp(r'^[a-f0-9]{64}$');

  final _keys = <String>{};
  final _touchedDuringLoad = <String>{};
  SharedPreferences? _prefs;
  Future<void>? _preparing;
  bool _loaded = false;
  Future<void> _pendingWrite = Future<void>.value();

  Future<void> prepare() => _preparing ??= _load();

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_preference) ?? [];
      final restored = {
        for (final key in saved.reversed.take(_capacity).toList().reversed)
          if (_fingerprint.hasMatch(key) && !_touchedDuringLoad.contains(key))
            key,
        ..._keys,
      };
      _keys
        ..clear()
        ..addAll(restored);
      _trim();
      _prefs = prefs;
      if (_touchedDuringLoad.isNotEmpty) await _save();
    } catch (_) {
      // Playback can still learn hints for this process.
    } finally {
      _touchedDuringLoad.clear();
      _loaded = true;
    }
  }

  static String? _key(String scope, Map file) {
    final id = file['fileId'] ?? file['id'];
    if (scope.trim().isEmpty ||
        (id is! String && id is! int) ||
        id.toString().trim().isEmpty) {
      return null;
    }
    return sha256
        .convert(utf8.encode(jsonEncode([scope.trim(), '$id'])))
        .toString();
  }

  bool shouldPreferSoftware(String scope, Map file) {
    final key = _key(scope, file);
    if (key == null || !_keys.contains(key)) return false;
    if (_keys.last != key) {
      _keys.remove(key);
      _keys.add(key);
      unawaited(_save());
    }
    return true;
  }

  void _trim() {
    while (_keys.length > _capacity) {
      _keys.remove(_keys.first);
    }
  }

  Future<void> markPreferSoftware(String scope, Map file) {
    final key = _key(scope, file);
    if (key == null) return Future<void>.value();
    if (!_loaded) _touchedDuringLoad.add(key);
    _keys.remove(key);
    _keys.add(key);
    _trim();
    return _loaded ? _save() : prepare().then((_) => _save());
  }

  Future<void> clearHint(String scope, Map file) {
    final key = _key(scope, file);
    if (key == null) return Future<void>.value();
    if (!_loaded) {
      _touchedDuringLoad.add(key);
      _keys.remove(key);
      return prepare().then((_) => _save());
    }
    if (!_keys.remove(key)) return Future<void>.value();
    return _save();
  }

  Future<void> _save() {
    final prefs = _prefs;
    if (prefs == null) return Future<void>.value();
    return _pendingWrite = _pendingWrite.then((_) async {
      try {
        await prefs.setStringList(_preference, _keys.toList());
      } catch (_) {
        // A preferences error must never get in the way of playback.
      }
    });
  }
}
