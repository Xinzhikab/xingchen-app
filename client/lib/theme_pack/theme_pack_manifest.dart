import 'dart:io';

import 'package:material_ui/material_ui.dart';

abstract final class ThemeAssetSlot {
  static const navBg = 'nav_bg';
  static const navIndicator = 'nav_indicator';
  static const navRoomOn = 'nav_room_on';
  static const navRoomOff = 'nav_room_off';
  static const navLibraryOn = 'nav_library_on';
  static const navLibraryOff = 'nav_library_off';
  static const navSourceOn = 'nav_source_on';
  static const navSourceOff = 'nav_source_off';
  static const navMineOn = 'nav_mine_on';
  static const navMineOff = 'nav_mine_off';
  static const homeBg = 'home_bg';
  static const homeHeaderBg = 'home_header_bg';
  static const homeTabBg = 'home_tab_bg';
  static const roomCardBg = 'room_card_bg';
  static const profileCardBg = 'profile_card_bg';
  static const avatarFrame = 'avatar_frame';
  static const otherBg = 'other_bg';
  static const libraryBg = 'library_bg';
  static const sourceBg = 'source_bg';
  static const mineBg = 'mine_bg';
  static const settingsBg = 'settings_bg';

  /// 22 号可选槽位：播放页背景，缺失时兜底 [otherBg]。
  static const playerBg = 'player_bg';
  static const playerLoading = 'player_loading';
  static const chatBg = 'chat_bg';
  static const emptyState = 'empty_state';
  static const splashBg = 'splash_bg';

  static const homeTileBg = 'home_tile_bg';
  static const homeTileMembersBg = 'home_tile_members_bg';
  static const homeTileMembersIcon = 'home_tile_members_icon';
  static const homeTileAlbumBg = 'home_tile_album_bg';
  static const homeTileAlbumIcon = 'home_tile_album_icon';
  static const homeTileLiveBg = 'home_tile_live_bg';
  static const homeTileLiveIcon = 'home_tile_live_icon';
  static const homeTileCalendarBg = 'home_tile_calendar_bg';
  static const homeTileCalendarIcon = 'home_tile_calendar_icon';
}

const _homeTileBackgrounds = {
  ThemeAssetSlot.homeTileMembersBg,
  ThemeAssetSlot.homeTileAlbumBg,
  ThemeAssetSlot.homeTileLiveBg,
  ThemeAssetSlot.homeTileCalendarBg,
};
const _homeTileIcons = {
  ThemeAssetSlot.homeTileMembersIcon,
  ThemeAssetSlot.homeTileAlbumIcon,
  ThemeAssetSlot.homeTileLiveIcon,
  ThemeAssetSlot.homeTileCalendarIcon,
};
const themePackSlots = {
  ThemeAssetSlot.navBg,
  ThemeAssetSlot.navIndicator,
  ThemeAssetSlot.navRoomOn,
  ThemeAssetSlot.navRoomOff,
  ThemeAssetSlot.navLibraryOn,
  ThemeAssetSlot.navLibraryOff,
  ThemeAssetSlot.navSourceOn,
  ThemeAssetSlot.navSourceOff,
  ThemeAssetSlot.navMineOn,
  ThemeAssetSlot.navMineOff,
  ThemeAssetSlot.homeBg,
  ThemeAssetSlot.homeHeaderBg,
  ThemeAssetSlot.homeTabBg,
  ThemeAssetSlot.roomCardBg,
  ThemeAssetSlot.profileCardBg,
  ThemeAssetSlot.avatarFrame,
  ThemeAssetSlot.otherBg,
  ThemeAssetSlot.libraryBg,
  ThemeAssetSlot.sourceBg,
  ThemeAssetSlot.mineBg,
  ThemeAssetSlot.settingsBg,
  ThemeAssetSlot.playerBg,
  ThemeAssetSlot.playerLoading,
  ThemeAssetSlot.chatBg,
  ThemeAssetSlot.emptyState,
  ThemeAssetSlot.splashBg,
  ThemeAssetSlot.homeTileBg,
  ..._homeTileBackgrounds,
  ..._homeTileIcons,
};
const _otherPages = {
  ThemeAssetSlot.libraryBg,
  ThemeAssetSlot.sourceBg,
  ThemeAssetSlot.mineBg,
  ThemeAssetSlot.settingsBg,
  ThemeAssetSlot.playerBg,
};
const _colorNames = {
  'seed',
  'primary',
  'secondary',
  'surface',
  'card',
  'onSurface',
  'onSurfaceMuted',
  'divider',
  'navTextActive',
  'navTextInactive',
  'navIndicator',
  'homeTabActive',
  'homeTabInactive',
  'homeTabIndicator',
  'profileCardText',
  'profileCardMuted',
  'chipBg',
  'chipText',
  'searchBg',
  'sheetBg',
};
const _surfaceColors = {
  'cardBorderColor',
  'scrimColor',
  'navBorderColor',
  'profileCardBorderColor',
};
const _ranges = <String, (double, double)>{
  'cardOpacity': (.45, 1),
  'cardRadius': (0, 32),
  'cardBorderWidth': (0, 32),
  'scrimOpacity': (0, .85),
  'navBgOpacity': (0, 1),
  'navRadius': (0, 128),
  'profileCardRadius': (0, 128),
};

