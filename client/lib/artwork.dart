import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import 'auth_service.dart';
import 'room.dart';
import 'library_entry.dart';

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

String playbackScope(Room room, Map file) => jsonEncode([
  AuthService.instance.accountScope,
  room.id,
  room.data['ownerUsername'],
  file['work'],
  file['id']?.toString() ?? file['episodeId'] ?? LibraryEntry.fileName(file),
]);

// poster(true) implicitly falls back to portrait before trying saved frames.
List<String> playbackSources(LibraryEntry entry, Map file) => <String>{
  ?LibraryEntry.artworkUrl(entry.meta['backdrop'], true),
  ?LibraryEntry.artworkUrl(file['backdrop'], true),
  if (entry.work != null) 'backdrop',
  ?LibraryEntry.artworkUrl(file['thumbnail'], true),
  ?LibraryEntry.artworkUrl(entry.meta['poster'], false),
  ?LibraryEntry.artworkUrl(file['poster'], false),
  if (entry.work != null) 'poster',
}.toList();

/// Both playback cards keep the first usable cover until the work changes.
class PlaybackArtwork extends StatelessWidget {
  const PlaybackArtwork({
    super.key,
    required this.room,
    required this.entry,
    required this.fallback,
    this.shade = false,
    this.resourceId,
  });
  final Room room;
  final LibraryEntry entry;
  final Widget fallback;
  final bool shade;
  final Object? resourceId;
  Map get selectedFile =>
      entry.files.where(room.isCurrent).firstOrNull ??
      entry.files
          .where(
            (f) =>
                resourceId != null &&
                f['id']?.toString() == resourceId.toString(),
          )
          .firstOrNull ??
      entry.files.first;

  @override
  Widget build(BuildContext context) {
    final scope = playbackScope(room, selectedFile);
    return _Cover(key: ValueKey(scope), card: this, scope: scope);
  }
}

class _Cover extends StatefulWidget {
  const _Cover({super.key, required this.card, required this.scope});
  final PlaybackArtwork card;
  final String scope;
  @override
  State<_Cover> createState() => _CoverState();
}

class _CoverState extends State<_Cover> {
  static final _recent = <String, File>{};
  static final _pending = <String, Future<File?>>{};
  final attempted = <String>{};
  File? file;
  bool loading = false;

  @override
  void initState() {
    super.initState();
    file = _recent[widget.scope];
    load();
  }

  @override
  void didUpdateWidget(_Cover old) {
    super.didUpdateWidget(old);
    load();
  }

  Future<File?> fetch(String source, String key) async {
    final cache = DefaultCacheManager();
    if (source.startsWith('https://')) return cache.getSingleFile(source);
    final cached = await cache.getFileFromCache(key);
    if (cached != null && cached.validTill.isAfter(DateTime.now())) {
      return cached.file;
    }
    if (source == 'frame' || !mounted) return null;
    final result = await AuthService.instance.provider(
      widget.card.room,
      'metadata',
      {'op': 'image', 'work': widget.card.entry.work, 'slot': source},
    );
    final raw = result['data'];
    if (raw is! String || raw.isEmpty) return null;
    return cache.putFile(key, base64Decode(raw), fileExtension: 'jpg');
  }

  Future<void> load() async {
    if (loading || file != null) return;
    loading = true;
    while (mounted && file == null) {
      final entry = widget.card.entry;
      final sources = playbackSources(entry, widget.card.selectedFile);
      final source = sources.where((s) => !attempted.contains(s)).firstOrNull;
      if (source == null) break;
      attempted.add(source);
      final key = "playback-${widget.scope}-$source";
      try {
        final value = await _pending.putIfAbsent(
          key,
          () => fetch(source, key).whenComplete(() {
            _pending.remove(key);
          }),
        );
        if (!mounted || value == null) continue;
        _recent[widget.scope] = value;
        if (_recent.length > 48) _recent.remove(_recent.keys.first);
        setState(() => file = value);
      } catch (_) {
        // Try the remaining sources, including metadata received while waiting.
      }
    }
    loading = false;
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    if (file == null) return card.fallback;
    return Image.file(
      file!,
      fit: BoxFit.cover,
      cacheWidth: 780,
      color: card.shade ? const Color(0x80081430) : null,
      colorBlendMode: BlendMode.srcOver,
      errorBuilder: (_, _, _) {
        final failed = file;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || file != failed) return;
          _recent.remove(widget.scope);
          setState(() => file = null);
          load();
        });
        return card.fallback;
      },
    );
  }
}
