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

  test('五套旧版官方主题仍可导入并覆盖原有 22 个槽位', () async {
    final legacySlots = themePackSlots.where(
      (s) => !s.startsWith('home_tile_'),
    );
    expect(legacySlots, hasLength(22));
    final index = jsonDecode(
      await File('../themes/index.json').readAsString(),
    ) as Map<String, dynamic>;
    final rows = (index['themes'] as List).cast<Map<String, dynamic>>();
    expect(rows.map((row) => row['id']), [
      'sakura-breeze',
      'starlight-cinema',
      'mist-aurora',
      'my_melody',
      'shinchan',
    ]);

    for (final row in rows) {
      final id = row['id'] as String;
      final url = row['url'] as String;
      final relative = url.contains('/themes/')
          ? url.substring(url.indexOf('/themes/') + '/themes/'.length)
          : url;
      final file = File('../themes/$relative');
      expect(file.existsSync(), isTrue, reason: id);
      final bytes = await file.readAsBytes();
      expect(bytes.length, row['size'], reason: id);
      expect(sha256.convert(bytes).toString(), row['sha256'], reason: id);

      final pack = await store.importFromZipBytes(bytes);
      expect(pack.id, id);
      expect(pack.manifest.mode.name, row['mode'], reason: id);
      for (final brightness in Brightness.values) {
        final resolved = pack.manifest.resolve(brightness, files: pack.files);
        expect(
          resolved.assets.keys,
          unorderedEquals(legacySlots),
          reason: '$id/$brightness',
        );
      }
    }
    expect((await store.installed()).map((pack) => pack.id).toSet(), {
      'my_melody',
      'shinchan',
      'sakura-breeze',
      'starlight-cinema',
      'mist-aurora',
    });
  });
}
