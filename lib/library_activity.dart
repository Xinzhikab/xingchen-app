part of 'library_sources.dart';

typedef LibraryRow = Map<String, dynamic>;

/// A request belongs to a single authenticated membership, including on reconnect.
mixin _Activity on ChangeNotifier {
  SourceV2Controller get source;
  int get _epoch;
  bool get _disposed;
  bool get ready;
  bool get saving;
  set _workIds(Set<String> value);
  Set<String> get legacyWorkIds;
  String? get storageKey;
  String get _durationKey => 'library.duration.v1.$storageKey';
  Map<String, double> _durations = {};
  String _keyFor(LibraryRow row) => jsonEncode([row['work'], row['episodeId']]);
  bool _validPosition(LibraryRow row, double? duration) {
    final seconds = row['seconds'];
    return seconds is num && seconds.isFinite && seconds >= 0 &&
        (duration == null || duration <= 0 || seconds <= duration);
  }
  void _readDurations(SharedPreferences prefs) {
    try {
      final saved = jsonDecode(prefs.getString(_durationKey) ?? '{}') as Map;
      _durations = {
        for (final e in saved.entries)
          if (e.value is num && e.value > 0) e.key: (e.value as num).toDouble(),
      };
    } catch (_) {
      _durations = {};
    }
  }

  Future<void> _rememberDuration(LibraryRow row, double duration) async {
    if (!duration.isFinite || duration <= 0 || storageKey == null) return;
    final key = _keyFor(row);
    if (_durations[key] == duration) return;
    _durations.remove(key);
    _durations[key] = duration;
    if (_durations.length > 500) _durations.remove(_durations.keys.first);
    final epoch = _epoch;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_disposed && epoch == _epoch) {
        await prefs.setString(_durationKey, jsonEncode(_durations));
      }
    } catch (_) {
      /* Playback must not depend on optional duration hints. */
    }
  }

  List<SourceResource> get resources;
  int _favoriteSerial = 0, _noticeSerial = 0, _historySerial = 0;
  // A checkpoint can return after the matching history snapshot was deleted.
  // The server clock increases monotonically per account, even after deletion.
  final Map<String, int> _deletedThrough = {};
  List<LibraryRow> episodeHistory = const [];
  List<LibraryRow> historyRows = const [];
  Map<String, LibraryRow> notices = {};
  bool _onlyUpdates = false;
  Set<String> _visibleUpdates = {};
  bool get onlyUpdates => _onlyUpdates;
  set onlyUpdates(bool value) {
    _onlyUpdates = value;
    _visibleUpdates = notices.keys.toSet();
    notifyListeners();
  }

  void _clearActivity() {
    _deletedThrough.clear();
    _durations = {};
    episodeHistory = const [];
    historyRows = const [];
    notices = {};
    _visibleUpdates = {};
    _onlyUpdates = false;
  }

  Future<LibraryRow?> activity(String op, [LibraryRow args = const {}]) async {
    if (!source.libraryActivity ||
        !source.enabled ||
        !ready ||
        _disposed ||
        source.code.isNotEmpty) {
      return null;
    }
    final epoch = _epoch;
    try {
      final result = await source.post('library', {'op': op, ...args});
      if (_disposed ||
          epoch != _epoch ||
          !ready ||
          !source.enabled ||
          source.code.isNotEmpty) {
        return null;
      }
      return result;
    } catch (_) {
      return null;
    }
  }

  Future<List<LibraryRow>?> _pages(
    String op, [
    LibraryRow fields = const {},
  ]) async {
    final result = <LibraryRow>[];
    final seen = <String>{};
    String? after;
    do {
      final page = await activity(op, {...fields, 'after': ?after});
      if (page?['success'] != true || page?['items'] is! List) return null;
      for (final row in page!['items']) {
        if (row is! LibraryRow) return null;
        result.add(row);
      }
      final cursor = page['next'];
      if (cursor == null) break;
      if (cursor is! String || cursor.isEmpty || !seen.add(cursor)) return null;
      after = cursor;
    } while (true);
    return result;
  }

  Future<void> loadFavorites() async {
    final serial = ++_favoriteSerial, epoch = _epoch;
    final items = await _pages('favorites');
    if (items == null ||
        _disposed ||
        epoch != _epoch ||
        serial != _favoriteSerial ||
        saving) {
      return;
    }
    _workIds = {
      ...legacyWorkIds,
      ...items.map((i) => i['work']).whereType<String>(),
    };
    notifyListeners();
  }

  Future<void> loadHistory() async {
    final serial = ++_historySerial, epoch = _epoch;
    final pages = await Future.wait([
      _pages('history-episodes'),
      _pages('history', {'scope': 'personal'}),
    ]);
    final rows = pages.first ?? pages.last;
    if (rows == null ||
        _disposed ||
        epoch != _epoch ||
        serial != _historySerial) {
      return;
    }
    final visible = resources.map((r) => r.work).whereType<String>().toSet();
    episodeHistory = rows
        .where(
          (r) =>
              visible.contains(r['work']) &&
              r['episodeId'] is String &&
              r['updated'] is int &&
              _validPosition(r, _durations[_keyFor(r)]),
        )
        .map(
          (row) => <String, dynamic>{
            ...row,
            if (_durations.containsKey(_keyFor(row)))
              'duration': _durations[_keyFor(row)],
          },
        )
        .toList();
    // Only the resume projection knows whether deleting the latest episode hid a work.
    final latest = {
      for (final row in pages.last ?? []) (row['work'], row['episodeId']),
    };
    historyRows = episodeHistory
        .where((row) => latest.contains((row['work'], row['episodeId'])))
        .toList();
    onHistoryChanged();
    notifyListeners();
  }

  void onHistoryChanged() {}
  void forgetHistory(List<LibraryRow> removed) {
    _historySerial++;
    for (final row in removed) {
      final work = row['work'], updated = row['updated'];
      if (work is String &&
          updated is int &&
          updated > (_deletedThrough[work] ?? -1)) {
        _deletedThrough[work] = updated;
      }
    }
    final keys = removed
        .map((e) => (e['work'], e['episodeId'], e['updated']))
        .toSet();
    episodeHistory = episodeHistory
        .where((e) => !keys.contains((e['work'], e['episodeId'], e['updated'])))
        .toList();
    historyRows = historyRows
        .where((e) => !keys.contains((e['work'], e['episodeId'], e['updated'])))
        .toList();
    notifyListeners();
  }

  Future<void> checkpoint(
    String id,
    int revision,
    bool shared,
    double duration,
  ) async {
    if (!resources.any((r) => r.id == id && r.work != null && !r.unavailable)) {
      return;
    }
    final args = {'resourceId': id, 'revision': revision};
    if (shared) unawaited(activity('checkpoint', {...args, 'scope': 'room'}));
    final epoch = _epoch;
    final result = await activity('checkpoint', {...args, 'scope': 'personal'});
    if (epoch != _epoch || _disposed || result?['success'] != true) return;
    final row = result!;
    if (row['work'] is! String ||
        row['episodeId'] is! String ||
        row['updated'] is! int ||
        !_validPosition(row, duration > 0 ? duration : _durations[_keyFor(row)])) {
      return;
    }
    if (row['updated'] <= (_deletedThrough[row['work']] ?? -1)) return;
    bool same(LibraryRow r) =>
        r['work'] == row['work'] && r['episodeId'] == row['episodeId'];
    if (episodeHistory.any((r) => same(r) && r['updated'] > row['updated'])) {
      return;
    }
    _historySerial++;
    unawaited(_rememberDuration(row, duration));
    final entry = {...row, 'duration': _durations[_keyFor(row)] ?? 0};
    episodeHistory = [entry, ...episodeHistory.where((r) => !same(r))];
    if (!historyRows.any(
      (r) => r['work'] == row['work'] && r['updated'] > row['updated'],
    )) {
      historyRows = [
        entry,
        ...historyRows.where((r) => r['work'] != row['work']),
      ];
    }
    onHistoryChanged();
    notifyListeners();
  }

  Future<void> loadUpdates() async {
    final serial = ++_noticeSerial, epoch = _epoch;
    final items = await _pages('updates');
    if (items == null ||
        _disposed ||
        epoch != _epoch ||
        serial != _noticeSerial) {
      return;
    }
    final visible = resources.map((r) => r.work).whereType<String>().toSet();
    notices = {
      for (final r in items)
        if (visible.contains(r['work']) && r['notice'] is String)
          r['work'] as String: r,
    };
    _visibleUpdates = notices.keys.toSet();
    notifyListeners();
  }

  String updateLabel(SourceResource r) {
    final entry = notices[r.work];
    if (entry == null) return '';
    final count = entry['newEpisodes'];
    if (count is int && count > 0) return '新增 $count 集';
    return entry['restored'] == true ? '片源恢复' : '有更新';
  }

  Future<bool> readNotice(SourceResource resource) async {
    final id = notices[resource.work]?['notice'];
    if (id is! String || !resources.contains(resource)) return false;
    return markRead([id], single: true);
  }

  Future<bool> markRead(List<String> ids, {bool single = false}) async {
    if (ids.isEmpty) return true;
    final epoch = _epoch;
    final frozen = ids.toSet().toList(growable: false);
    if (single && frozen.length != 1) return false;
    for (var start = 0; start < frozen.length; start += 1000) {
      if (_disposed || epoch != _epoch) return false;
      final batch = frozen.skip(start).take(1000).toList();
      final result = single
          ? await activity('ack', {'notice': batch.single})
          : await activity('ack-all', {'notices': batch});
      if (_disposed || epoch != _epoch || result?['success'] != true) {
        return false;
      }
      _noticeSerial++;
      final snapshot = batch.toSet();
      notices.removeWhere((_, entry) => snapshot.contains(entry['notice']));
      notifyListeners();
    }
    return true;
  }
}
