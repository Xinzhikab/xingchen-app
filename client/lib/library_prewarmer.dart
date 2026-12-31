import 'dart:async';
import 'dart:collection';

import 'artwork_cache.dart';
import 'library_entry.dart';
import 'local_metadata.dart';
import 'room.dart';
import 'sources.dart';

/// Operates solely on a room snapshot. No source provider or drive client.
class LibraryPrewarmer {
  LibraryPrewarmer(this.catalog, {ArtworkCache? artwork})
    : artwork = artwork ?? ArtworkCache.shared;

  final LibraryMetadataCache catalog;
  final ArtworkCache artwork;
  Timer? _delay;
  _Warmup? _job;
  bool _paused = false;

  set paused(bool value) {
    if (_paused == value) return;
    _paused = value;
    if (!value) _job?.pump();
  }

  void sync(Room? room, String? scope, {required bool Function() current}) {
    final previous = _job;
    if (room != null &&
        scope != null &&
        previous != null &&
        previous.scope == scope &&
        previous.room.id == room.id &&
        previous.room.data['generation'] == room.data['generation'] &&
        identical(previous.room.data['files'], room.data['files'])) {
      return;
    }
    cancel();
    if (room == null || scope == null) return;
    final files = room.data['files'];
    if (files is! List || files.isEmpty) return;
    final job = _Warmup(this, room, scope, current);
    _job = job;
    _delay = Timer(const Duration(milliseconds: 1500), () {
      _delay = null;
      job.pump();
    });
  }

  void cancel() {
    _delay?.cancel();
    _delay = null;
    _job = null;
  }
}

class _Warmup {
  _Warmup(this.owner, this.room, this.scope, this.current);
  final LibraryPrewarmer owner;
  final Room room;
  final String scope;
  final bool Function() current;
  LibraryMetadataCache get catalog => owner.catalog;
  bool get active => identical(owner._job, this) && current();
  bool get ready => active && !owner._paused && owner._delay == null;

  Queue<List<Map>>? _groups;
  final _missing = Queue<LibraryEntry>();
  final _posters = Queue<String>();
  final _seen = <String>{};
  bool _reading = false;
  bool _resolving = false;
  int _loading = 0;

  void pump() {
    if (!ready) return;
    final groups = _groups ??= Queue.of(catalog.warmupGroups(room, scope));
    if (!_reading && groups.isNotEmpty) {
      _reading = true;
      unawaited(_read(groups.removeFirst()));
    }
    if (!_resolving && _missing.isNotEmpty) {
      _resolving = true;
      unawaited(_resolve(_missing.removeFirst()));
    }
    while (_loading < 2 && _posters.isNotEmpty) {
      _loading++;
      unawaited(_loadPoster(_posters.removeFirst()));
    }
  }

  void _poster(LibraryEntry entry, Map? local) {
    final poster =
        LibraryEntry.artworkUrl(local?['poster'], false) ??
        entry.poster(false) ??
        LibraryEntry.artworkUrl(
          owner.artwork.resolve(scope, entry.work, 'poster', null),
          false,
        );
    if (poster == null ||
        !_seen.add(poster) ||
        owner.artwork.peek(poster) != null ||
        owner.artwork.recentlyFailed(poster)) {
      return;
    }
    _posters.add(poster);
  }

  Future<void> _read(List<Map> files) async {
    bool canContinue() {
      if (!active) return false;
      if (!owner._paused) return true;
      _groups!.addFirst(files);
      return false;
    }

    try {
      final work = files.first['work'];
      var base = catalog.baseMeta(files);
      if (work is String && work.isNotEmpty && base.isEmpty) {
        // Includes a local correction, if present, before consulting SQLite.
        base = await catalog.store.base(scope, work);
        if (!canContinue()) return;
      }
      final entry = LibraryEntry(files, base);
      if (work is! String || work.isEmpty) {
        _poster(entry, null);
        return;
      }
      final local =
          catalog.local[work] ?? await catalog.store.cached(scope, entry);
      if (!canContinue() || !catalog.accepts(scope, entry)) return;
      if (local != null) {
        catalog.mergeWarmup(scope, entry, local);
      } else if (LocalMetadata.automatic &&
          LocalMetadata.titleOf(entry) != null) {
        _missing.add(entry);
      }
      _poster(entry, local);
    } catch (_) {
      // An unreadable database must not prevent warming a known public URL.
      if (canContinue()) {
        _poster(LibraryEntry(files, catalog.baseMeta(files)), null);
      }
    } finally {
      _reading = false;
      pump();
    }
  }

  Future<void> _resolve(LibraryEntry entry) async {
    bool valid() =>
        ready && LocalMetadata.automatic && catalog.accepts(scope, entry);
    try {
      if (!valid() || catalog.local.containsKey(entry.work)) return;
      final data = await catalog.store.resolve(scope, entry, current: valid);
      if (valid() && data != null) {
        catalog.mergeWarmup(scope, entry, data);
        _poster(entry, data);
      }
    } catch (_) {
      // LocalMetadata owns the provider's retry and backoff policy.
    } finally {
      if (active && owner._paused) _missing.addFirst(entry);
      _resolving = false;
      pump();
    }
  }

  Future<void> _loadPoster(String url) async {
    try {
      await owner.artwork.load(
        ArtworkRequest(room, scope, null, url, warmupCurrent: () => ready),
      );
    } catch (_) {
      // Leave visible artwork's fallback and retry policy intact.
    } finally {
      if (active && owner._paused) _posters.addFirst(url);
      _loading--;
      pump();
    }
  }
}
