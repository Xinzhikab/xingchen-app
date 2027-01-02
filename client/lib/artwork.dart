import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import 'artwork_cache.dart';
import 'artwork_log.dart';
import 'auth_service.dart';
import 'douban.dart';
import 'library_entry.dart';
import 'room.dart';

/// The same slot resolves identically in the grid, detail and playback cards.
List<String> artworkSources(
  LibraryEntry entry,
  Map file,
  String slot, {
  ArtworkCache? cache,
  String? scope,
}) {
  final slots = entry.meta['artwork'];
  final wide = slot == 'backdrop';
  final cover = wide || slot == 'poster';
  final url = LibraryEntry.artworkUrl(entry.meta[slot], wide);
  final fileUrl = LibraryEntry.artworkUrl(file[slot], wide);
  final resolved = cover && (url != null || fileUrl == null)
      ? cache?.resolve(scope, entry.work, slot, url) ?? url
      : url;
  return <String>{
    if (cover) ...[?resolved, ?fileUrl] else ?url,
    if (cover)
      ?LibraryEntry.artworkUrl(
        entry.meta['fallback${slot[0].toUpperCase()}${slot.substring(1)}'],
        wide,
      ),
    if (entry.work != null &&
        (cover || (slots is List && slots.contains(slot))))
      slot,
  }.toList();
}

List<String> playbackSources(
  LibraryEntry entry,
  Map file, {
  ArtworkCache? cache,
  String? scope,
}) => <String>{
  ...artworkSources(entry, file, 'backdrop', cache: cache, scope: scope),
  ?LibraryEntry.artworkUrl(file['thumbnail'], true),
  ?LibraryEntry.artworkUrl(entry.meta['thumbnail'], true),
  ...artworkSources(entry, file, 'poster', cache: cache, scope: scope),
}.toList();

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
    return Artwork(
      room: room,
      entry: entry,
      slot: 'playback',
      file: selectedFile,
      fallback: fallback,
      shade: shade,
    );
  }
}

class Artwork extends StatelessWidget {
  const Artwork({
    super.key,
    required this.room,
    required this.entry,
    required this.slot,
    required this.fallback,
    this.file,
    this.shade = false,
    this.cache,
    this.service,
  });
  final Room room;
  final LibraryEntry entry;
  final String slot;
  final Widget fallback;
  final Map? file;
  final bool shade;
  final ArtworkCache? cache;
  final AuthService? service;

  @override
  Widget build(BuildContext context) {
    final selected = file ?? entry.files.first;
    final scope = (service ?? AuthService.instance).cacheScope(room);
    final playback = slot == 'playback';
    final pool = cache ?? ArtworkCache.shared;
    final sources = playback
        ? playbackSources(entry, selected, cache: pool, scope: scope)
        : artworkSources(entry, selected, slot, cache: pool, scope: scope);
    if (slot == 'poster') {
      // Keep the portrait first. Some works only provide a backdrop or still.
      final alternatives = <String>{
        ...artworkSources(
          entry,
          selected,
          'backdrop',
          cache: pool,
          scope: scope,
        ),
        ?LibraryEntry.artworkUrl(selected['thumbnail'], true),
        ?LibraryEntry.artworkUrl(entry.meta['thumbnail'], true),
      }..removeAll(sources);
      sources.addAll(alternatives);
    }
    final requests = [
      for (final source in sources)
        ArtworkRequest(room, scope, entry.work, source, service: service),
    ]..removeWhere((r) => !r.allowed);
    if (requests.isEmpty) return fallback;
    // Keep a playing file's chosen frame stable when metadata arrives late.
    // Other views must follow corrections to the artwork URL immediately.
    final identity = jsonEncode([
      scope,
      room.id,
      room.data['ownerUsername'],
      entry.key,
      slot,
      if (playback)
        selected['id'] ??
            selected['episodeId'] ??
            LibraryEntry.fileName(selected)
      else
        slot,
    ]);
    return _ImageView(
      key: ValueKey(identity),
      poster: slot == 'poster',
      coverId: playback ? identity : null,
      advertised: entry.meta['artwork'] is List
          ? (entry.meta['artwork'] as List).whereType<String>().toSet()
          : const {},
      requests: requests,
      cache: pool,
      shade: shade,
      fallback: fallback,
    );
  }
}

