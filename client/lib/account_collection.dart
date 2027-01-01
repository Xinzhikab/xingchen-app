import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kazumi/utils/async_serial_queue.dart';

abstract interface class CollectionEntry {
  String get key;
  int get timestamp;
  Map<String, Object> toJson();
}

/// Drop the previous snapshot immediately. Serialize reads and writes so even
/// A → B → A cannot publish an old result or overwrite a newer toggle.
abstract class AccountCollection<T extends CollectionEntry>
    extends ChangeNotifier {
  AccountCollection(this._prefix, this._decode);
  final String _prefix;
  final T Function(Map<String, dynamic>) _decode;
  var _queue = AsyncSerialQueue();
  Map<String, T> _items = {};
  String? _scope;
  int _generation = 0;
  Future<void> _loading = Future.value();
  SharedPreferences? _preferences;

  int get generation => _generation;
  bool isBoundTo(String? scope) => scope != null && scope == _scope;
  Future<void> get ready => loading ? _loading : Future.value();
  bool get available => _preferences != null;
  bool get loading => _scope != null && !available && !_failed;
  bool _failed = false;
  List<T> get entries => List.unmodifiable(
    _items.values.toList()..sort((a, b) => b.timestamp.compareTo(a.timestamp)),
  );
  bool contains(String key) => _items.containsKey(key);

  String get _storageKey =>
      '$_prefix.${base64Url.encode(utf8.encode(_scope!))}';

  Future<void> load(String? scope) {
    if (scope?.trim().isEmpty == true) scope = null;
    if (scope == _scope && !_failed) return ready;
    final session = ++_generation;
    // An old account's queued operations are fenced by generation. A fresh
    // queue lets this account start independently, even during a slow write.
    _queue = AsyncSerialQueue();
    _scope = scope;
    _preferences = null;
    _items = {};
    _failed = false;
    _loading = scope == null
        ? Future.value()
        : _queue.run(() async {
            try {
              final prefs = await SharedPreferences.getInstance();
              if (session != generation) return;
              final rows = prefs.getStringList(_storageKey) ?? const [];
              for (final row in rows) {
                try {
                  final item = _decode(jsonDecode(row) as Map<String, dynamic>);
                  _items[item.key] = item;
                } catch (_) {
                  // Ignore only the damaged entry.
                }
              }
              _preferences = prefs;
            } catch (_) {
              if (session != generation) return;
              _failed = true;
            }
            notifyListeners();
          });
    notifyListeners();
    return _loading;
  }

  @protected
  Future<bool> change(bool Function(Map<String, T>) edit) {
    final session = generation;
    return _queue.run(() async {
      final prefs = _preferences;
      if (session != generation || prefs == null) return false;
      final next = Map.of(_items);
      if (!edit(next)) return false;
      try {
        final saved = await prefs.setStringList(
          _storageKey,
          next.values.map(jsonEncode).toList(),
        );
        if (!saved || session != generation) return false;
      } catch (_) {
        return false;
      }
      _items = next;
      notifyListeners();
      return true;
    });
  }

  Future<bool> toggle(T entry) => change((items) {
    if (items.remove(entry.key) == null) items[entry.key] = entry;
    return true;
  });
}
