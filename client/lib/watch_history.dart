import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'kazumi/utils/async_serial_queue.dart';
import 'library_entry.dart';
import 'party_covers.dart';

const _progressPrefix = 'watch.v1.';
const _historyPrefix = 'watch.meta.v1.';

const _digestPrefix = '~sha256:';

String _positionKey(String cacheScope, Object? work, Object? episode) =>
    '$_progressPrefix${jsonEncode([cacheScope, work, episode])}';

String watchPositionKey(String cacheScope, Map file) => _positionKey(
  cacheScope,
  _mediaId(file['work']),
  _mediaId(file['episodeId'] ?? file['id']),
);

// Titles can fall back to file names. Remove links and query/fragment suffixes
// before they reach either local store.
String watchDisplayTitle(Object? value, {String fallback = '未命名影片'}) {
  if (value is! String) return fallback;
  final clean = value
      .trim()
      .replaceFirst(RegExp(r'[?#].*', dotAll: true), '')
      .trim();
  String decoded;
  try {
    decoded = Uri.decodeComponent(clean);
  } on FormatException {
    decoded = clean;
  } on ArgumentError {
    decoded = clean;
  }
  if (decoded.isEmpty ||
      RegExp(
        r':\s*[/\\]|[/\\]{2}|^[/\\]|[?#]|(?:^|[\s&])[^\s&=]+='
        r'|[\x00-\x1f\x7f]',
        caseSensitive: false,
      ).hasMatch(decoded)) {
    return fallback;
  }
  return String.fromCharCodes(clean.runes.take(160));
}

bool _isPlainId(String value) =>
    value.length <= 256 && watchDisplayTitle(value, fallback: '') == value;

Object? _mediaId(Object? value) {
  if (value is int) return value;
  if (value is! String) return null;
  if (!value.startsWith(_digestPrefix) && _isPlainId(value)) return value;
  // Opaque IDs may contain query strings. Preserve identity without writing
  // those strings to preferences or collapsing distinct IDs to one title.
  return '$_digestPrefix${sha256.convert(utf8.encode(value))}';
}

final _storedDigest = RegExp(r'^~sha256:[0-9a-f]{64}$');
Object? _storedId(Object? value) => switch (value) {
  int() => value,
  // Older network metadata can retain the raw ID. Normalize it like new IDs.
  String() when _isNetworkFileId(value) => _mediaId(value),
  String()
      when value.isNotEmpty &&
          (_isPlainId(value) || _storedDigest.hasMatch(value)) =>
    value,
  _ => null,
};

List<dynamic>? _array(String value) {
  try {
    final decoded = jsonDecode(value);
    return decoded is List ? decoded : null;
  } on FormatException {
    return null;
  }
}

bool _ownsCache(String account, String cache) {
  final a = _array(account), c = _array(cache);
  return a != null &&
      a.length == 2 &&
      c != null &&
      c.length == 4 &&
      a[0] == c[0] &&
      a[1] == c[1];
}

String? _watchSourceKind(Object? value) => switch (value) {
  'bili' => 'bili',
  'network' => 'network',
  'live' => 'live',
  'drive' => 'drive',
  'web' => 'web',
  _ => null,
};

bool _isNetworkFileId(Object? value) =>
    value is String && value.startsWith('remote:net://');

String? _providerKind(Object? value) => switch (value) {
  'bilibili' => 'bili',
  'openlist' || 'quark' || 'webdav' => 'drive',
  'network' || 'kazumi' || 'tvbox' => 'web',
  _ => _watchSourceKind(value),
};

final _libraryCoverPath = RegExp(
  r'^/(?:[\w-]+/)*[\w-]+\.(?:jpg|jpeg|png|webp|avif)$',
  caseSensitive: false,
);

String? _watchCoverUrl(Object? value) {
  if (value is! String || value.length > 512 || !value.startsWith('https://')) {
    return null;
  }
  if (publicCover(value) == value) return value;
  final uri = Uri.tryParse(value);
  if (uri != null &&
      uri.authority == uri.host &&
      uri.toString() == value &&
      _libraryCoverPath.hasMatch(uri.path) &&
      LibraryEntry.artworkUrl(value, false) == value) {
    return value;
  }
  return null;
}

class WatchMedia {
  const WatchMedia._({
    required this.cacheScope,
    required this.roomId,
    required this.fileId,
    required this.work,
    required this.episodeId,
    required this.title,
    required this.episodeTitle,
    required this.episodeNumber,
    required this.coverKey,
    this.sourceKind,
    this.coverUrl,
  });

