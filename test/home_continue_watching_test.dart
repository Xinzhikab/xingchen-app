import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/library_meta.dart';
import 'package:sw_app/screens/home.dart';

void main() {
  final shinchan = SeriesMeta(
    id: 'shinchan_1992',
    title: '蜡笔小新',
    posterUrl: 'https://example.com/shinchan.jpg',
  );
  final shinchanEp16 = EpisodeMeta(
    seriesId: shinchan.id,
    quarkPath: '/anime/shinchan/16.mp4',
    episode: 16,
  );
  final shinchanEp17 = EpisodeMeta(
    seriesId: shinchan.id,
    quarkPath: '/anime/shinchan/17.mp4',
    episode: 17,
  );

  final oldDrama = SeriesMeta(
    id: 'old_drama_2024',
    title: '旧剧',
    posterUrl: 'https://example.com/old.jpg',
  );
  final oldDramaEp3 = EpisodeMeta(
    seriesId: oldDrama.id,
    quarkPath: '/drama/old/03.mp4',
    episode: 3,
  );

  final hongguoSeries = SeriesMeta(
    id: 'hg_series_1',
    title: '红果短剧',
    posterUrl: 'https://example.com/hg.jpg',
    source: 'hongguo',
  );
  final hongguoEp5 = EpisodeMeta(
    seriesId: hongguoSeries.id,
    quarkPath: 'hongguo:hg_series_1/99887766',
    episode: 5,
    source: 'hongguo',
    vid: '99887766',
  );

  final catalog = <String, ResolvedHistoryHit>{
    'remote:/anime/shinchan/16.mp4': (series: shinchan, episode: shinchanEp16),
    'remote:/anime/shinchan/17.mp4': (series: shinchan, episode: shinchanEp17),
    'remote:/drama/old/03.mp4': (series: oldDrama, episode: oldDramaEp3),
    'hongguo:99887766': (series: hongguoSeries, episode: hongguoEp5),
  };

  ResolvedHistoryHit? fakeResolver(Map<String, dynamic> item) {
    return catalog[(item['fileId'] ?? '').toString()];
  }

  group('pickContinueWatchingEntry (方案 A)', () {
    test('刚打开 pos=0s 的最新一集立刻顶替旧剧成为「继续看」', () {
      final history = <Map<String, dynamic>>[
        {
          'fileId': 'remote:/drama/old/03.mp4',
          'progress': 620.0,
          'duration': 2400.0,
          'lastWatchTime': '2026-12-13T19:00:00.000Z',
        },
        {
          'fileId': 'remote:/anime/shinchan/17.mp4',
          'progress': 0.0,
          'duration': 1440.0,
          'lastWatchTime': '2026-12-13T20:10:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'remote:/anime/shinchan/17.mp4');
      expect(picked['seriesKey'], 'shinchan_1992');
      expect(picked['title'], '蜡笔小新 · 第17集');
      expect(picked['progress'], 0.0);
      expect(picked['duration'], 1440.0);
      expect(picked['posterUrl'], 'https://example.com/shinchan.jpg');
    });

    test('刚切集播了 pos=2s（ratio < 0.5%）的最新一集立刻顶替旧剧成为「继续看」', () {
      final history = <Map<String, dynamic>>[
        {
          'fileId': 'remote:/drama/old/03.mp4',
          'progress': 800.0,
          'duration': 2400.0,
          'lastWatchTime': '2026-12-13T19:00:00.000Z',
        },
        {
          'fileId': 'remote:/anime/shinchan/17.mp4',
          'progress': 2.0,
          'duration': 1440.0, // ratio ≈ 0.00139 < 0.005
          'lastWatchTime': '2026-12-13T20:15:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'remote:/anime/shinchan/17.mp4');
      expect(picked['title'], '蜡笔小新 · 第17集');
      expect(picked['progress'], 2.0);
    });

    test('已看完（ratio > 0.95）的记录仍会被跳过，回退到上一条未看完的记录', () {
      final history = <Map<String, dynamic>>[
        {
          'fileId': 'remote:/drama/old/03.mp4',
          'progress': 900.0,
          'duration': 2400.0,
          'lastWatchTime': '2026-12-13T18:00:00.000Z',
        },
        {
          'fileId': 'remote:/anime/shinchan/16.mp4',
          'progress': 1400.0,
          'duration': 1440.0, // ratio ≈ 0.972 > 0.95
          'lastWatchTime': '2026-12-13T20:20:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'remote:/drama/old/03.mp4');
      expect(picked['title'], '旧剧 · 第3集');
    });

    test('边界 ratio == 0.95 仍视为未看完并保留', () {
      final history = <Map<String, dynamic>>[
        {
          'fileId': 'remote:/anime/shinchan/16.mp4',
          'progress': 950.0,
          'duration': 1000.0, // exact 0.95
          'lastWatchTime': '2026-12-13T20:20:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'remote:/anime/shinchan/16.mp4');
    });

    test('服务端原地更新旧条目 lastWatchTime 时，按时间倒序准确选出最新观看条目', () {
      final history = <Map<String, dynamic>>[
        // 数组下标 0，但服务端原地更新了它的 lastWatchTime 为最新
        {
          'fileId': 'remote:/anime/shinchan/17.mp4',
          'progress': 3.0,
          'duration': 1440.0,
          'lastWatchTime': '2026-12-13T20:25:00.000Z',
        },
        // 数组下标 1（末尾），但观看时间更早
        {
          'fileId': 'remote:/drama/old/03.mp4',
          'progress': 500.0,
          'duration': 2400.0,
          'lastWatchTime': '2026-12-13T19:30:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'remote:/anime/shinchan/17.mp4');
      expect(picked['title'], '蜡笔小新 · 第17集');
    });

    test('跳过片库无法解析的本地记录与 duration <= 0 的无效记录，并兼容红果 canonical fileId', () {
      final history = <Map<String, dynamic>>[
        {
          'fileId': 'hongguo:99887766',
          'progress': 0.0,
          'duration': 120.0,
          'updatedAt': 1765620000,
        },
        {
          'fileId': 'local-room-uuid-123',
          'progress': 30.0,
          'duration': 600.0,
          'lastWatchTime': '2026-12-13T20:30:00.000Z',
        },
        {
          'fileId': 'remote:/anime/shinchan/17.mp4',
          'progress': 0.0,
          'duration': 0.0,
          'lastWatchTime': '2026-12-13T20:31:00.000Z',
        },
      ];

      final picked = pickContinueWatchingEntry(history, resolver: fakeResolver);

      expect(picked, isNotNull);
      expect(picked!['fileId'], 'hongguo:99887766');
      expect(picked.containsKey('quarkPath'), isFalse);
      expect(picked['seriesKey'], 'hg_series_1');
    });
  });

  group('formatContinueWatchingMeta', () {
    test('进度为 0s 时显示「刚开始 · 剩 xx:xx」，播放中显示「剩 xx:xx」', () {
      expect(
        formatContinueWatchingMeta(progress: 0, duration: 1440),
        '刚开始 · 剩 24:00',
      );
      expect(
        formatContinueWatchingMeta(progress: 2, duration: 1440),
        '剩 23:58',
      );
      expect(
        formatContinueWatchingMeta(progress: 0, duration: 5700),
        '刚开始 · 剩 1:35:00',
      );
    });

    test('异常值（负数 / NaN / Infinity / duration<=0）不会出现负数或 NaN', () {
      expect(
        formatContinueWatchingMeta(progress: -10, duration: 1440),
        '刚开始 · 剩 24:00',
      );
      expect(
        formatContinueWatchingMeta(progress: double.nan, duration: 1440),
        '刚开始 · 剩 24:00',
      );
      expect(
        formatContinueWatchingMeta(progress: 0, duration: 0),
        '刚开始',
      );
      expect(
        formatContinueWatchingMeta(progress: 4, duration: 0),
        '已看 0:04',
      );
      expect(
        formatContinueWatchingMeta(progress: 2000, duration: 1440),
        '剩 0:00',
      );
      expect(
        formatContinueWatchingMeta(
          progress: double.infinity,
          duration: double.nan,
        ),
        '刚开始',
      );
    });
  });
}
