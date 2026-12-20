import 'dart:convert';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'source_v2.dart';
import 'library_work_info.dart';

part 'library_activity.dart';

/// 只持久化收藏ID；标题、URL、凭据与资源授权全部重新从当前房间取得。
class LibrarySources extends ChangeNotifier with _Activity {
  LibrarySources(this.source) {
    source.addListener(_changed);
    _scope = source.scopeIdentity;
    _owner = source.owner;
  }
  @override
  final SourceV2Controller source;
  @override
  String? storageKey;
  String _roomId = '';
  bool belongsToRoom(String room) => room.isNotEmpty && _roomId == room;
  String? _workKey;
  Set<String> _workIds = {};
  Set<String> _legacyWorkIds = {};
  @override
  Set<String> get legacyWorkIds => _legacyWorkIds;
  Object? _scope;
  bool _owner = false;
  @override
  int _epoch = 0;
  @override
  bool _disposed = false;
  @override
  bool ready = false;
  @override
  bool saving = false;
  bool _refreshing = false;
  String error = '';
  Set<String> _ids = {};
  int? get favoriteCount => ready && source.enabled && source.code.isEmpty
      ? resources
            .where(
              (r) => r.work != null
                  ? _workIds.contains(r.work)
                  : _ids.contains(r.id),
            )
            .map((r) => r.identity)
            .toSet()
            .length
      : null;
  List<SourceResource>? _snapshot;
  List<SourceResource> _visible = const [];
  Set<SourceResource> _membership = const {};

  @override
  List<SourceResource> get resources {
    if (!ready || !source.enabled || source.code.isNotEmpty) return const [];
    final entries = source.entries;
    if (!identical(_snapshot, entries)) {
      _snapshot = entries;
      _visible = List.unmodifiable(entries.where((r) => !r.directory));
      _membership = _visible.toSet();
    }
    return _visible;
  }

  bool containsResource(SourceResource resource) =>
      resources.isNotEmpty && _membership.contains(resource);
  bool isFavorite(SourceResource r) =>
      ready &&
      source.enabled &&
      source.code.isEmpty &&
      containsResource(r) &&
      (r.work == null ? _ids.contains(r.id) : _workIds.contains(r.work));
  String displayTitle(SourceResource r) {
    final title = source.workInfo(r.work)?['title'];
    if (title is String && title.trim().isNotEmpty) return title;
    return r.workTitle ?? r.title;
  }

  List<SourceResource> search(String query, {bool favoritesOnly = false}) {
    final seen = <String>{};
    final search = TitleQuery(query);
    final matches = <SourceResource>[];
    for (final r in resources) {
      if (seen.contains(r.identity)) continue;
      if (!favoritesOnly && r.unavailable) continue;
      if (favoritesOnly &&
          (!(r.work == null
                  ? _ids.contains(r.id)
                  : _workIds.contains(r.work)) ||
              (onlyUpdates && !_visibleUpdates.contains(r.work)))) {
        continue;
      }
      final aliases = workNames(source.workInfo(r.work)?['aliases']);
      if (search.matches(displayTitle(r), aliases) && seen.add(r.identity)) {
        matches.add(r);
      }
    }
    return search.rank(matches, displayTitle);
  }

  void bindIdentity(String server, String account, String room) {
    final next = server.isEmpty || account.isEmpty || room.isEmpty
        ? null
        : 'library.favorites.v1.${jsonEncode([server, account, room])}';
    if (storageKey == next) return;
    _roomId = next == null ? '' : room;
    storageKey = next;
    _workKey = next == null
        ? null
        : 'library.works.v1.${jsonEncode([server, account])}';
    _invalidate();
  }

  void _invalidate() {
    _epoch++;
    _snapshot = null;
    _visible = const [];
    _membership = const {};
    _clearActivity();
    ready = false;
    saving = false;
    _refreshing = false;
    _ids = {};
    _workIds = {};
    _legacyWorkIds = {};
    error = '';
    notifyListeners();
  }

  void _changed() {
    if (_scope != source.scopeIdentity ||
        _owner != source.owner ||
        !source.enabled) {
      _scope = source.scopeIdentity;
      _owner = source.owner;
      _invalidate();
    } else {
      notifyListeners();
    }
  }

  Future<void> refresh() async {
    final key = storageKey;
    if (key == null || !source.enabled || source.busy || _refreshing) return;
    final epoch = _epoch;
    _refreshing = true;
    ready = false;
    error = '';
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || epoch != _epoch) return;
      final ids = (prefs.getStringList(key) ?? []).toSet();
      await source.list();
      if (_disposed || epoch != _epoch) return;
      if (!source.enabled || source.code.isNotEmpty) {
        error = source.code;
        return;
      }
      _ids = ids;
      _legacyWorkIds = (prefs.getStringList(_workKey!) ?? []).toSet();
      _workIds = {..._legacyWorkIds};
      _readDurations(prefs);
      ready = true;
      if (source.libraryActivity) {
        notifyListeners();
        await Future.wait([loadFavorites(), loadUpdates(), loadHistory()]);
      }
    } catch (_) {
      if (!_disposed && epoch == _epoch) error = 'LOCAL_STORAGE_FAILED';
    } finally {
      if (!_disposed && epoch == _epoch) {
        _refreshing = false;
        notifyListeners();
      }
    }
  }

  Future<bool> toggleFavorite(SourceResource resource) =>
      setFavorite(resource, !isFavorite(resource));
  Future<bool> setFavorite(SourceResource resource, bool enabled) async {
    if (_disposed ||
        saving ||
        !ready ||
        storageKey == null ||
        !containsResource(resource)) {
      return false;
    }
    if (isFavorite(resource) == enabled) return true;
    _favoriteSerial++;
    final epoch = _epoch;
    final shared = resource.work != null;
    final key = shared ? _workKey! : storageKey!;
    final next = Set<String>.of(shared ? _workIds : _ids);
    if (!next.remove(resource.identity)) next.add(resource.identity);
    saving = true;
    error = '';
    notifyListeners();
    try {
      if (shared && source.libraryActivity) {
        final result = await activity('favorite', {
          'work': resource.work,
          'enabled': enabled,
        });
        if (result?['success'] != true ||
            result?['favorite'] != enabled ||
            epoch != _epoch) {
          return false;
        }
        if (!enabled && _legacyWorkIds.contains(resource.work)) {
          final prefs = await SharedPreferences.getInstance();
          if (_disposed || epoch != _epoch) return false;
          final remaining = {..._legacyWorkIds}..remove(resource.work);
          if (!await prefs.setStringList(key, remaining.toList())) {
            throw StateError('save');
          }
          if (_disposed || epoch != _epoch) return false;
          _legacyWorkIds = remaining;
        }
        _workIds = next;
        if (!enabled) notices.remove(resource.work);
        return true;
      }
      final prefs = await SharedPreferences.getInstance();
      if (_disposed || epoch != _epoch) return false;
      if (!await prefs.setStringList(key, next.toList()..sort())) {
        throw StateError('Save failed');
      }
      if (_disposed || epoch != _epoch) return false;
      if (shared) {
        _workIds = next;
      } else {
        _ids = next;
      }
      return true;
    } catch (_) {
      if (!_disposed && epoch == _epoch) error = 'LOCAL_STORAGE_FAILED';
      return false;
    } finally {
      if (!_disposed && epoch == _epoch) {
        saving = false;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    source.removeListener(_changed);
    super.dispose();
  }
}
