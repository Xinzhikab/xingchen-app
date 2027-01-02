import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/artwork_cache.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/watch_history.dart';
import 'package:xingchen/watch_history_page.dart';

const _account = '["https://watch.invalid","alice"]';
const _scope = '["https://watch.invalid","alice","A","host"]';
const _cover = 'https://i0.hdslb.com/bfs/archive/video.jpg';

WatchHistoryEntry _entry(
  String id,
  String title, {
  String? sourceKind,
  String? coverUrl,
  String? episodeTitle,
  bool completed = false,
}) => WatchHistoryEntry(
  media: WatchMedia.forFile(
    cacheScope: _scope,
    roomId: 'A',
    file: {'id': id, 'title': title, 'episodeTitle': episodeTitle},
    sourceKind: sourceKind,
    coverUrl: coverUrl,
  )!,
  positionMs: 12000,
  durationMs: 60000,
  watchedAtMs: 1,
  completed: completed,
);

void main() {
  Future<void> show(
    WidgetTester tester,
    List<WatchHistoryEntry> entries, {
    ArtworkCache? artwork,
    Map<String, String> rawEntries = const {},
    Brightness brightness = Brightness.light,
  }) async {
    SharedPreferences.setMockInitialValues({
      for (final entry in entries) entry.media.key: jsonEncode(entry.toJson()),
      ...rawEntries,
    });
    final store = WatchHistoryStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: brightness),
        home: WatchHistoryPage(
          accountScope: _account,
          store: store,
          artworkCache: artwork,
        ),
      ),
    );
    await tester.pump();
    await tester.runAsync(() async => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();
  }

  for (final brightness in Brightness.values) {
    testWidgets('网络新旧历史在 ${brightness.name} 下统一展示来源、副标题与占位图标', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1100);
      addTearDown(tester.view.reset);
      const legacyId = 'remote:net://synthetic/legacy/1';
      final legacy = _entry(legacyId, '旧网络历史');
      final raw = legacy.toJson()
        ..remove('sourceKind')
        ..['fileId'] = legacyId;
      await show(
        tester,
        [
          _entry('remote:net://synthetic/new/1', '新网络历史'),
          _entry(
            'explicit-network',
            '已完成网络历史',
            sourceKind: 'network',
            episodeTitle: '正片',
            completed: true,
          ),
          _entry(
            'bili-1',
            'B 站历史',
            sourceKind: 'bili',
            episodeTitle: 'P1 · 开场',
          ),
          _entry('live-1', '直播历史', sourceKind: 'live'),
          _entry('drive-1', '网盘历史', sourceKind: 'drive'),
        ],
        rawEntries: {legacy.media.key: jsonEncode(raw)},
        brightness: brightness,
      );
      expect(find.text('共 6 条记录'), findsOneWidget);
      expect(find.text('网络'), findsNWidgets(3));
      expect(find.byIcon(Icons.language_rounded), findsNWidgets(3));
      expect(find.text('正片'), findsOneWidget);
      expect(find.text('已看完'), findsOneWidget);
      expect(find.text('B 站'), findsOneWidget);
      expect(find.text('P1 · 开场'), findsOneWidget);
      expect(find.text('直播'), findsOneWidget);
      expect(find.text('网盘'), findsOneWidget);
      expect(find.text('影片'), findsNothing);
      final networkStyle = tester.widget<Text>(find.text('网络').first).style!;
      expect(networkStyle, tester.widget<Text>(find.text('B 站')).style);
      final pill = tester.widget<DecoratedBox>(
        find
            .ancestor(
              of: find.text('网络').first,
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final fill = (pill.decoration as ShapeDecoration).color!;
      final foreground = networkStyle.color!;
      final contrast =
          (foreground.computeLuminance() + .05) /
          (fill.computeLuminance() + .05);
      expect(contrast > 1 ? contrast : 1 / contrast, greaterThanOrEqualTo(4.5));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('按显式来源分类，旧 B 站分 P 标题也显示 B 站', (tester) async {
    await show(tester, [
      _entry('drive:misleading', '新记录', sourceKind: 'bili'),
      _entry('remote:bili://BV1ab411c7XY/123/1', 'P1 · 旧记录'),
      _entry('live-1', '直播记录', sourceKind: 'live'),
      _entry('drive-1', 'P2 · 显式网盘', sourceKind: 'drive'),
    ]);
    expect(find.text('B 站'), findsNWidgets(2));
    expect(find.text('直播'), findsOneWidget);
    expect(find.text('网盘'), findsOneWidget);
    expect(find.text('影片'), findsNothing);
  });

  testWidgets('B 站封面使用公开请求头，网络失败显示来源图标', (tester) async {
    await show(tester, [
      _entry('bili-1', '新记录', sourceKind: 'bili', coverUrl: _cover),
    ]);
    final image = tester.widget<Image>(find.byType(Image));
    final network = image.image as NetworkImage;
    expect(network.url, _cover);
    expect(network.headers?['Referer'], 'https://www.bilibili.com/');
    expect(network.headers?['User-Agent'], isNotEmpty);
    expect(image.fit, BoxFit.cover);
    // The widget test binding returns HTTP 400 for network image requests.
    final error = tester.widget<SizedBox>(
      find.descendant(of: find.byType(Image), matching: find.byType(SizedBox)),
    );
    expect(error.width, 0);
    expect(error.height, 0);
    expect(find.byIcon(Icons.tv_rounded), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('本地海报优先，旧存储中的非法封面只显示占位', (tester) async {
    final cached = _entry(
      'bili-1',
      '有本地海报',
      sourceKind: 'bili',
      coverUrl: _cover,
    );
    final invalid = _entry('bili-2', '非法封面', sourceKind: 'bili');
    final bytes = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
    final artwork = ArtworkCache(
      read: (_) async =>
          (bytes: bytes, expires: DateTime.now().add(const Duration(hours: 1))),
    );
    const poster = 'https://image.tmdb.org/t/p/w342/poster.jpg';
    await artwork.load(
      ArtworkRequest(Room.parse({'id': 'A'})!, null, null, poster),
    );
    artwork.resolve(_scope, cached.media.coverKey, 'poster', poster);
    await artwork.flushUrls();
    await show(
      tester,
      [cached],
      artwork: artwork,
      rawEntries: {
        invalid.media.key: jsonEncode({
          ...invalid.toJson(),
          'coverUrl': '$_cover?access_key=private',
        }),
      },
    );
    final image = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((image.imageProvider as MemoryImage).bytes, same(bytes));
    expect(find.byIcon(Icons.tv_rounded), findsNWidgets(2));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
