import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';
import 'package:synchronized/synchronized.dart';

import '../profile_store.dart';
import '../profile_sync_service.dart';

/// Immutable public images. Only authoritative member/profile updates change
/// ownership. A historical chat message must never roll a member back.
class AvatarCache {
  AvatarCache({
    this.directory = getTemporaryDirectory,
    this.download = downloadAvatar,
    this.maxEntries = 100,
  }) : assert(maxEntries > 0);

  // The app starts opening its private cache before mounting any avatars.
  // Standalone widgets without the app bootstrap can still load public images.
  static final shared = AvatarCache(
    directory: () async {
      final directory = _directory;
      if (directory == null) throw StateError('No application cache');
      return directory;
    },
  );
  static Future<Directory>? _directory;
  static Future<void> prepare() async {
    try {
      _directory = getApplicationCacheDirectory();
      await _directory;
    } catch (_) {
      _directory = null;
    }
  }

  final Future<Directory> Function() directory;
  final Future<Uint8List> Function(Uri, Uri) download;
  final int maxEntries;
  final _lock = Lock();
  final _prefetchSlots = [Lock(), Lock()];
  int _slot = 0;
  final _pending = <String, Future<Uint8List>>{};
  final _members = <String, String>{};
  final _files = <String>{};
  Directory? _root;

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  File _file(String name) => File('${_root!.path}/$name');

  // All filesystem and index mutations are serialized. Downloads and image
  // validation run outside the lock, shared by prefetch and ImageProvider.
  Future<void> _open() async {
    if (_root != null) return;
    final root = Directory('${(await directory()).path}/xingchen_avatars');
    await root.create(recursive: true);
    final existing = <String, DateTime>{};
    final cutoff = DateTime.now().subtract(const Duration(days: 90));
    final digest = RegExp(r'^[a-f0-9]{64}$');
    await for (final item in root.list(followLinks: false)) {
      if (item is! File) continue;
      final key = item.uri.pathSegments.last;
      if (key.endsWith('.tmp')) {
        await item.delete();
      } else if (digest.hasMatch(key)) {
        final modified = await item.lastModified();
        if (modified.isBefore(cutoff)) {
          await item.delete();
        } else {
          existing[key] = modified;
        }
      }
    }
    _root = root;
    _files.addAll(
      existing.keys.toList()
        ..sort((a, b) => existing[a]!.compareTo(existing[b]!)),
    );
    try {
      final index =
          jsonDecode(await _file('members.json').readAsString()) as Map;
      for (final MapEntry(:key, :value) in index.entries) {
        if (key is String &&
            digest.hasMatch(key) &&
            value is String &&
            _files.contains(value)) {
          _members[key] = value;
        }
      }
    } catch (_) {
      // A missing or damaged index does not invalidate URL-addressed files.
    }
    await _trim();
  }

  Future<void> _persist() async {
    final temp = _file('members.tmp');
    await temp.writeAsString(
      jsonEncode({
        for (final entry in _members.entries)
          if (_files.contains(entry.value)) entry.key: entry.value,
      }),
    );
    await temp.rename(_file('members.json').path);
  }

  Future<void> _remove(String key) async {
    _pending.remove(key);
    _members.removeWhere((_, value) => value == key);
    if (_files.contains(key)) {
      final file = _file(key);
      if (await file.exists()) await file.delete();
      _files.remove(key);
    }
  }

  Future<void> _trim() async {
    while (_files.length > maxEntries) {
      await _remove(_files.first);
    }
  }

  Future<Uint8List> load(Uri uri, Uri origin) {
    if (resolveAvatarUrl(uri.toString(), origin) != uri) {
      throw const FormatException('Invalid avatar');
    }
    final key = _hash(uri.toString());
    return _pending.putIfAbsent(key, () {
      late final Future<Uint8List> job;
      bool current() => identical(_pending[key], job);
      job = _load(key, uri, origin, current).whenComplete(() {
        if (current()) _pending.remove(key);
      });
      return job;
    });
  }