class _ImageView extends StatefulWidget {
  const _ImageView({
    super.key,
    required this.requests,
    required this.poster,
    required this.coverId,
    required this.advertised,
    required this.cache,
    required this.shade,
    required this.fallback,
  });
  final List<ArtworkRequest> requests;
  final bool poster;
  final String? coverId;
  final Set<String> advertised;
  final ArtworkCache cache;
  final bool shade;
  final Widget fallback;
  @override
  State<_ImageView> createState() => _ImageViewState();
}

class _ImageViewState extends State<_ImageView> {
  final attempted = <String>{};
  final retryable = <String>{};
  final repaired = <String>{};
  ArtworkData? image;
  int? imageLogGeneration;
  ArtworkRequest? chosen;
  int loadEpoch = 0;
  bool loading = false;
  bool fade = false;
  bool retryRequested = false;
  bool retried = false;
  Timer? retry;
  final recovery = AuthService.instance.recovering;
  final epoch = ArtworkCache.shared.retryEpoch;
  void _cacheChanged() {
    if (mounted && image == null) _restart();
  }

  void _connectionChanged() {
    if (!recovery.value && image == null) _restart();
  }

  void _restart() {
    retry?.cancel();
    if (image != null || recovery.value) return;
    if (loading) {
      retryRequested = true;
      return;
    }
    attempted.clear();
    retryable.clear();
    retried = true;
    _load();
  }

  @override
  void dispose() {
    retry?.cancel();
    recovery.removeListener(_connectionChanged);
    epoch.removeListener(_cacheChanged);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    recovery.addListener(_connectionChanged);
    epoch.addListener(_cacheChanged);
    final id = widget.coverId;
    final last = id == null ? null : widget.cache.cover(id);
    final request =
        widget.requests.where((r) => r.key == last).firstOrNull ?? _next;
    if (request != null) {
      image = widget.cache.peek(request.key);
      if (image != null) {
        chosen = request;
        imageLogGeneration = ArtworkLog.instance.generation;
        if (id != null) widget.cache.rememberCover(id, request.key);
        return;
      }
    }
    _load();
  }

  @override
  void didUpdateWidget(_ImageView old) {
    super.didUpdateWidget(old);
    final requestKeysChanged =
        old.requests.length != widget.requests.length ||
        old.requests.indexed.any(
          (item) =>
              item.$1 >= widget.requests.length ||
              item.$2.key != widget.requests[item.$1].key,
        );
    // A reconnect replaces the membership generation, not the cached artwork.
    // Keep the bytes only when the current room still authorizes the same key.
    if (image != null) {
      final previousChoice = chosen;
      // Playback cards keep their selected public frame stable while room
      // metadata arrives. Library and detail artwork must replace an old
      // public poster when local matching supplies a new URL.
      if (widget.coverId != null && previousChoice?.public == true) return;
      chosen = widget.requests
          .where((r) => r.key == previousChoice?.key && r.allowed)
          .firstOrNull;
      if (chosen != null) return;
      image = null;
      attempted.clear();
    }
    final previous = old.requests.first.room;
    final current = widget.requests.first.room;
    final supplied = widget.advertised.difference(old.advertised);
    if (current.data['generation'] != previous.data['generation']) {
      // Detach from the old request without waiting for its network timeout.
      loadEpoch++;
      loading = false;
      retryRequested = false;
      _restart();
    } else if (requestKeysChanged && image == null) {
      loadEpoch++;
      loading = false;
      attempted.clear();
      retryable.clear();
      retry?.cancel();
      retry = null;
      _load();
    } else if (widget.requests.any((r) => supplied.contains(r.source))) {
      _restart();
    } else {
      _load();
    }
  }