  static WatchMedia? forFile({
    required String cacheScope,
    required String roomId,
    required Map file,
    Object? title,
    String? sourceKind,
    String? coverUrl,
  }) {
    final id = _mediaId(file['id']);
    if (id == null || _array(cacheScope)?.elementAtOrNull(2) != roomId) {
      return null;
    }
    final work = _mediaId(file['work']);
    final episodeId = _mediaId(file['episodeId'] ?? file['id']);
    if (episodeId == null) return null;
    final episode = int.tryParse('${file['episode']}');
    final season = int.tryParse('${file['season']}');
    final label = episode == null
        ? ''
        : '${season != null && season > 0 ? '第 $season 季 · ' : ''}第 $episode 集';
    return WatchMedia._(
      cacheScope: cacheScope,
      roomId: roomId,
      fileId: id,
      work: work,
      episodeId: episodeId,
      title: watchDisplayTitle(
        file['workTitle'],
        fallback: watchDisplayTitle(title ?? file['title'] ?? file['name']),
      ),
      episodeTitle: watchDisplayTitle(file['episodeTitle'], fallback: label),
      episodeNumber: episode,
      coverKey:
          _mediaId(file['coverKey'])?.toString() ??
          work?.toString() ??
          id.toString(),
      sourceKind:
          _watchSourceKind(sourceKind) ??
          (file['isLive'] == true
              ? 'live'
              : _isNetworkFileId(file['id'])
              ? 'network'
              : _watchSourceKind(file['sourceKind']) ??
                    _providerKind(file['provider'])),
      coverUrl:
          _watchCoverUrl(coverUrl) ??
          _watchCoverUrl(file['coverUrl']) ??
          _watchCoverUrl(file['cover']),
    );
  }

  final String cacheScope, roomId, title, episodeTitle, coverKey;
  final Object fileId, episodeId;
  final Object? work;
  final int? episodeNumber;
  final String? sourceKind, coverUrl;

  WatchMedia _withCover(String? candidate) {
    if (coverUrl != null || _watchCoverUrl(candidate) == null) return this;
    return WatchMedia._(
      cacheScope: cacheScope,
      roomId: roomId,
      fileId: fileId,
      work: work,
      episodeId: episodeId,
      title: title,
      episodeTitle: episodeTitle,
      episodeNumber: episodeNumber,
      coverKey: coverKey,
      sourceKind: sourceKind,
      coverUrl: candidate,
    );
  }

  String get key => _positionKey(cacheScope, work, episodeId);

  // Uncatalogued files have no work identifier shared across rooms.
  String get identity => jsonEncode([work ?? cacheScope, episodeId]);

  bool matchesFile(Map file) =>
      _mediaId(file['id']) == fileId ||
      (work != null &&
          _mediaId(file['work']) == work &&
          _mediaId(file['episodeId'] ?? file['id']) == episodeId);

  Map<String, Object?> toJson() => {
    'key': key,
    'cacheScope': cacheScope,
    'roomId': roomId,
    'fileId': fileId,
    'work': work,
    'episodeId': episodeId,
    'title': title,
    'episodeTitle': episodeTitle,
    'episode': episodeNumber,
    'coverKey': coverKey,
    'sourceKind': ?sourceKind,
    'coverUrl': ?coverUrl,
  };
}

class WatchHistoryEntry {
  const WatchHistoryEntry({
    required this.media,
    required this.positionMs,
    required this.durationMs,
    required this.watchedAtMs,
    required this.completed,
  });

  final WatchMedia media;
  final int positionMs, durationMs, watchedAtMs;
  final bool completed;

  Map<String, Object?> toJson() => {
    ...media.toJson(),
    'positionMs': positionMs,
    'durationMs': durationMs,
    'watchedAtMs': watchedAtMs,
    'completed': completed,
  };

  static WatchHistoryEntry? decode(String key, String? value) {
    if (value == null) return null;
    try {
      final map = jsonDecode(value);
      if (map is! Map ||
          map['key'] != key ||
          map['cacheScope'] is! String ||
          map['roomId'] is! String ||
          map['positionMs'] is! int ||
          map['durationMs'] is! int ||
          map['watchedAtMs'] is! int ||
          map['durationMs'] <= 0) {
        return null;
      }
      final cacheScope = map['cacheScope'] as String;
      final roomId = map['roomId'] as String;
      final id = _storedId(map['fileId']);
      final episode = _storedId(map['episodeId']);
      final work = _storedId(map['work']);
      if (id == null ||
          episode == null ||
          _array(cacheScope)?.elementAtOrNull(2) != roomId ||
          _positionKey(cacheScope, work, episode) != key) {
        return null;
      }
      final media = WatchMedia._(
        cacheScope: cacheScope,
        roomId: roomId,
        fileId: id,
        work: work,
        episodeId: episode,
        title: watchDisplayTitle(map['title']),
        episodeTitle: watchDisplayTitle(map['episodeTitle'], fallback: ''),
        episodeNumber: map['episode'] is int ? map['episode'] as int : null,
        coverKey: (_storedId(map['coverKey']) ?? work ?? id).toString(),
        sourceKind:
            _watchSourceKind(map['sourceKind']) ??
            (_isNetworkFileId(map['fileId']) ? 'network' : null),
        coverUrl: _watchCoverUrl(map['coverUrl']),
      );
      final duration = map['durationMs'] as int;
      return WatchHistoryEntry(
        media: media,
        positionMs: (map['positionMs'] as int).clamp(0, duration),
        durationMs: duration,
        watchedAtMs: map['watchedAtMs'] as int,
        completed: map['completed'] == true,
      );
    } on FormatException {
      return null;
    }
  }
}