  // Codec creation can succeed even when decoding the first frame fails.
  static Future<void> _validate(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > avatarByteLimit) {
      throw const FormatException('Invalid avatar size');
    }
    final codec = await ui.instantiateImageCodec(
      bytes,
      targetWidth: 1,
      targetHeight: 1,
    );
    try {
      (await codec.getNextFrame()).image.dispose();
    } finally {
      codec.dispose();
    }
  }

  Future<Uint8List> _load(
    String key,
    Uri uri,
    Uri origin,
    bool Function() current,
  ) async {
    try {
      final disk = await _lock.synchronized(() async {
        await _open();
        if (!_files.contains(key)) return null;
        final file = _file(key);
        final bytes = await file.length() > avatarByteLimit
            ? Uint8List(0)
            : await file.readAsBytes();
        _files
          ..remove(key)
          ..add(key);
        return bytes;
      });
      if (disk != null) {
        try {
          await _validate(disk);
          return disk;
        } catch (_) {
          // Preserve member ownership and share the single download below.
          await _lock.synchronized(() async {
            if (!current()) return;
            _files.remove(key);
            await _file(key).delete();
            await _persist();
          });
        }
      }
    } catch (_) {
      // Storage may be unavailable or cleared by the OS.
    }
    if (!current()) throw StateError('Avatar replaced');
    final bytes = await download(uri, origin);
    // A 200 error page or truncated image must not become a persistent hit.
    await _validate(bytes);
    try {
      await _lock.synchronized(() async {
        if (!current() || _root == null) return;
        final temp = _file('$key.tmp');
        await temp.writeAsBytes(bytes);
        await temp.rename(_file(key).path);
        _files
          ..remove(key)
          ..add(key);
        await _trim();
        await _persist();
      });
    } catch (_) {
      // Full disk: still display the validated bytes.
    }
    return bytes;
  }

  Future<void> discard(Uri uri) async {
    try {
      await _lock.synchronized(() async {
        if (_root != null) await _remove(_hash(uri.toString()));
      });
    } catch (_) {}
  }

  Future<void> syncMembers(
    Uri origin,
    Iterable<Map> members, {
    Iterable<Map> offlineMembers = const [],
    required bool Function() current,
  }) async {
    if (origin.scheme != 'https' ||
        origin.host.isEmpty ||
        origin.userInfo.isNotEmpty) {
      return;
    }
    final changes = <String, String?>{};
    final urls = <String, Uri>{};
    // Only the explicit offline roster opts into prefetch for offline users.
    void collect(Map member, {required bool offline}) {
      final username = member['username'];
      if (username is! String || username.isEmpty) return;
      final raw = member['avatarUrl'];
      final uri = resolveAvatarUrl(raw, origin);
      if (uri == null && raw != null && raw != '') return;
      final key = uri == null ? null : _hash(uri.toString());
      changes[_hash(jsonEncode([origin.origin, username]))] = key;
      if (uri != null &&
          (offline ||
              (member['online'] != false && member['isOnline'] != false))) {
        urls[key!] = uri;
      }
    }

    for (final member in members) {
      collect(member, offline: false);
    }
    for (final member in offlineMembers) {
      collect(member, offline: true);
    }
    if (changes.isEmpty || !current()) return;
    try {
      await _lock.synchronized(() async {
        await _open();
        if (!current()) return;
        final old = <String>{};
        var changed = false;
        for (final entry in changes.entries) {
          if (_members[entry.key] == entry.value) continue;
          changed = true;
          final previous = _members.remove(entry.key);
          if (previous != null) old.add(previous);
          if (entry.value != null) _members[entry.key] = entry.value!;
        }
        if (!changed) return;
        for (final key in old.difference(_members.values.toSet())) {
          await _remove(key);
        }
        await _persist();
      });
    } catch (_) {
      // The visible avatar can still load directly if storage is unavailable.
      return;
    }
    final queue = urls.entries.iterator;
    Future<void> worker() async {
      while (current() && queue.moveNext()) {
        final entry = queue.current;
        if (!_members.containsValue(entry.key)) continue;
        try {
          if (_files.contains(entry.key) && await _file(entry.key).exists()) {
            continue;
          }
          final slot = _prefetchSlots[_slot++ % _prefetchSlots.length];
          await slot.synchronized(() async {
            if (current() && _members.containsValue(entry.key)) {
              await load(entry.value, origin);
            }
          });
        } catch (_) {
          // No negative cache. A later snapshot or visible avatar can retry.
        }
      }
    }

    await Future.wait([worker(), worker()]);
  }
}
