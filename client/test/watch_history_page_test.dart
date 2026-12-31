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
}) => WatchHistoryEntry(
  media: WatchMedia.forFile(
    cacheScope: _scope,
    roomId: 'A',
    file: {'id': id, 'title': title},
    sourceKind: sourceKind,
    coverUrl: coverUrl,
  )!,
  positionMs: 12000,
  durationMs: 60000,
  watchedAtMs: 1,
  completed: false,
);

void main() {
  Future<void> show(
    WidgetTester tester,
    List<WatchHistoryEntry> entries, {
    ArtworkCache? artwork,
    Map<String, String> rawEntries = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      for (final entry in entries) entry.media.key: jsonEncode(entry.toJson()),
      ...rawEntries,
    });
    final store = WatchHistoryStore();
    addTearDown(store.dispose);
    await tester.pumpWidget(
      MaterialApp(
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