enum ThemePackMode {
  adaptive('浅深自适应', null),
  light('浅色专属', ThemeMode.light),
  dark('深色专属', ThemeMode.dark);

  const ThemePackMode(this.label, this.themeMode);
  final String label;
  final ThemeMode? themeMode;
  static ThemePackMode parse(Object? value) => values.firstWhere(
    (e) => e.name == value,
    orElse: () => throw const FormatException('无效的明暗模式'),
  );
}

enum ThemePackFit { cover, contain, repeat }

String themePackId(Object? value) {
  if (value is! String || !RegExp(r'^[a-z0-9_-]{2,48}$').hasMatch(value)) {
    throw const FormatException('主题 ID 无效');
  }
  return value;
}

String themePackText(Map<String, dynamic> json, String key) {
  final value = json[key];
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('缺少有效的 $key');
  }
  return value.trim();
}

String checkThemePath(
  Object? path, {
  bool directory = false,
  bool json = false,
  bool allowAnimated = false,
}) {
  if (path is! String ||
      path.length > 240 ||
      path.contains('..') ||
      path
          .split('/')
          .any(
            (part) =>
                !RegExp(r'^[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$').hasMatch(part) ||
                part.endsWith('.'),
          )) {
    throw const FormatException('主题路径不安全');
  }
  if (!directory &&
      !RegExp(
        r'[.](png|jpe?g|webp|svg)$',
        caseSensitive: false,
      ).hasMatch(path) &&
      !(allowAnimated && path.toLowerCase().endsWith('.gif')) &&
      !(json && path.toLowerCase().endsWith('.json'))) {
    throw const FormatException('不支持的文件类型');
  }
  return path;
}

Color _color(Object? value) {
  if (value is! String ||
      !RegExp(r'^#([a-fA-F0-9]{6}|[a-fA-F0-9]{8})$').hasMatch(value)) {
    throw const FormatException('颜色应为 #RRGGBB 或 #AARRGGBB');
  }
  return Color(
    int.parse(value.substring(1), radix: 16) |
        (value.length == 7 ? 0xff000000 : 0),
  );
}

Map<String, T> _layer<T>(
  Object? input,
  String variant,
  T Function(String, Object?) parse,
) {
  if (input == null) return {};
  if (input is! Map<String, dynamic>) throw const FormatException('需要主题配置对象');
  final overrides = input[variant] ?? const <String, dynamic>{};
  if (overrides is! Map<String, dynamic>) {
    throw const FormatException('明暗配置应为对象');
  }
  return Map.unmodifiable({
    for (final e in input.entries)
      if (e.key != 'light' && e.key != 'dark') e.key: parse(e.key, e.value),
    for (final e in overrides.entries) e.key: parse(e.key, e.value),
  });
}

/// File-level permission: shared, preview and unreferenced images stay static.
Set<String> themeAnimationOnlyPaths(Map<String, dynamic> json) {
  final loading = <String>{}, other = <String>{};
  final assets = json['assets'] as Map<String, dynamic>? ?? {};
  for (final layer in [assets, assets['light'] ?? {}, assets['dark'] ?? {}]) {
    for (final e in (layer as Map).entries) {
      if (e.key == 'light' || e.key == 'dark') continue;
      final path = e.value as String;
      final target = e.key == ThemeAssetSlot.playerLoading ? loading : other;
      target.add(path);
      if (identical(layer, assets)) {
        final slash = path.lastIndexOf('/');
        for (final mode in ['light', 'dark']) {
          target.add(
            '${path.substring(0, slash + 1)}$mode/${path.substring(slash + 1)}',
          );
          target.add('$mode/$path');
        }
      }
    }
  }
  if (json['preview'] case final String preview) other.add(preview);
  return Set.unmodifiable(loading.difference(other));
}

