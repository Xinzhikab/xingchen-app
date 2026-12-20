import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_home.dart';
import 'package:sw_app/library_meta.dart';

void main() {
  SeriesGroup series(
    String id,
    List<EpisodeMeta> episodes, {
    bool bookmarked = true,
  }) => SeriesGroup(
    meta: SeriesMeta(id: id, title: id, bookmarked: bookmarked),
    episodes: episodes,
  );
  EpisodeMeta episode(String id, int time, {int progress = 0}) => EpisodeMeta(
    seriesId: id,
    quarkPath: '/$id/$time.mp4',
    lastWatchedAt: time,
    durationSeconds: 100,
    watchedSeconds: progress,
  );

  test('续看按时间排序，包含未收藏但刚开始的内容，不修改源列表', () {
    final old = series('old', [episode('old', 10, progress: 30)]);
    final fresh = series('fresh', [episode('fresh', 20)], bookmarked: false);
    final source = [old, fresh];
    expect(continueWatchingGroups(source), [fresh, old]);
    expect(source, [old, fresh]);
    expect(fresh.meta.bookmarked, isFalse);
  });

  test('无历史和最新一集已看完的剧不进入续看', () {
    final finished = series('done', [
      episode('done', 10, progress: 20),
      episode('done', 20, progress: 95),
    ]);
    final unseen = series('new', [episode('new', 0)]);
    final watching = series('now', [episode('now', 30, progress: 94)]);
    expect(continueWatchingGroups([finished, unseen, watching]), [watching]);
    expect(continueWatchingGroups([]), isEmpty);
  });
}
