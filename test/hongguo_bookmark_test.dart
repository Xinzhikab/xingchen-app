import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_meta.dart';

void main() {
  test('SeriesMeta.fromJson defaults missing bookmarked to true', () {
    final legacy = SeriesMeta.fromJson({
      'id': 'hg_1001',
      'title': '老收藏短剧',
      'source': 'hongguo',
      'sourceId': '1001',
    });
    expect(legacy.bookmarked, isTrue);

    final tryout = SeriesMeta.fromJson({
      'id': 'hg_1002',
      'title': '试看短剧',
      'source': 'hongguo',
      'sourceId': '1002',
      'bookmarked': false,
    });
    expect(tryout.bookmarked, isFalse);
    expect(tryout.toJson()['bookmarked'], isFalse);
  });

  test('bookmarkedGroups filters unbookmarked Hongguo while preserving index',
      () {
    final store = LibraryStore.I;
    store.seedForTest(
      [
        SeriesMeta(
          id: 'quark_1',
          title: '夸克剧',
          source: 'quark',
        ),
        SeriesMeta(
          id: 'hg_2001',
          title: '已收藏红果',
          source: 'hongguo',
          sourceId: '2001',
          bookmarked: true,
        ),
        SeriesMeta(
          id: 'hg_2002',
          title: '仅试看红果',
          source: 'hongguo',
          sourceId: '2002',
          bookmarked: false,
        ),
      ],
      [
        EpisodeMeta(
          seriesId: 'quark_1',
          quarkPath: '/video/q1/ep01.mp4',
          episode: 1,
        ),
        EpisodeMeta(
          seriesId: 'hg_2001',
          quarkPath: 'hongguo:2001/9001',
          episode: 1,
          source: 'hongguo',
          vid: '9001',
        ),
        EpisodeMeta(
          seriesId: 'hg_2002',
          quarkPath: 'hongguo:2002/9002',
          episode: 1,
          source: 'hongguo',
          vid: '9002',
        ),
      ],
    );

    // 全量索引保留所有 3 部（供首页历史、房间 6×9 选集与自动连播反查）
    expect(store.groups().length, 3);
    expect(store.episodeByVid('9002')?.seriesId, 'hg_2002');
    expect(store.seriesById('hg_2002')?.title, '仅试看红果');

    // 片库主列表仅显示 bookmarked == true 的 2 部
    final visibleIds = store.bookmarkedGroups().map((g) => g.meta.id).toSet();
    expect(visibleIds, {'quark_1', 'hg_2001'});

    // 收藏态判定仅对 bookmarked == true 返回 true
    expect(store.isHongguoFaved('2001'), isTrue);
    expect(store.isHongguoFaved('2002'), isFalse);
  });
}