class ThemePackManifest {
  ThemePackManifest.fromJson(Map<String, dynamic> json)
    : id = themePackId(json['id']),
      name = themePackText(json, 'name'),
      author = themePackText(json, 'author'),
      version = themePackText(json, 'version'),
      description = json['description'] as String? ?? '',
      mode = ThemePackMode.parse(json['mode']),
      preview = json['preview'] == null
          ? null
          : checkThemePath(json['preview']) {
    if (json['schemaVersion'] != 1 || json['schemaVersion'] is! int) {
      throw const FormatException('不支持的主题版本');
    }
    for (final b in Brightness.values) {
      _variants[b] = ThemePackData(
        mode: mode,
        colors: _layer(json['colors'], b.name, (k, v) {
          if (!_colorNames.contains(k)) throw FormatException('未知颜色 $k');
          return _color(v);
        }),
        surfaces: _layer(json['surfaces'], b.name, (k, v) {
          if (_surfaceColors.contains(k)) return _color(v);
          if (k == 'homeBgFit' || k == 'otherBgFit') {
            return ThemePackFit.values.firstWhere(
              (f) => f.name == v,
              orElse: () => throw const FormatException('无效背景适配方式'),
            );
          }
          final range = _ranges[k];
          if (range == null || v is! num || !v.isFinite) {
            throw FormatException('无效表面参数 $k');
          }
          return v.toDouble().clamp(range.$1, range.$2);
        }),
      );
      _paths[b] = _layer(json['assets'], b.name, (k, v) {
        if (!themePackSlots.contains(k)) throw FormatException('未知图片槽位 $k');
        final path = checkThemePath(
          v,
          allowAnimated: k == ThemeAssetSlot.playerLoading,
        );
        if (_homeTileIcons.contains(k) &&
            !RegExp(
              r'[.](png|webp|svg)$',
              caseSensitive: false,
            ).hasMatch(path)) {
          throw FormatException('首页卡片图标仅支持 PNG、WebP 或 SVG $k');
        }
        return path;
      });
    }
    animationOnlyPaths = themeAnimationOnlyPaths(json);
    final assets = json['assets'] as Map<String, dynamic>?;
    if (assets != null) {
      for (final slot in themePackSlots) {
        if (assets.containsKey(slot)) _common[slot] = assets[slot] as String;
      }
    }
  }
  late final Set<String> animationOnlyPaths;
  final String id, name, author, version, description;
  final String? preview;
  final ThemePackMode mode;
  final _variants = <Brightness, ThemePackData>{};
  final _paths = <Brightness, Map<String, String>>{};
  final _common = <String, String>{};
  ThemeMode? get themeModeOverride => mode.themeMode;
  ThemePackData dataFor(Brightness brightness) => _variants[brightness]!;

  /// [files] is the validated inventory. Resolution never touches disk in build().
  ResolvedThemePack resolve(
    Brightness brightness, {
    Map<String, File> files = const {},
  }) {
    final result = <String, File>{};
    for (final e in _paths[brightness]!.entries) {
      final path = _common[e.key];
      final slash = path?.lastIndexOf('/') ?? -1;
      final candidates = [
        if (e.value != path) e.value,
        if (path != null) ...[
          '${path.substring(0, slash + 1)}${brightness.name}/${path.substring(slash + 1)}',
          '${brightness.name}/$path',
          path,
        ],
      ];
      for (final candidate in candidates) {
        final f = files[candidate];
        if (f != null) {
          result[e.key] = f;
          break;
        }
      }
    }
    final other = result[ThemeAssetSlot.otherBg];
    if (other != null) {
      for (final key in _otherPages) {
        result[key] ??= other;
      }
    }
    return ResolvedThemePack(
      manifest: this,
      data: dataFor(brightness),
      assets: Map.unmodifiable(result),
    );
  }
}

class ResolvedThemePack {
  const ResolvedThemePack({
    this.manifest,
    this.data = const ThemePackData(),
    this.assets = const {},
  });
  final ThemePackManifest? manifest;
  final ThemePackData data;
  final Map<String, File> assets;
  File? asset(String slot) =>
      assets[slot] ??
      (_homeTileBackgrounds.contains(slot)
          ? assets[ThemeAssetSlot.homeTileBg]
          : null);
  Map<String, Color> get colors => data.colors;
  Map<String, Object> get surfaces => data.surfaces;
  ThemeMode? get themeModeOverride => data.themeModeOverride;
  double get cardOpacity => data.cardOpacity;
  double get cardRadius => data.cardRadius;
  double get navBgOpacity => data.navBgOpacity;
  double get scrimOpacity => data.scrimOpacity;
  ThemeData applyToThemeData(ThemeData base) => data.applyToThemeData(base);
}

