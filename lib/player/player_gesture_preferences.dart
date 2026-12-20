import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'player_interaction_surface.dart';

/// Local input configuration, never a room command or capability grant.
class PlayerGesturePreferences extends ChangeNotifier {
  PlayerGesturePreferences({
    Future<String?> Function()? read,
    Future<bool> Function(String)? write,
  }) : _read = read ?? _readLocal,
       _write = write ?? _writeLocal;

  static const storageKey = 'player_gestures.v1';
  final Future<String?> Function() _read;
  final Future<bool> Function(String) _write;
  PlayerInteractionOptions _options = const PlayerInteractionOptions();
  PlayerInteractionOptions get options => _options;
  Future<void> _writes = Future<void>.value();
  int _revision = 0;
  bool _disposed = false;
  bool saveError = false;

  static Future<String?> _readLocal() async =>
      (await SharedPreferences.getInstance()).getString(storageKey);
  static Future<bool> _writeLocal(String value) async =>
      (await SharedPreferences.getInstance()).setString(storageKey, value);

  static double _value(dynamic raw, double min, double max, double fallback) =>
      raw is num && raw.isFinite && raw >= min && raw <= max
      ? raw.toDouble()
      : fallback;

  Future<void> load() async {
    final revision = _revision;
    try {
      final raw = await _read();
      if (_disposed || revision != _revision || raw == null) return;
      final data = jsonDecode(raw);
      if (data is! Map) return;
      _options = PlayerInteractionOptions(
        sensitivity: _value(data['sensitivity'], .5, 3, 1),
        doubleTapSeconds: _value(data['doubleTapSeconds'], 5, 30, 10),
        holdRate: _value(data['holdRate'], 1.5, 3, 2),
      );
      notifyListeners();
    } catch (_) {
      // Absent, malformed or inaccessible storage retains existing defaults.
    }
  }

  Future<void> save(PlayerInteractionOptions value) {
    if (_disposed) return Future<void>.value();
    if (_value(value.sensitivity, .5, 3, -1) < 0 ||
        _value(value.doubleTapSeconds, 5, 30, -1) < 0 ||
        _value(value.holdRate, 1.5, 3, -1) < 0) {
      return Future<void>.error(ArgumentError('Invalid gesture settings'));
    }
    _options = value;
    final revision = ++_revision;
    final encoded = jsonEncode({
      'sensitivity': value.sensitivity,
      'doubleTapSeconds': value.doubleTapSeconds,
      'holdRate': value.holdRate,
    });
    notifyListeners();
    final result = _writes.then((_) async {
      try {
        if (!await _write(encoded)) {
          throw StateError('Gesture settings were not saved');
        }
        if (!_disposed && revision == _revision) {
          saveError = false;
          notifyListeners();
        }
      } catch (_) {
        if (!_disposed && revision == _revision) {
          saveError = true;
          notifyListeners();
        }
        rethrow;
      }
    });
    _writes = result.catchError((Object _) {});
    return result;
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
