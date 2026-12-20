import 'dart:async';

import 'library_sources.dart';
import 'session.dart';
import 'source_v2_session.dart';

class LibrarySourceHub extends LibrarySources {
  static final LibrarySourceHub I = LibrarySourceHub._();
  LibrarySourceHub._() : super(SessionSourceV2Controller(AppSession.I)) {
    AppSession.I.addListener(_sync);
    AppSession.I.libraryUpdates.addListener(loadUpdates);
    AppSession.I.onEpisodesRemoved = forgetHistory;
    source.addListener(_schedule);
    _sync();
  }
  @override
  void onHistoryChanged() {
    final s = AppSession.I;
    if (!source.libraryActivity ||
        !ready ||
        !source.enabled ||
        !belongsToRoom(
          (s.roomState['id'] ?? s.roomState['roomId'] ?? '').toString(),
        )) {
      return;
    }
    final index = {for (final r in resources) (r.work, r.episodeId): r};
    final byWork = {for (final r in resources) r.work: r};
    final rows = <Map<String, dynamic>>[];
    for (final row in episodeHistory) {
      final work = row['work'];
      final r = index[(work, row['episodeId'])] ?? byWork[work];
      if (r == null) continue;
      rows.add({
        'libraryEpisode': true,
        'membership': s.roomMembershipEpoch,
        'roomId': s.roomState['id'] ?? s.roomState['roomId'],
        'id': 'library:$work:${row['episodeId']}',
        'fileId': r.id,
        'seriesKey': work,
        'title': displayTitle(r),
        'episodeId': row['episodeId'],
        'episode': index[(work, row['episodeId'])]?.episode,
        'progress': row['seconds'],
        'lastWatchTime': row['updated'],
        'duration': row['duration'] ?? 0,
      });
    }
    s.replaceLibraryHistory(rows);
  }

  bool _scheduled = false;
  Object? _lastScope;
  bool? _lastOwner;
  bool? _lastEnabled;
  void _sync() {
    final s = AppSession.I;
    bindIdentity(
      s.baseUrl,
      (s.me['username'] ?? '').toString(),
      (s.roomState['id'] ?? s.roomState['roomId'] ?? '').toString(),
    );
    _schedule();
  }

  void _schedule() {
    final changed =
        _lastScope != source.scopeIdentity ||
        _lastOwner != source.owner ||
        _lastEnabled != source.enabled;
    _lastScope = source.scopeIdentity;
    _lastOwner = source.owner;
    _lastEnabled = source.enabled;
    if (!changed || !source.enabled || _scheduled) return;
    _scheduled = true;
    scheduleMicrotask(() {
      _scheduled = false;
      refresh();
    });
  }
}
