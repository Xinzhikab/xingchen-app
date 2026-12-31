import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/theme_pack/theme_pack_manifest.dart';

import 'fixtures.dart';

void main() {
  test('通用和明暗配置独立叠加并钳制边界', () {
    final m = ThemePackManifest.fromJson({
      ...fields,
      'colors': {
        'seed': '#007766',
        'primary': '#ff5522',
        'dark': {'primary': '#FF553322'},
      },
      'surfaces': {
        'cardOpacity': -1,
        'cardRadius': 100,
        'navBgOpacity': 2,
        'scrimOpacity': 1,
        'dark': {
          'cardOpacity': 2,
          'cardRadius': -1,
          'scrimOpacity': -1,
          'homeBgFit': 'contain',
        },
      },
    });
    final light = m.dataFor(Brightness.light),
        dark = m.dataFor(Brightness.dark);
    expect(light.colors['primary'], const Color(0xffff5522));
    expect(dark.colors['primary'], const Color(0xff553322));
    expect(dark.colors['seed'], light.colors['seed']);
    expect(
      [
        light.cardOpacity,
        light.cardRadius,
        light.scrimOpacity,
        light.navBgOpacity,
      ],
      [.45, 32, .85, 1],
    );
    expect([dark.cardOpacity, dark.cardRadius, dark.scrimOpacity], [1, 0, 0]);
    expect(dark.fitFor('home_bg'), ThemePackFit.contain);
    expect(m.themeModeOverride, isNull);
  });
  test('显式槽位、明暗目录、通用图、其他页和默认图按顺序回落', () {
    final m = ThemePackManifest.fromJson({
      ...fields,
      'assets': {
        'home_bg': 'assets/bg.webp',
        'other_bg': 'other.png',
        'settings_bg': 'missing.png',
        'mine_bg': 'mine.svg',
        'light': {'home_bg': 'light.jpg'},
        'dark': {'mine_bg': 'absent.jpg'},
      },
    });
    final files = {
      for (final n in [
        'assets/bg.webp',
        'assets/dark/bg.webp',
        'light.jpg',
        'other.png',
        'mine.svg',
      ])
        n: File(n),
    };
    final dark = m.resolve(Brightness.dark, files: files);
    expect(dark.asset('home_bg'), files['assets/dark/bg.webp']);
    expect(
      m.resolve(Brightness.light, files: files).asset('home_bg'),
      files['light.jpg'],
    );
    expect(dark.asset('mine_bg'), files['mine.svg']);
    for (final slot in [
      'library_bg',
      'source_bg',
      'settings_bg',
      'player_bg',
    ]) {
      expect(dark.asset(slot), files['other.png']);
    }
    expect(dark.asset('nav_bg'), isNull);
    files.remove('assets/dark/bg.webp');
    expect(
      m.resolve(Brightness.dark, files: files).asset('home_bg'),
      files['assets/bg.webp'],
    );
  });
  test('协议 v1 支持 31 个槽位，首页四卡仅底图共享回退', () {
    const tiles = ['members', 'album', 'live', 'calendar'];
    expect(themePackSlots, hasLength(31));
    final manifest = ThemePackManifest.fromJson({
      ...fields,
      'assets': {
        'home_tile_bg': 'shared.webp',
        'home_tile_album_bg': 'missing.png',
        'dark': {
          for (final tile in tiles) 'home_tile_${tile}_bg': '$tile.jpg',
          for (final tile in tiles) 'home_tile_${tile}_icon': '$tile.svg',
        },
      },
    });
    final files = {
      for (final path in [
        'shared.webp',
        'dark/shared.webp',
        for (final tile in tiles) '$tile.jpg',
        for (final tile in tiles) '$tile.svg',
      ])
        path: File(path),
    };
    final light = manifest.resolve(Brightness.light, files: files);
    final dark = manifest.resolve(Brightness.dark, files: files);
    final old = ThemePackManifest.fromJson({
      ...fields,
      'assets': {'other_bg': 'shared.webp', 'home_bg': 'shared.webp'},
    }).resolve(Brightness.light, files: files);
    for (final tile in tiles) {
      final bg = 'home_tile_${tile}_bg';
      final icon = 'home_tile_${tile}_icon';
      expect(light.asset(bg), files['shared.webp']);
      expect(light.asset(icon), isNull);
      expect(dark.asset(bg), files['$tile.jpg']);
      expect(dark.asset(icon), files['$tile.svg']);
      expect(old.asset(bg), isNull);
      expect(old.asset(icon), isNull);
    }
    files.remove('live.jpg');
    expect(
      manifest
          .resolve(Brightness.dark, files: files)
          .asset('home_tile_live_bg'),
      files['dark/shared.webp'],
    );
  });
  test('主题保留基底设置并导出建议模式', () {
    final base = ThemeData.dark().copyWith(
      navigationBarTheme: const NavigationBarThemeData(height: 71),
    );
    expect(const ResolvedThemePack().applyToThemeData(base), same(base));
    final m = ThemePackManifest.fromJson({
      ...fields,
      'mode': 'dark',
      'colors': {
        'primary': '#884422',
        'secondary': '#334455',
        'surface': '#112233',
        'card': '#203040',
        'sheetBg': '#222222',
        'navTextActive': '#ffffff',
      },
    });
    final theme = m.resolve(Brightness.dark).applyToThemeData(base);
    expect(theme.navigationBarTheme.height, 71);
    expect(theme.brightness, Brightness.dark);
    expect(theme.colorScheme.primary, const Color(0xff884422));
    expect(theme.cardTheme.color, const Color(0xff203040));
    expect(theme.scaffoldBackgroundColor, const Color(0xff112233));
    expect(
      theme.bottomSheetTheme.modalBackgroundColor,
      const Color(0xff222222),
    );
    expect(m.themeModeOverride, ThemeMode.dark);
  });
  test('拒绝坏元信息、颜色和嵌套路径', () {
    for (final data in [
      {'schemaVersion': 2},
      {'id': 'x'},
      {'id': '../tide'},
      {'id': 'a' * 49},
      {'mode': 'auto'},
      {'version': ''},
      {'preview': 'file://a.png'},
      {
        'assets': {'home_tile_members_icon': 'photo.jpg'},
      },
      {
        'assets': {
          'dark': {'home_bg': '../bad.png'},
        },
      },
      {
        'colors': {'card': 'blue'},
      },
      {
        'surfaces': {'otherBgFit': 'stretch'},
      },
    ]) {
      expect(
        () => ThemePackManifest.fromJson({...fields, ...data}),
        throwsFormatException,
      );
    }
  });
}
