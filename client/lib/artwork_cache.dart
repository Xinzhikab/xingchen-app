import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';
import 'room.dart';
import 'douban.dart';
import 'artwork_log.dart';

/// Public TMDB and Douban files keep their URL keys. Room artwork is scoped to the
/// authenticated server, account, room and owner, independently of episode.
class ArtworkRequest {
  ArtworkRequest(this.room, this.scope, this.work, this.source, {this.service});
  final AuthService? service;
  final Room room;
  final String? scope, work;
  final String source;
  bool get public => source.startsWith('https://');
  late final String key = public
      ? source
      : jsonEncode(['artwork.v2', scope, work, source]);
  bool get allowed =>
      public ||
      (work != null &&
          scope != null &&
          (service ?? AuthService.instance).cacheScope(room) == scope);
}

typedef ArtworkData = ({Uint8List bytes, DateTime expires});

/// One bounded pool of encoded bytes. Flutter's ImageCache shares decoded
/// images when widgets use the same bytes and decode width.
class ArtworkCache {
  ArtworkCache({
    this.maxBytes = 48 * 1024 * 1024,
    this.maxEntries = 256,
    this.read = _read,
    this.remove = _remove,
  });
  static final shared = ArtworkCache();
  static Future<void> prepare() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('artwork_url_aliases');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        shared._urls.addAll(decoded.map((k, v) => MapEntry('$k', '$v')));
      }
    } catch (_) {}
  }

  static final _disk = CacheManager(
    Config(
      'xingchen_artwork',
      stalePeriod: const Duration(days: 90),
      maxNrOfCacheObjects: 1500,
    ),
  );
  final retryEpoch = ValueNotifier<int>(0);
  void retryNow() {
    _misses.clear();
    retryEpoch.value++;
  }

  final int maxBytes, maxEntries;
  final Future<ArtworkData?> Function(ArtworkRequest) read;
  final Future<void> Function(String) remove;
  // A room snapshot on the home tab can omit the metadata URL known to
  // the library. Retain only work-level mappings, never episode thumbnails.
  final _urls = <String, String>{};
  Timer? _urlTimer;
  String? resolve(String? scope, String? work, String slot, String? url) {
    if (scope == null || work == null) return url;
    final key = jsonEncode([scope, work, slot]);
    if (url == null) return _urls[key];
    if (_urls[key] == url) return url;
    _urls.remove(key);
    _urls[key] = url;
    if (_urls.length > maxEntries) _urls.remove(_urls.keys.first);
    _urlTimer?.cancel();
    _urlTimer = Timer(const Duration(milliseconds: 1500), flushUrls);
    return url;
  }

  Future<void> flushUrls() async {
    if (_urlTimer == null) return;
    _urlTimer!.cancel();
    _urlTimer = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('artwork_url_aliases', jsonEncode(_urls));
    } catch (_) {
      // Missing disk aliases only affect the next cold start.
    }
  }

  // A short retry window avoids repeatedly fetching a missing backdrop
  // while still allowing newly supplied metadata to take effect.
  final _misses = <String, DateTime>{};
  bool recentlyFailed(String key) {
    final until = _misses[key];
    if (until == null) return false;
    if (DateTime.now().isBefore(until)) return true;
    _misses.remove(key);
    return false;
  }

  void _miss(String key) {
    _misses[key] = DateTime.now().add(const Duration(seconds: 30));
    if (_misses.length > maxEntries) _misses.remove(_misses.keys.first);
  }

  // Store keys only. Evicting image bytes also releases the chosen cover.
  final _covers = <String, String>{};
  void rememberCover(String id, String key) {
    _covers.remove(id);
    _covers[id] = key;
    if (_covers.length > maxEntries) _covers.remove(_covers.keys.first);
  }

  String? cover(String id) {
    final key = _covers[id];
    if (key != null && peek(key) == null) {
      _covers.remove(id);
      return null;
    }
    return key;
  }

  final _recent = <String, ArtworkData>{};
  final _removing = <String, Future<void>>{};
  // An in-flight authenticated request belongs to just one connection.
  // Persisted bytes are reusable across reconnects within the same scope.
  final _pending = <(String, Object?), Future<ArtworkData?>>{};
  int _size = 0;

  ArtworkData? peek(String key) {
    final data = _recent.remove(key);
    if (data == null) return null;
    if (!data.expires.isAfter(DateTime.now())) {
      _size -= data.bytes.length;
      return null;
    }
    _recent[key] = data;
    return data;
  }

  Future<ArtworkData?> load(ArtworkRequest request) {
    if (!request.allowed) return Future.value();
    final key = request.key;
    final hit = peek(key);
    if (hit != null) {
      ArtworkLog.instance.add(
        '海报命中内存缓存 · ${ArtworkLog.source(request.source)}',
      );
      return Future.value(hit);
    }
    final pendingKey = (
      key,
      request.public ? null : request.room.data['generation'],
    );
    return _pending.putIfAbsent(
      pendingKey,
      () => _fetch(request).whenComplete(() {
        _pending.remove(pendingKey);
      }),
    );
  }

  Future<ArtworkData?> _fetch(ArtworkRequest request) async {
    final log = ArtworkLog.instance;
    final logGeneration = log.generation;
    void record(String message, {NetworkLogLevel level = NetworkLogLevel.info}) {
      if (log.generation == logGeneration) log.add(message, level: level);
    }

    final removing = _removing[request.key];
    if (removing != null) await removing;
    final ArtworkData? data;
    if (!request.allowed) return null;
    try {
      if (request.public) {
        record(
          '海报开始请求 · ${ArtworkLog.source(request.source)}',
        );
      }
      data = await read(request);
    } catch (error) {
      final reason = switch (error) {
        MetadataFailure(:final statusCode?) => 'HTTP $statusCode',
        TimeoutException() => '超时',
        HandshakeException() => 'TLS',
        SocketException() => '网络连接',
        FormatException() => '格式或大小异常',
        _ => '读取异常',
      };
      record(
        '海报请求失败（$reason） · ${ArtworkLog.source(request.source)}',
        level: NetworkLogLevel.warning,
      );
      if (request.allowed) _miss(request.key);
      rethrow;
    }
    if (!request.allowed) return null;
    if (data == null || data.bytes.isEmpty) {
      // Legacy room slots only probe disk. A miss is normal on new installs.
      if (!request.public) {
        _miss(request.key);
        return null;
      }
      record(
        '海报返回空内容 · ${ArtworkLog.source(request.source)}',
        level: NetworkLogLevel.warning,
      );
      _miss(request.key);
      return null;
    }
    record(
      '海报加载成功 · ${ArtworkLog.source(request.source)} · ${data.bytes.length}B',
      level: NetworkLogLevel.success,
    );
    _misses.remove(request.key);
    if (data.bytes.length <= maxBytes) {
      _recent[request.key] = data;
      _size += data.bytes.length;
      while (_size > maxBytes || _recent.length > maxEntries) {
        _size -= _recent.remove(_recent.keys.first)!.bytes.length;
      }
    }
    return data;
  }

  Future<void> discard(String key, ArtworkData failed) async {
    if (_pending.keys.any((pending) => pending.$1 == key)) return;
    final current = _recent[key];
    if (current != null && !identical(current.bytes, failed.bytes)) return;
    if (current != null) {
      _recent.remove(key);
      _size -= current.bytes.length;
    }
    final removing = _removing.putIfAbsent(
      key,
      () => remove(key).catchError((Object _) {}),
    );
    try {
      await removing;
    } finally {
      _removing.remove(key);
    }
  }

  static Future<void> _remove(String key) =>
      DefaultCacheManager().removeFile(key);
  static Future<ArtworkData?> _read(ArtworkRequest request) async {
    if (!request.allowed) return null;
    final manager = _disk;
    final legacy = DefaultCacheManager();
    final key = request.key;
    final now = DateTime.now();
    ArtworkData? stale;
    try {
      final cached =
          await manager.getFileFromCache(key) ??
          await legacy.getFileFromCache(key);
      if (cached != null) {
        try {
          final bytes = await cached.file.readAsBytes();
          if (bytes.isNotEmpty) {
            if (cached.validTill.isAfter(now)) {
              return (bytes: bytes, expires: cached.validTill);
            }
            stale = (
              bytes: bytes,
              expires: now.add(const Duration(minutes: 10)),
            );
          }
        } catch (_) {
          /* Missing cache file. */
        }
        if (stale == null) {
          await manager.removeFile(key);
          await legacy.removeFile(key);
        }
      }
    } catch (_) {
      // A disk read failure must not block a fresh room image request.
    }
    // Show the last valid disk image immediately after a restart. The old
    // image is preferable to a placeholder while the public URL is refreshed.
    // A later metadata refresh will replace it through the normal request-key
    // update path.
    if (stale != null) {
      if (request.public) {
        unawaited(_refreshPublic(request, manager));
      }
      return stale;
    }
    // Slot keys only read previously cached files from older releases.
    // New downloads always go directly to the public image host.
    if (!request.public) return null;
    final Uint8List bytes;
    try {
      bytes = await publicBytes(
        Uri.parse(request.source),
        limit: 8 * 1024 * 1024,
        image: true,
      );
    } catch (_) {
      if (stale != null) return stale;
      rethrow;
    }
    if (bytes.isEmpty) return stale;
    const age = Duration(days: 90);
    try {
      await manager.putFile(key, bytes, fileExtension: 'jpg', maxAge: age);
    } catch (_) {
      /* A full disk should not prevent displaying the response. */
    }
    return (bytes: bytes, expires: now.add(age));
  }

  static Future<void> _refreshPublic(
    ArtworkRequest request,
    CacheManager manager,
  ) async {
    try {
      final bytes = await publicBytes(
        Uri.parse(request.source),
        limit: 8 * 1024 * 1024,
        image: true,
      );
      if (bytes.isNotEmpty) {
        await manager.putFile(
          request.key,
          bytes,
          fileExtension: 'jpg',
          maxAge: const Duration(days: 90),
        );
      }
    } catch (_) {
      // Keep the stale image until the next retry window.
    }
  }
}
