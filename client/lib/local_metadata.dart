import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:sqflite/sqflite.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/foundation.dart';

import 'cupo_matching.dart';
import 'douban.dart';
import 'library_entry.dart';
import 'artwork_log.dart';
import 'auth_service.dart';

class LocalMetadata {
  LocalMetadata({
    Douban? provider,
    this.factory,
    this.path = 'xingchen_movies.db',
    DateTime Function()? clock,
  }) : provider = provider ?? Douban(),
       clock = clock ?? DateTime.now;
  static final shared = LocalMetadata();
  final Douban provider;
  final DateTime Function() clock;
  final DatabaseFactory? factory;
  final cleared = ValueNotifier<int>(0);
  static const autoKey = 'movies.douban.auto';
  static bool automatic = true;
  static Future<void> loadPreference() async {
    try {
      automatic =
          (await SharedPreferences.getInstance()).getBool(autoKey) ?? true;
    } catch (_) {
      automatic = false;
    }
  }

  static Future<void> setAutomatic(bool value) async {
    if (!await (await SharedPreferences.getInstance()).setBool(
      autoKey,
      value,
    )) {
      throw StateError('save');
    }
    automatic = value;
  }

  final String path;
  Future<Database>? _opening;
  Future<Database> get db =>
      _opening ??= (factory ?? databaseFactory).openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('CREATE TABLE migrated(scope TEXT PRIMARY KEY)');
            await db.execute(
              'CREATE TABLE seeds(scope TEXT,work TEXT,payload TEXT,PRIMARY KEY(scope,work))',
            );
            await db.execute(
              'CREATE TABLE media(scope TEXT,work TEXT,identity TEXT,payload TEXT,expires INTEGER,saved INTEGER,PRIMARY KEY(scope,work))',
            );
          },
        ),
      );
  final _loggedHits = <(String, String?)>{};
  int? _logGeneration;

  final _memory = <String, Map>{};
  final _pending = <String, (bool Function(), Future<Map?>)>{};
  final _waiting = Queue<Completer<void>>();
  int _active = 0;
  DateTime? _pause;
  int _revision = 0;
  static String kind(LibraryEntry e) =>
      e.files.any((f) => f['episode'] != null || f['season'] != null) ||
          e.meta['type'] == 'tv'
      ? 'tv'
      : 'movie';
  static String? titleOf(LibraryEntry e) {
    final title = e.meta['title'] ?? e.files.first['workTitle'];
    if (e.work == null ||
        title is! String ||
        title.length > 120 ||
        title.trim().isEmpty ||
        RegExp(
          r'[/\\]|://|[?&=]|\.(?:mkv|mp4|avi|mov|m3u8)$',
          caseSensitive: false,
        ).hasMatch(title)) {
      return null;
    }
    return title.trim();
  }

  // The stored correction may itself be called “第一季”. Keep the original
  // work title separate from the search term and the cache identity.
  static String originalTitle(LibraryEntry entry) {
    final title = entry.files.firstOrNull?['workTitle'];
    return title is String && title.trim().isNotEmpty ? title : entry.title;
  }

  static String displayTitle(LibraryEntry entry, String title) =>
      Douban.displayTitle(title, originalTitle(entry), kind(entry));

  static String lookupIdentity(LibraryEntry e) => jsonEncode([
    kind(e),
    TitleCleaner.normalizeKey(titleOf(e) ?? ''),
    e.year,
    e.meta['doubanId'],
  ]);
  String _key(String scope, LibraryEntry e) =>
      jsonEncode([scope, e.work, lookupIdentity(e)]);
  void _keep(String key, Map row) {
    _memory.remove(key);
    _memory[key] = row;
    if (_memory.length > 128) _memory.remove(_memory.keys.first);
  }

  Future<Map?> _read(String scope, LibraryEntry e) async {
    final key = _key(scope, e);
    var row = _memory[key];
    if (row == null) {
      final rows = await (await db).query(
        'media',
        where: 'scope=? AND work=? AND identity=?',
        whereArgs: [scope, e.work, lookupIdentity(e)],
      );
      row = rows.firstOrNull;
    }
    if (row != null) _keep(key, row);
    return row;
  }

  Map? _data(Map? row, LibraryEntry entry) {
    if (row?['payload'] == null) return null;
    final data = jsonDecode(row!['payload']) as Map;
    if (data['title'] case final String title) {
      data['title'] = displayTitle(entry, title);
    }
    return data;
  }

  Future<Map?> cached(String scope, LibraryEntry e) async =>
      _data(await _read(scope, e), e);
  Future<Map?> resolve(
    String scope,
    LibraryEntry e, {
    bool force = false,
    required bool Function() current,
  }) {
    if (!current() || titleOf(e) == null) return Future.value();
    final key = _key(scope, e);
    final generation = _revision;
    final jobKey = jsonEncode([key, generation]);
    final pending = _pending[jobKey];
    if (pending != null && pending.$1()) return pending.$2;
    bool valid() => generation == _revision && current();
    late final Future<Map?> result;
    result = _resolve(scope, e, force, valid).whenComplete(() {
      if (identical(_pending[jobKey]?.$2, result)) _pending.remove(jobKey);
    });
    _pending[jobKey] = (valid, result);
    return result;
  }

  Future<Map?> _resolve(
    String scope,
    LibraryEntry e,
    bool force,
    bool Function() current,
  ) async {
    final old = await _read(scope, e);
    if (!current()) return null;
    final fallback = _data(old, e);
    final log = ArtworkLog.instance;
    if (_logGeneration != log.generation) {
      _logGeneration = log.generation;
      _loggedHits.clear();
    }
    if (fallback != null && !force && _loggedHits.add((scope, e.work))) {
      log.add('本地影视资料命中');
    }
    if (!force && !automatic) return fallback;
    if (!force &&
        old != null &&
        old['expires'] > clock().millisecondsSinceEpoch) {
      return fallback;
    }
    if (!force && _pause?.isAfter(clock()) == true) return fallback;
    if (_active >= 2) {
      if (_waiting.length >= 24) return fallback;
      final waiter = Completer<void>();
      if (force) {
        _waiting.addFirst(waiter);
      } else {
        _waiting.addLast(waiter);
      }
      await waiter.future;
    } else {
      _active++;
    }
    try {
      if (!current() ||
          (!force && (!automatic || _pause?.isAfter(clock()) == true))) {
        return fallback;
      }
      final fresh = await provider.lookup(
        titleOf(e)!,
        e.year.toString(),
        kind(e),
        id: e.meta['doubanId'] as String?,
        originalTitle: originalTitle(e),
        current: current,
      );
      if (!current()) return null;
      ArtworkLog.instance.add(
        fresh == null ? '影视资料无匹配 · ${e.work}' : '影视资料更新完成 · ${e.work}',
        level: fresh == null
            ? NetworkLogLevel.warning
            : NetworkLogLevel.success,
      );
      final now = clock();
      final data = fresh == null
          ? fallback
          : <String, dynamic>{
              if (fallback?['doubanId'] == fresh['doubanId']) ...?fallback,
              ...fresh,
            };
      final row = {
        'scope': scope,
        'work': e.work,
        'identity': lookupIdentity(e),
        'payload': data == null ? null : jsonEncode(data),
        'saved': now.millisecondsSinceEpoch,
        'expires': now
            .add(Duration(days: fresh == null ? 3 : 30))
            .millisecondsSinceEpoch,
      };
      await (await db).transaction((tx) async {
        if (!current()) return;
        await tx.insert(
          'media',
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        final count = Sqflite.firstIntValue(
          await tx.rawQuery('SELECT count(*) FROM media'),
        )!;
        if (count > 2000) {
          await tx.execute(
            'DELETE FROM media WHERE rowid IN (SELECT rowid FROM media ORDER BY saved DESC,rowid DESC LIMIT -1 OFFSET 1800)',
          );
        }
      });
      if (!current()) return null;
      _keep(_key(scope, e), row);
      if (fresh == null && force) {
        throw const MetadataFailure('未找到唯一匹配，请纠正本机匹配');
      }
      return data;
    } catch (error) {
      if (!current()) return null;
      if (error is! MetadataFailure || !error.message.startsWith('未找到')) {
        _pause = clock().add(const Duration(minutes: 10));
      }
      if (force) rethrow;
      return fallback;
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  // Migrate the old room catalog once. The seed never contains room files,
  // account data, signed URLs or playback information.
  Future<bool> migrated(String scope) async => (await (await db).query(
    'migrated',
    where: 'scope=?',
    whereArgs: [scope],
  )).isNotEmpty;
  Future<Map<String, Map>> snapshot(
    String scope,
    Iterable<LibraryEntry> entries,
  ) async {
    final byWork = {
      for (final e in entries)
        if (e.work != null) e.work!: e,
    };
    final rows = await (await db).query(
      'media',
      where: 'scope=? AND payload IS NOT NULL',
      whereArgs: [scope],
    );
    final result = <String, Map>{};
    for (final row in rows) {
      final work = row['work'] as String, e = byWork[work];
      if (e == null || lookupIdentity(e) != row['identity']) continue;
      result[work] = _data(row, e)!;
    }
    return result;
  }

  Future<Map<String, Map>> seeds(String scope) async {
    final rows = await (await db).query(
      'seeds',
      where: 'scope=?',
      whereArgs: [scope],
    );
    return {
      for (final row in rows)
        row['work'] as String: jsonDecode(row['payload'] as String) as Map,
    };
  }

  Future<void> seed(String scope, Map<String, Map> entries) async {
    final batch = (await db).batch();
    for (final e in entries.entries) {
      final clean = {
        for (final key in [
          'title',
          'year',
          'external',
          'overview',
          'rating',
          'vote_average',
          'genres',
          'countries',
          'directors',
          'cast',
          'actors',
          'aliases',
          'runtime',
          'artwork',
        ])
          if (e.value[key] != null) key: e.value[key],
        for (final key in [
          'poster',
          'backdrop',
          for (var i = 0; i < 12; i++) 'cast$i',
        ])
          key: ?LibraryEntry.artworkUrl(e.value[key], key == 'backdrop'),
      };
      batch.insert('seeds', {
        'scope': scope,
        'work': e.key,
        'payload': jsonEncode(clean),
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    }
    batch.insert('migrated', {
      'scope': scope,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await batch.commit(noResult: true);
  }

  Future<Map> base(String scope, String work) async {
    final correction = (await SharedPreferences.getInstance()).getString(
      'match.$scope.$work',
    );
    if (correction != null) return jsonDecode(correction) as Map;
    final row = await (await db).query(
      'seeds',
      where: 'scope=? AND work=?',
      whereArgs: [scope, work],
    );
    return row.isEmpty
        ? const {}
        : jsonDecode(row.first['payload'] as String) as Map;
  }

  Future<void> clear(String scope) async {
    _revision++;
    _pause = null;
    _memory.clear();
    await (await db).transaction((t) async {
      for (final table in ['media', 'seeds']) {
        await t.delete(table, where: 'scope=?', whereArgs: [scope]);
      }
    });
    cleared.value++;
  }
}
