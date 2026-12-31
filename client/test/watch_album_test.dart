import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/watch_album.dart';

WatchAlbumPhoto _photo(String title, {String? workTitle, String? sourceKind}) =>
    WatchAlbumPhoto.capture(
      path: '/tmp/watch_album/12345678-1234-1234-1234-123456789012.jpg',
      width: 1920,
      height: 1080,
      title: title,
      roomId: 'A',
      positionMs: 1000,
      workTitle: workTitle,
      sourceKind: sourceKind,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('四种来源和影片名往返 JSON，修改配文后仍保留', () async {
    SharedPreferences.setMockInitialValues({});
    final store = WatchAlbumStore();
    addTearDown(store.dispose);
    for (final kind in ['drive', 'web', 'live', 'bili']) {
      final photo = _photo('第一集', workTitle: ' 远行 ', sourceKind: kind);
      final json = jsonDecode(jsonEncode(photo.toJson()));
      expect(json['workTitle'], '远行');
      expect(json['sourceKind'], kind);
      await store.add('A', WatchAlbumPhoto.decode(json)!);
      await store.editCaption('A', photo.id, ' 星光 ');
      final updated = (await store.photo('A', photo.id))!;
      expect(updated.caption, '星光');
      expect(updated.workTitle, '远行');
      expect(updated.sourceKind, kind);
    }
  });

  test('旧 JSON 与无效可选字段都不影响照片读取，来源白名单外的值和链接不落盘', () {
    final old = _photo('远行 EP01').toJson();
    expect(old.containsKey('workTitle'), isFalse);
    expect(old.containsKey('sourceKind'), isFalse);
    for (final fields in [
      old,
      {...old, 'workTitle': 1, 'sourceKind': false},
      {
        ...old,
        'workTitle': 'https://example.invalid/movie',
        'sourceKind': 'unknown',
      },
    ]) {
      final photo = WatchAlbumPhoto.decode(fields)!;
      expect(photo.toJson(), old);
      expect(classifyPhoto(photo).name, '远行');
    }
  });

  test('旧照片按分 P、BV 号和站名前缀识别 B 站，按直播标识识别直播', () {
    for (final title in [
      'P4 · 风景',
      'P1 · 开场',
      '花絮 BV1ab23Cd456',
      'b站收藏',
      '哔哩哔哩 · 短片',
    ]) {
      expect(classifyPhoto(_photo(title)), (
        kind: WatchAlbumKind.bili,
        name: 'B 站',
      ), reason: title);
    }
    for (final title in ['【直播】晚会', '斗鱼直播', '[LIVE] 赛场']) {
      expect(classifyPhoto(_photo(title)), (
        kind: WatchAlbumKind.live,
        name: '直播',
      ), reason: title);
    }
  });

  test('来源和归属片名优先于旧标题线索，同名影片与来源分类独立', () {
    expect(
      classifyPhoto(_photo('短片', sourceKind: 'bili')).kind,
      WatchAlbumKind.bili,
    );
    expect(
      classifyPhoto(_photo('B 站直播', sourceKind: 'live')).kind,
      WatchAlbumKind.live,
    );
    for (final source in ['web', 'drive']) {
      final group = classifyPhoto(
        _photo('P1 · 直播', sourceKind: source, workTitle: '直播'),
      );
      expect(group, (kind: WatchAlbumKind.film, name: '直播'));
    }
  });

  test('同影片的中英文季集、组合后缀与文件扩展名合并，保留片名数字', () {
    final film = classifyPhoto(_photo('远行'));
    for (final title in [
      '远行 S01E01',
      '远行.第二季',
      '远行第1季',
      '远行 第1集',
      '远行 第 2 季 · 第 4 集',
      '远行 - EP01',
      '远行.s02e03.mkv',
      '远行【第八话】',
    ]) {
      expect(classifyPhoto(_photo(title)), film, reason: title);
    }
    expect(albumWorkTitle('远行 2'), '远行 2');
    expect(albumWorkTitle('第1集'), '第1集');
    expect(albumWorkTitle('Cars 2'), 'Cars 2');
  });
}