  ArtworkRequest? get _next => widget.requests
      .where((r) => r.allowed && !attempted.contains(r.key))
      .firstOrNull;

  Future<void> _load() async {
    if (loading || image != null) return;
    loading = true;
    final run = loadEpoch;
    final log = ArtworkLog.instance;
    final logGeneration = log.generation;
    bool current() =>
        mounted && run == loadEpoch && logGeneration == log.generation;
    try {
      while (current()) {
        final request = _next;
        if (request == null) return;
        attempted.add(request.key);
        try {
          final memory = widget.cache.peek(request.key);
          final data = memory ?? await widget.cache.load(request);
          if (!current()) return;
          if (data == null || !request.allowed) {
            if (request.public) retryable.add(request.key);
            continue;
          }
          retry?.cancel();
          final id = widget.coverId;
          if (id != null) widget.cache.rememberCover(id, request.key);
          setState(() {
            fade = widget.poster && request.public && memory == null;
            image = data;
            chosen = request;
            imageLogGeneration = logGeneration;
          });
          if (log.generation == logGeneration) {
            log.add(
              '海报显示成功 · ${ArtworkLog.source(request.source)}',
              level: NetworkLogLevel.success,
            );
          }
          return;
        } catch (error) {
          if (!current()) return;
          final status = error is MetadataFailure ? error.statusCode : null;
          if (request.public &&
              error is! FormatException &&
              (status == null || status == 408 || status >= 500)) {
            retryable.add(request.key);
          }
        }
      }
    } finally {
      if (run == loadEpoch) loading = false;
      if (current() && image == null && !recovery.value) {
        if (retryRequested) {
          retryRequested = false;
          _restart();
        } else if (!retried && retryable.isNotEmpty) {
          retry?.cancel();
          retry = Timer(const Duration(seconds: 2), () {
            retry = null;
            if (!current() || recovery.value || image != null) return;
            attempted.removeAll(retryable);
            retried = true;
            _load();
          });
        }
      }
    }
  }

  Future<void> _repair(
    ArtworkRequest request,
    ArtworkData failed,
    int? logGeneration,
  ) async {
    final log = ArtworkLog.instance;
    final run = loadEpoch;
    bool current() =>
        mounted &&
        run == loadEpoch &&
        logGeneration == log.generation &&
        request.allowed;
    if (!current() || !identical(image?.bytes, failed.bytes)) return;
    setState(() => image = null);
    log.add(
      '海报解码失败，清除坏缓存 · ${ArtworkLog.source(request.source)}',
      level: NetworkLogLevel.warning,
    );
    await widget.cache.discard(request.key, failed);
    if (!current()) return;
    if (repaired.add(request.key)) {
      attempted.remove(request.key);
    } else {
      attempted.add(request.key);
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final data = image, request = chosen;
    final logGeneration = imageLogGeneration;
    if (data == null || request == null || !request.allowed) {
      return widget.fallback;
    }
    final width = request.source.startsWith('cast')
        ? 162
        : request.source == 'poster' || request.source.contains('/w342/')
        ? 240
        : 640;
    return Image.memory(
      data.bytes,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      filterQuality: FilterQuality.low,
      cacheWidth: width,
      color: widget.shade ? const Color(0x80081430) : null,
      colorBlendMode: BlendMode.srcOver,
      frameBuilder: !fade || MediaQuery.disableAnimationsOf(context)
          ? null
          : (_, child, frame, sync) {
              if (sync) return child;
              if (frame == null) return widget.fallback;
              return TweenAnimationBuilder<double>(
                key: ValueKey(request.key),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 150),
                child: child,
                builder: (_, opacity, picture) => opacity == 1
                    ? picture!
                    : Stack(
                        fit: StackFit.passthrough,
                        children: [
                          Positioned.fill(child: widget.fallback),
                          Opacity(opacity: opacity, child: picture),
                        ],
                      ),
              );
            },
      errorBuilder: (_, _, _) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _repair(request, data, logGeneration);
        });
        return widget.fallback;
      },
    );
  }
}
