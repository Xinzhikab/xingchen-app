import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'auth_service.dart';
import 'room.dart';

class Artwork extends StatefulWidget {
  const Artwork({
    super.key,
    required this.room,
    required this.work,
    required this.slot,
    required this.fallback,
  });
  final Room room;
  final String work, slot;
  final Widget fallback;
  @override
  State<Artwork> createState() => _ArtworkState();
}

class CachedArtwork extends StatefulWidget {
  const CachedArtwork({
    super.key,
    required this.url,
    required this.fallback,
    required this.cacheWidth,
  });
  final String url;
  final Widget fallback;
  final int cacheWidth;
  @override
  State<CachedArtwork> createState() => _CachedArtworkState();
}

class _CachedArtworkState extends State<CachedArtwork> {
  late final file = DefaultCacheManager().getSingleFile(widget.url);
  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: file,
    builder: (_, snapshot) {
      final value = snapshot.data;
      if (value == null) return widget.fallback;
      return Image.file(
        value,
        fit: BoxFit.cover,
        cacheWidth: widget.cacheWidth,
        errorBuilder: (_, _, _) => widget.fallback,
      );
    },
  );
}

class _ArtworkState extends State<Artwork> {
  late final image = _load();
  Future<File?> _load() async {
    final manager = DefaultCacheManager();
    final key = [
      'xingchen-artwork',
      widget.room.id,
      widget.work,
      widget.slot,
    ].join('-');
    final cached = await manager.getFileFromCache(key);
    if (cached != null) return cached.file;
    final response = await AuthService.instance.provider(
      widget.room,
      'metadata',
      {'op': 'image', 'work': widget.work, 'slot': widget.slot},
    );
    final raw = response['data'];
    if (raw is! String) return null;
    try {
      await manager.putFile(key, base64Decode(raw), fileExtension: 'jpg');
      return (await manager.getFileFromCache(key))?.file;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: image,
    builder: (_, snapshot) {
      final file = snapshot.data;
      if (file is! File) return widget.fallback;
      try {
        return Image.file(
          file,
          fit: BoxFit.cover,
          cacheWidth: widget.slot == 'poster' ? 342 : 780,
          errorBuilder: (_, _, _) => widget.fallback,
        );
      } catch (_) {
        return widget.fallback;
      }
    },
  );
}
