import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';
import 'package:xingchen/theme_pack/theme_pack_store.dart';

void main() {
  late Directory root;
  late ThemePackStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('official-theme-packs-');
    store = ThemePackStore(root: root);
  });

  tearDown(() => root.delete(recursive: true));

  test('商店仅保留美乐蒂和蜡笔小新，校验元数据、预览、摘要、图片槽位和导航指示色', () async {
    final imageSlots = themePackSlots.where(
      (s) => !s.startsWith('home_tile_') && s != ThemeAssetSlot.navIndicator,
    );
    expect(imageSlots, hasLength(21));
    expect(themePackSlots, hasLength(31));
    final index = jsonDecode(
      await File('../themes/index.json').readAsString(),
    ) as Map<String, dynamic>;
    expect(index['schemaVersion'], 1);
    final rows = (index['themes'] as List).cast<Map<String, dynamic>>();
    expect(rows.map((row) => row['id']), ['my_melody', 'shinchan']);

    for (final row in rows) {
      final id = row['id'] as String;
      final item = ThemeStoreItem.fromJson(
        row,
        Uri.parse('https://example.org/themes/index.json'),
      );
      expect(item.name, id == 'my_melody' ? '美乐蒂 · 草莓奶油' : '蜡笔小新 · 春日部夜空');
      expect(item.author, '晨鑫');
      expect(item.description, isNotEmpty);
      expect(item.version, isNotEmpty);
      expect(row['url'], startsWith('packages/$id-'));
      expect(row['preview'], startsWith('packages/$id-'));
      final file = File('../themes/${row['url']}');
      final preview = File('../themes/${row['preview']}');
      expect(preview.existsSync(), isTrue, reason: id);
      expect(file.existsSync(), isTrue, reason: id);
      final bytes = await file.readAsBytes();
      expect(bytes.length, row['size'], reason: id);
      expect(sha256.convert(bytes).toString(), row['sha256'], reason: id);

      final pack = await store.importFromZipBytes(bytes);
      expect(pack.id, id);
      expect(pack.manifest.name, item.name);
      expect(pack.manifest.version, item.version);
      expect(pack.manifest.author, item.author);
      expect(pack.manifest.description, item.description);
      expect(pack.preview, isNotNull);
      expect(
        sha256.convert(await pack.preview!.readAsBytes()).toString(),
        sha256.convert(await preview.readAsBytes()).toString(),
        reason: id,
      );
      expect(pack.manifest.mode.name, row['mode'], reason: id);
      final source = ThemePackManifest.fromJson(
        jsonDecode(await File('../themes/$id/theme.json').readAsString()),
      );
      expect(source.version, item.version);
      for (final brightness in Brightness.values) {
        final resolved = pack.manifest.resolve(brightness, files: pack.files);
        expect(
          resolved.assets.keys,
          unorderedEquals(imageSlots),
          reason: '$id/$brightness',
        );
        final indicator = source.dataFor(brightness).colors['navIndicator'];
        expect(indicator, isNotNull);
        expect(
          resolved.colors['navIndicator'],
          indicator,
          reason: '$id/$brightness',
        );
      }
    }
    expect((await store.installed()).map((pack) => pack.id).toSet(), {
      'my_melody',
      'shinchan',
    });
  });
}