class WatchHistoryStore extends ChangeNotifier {
  WatchHistoryStore({Future<SharedPreferences> Function()? preferences})
    : _preferences = preferences ?? SharedPreferences.getInstance;
  static final instance = WatchHistoryStore();

  final Future<SharedPreferences> Function() _preferences;
  final _queue = AsyncSerialQueue();

  static String _metadataKey(String key) =>
      '$_historyPrefix${key.substring(_progressPrefix.length)}';

  static bool _ownsKey(String account, String key) {
    if (!key.startsWith(_progressPrefix)) return false;
    final ids = _array(key.substring(_progressPrefix.length));
    return ids != null &&
        ids.length == 3 &&
        ids[0] is String &&
        _ownsCache(account, ids[0] as String);
  }

  Future<double?> resumeSeconds(String account, String cache, Map file) =>
      _queue.run(() async {
        if (!_ownsCache(account, cache) || file['isLive'] == true) return null;
        final prefs = await _preferences();
        final key = watchPositionKey(cache, file);
        final value = prefs.get(key);
        if (value is String) {
          final entry = WatchHistoryEntry.decode(key, value);
          return entry == null || entry.completed || entry.positionMs == 0
              ? null
              : entry.positionMs / 1000;
        }
        // Wave 1B previously saved a seconds value and metadata separately.
        // Seconds are authoritative for older records, including split writes.
        final legacy =
            value ??
            prefs.get(
              _positionKey(
                cache,
                file['work'],
                file['episodeId'] ?? file['id'],
              ),
            );
        if (legacy is num && legacy.isFinite && legacy > 0) {
          return legacy.toDouble();
        }
        return null;
      });

  Future<void> save(String account, WatchHistoryEntry entry) => _queue.run(
    () async {
      final key = entry.media.key;
      if (!_ownsKey(account, key) || entry.durationMs <= 0) return;
      final prefs = await _preferences();
      final existing = _readEntry(prefs, key);
      if (existing != null && existing.watchedAtMs > entry.watchedAtMs) return;
      try {
        // Timeline, completion, and resume position now share one value.
        if (!await prefs.setString(key, jsonEncode(entry.toJson()))) {
          throw StateError('无法保存观影历史');
        }
      } catch (_) {
        // The legacy preferences API updates its cache before platform I/O.
        await prefs.reload();
        rethrow;
      }
      notifyListeners();
    },
  );

  WatchHistoryEntry? _readEntry(SharedPreferences prefs, String key) {
    final value = prefs.get(key);
    if (value is String) return WatchHistoryEntry.decode(key, value);
    final metadata = prefs.get(_metadataKey(key));
    final entry = WatchHistoryEntry.decode(
      key,
      metadata is String ? metadata : null,
    );
    if (entry == null || value is! num || !value.isFinite || value < 0) {
      return null;
    }
    if (value == 0 && entry.completed) return entry;
    return WatchHistoryEntry(
      media: entry.media,
      positionMs: (value.clamp(0, entry.durationMs / 1000) * 1000).round(),
      durationMs: entry.durationMs,
      watchedAtMs: entry.watchedAtMs,
      completed: false,
    );
  }

  Iterable<String> _accountKeys(SharedPreferences prefs, String account) =>
      prefs.getKeys().where((key) => _ownsKey(account, key));

  /// Read the prepared preferences for one membership without waiting for I/O.
  List<WatchHistoryEntry> roomEntries(SharedPreferences prefs, String scope) {
    final prefix = '$_progressPrefix[${jsonEncode(scope)},';
    final rows =
        prefs
            .getKeys()
            .where((key) => key.startsWith(prefix))
            .map((key) => _readEntry(prefs, key))
            .nonNulls
            .where((entry) => entry.media.cacheScope == scope)
            .toList()
          ..sort((a, b) => b.watchedAtMs.compareTo(a.watchedAtMs));
    return rows;
  }

