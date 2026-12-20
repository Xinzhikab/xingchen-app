import 'library_meta.dart';

/// 只读分区，不改写观看记录。最近一集已看完的剧不再占据续看区。
List<SeriesGroup> continueWatchingGroups(Iterable<SeriesGroup> groups) {
  EpisodeMeta? latest(SeriesGroup group) {
    EpisodeMeta? result;
    for (final episode in group.episodes) {
      if (episode.lastWatchedAt > 0 &&
          (result == null || episode.lastWatchedAt > result.lastWatchedAt)) {
        result = episode;
      }
    }
    return result;
  }

  final entries =
      [
        for (final group in groups)
          if (latest(group) case final EpisodeMeta episode)
            if (!episode.isWatched) (group: group, episode: episode),
      ]..sort((a, b) {
        final time = b.episode.lastWatchedAt.compareTo(a.episode.lastWatchedAt);
        return time != 0 ? time : a.group.meta.id.compareTo(b.group.meta.id);
      });
  return entries.map((entry) => entry.group).toList();
}
