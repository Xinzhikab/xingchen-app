import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Never store credentials, signed URLs or readable account names as cache keys.
class RoomArtworkCache {
  const RoomArtworkCache();

  static String? key(
    List<String>? identity,
    String work,
    String slot,
    Map<String, dynamic>? info,
  ) {
    if (identity == null ||
        identity.length != 3 ||
        identity.any((v) => v.isEmpty) ||
        info == null) {
      return null;
    }
    final digest = sha256.convert(
      utf8.encode(jsonEncode([identity, work, slot, info])),
    );
    return 'room-art-v1-$digest';
  }

  Future<Uint8List?> read(String key) async {
    final hit = await DefaultCacheManager().getFileFromCache(key);
    if (hit == null || !hit.validTill.isAfter(DateTime.now())) return null;
    final length = await hit.file.length();
    if (length <= 0 || length > 2 * 1024 * 1024) return null;
    return hit.file.readAsBytes();
  }

  Future<void> write(String key, Uint8List bytes) async {
    await DefaultCacheManager().putFile(
      key,
      bytes,
      key: key,
      maxAge: const Duration(days: 7),
    );
  }

  Future<void> remove(String key) => DefaultCacheManager().removeFile(key);
}
