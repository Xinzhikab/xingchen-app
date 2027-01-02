import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/douyin/douyin_favorite_store.dart';
import 'package:xingchen/douyin/douyin_models.dart';

import 'fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late DouyinFavoriteStore store;
  final item = DouyinFavoriteItem(
    awemeId: videoId,
    title: '合成作品',
    author: '合成作者',
    cover: '',
    savedAt: DateTime.fromMillisecondsSinceEpoch(123),
  );
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = DouyinFavoriteStore();
    await store.load('A');
  });
  tearDown(() => store.dispose());
  test('按账号持久化、按作品去重，解绑禁止写入', () async {
    expect(await store.toggle(item), isTrue);
    expect(store.isFavorite(videoUrl), isTrue);
    expect(store.isFavorite('https://evil.test/video/$videoId'), isFalse);
    await store.load('B');
    expect(store.entries, isEmpty);
    await store.load('A');
    expect(store.entries.single.toJson(), item.toJson());
    await store.toggle(item);
    expect(store.entries, isEmpty);
    await store.load(null);
    expect(await store.toggle(item), isFalse);
    await store.load('A');
    expect(store.entries, isEmpty);
  });
  test('迟到操作被代次隔离；损坏条目独立丢弃；可按链接移除', () async {
    await store.toggle(item);
    final prefs = await SharedPreferences.getInstance();
    final key = prefs.getKeys().single;
    await prefs.setStringList(key, [
      'broken',
      '{}',
      ...prefs.getStringList(key)!,
    ]);
    await store.load(null);
    final load = store.load('A'), remove = store.remove(videoId);
    await store.load('B');
    await load;
    expect(await remove, isFalse);
    await store.load('A');
    expect(store.entries.single.awemeId, videoId);
    expect(await store.remove(videoUrl), isTrue);
    expect(store.entries, isEmpty);
  });
}
