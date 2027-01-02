import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/watch_history.dart';

const _account = '["https://watch.invalid","alice"]';
const _scope = '["https://watch.invalid","alice","A","host"]';
const _cover = 'https://i0.hdslb.com/bfs/archive/video.jpg';
const _poster = 'https://image.tmdb.org/t/p/w342/poster.jpg';
const _file = {'id': 'remote:bili://BV1ab411c7XY/123/1', 'title': 'P1 · 开场'};
const _networkFile = {'id': 'remote:net://synthetic/film/1', 'title': '合成网络影片'};

WatchMedia _media({Map file = _file, String? sourceKind, String? coverUrl}) =>
    WatchMedia.forFile(
      cacheScope: _scope,
      roomId: 'A',
      file: file,
      sourceKind: sourceKind,
      coverUrl: coverUrl,
    )!;

WatchHistoryEntry _entry(WatchMedia media) => WatchHistoryEntry(
  media: media,
  positionMs: 12000,
  durationMs: 60000,
  watchedAtMs: 1,
  completed: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('网络片源在 ID 摘要前识别来源，显式来源和文件元数据均可往返保存', () async {
    SharedPreferences.setMockInitialValues({});
    final store = WatchHistoryStore();
    addTearDown(store.dispose);
    for (final media in [
      _media(file: _networkFile),
      _media(file: {..._networkFile, 'provider': 'network'}),
      _media(file: {'id': 'opaque-network'}, sourceKind: 'network'),
      _media(file: {'id': 'metadata-network', 'sourceKind': 'network'}),
    ]) {
      expect(media.sourceKind, 'network');
      final row = _entry(media);
      await store.save(_account, row);
      final saved = (await store.entries(_account))
          .singleWhere((entry) => entry.media.key == media.key);
      expect(saved.toJson(), row.toJson());
      expect(saved.media.sourceKind, 'network');
    }
    expect(_media(file: _networkFile).fileId, startsWith('~sha256:'));
    expect(await store.resumeSeconds(_account, _scope, _networkFile), 12);
  });

  test('无来源的旧网络历史从原始 fileId 识别，保留身份、进度与续播', () async {
    final row = _entry(_media(file: _networkFile));
    for (final source in [
      <String, Object?>{},
      {'sourceKind': null},
    ]) {
      final legacy = row.toJson()..remove('sourceKind');
      legacy.addAll({...source, 'fileId': _networkFile['id']});
      final decoded = WatchHistoryEntry.decode(
        row.media.key,
        jsonEncode(legacy),
      )!;
      expect(decoded.media.sourceKind, 'network');
      expect(decoded.media.key, row.media.key);
      expect(decoded.media.identity, row.media.identity);
      expect(decoded.positionMs, row.positionMs);
      expect(decoded.durationMs, row.durationMs);
      expect(decoded.completed, row.completed);
      expect(decoded.media.matchesFile(_networkFile), isTrue);

      SharedPreferences.setMockInitialValues({
        row.media.key: jsonEncode(legacy),
      });
      final store = WatchHistoryStore();
      addTearDown(store.dispose);
      expect(
        (await store.entries(_account)).single.media.sourceKind,
        'network',
      );
      expect(await store.resumeSeconds(_account, _scope, _networkFile), 12);
    }
  });

  test('新记录往返保存来源与公开封面，旧记录保持原格式和进度', () async {
    final legacy = _entry(_media());
    final row = _entry(_media(sourceKind: 'bili', coverUrl: _cover));
    expect(row.media.key, legacy.media.key);
    expect(row.media.identity, legacy.media.identity);
    expect(legacy.toJson(), isNot(contains('sourceKind')));
    expect(legacy.toJson(), isNot(contains('coverUrl')));
    final decoded = WatchHistoryEntry.decode(
      legacy.media.key,
      jsonEncode(legacy.toJson()),
    )!;
    expect(decoded.toJson(), legacy.toJson());

    SharedPreferences.setMockInitialValues({});
    final store = WatchHistoryStore();
    addTearDown(store.dispose);
    await store.save(_account, row);
    final saved = (await store.entries(_account)).single;
    expect(saved.toJson(), row.toJson());
    expect(saved.media.sourceKind, 'bili');
    expect(saved.media.coverUrl, _cover);
    expect(await store.resumeSeconds(_account, _scope, _file), 12);
  });

  test('显式元数据优先，缺失时从文件来源和封面字段补齐', () {
    final file = {..._file, 'provider': 'bilibili', 'cover': _cover};
    expect(_media(file: file).sourceKind, 'bili');
    expect(_media(file: file).coverUrl, _cover);
    expect(_media(file: {...file, 'isLive': true}).sourceKind, 'live');
    expect(_media(file: {...file, 'sourceKind': 'web'}).sourceKind, 'web');
    expect(
      _media(file: {..._file, 'provider': 'openlist'}).sourceKind,
      'drive',
    );
    final explicit = _media(file: file, sourceKind: 'drive', coverUrl: _poster);
    expect(explicit.sourceKind, 'drive');
    expect(explicit.coverUrl, _poster);
    final fallback = _media(
      file: {...file, 'coverUrl': _poster},
      sourceKind: 'unsupported',
      coverUrl: 'http://i0.hdslb.com/bfs/archive/video.jpg',
    );
    expect(fallback.sourceKind, 'bili');
    expect(fallback.coverUrl, _poster);
  });

  test('写入和读取都过滤未授权来源及不安全封面', () {
    final invalidCovers = [
      'http://i0.hdslb.com/bfs/archive/video.jpg',
      '//i0.hdslb.com/bfs/archive/video.jpg',
      'https://user@i0.hdslb.com/bfs/archive/video.jpg',
      'https://i0.hdslb.com:8080/bfs/archive/video.jpg',
      '$_cover?access_key=private',
      '$_cover#private',
      'https://i0.hdslb.com.invalid/video.jpg',
      'https://127.0.0.1/video.jpg',
      'https://i0.hdslb.com/playback.m3u8',
      'https://i0.hdslb.com/${'a' * 512}.jpg',
      'https://image.tmdb.org/t/p/w342/poster.jpg?access_key=private',
      '',
    ];
    for (final url in invalidCovers) {
      final row = _entry(
        _media(file: {..._file, 'coverUrl': url, 'provider': 'unknown'}),
      );
      expect(row.media.coverUrl, isNull, reason: url);
      expect(row.media.sourceKind, isNull);
      final decoded = WatchHistoryEntry.decode(
        row.media.key,
        jsonEncode({...row.toJson(), 'coverUrl': url, 'sourceKind': 'unknown'}),
      )!;
      expect(decoded.media.coverUrl, isNull, reason: url);
      expect(decoded.media.sourceKind, isNull);
      expect(decoded.toJson(), row.toJson());
    }
  });

  test('播放开始后才加载的封面会补到同一条进度记录', () async {
    SharedPreferences.setMockInitialValues({});
    final store = WatchHistoryStore();
    addTearDown(store.dispose);
    String? cover;
    final writer = WatchHistoryWriter(
      store: store,
      accountScope: _account,
      media: _media(sourceKind: 'bili'),
      isLive: false,
      isCurrent: () => true,
      resolveCover: () => cover,
    );
    Future<void> sample({bool paused = false}) => writer.sample(
      positionMs: 12000,
      durationMs: 60000,
      ready: true,
      playing: !paused,
      paused: paused,
    );
    await sample();
    expect((await store.entries(_account)).single.media.coverUrl, isNull);
    cover = _cover;
    await sample(paused: true);
    await writer.close();
    final row = (await store.entries(_account)).single;
    expect(row.media.sourceKind, 'bili');
    expect(row.media.coverUrl, _cover);
    expect(row.positionMs, 12000);
  });
}