  Future<List<WatchHistoryEntry>> entries(String account) =>
      _queue.run(() async {
        final prefs = await _preferences();
        final rows =
            _accountKeys(
                prefs,
                account,
              ).map((key) => _readEntry(prefs, key)).nonNulls.toList()
              ..sort((a, b) {
                final order = b.watchedAtMs.compareTo(a.watchedAtMs);
                return order == 0 ? a.media.key.compareTo(b.media.key) : order;
              });
        final seen = <String>{};
        return rows.where((row) => seen.add(row.media.identity)).toList();
      });

  Future<void> delete(String account, WatchHistoryEntry entry) =>
      _queue.run(() async {
        if (!_ownsKey(account, entry.media.key)) return;
        final prefs = await _preferences();
        final target = entry.media.key;
        // Remove only aliases of this exact room key. Deduplication is a
        // timeline display rule, never a deletion rule.
        for (final key in _accountKeys(prefs, account).toList()) {
          if (key == target || prefs.get(key) is! num) continue;
          final ids = _array(key.substring(_progressPrefix.length))!;
          if (_positionKey(
                ids[0] as String,
                _mediaId(ids[1]),
                _mediaId(ids[2]),
              ) ==
              target) {
            await _remove(prefs, key);
          }
        }
        await _remove(prefs, target);
        notifyListeners();
      });

  Future<void> clear(String account) => _queue.run(() async {
    final prefs = await _preferences();
    final keys = _accountKeys(prefs, account).toSet();
    for (final raw in prefs.getKeys()) {
      if (!raw.startsWith(_historyPrefix)) continue;
      final key = '$_progressPrefix${raw.substring(_historyPrefix.length)}';
      if (_ownsKey(account, key)) keys.add(key);
    }
    try {
      for (final key in keys) {
        await _remove(prefs, key);
      }
    } finally {
      notifyListeners();
    }
  });

  Future<void> _remove(SharedPreferences prefs, String key) async {
    final metadata = _metadataKey(key);
    try {
      if ((prefs.containsKey(metadata) && !await prefs.remove(metadata)) ||
          (prefs.containsKey(key) && !await prefs.remove(key))) {
        throw StateError('无法删除观影历史');
      }
    } catch (_) {
      await prefs.reload();
      rethrow;
    }
  }
}

/// Owns samples from one playback attempt. A boundary can flush its last
/// accepted sample even after the room has published the next selection.
class WatchHistoryWriter {
  WatchHistoryWriter({
    required this.store,
    required this.accountScope,
    required this.media,
    required this.isLive,
    required this.isCurrent,
    this.resolveCover,
    int Function()? nowMs,
    this.interval = const Duration(seconds: 10),
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final WatchHistoryStore store;
  final String accountScope;
  final WatchMedia media;
  final bool isLive;
  final bool Function() isCurrent;
  final String? Function()? resolveCover;
  final Duration interval;
  final int Function() _nowMs;
  WatchHistoryEntry? _latest, _submitted;
  int? _lastWrite;
  bool _closed = false;

  Future<void> sample({
    required int positionMs,
    required int durationMs,
    required bool ready,
    required bool playing,
    bool completed = false,
    bool paused = false,
  }) {
    if (_closed || isLive || !isCurrent() || !ready || durationMs <= 0) {
      return Future.value();
    }
    final position = completed ? durationMs : positionMs.clamp(0, durationMs);
    final previous = _latest;
    if (position == 0 && previous == null) return Future.value();
    final previousMedia = previous?.media ?? media;
    final currentMedia = previousMedia.coverUrl == null
        ? previousMedia._withCover(resolveCover?.call())
        : previousMedia;
    final changed =
        previous?.positionMs != position ||
        previous?.durationMs != durationMs ||
        previous?.completed != completed ||
        !identical(currentMedia, previousMedia);
    if (changed) {
      _latest = WatchHistoryEntry(
        media: currentMedia,
        positionMs: position,
        durationMs: durationMs,
        watchedAtMs: _nowMs(),
        completed: completed,
      );
    }
    final last = _lastWrite;
    if (paused ||
        completed ||
        (playing &&
            changed &&
            (last == null || _nowMs() - last >= interval.inMilliseconds))) {
      return flush();
    }
    return Future.value();
  }

  Future<void> flush() async {
    final entry = _latest;
    if (entry == null || identical(entry, _submitted)) return;
    _submitted = entry;
    _lastWrite = _nowMs();
    try {
      await store.save(accountScope, entry);
    } catch (_) {
      if (identical(_submitted, entry)) _submitted = null;
      rethrow;
    }
  }

  Future<void> close() {
    _closed = true;
    return flush();
  }
}

String watchTimeLabel(int milliseconds) {
  final seconds = milliseconds ~/ 1000;
  final minutes = (seconds ~/ 60).remainder(60).toString().padLeft(2, '0');
  final tail = seconds.remainder(60).toString().padLeft(2, '0');
  return seconds < 3600
      ? '$minutes:$tail'
      : '${seconds ~/ 3600}:$minutes:$tail';
}
