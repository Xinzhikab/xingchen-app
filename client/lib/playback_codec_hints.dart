import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kazumi/pages/player/controller/player_models.dart';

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

  final _keys = <String, MpvFallbackMode>{};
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
      final restored = <String, MpvFallbackMode>{};
      for (final entry in saved.reversed.take(_capacity).toList().reversed) {
        // v1 bare fingerprints remain ordinary software hints.
        final parts = entry.split(':');
        if (!_fingerprint.hasMatch(parts.first) ||
            _touchedDuringLoad.contains(parts.first)) {
          continue;
        }
        if (parts.length == 1) {
          restored[parts.first] = MpvFallbackMode.software;
        } else if (parts.length == 2 &&
            (parts.last == 'dolbyVision' ||
                parts.last == 'dolbyVisionProfile5')) {
          restored[parts.first] = parts.last == 'dolbyVisionProfile5'
              ? MpvFallbackMode.dolbyVisionProfile5
              : MpvFallbackMode.dolbyVision;
        }
      }
      restored.addAll(_keys);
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

  bool shouldPreferSoftware(String scope, Map file) =>
      preferredMpvMode(scope, file) != null;

  MpvFallbackMode? preferredMpvMode(String scope, Map file) {
    final key = _key(scope, file);
    if (key == null) return null;
    final mode = _keys[key];
    if (mode == null) return null;
    if (_keys.keys.last != key) {
      _keys.remove(key);
      _keys[key] = mode;
      unawaited(_save());
    }
    return mode;
  }

  void _trim() {
    while (_keys.length > _capacity) {
      _keys.remove(_keys.keys.first);
    }
  }

  Future<void> markPreferSoftware(
    String scope,
    Map file, {
    MpvFallbackMode mode = MpvFallbackMode.software,
  }) {
    final key = _key(scope, file);
    if (key == null) return Future<void>.value();
    if (!_loaded) _touchedDuringLoad.add(key);
    _keys.remove(key);
    _keys[key] = mode;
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
    if (_keys.remove(key) == null) return Future<void>.value();
    return _save();
  }

  Future<void> _save() {
    final prefs = _prefs;
    if (prefs == null) return Future<void>.value();
    return _pendingWrite = _pendingWrite.then((_) async {
      try {
        await prefs.setStringList(_preference, [
          for (final entry in _keys.entries)
            entry.value == MpvFallbackMode.dolbyVision
                ? '${entry.key}:dolbyVision'
                : entry.value == MpvFallbackMode.dolbyVisionProfile5
                ? '${entry.key}:dolbyVisionProfile5'
                : entry.key,
        ]);
      } catch (_) {
        // A preferences error must never get in the way of playback.
      }
    });
  }
}