class ThemePackData {
  const ThemePackData({
    this.mode = ThemePackMode.adaptive,
    this.colors = const {},
    this.surfaces = const {},
  });
  final ThemePackMode mode;
  final Map<String, Color> colors;
  final Map<String, Object> surfaces;
  ThemeMode? get themeModeOverride => mode.themeMode;
  double get cardOpacity => surfaces['cardOpacity'] as double? ?? 1;
  double get cardRadius => surfaces['cardRadius'] as double? ?? 16;
  double get scrimOpacity => surfaces['scrimOpacity'] as double? ?? .32;
  double get navBgOpacity => surfaces['navBgOpacity'] as double? ?? 1;
  ThemePackFit fitFor(String slot) =>
      surfaces[slot.startsWith('home_') ? 'homeBgFit' : 'otherBgFit']
          as ThemePackFit? ??
      ThemePackFit.cover;

  ThemeData applyToThemeData(ThemeData base) {
    if (colors.isEmpty && surfaces.isEmpty) return base;
    final seed = colors['seed'];
    final scheme =
        (seed == null
                ? base.colorScheme
                : ColorScheme.fromSeed(
                    seedColor: seed,
                    brightness: base.brightness,
                  ))
            .copyWith(
              primary: colors['primary'],
              secondary: colors['secondary'],
              surface: colors['surface'],
              onSurface: colors['onSurface'],
              onSurfaceVariant: colors['onSurfaceMuted'],
              outlineVariant: colors['divider'],
            );
    final card = colors['card'] ?? base.cardTheme.color ?? base.cardColor;
    final tint = cardFill(card);
    final nav = base.navigationBarTheme;
    final label = nav.labelTextStyle;
    final sheet = colors['sheetBg'];
    return base.copyWith(
      colorScheme: scheme,
      primaryColor: colors['primary'] ?? (seed != null ? scheme.primary : null),
      scaffoldBackgroundColor: colors['surface'],
      dividerColor: colors['divider'],
      cardColor:
          colors.containsKey('card') || surfaces.containsKey('cardOpacity')
          ? tint
          : null,
      cardTheme: base.cardTheme.copyWith(
        color: colors.containsKey('card') || surfaces.containsKey('cardOpacity')
            ? tint
            : null,
        shape:
            surfaces.containsKey('cardRadius') ||
                surfaces.containsKey('cardBorderColor')
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(cardRadius),
                side: cardBorder ?? BorderSide.none,
              )
            : null,
      ),
      navigationBarTheme: nav.copyWith(
        indicatorColor: colors['navIndicator'],
        backgroundColor: surfaces.containsKey('navBgOpacity')
            ? (nav.backgroundColor ?? scheme.surfaceContainer).withValues(
                alpha: navBgOpacity,
              )
            : null,
        labelTextStyle:
            colors.containsKey('navTextActive') ||
                colors.containsKey('navTextInactive')
            ? WidgetStateProperty.resolveWith((states) {
                final old =
                    label?.resolve(states) ?? base.textTheme.labelMedium;
                return old?.copyWith(
                  color:
                      colors[states.contains(WidgetState.selected)
                          ? 'navTextActive'
                          : 'navTextInactive'],
                );
              })
            : null,
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: colors['chipBg'],
        labelStyle: colors['chipText'] == null
            ? null
            : (base.chipTheme.labelStyle ?? base.textTheme.labelLarge)
                  ?.copyWith(color: colors['chipText']),
      ),
      searchBarTheme: base.searchBarTheme.copyWith(
        backgroundColor: colors['searchBg'] == null
            ? null
            : WidgetStatePropertyAll(colors['searchBg']!),
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(
        backgroundColor: sheet,
        modalBackgroundColor: sheet,
      ),
    );
  }

  Color cardFill(Color fallback) {
    final color = colors['card'] ?? fallback;
    return cardOpacity == 1
        ? color
        : color.withValues(alpha: color.a * cardOpacity);
  }

  BorderRadius radiusForCard(double fallback) =>
      BorderRadius.circular(surfaces['cardRadius'] as double? ?? fallback);

  BorderSide cardSide(BorderSide fallback) {
    if (surfaces['cardBorderWidth'] == 0) return BorderSide.none;
    return cardBorder ??
        fallback.copyWith(width: surfaces['cardBorderWidth'] as double?);
  }

  BorderSide? get cardBorder {
    final color = surfaces['cardBorderColor'] as Color?;
    final width = surfaces['cardBorderWidth'] as double? ?? 1;
    return color == null || width == 0
        ? null
        : BorderSide(color: color, width: width);
  }
}
