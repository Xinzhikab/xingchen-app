import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' show Brightness, Color;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Alignment, LinearGradient;

/// 默认七日签到奖励（星尘），第 8 天回到第 1 档。
const kDefaultCheckInRewards = <int>[10, 15, 20, 25, 30, 40, 60];

/// 装扮分类，JSON key 与枚举名一致。
enum DecorationCategory {
  avatarFrame('头像框', 'frame'),
  profileCard('个人卡面', 'card'),
  chatBubble('聊天气泡', 'bubble');

  const DecorationCategory(this.label, this.idPrefix);
  final String label;

  /// 装扮 ID 的类别前缀，例如 `frame:sakura_petal`。
  final String idPrefix;
  String get key => name;

  static DecorationCategory? tryParse(Object? value) {
    for (final c in values) {
      if (c.name == value) return c;
    }
    return null;
  }

  static DecorationCategory parse(Object? value) =>
      tryParse(value) ?? (throw const FormatException('无效的装扮分类'));
}

enum DecorationRarity {
  classic('经典'),
  featured('精选'),
  limited('限定');

  const DecorationRarity(this.label);
  final String label;

  static DecorationRarity parse(Object? value) => values.firstWhere(
    (r) => r.name == value,
    orElse: () => throw const FormatException('无效的稀有度'),
  );
}

final _colorPattern = RegExp(r'^#([0-9a-fA-F]{6}|[0-9a-fA-F]{8})$');

/// 解析 `#RRGGBB` 或 `#AARRGGBB`（前两位为透明度）。
Color parseDecorationColor(Object? value) {
  if (value is! String || !_colorPattern.hasMatch(value)) {
    throw const FormatException('颜色应为 #RRGGBB 或 #AARRGGBB');
  }
  final hex = value.substring(1);
  return Color(int.parse(hex, radix: 16) | (hex.length == 6 ? 0xFF000000 : 0));
}

String decorationColorToHex(Color color) {
  final argb = color.toARGB32();
  final hex = argb.toRadixString(16).padLeft(8, '0').toUpperCase();
  return hex.startsWith('FF') ? '#${hex.substring(2)}' : '#$hex';
}

double? _optionalNumber(
  Map<String, dynamic> json,
  String key,
  double min,
  double max,
) {
  final value = json[key];
  if (value == null) return null;
  if (value is! num || !value.isFinite) throw FormatException('$key 应为数字');
  return value.toDouble().clamp(min, max);
}

Color? _optionalColor(Map<String, dynamic> json, String key) =>
    json[key] == null ? null : parseDecorationColor(json[key]);

/// 结构化样式表：无图、断网或同房他人渲染时，仅靠它也能呈现完整装扮。
///
/// [dark] 仅写与浅色不同的字段，用 [resolve] 取得当前明暗下的合并结果。
/// 渐变角度以度为单位，自 +x 轴顺时针：0 自左向右，45 自左上向右下，90 自上向下。
@immutable
class DecorationStyle {
  const DecorationStyle({
    this.motif,
    this.gradient = const [],
    this.gradientAngle,
    this.borderColor,
    this.borderWidth,
    this.radius,
    this.glowColor,
    this.glowBlur,
    this.textColor,
    this.accentColor,
    this.dark,
  });

  factory DecorationStyle.fromJson(
    Map<String, dynamic> json, {
    bool allowDark = true,
  }) {
    final gradient = json['gradient'];
    if (gradient != null && (gradient is! List || gradient.length > 5)) {
      throw const FormatException('gradient 应为不超过 5 个颜色的列表');
    }
    final motif = json['motif'];
    if (motif != null &&
        (motif is! String || !RegExp(r'^[a-z]{2,24}$').hasMatch(motif))) {
      throw const FormatException('motif 无效');
    }
    final dark = json['dark'];
    if (dark != null && (!allowDark || dark is! Map<String, dynamic>)) {
      throw const FormatException('dark 配置无效');
    }
    return DecorationStyle(
      motif: motif as String?,
      gradient: List.unmodifiable([
        for (final c in (gradient as List? ?? const []))
          parseDecorationColor(c),
      ]),
      gradientAngle: _optionalNumber(json, 'gradientAngle', 0, 360),
      borderColor: _optionalColor(json, 'borderColor'),
      borderWidth: _optionalNumber(json, 'borderWidth', 0, 8),
      radius: _optionalNumber(json, 'radius', 0, 64),
      glowColor: _optionalColor(json, 'glowColor'),
      glowBlur: _optionalNumber(json, 'glowBlur', 0, 40),
      textColor: _optionalColor(json, 'textColor'),
      accentColor: _optionalColor(json, 'accentColor'),
      dark: dark == null
          ? null
          : DecorationStyle.fromJson(
              dark as Map<String, dynamic>,
              allowDark: false,
            ),
    );
  }

  /// 装饰图案：`stars`、`petals`、`prism`、`film`、`velvet`、`pearl`、
  /// `cinema`、`aurora`、`cloud`、`sakura`、`glass`、`ribbon` 等，未知值按无图案处理。
  final String? motif;

  /// 卡面/气泡的填充渐变；头像框用作环形扫描渐变。
  final List<Color> gradient;
  final double? gradientAngle, borderWidth, radius, glowBlur;
  final Color? borderColor, glowColor, textColor, accentColor;
  final DecorationStyle? dark;

  double get angle => gradientAngle ?? 45;
  double get borderThickness => borderWidth ?? 0;
  double get cornerRadius => radius ?? 18;
  double get glowRadius => glowBlur ?? 0;

  /// 合并当前明暗下的覆盖项，返回不再含 [dark] 的样式。
  DecorationStyle resolve(Brightness brightness) {
    final over = brightness == Brightness.dark ? dark : null;
    final base = over == null ? this : _overlay(over);
    return base.dark == null ? base : base._withoutDark();
  }

  DecorationStyle _withoutDark() => DecorationStyle(
    motif: motif,
    gradient: gradient,
    gradientAngle: gradientAngle,
    borderColor: borderColor,
    borderWidth: borderWidth,
    radius: radius,
    glowColor: glowColor,
    glowBlur: glowBlur,
    textColor: textColor,
    accentColor: accentColor,
  );

  DecorationStyle _overlay(DecorationStyle o) => DecorationStyle(
    motif: o.motif ?? motif,
    gradient: o.gradient.isEmpty ? gradient : o.gradient,
    gradientAngle: o.gradientAngle ?? gradientAngle,
    borderColor: o.borderColor ?? borderColor,
    borderWidth: o.borderWidth ?? borderWidth,
    radius: o.radius ?? radius,
    glowColor: o.glowColor ?? glowColor,
    glowBlur: o.glowBlur ?? glowBlur,
    textColor: o.textColor ?? textColor,
    accentColor: o.accentColor ?? accentColor,
  );

  /// 按 [brightness] 合并 dark 覆盖后的线性渐变；渐变为空返回 null。
  LinearGradient? linearGradient(Brightness brightness) {
    final s = resolve(brightness);
    if (s.gradient.isEmpty) return null;
    final colors = s.gradient.length == 1
        ? [s.gradient.first, s.gradient.first]
        : s.gradient;
    final rad = s.angle * math.pi / 180;
    final dx = math.cos(rad), dy = math.sin(rad);
    return LinearGradient(
      begin: Alignment(-dx, -dy),
      end: Alignment(dx, dy),
      colors: colors,
    );
  }

  Map<String, dynamic> toJson() => {
    'motif': ?motif,
    if (gradient.isNotEmpty)
      'gradient': gradient.map(decorationColorToHex).toList(),
    'gradientAngle': ?gradientAngle,
    if (borderColor != null) 'borderColor': decorationColorToHex(borderColor!),
    'borderWidth': ?borderWidth,
    'radius': ?radius,
    if (glowColor != null) 'glowColor': decorationColorToHex(glowColor!),
    'glowBlur': ?glowBlur,
    if (textColor != null) 'textColor': decorationColorToHex(textColor!),
    if (accentColor != null) 'accentColor': decorationColorToHex(accentColor!),
    if (dark != null) 'dark': dark!.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is DecorationStyle &&
      motif == other.motif &&
      listEquals(gradient, other.gradient) &&
      gradientAngle == other.gradientAngle &&
      borderColor == other.borderColor &&
      borderWidth == other.borderWidth &&
      radius == other.radius &&
      glowColor == other.glowColor &&
      glowBlur == other.glowBlur &&
      textColor == other.textColor &&
      accentColor == other.accentColor &&
      dark == other.dark;

  @override
  int get hashCode => Object.hash(
    motif,
    Object.hashAll(gradient),
    gradientAngle,
    borderColor,
    borderWidth,
    radius,
    glowColor,
    glowBlur,
    textColor,
    accentColor,
    dark,
  );
}

/// 装扮条目，既可来自远端清单，也可来自内置兜底 [kBuiltInStarterDecorations]。
@immutable
class DecorationItem {
  const DecorationItem({
    required this.id,
    required this.category,
    required this.name,
    this.author = '星辰官方',
    this.description = '',
    this.price = 0,
    this.rarity = DecorationRarity.classic,
    this.previewUrl,
    this.assetUrl,
    this.sha256,
    this.size,
    this.style = const DecorationStyle(),
  }) : assert(price >= 0);

  /// [resolveUrl] 把清单里的相对路径解析成可下载地址（或 `local:` 映射）。
  factory DecorationItem.fromJson(
    Map<String, dynamic> json, {
    String Function(String path)? resolveUrl,
  }) {
    final id = json['id'];
    final category = DecorationCategory.parse(json['category']);
    if (id is! String ||
        !RegExp(r'^[a-z]+:[a-z0-9_-]{2,48}$').hasMatch(id) ||
        !id.startsWith('${category.idPrefix}:')) {
      throw const FormatException('装扮 ID 无效或与分类不符');
    }
    String text(String key, {bool required = true}) {
      final value = json[key];
      if (value == null && !required) return '';
      if (value is! String || (required && value.trim().isEmpty)) {
        throw FormatException('缺少有效的 $key');
      }
      return value.trim();
    }

    final price = json['price'];
    if (price is! int || price < 0 || price > 100000) {
      throw const FormatException('价格应为不小于 0 的整数');
    }
    String? url(Object? value) {
      if (value == null) return null;
      if (value is! String || value.trim().isEmpty) {
        throw const FormatException('素材路径无效');
      }
      return resolveUrl == null ? value.trim() : resolveUrl(value.trim());
    }

    final sha = json['sha256'];
    if (sha != null &&
        (sha is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sha))) {
      throw const FormatException('sha256 无效');
    }
    final size = json['size'];
    if (size != null && (size is! int || size < 1)) {
      throw const FormatException('size 无效');
    }
    final style = json['style'];
    return DecorationItem(
      id: id,
      category: category,
      name: text('name'),
      author: text('author', required: false).isEmpty ? '星辰官方' : text('author'),
      description: text('description', required: false),
      price: price,
      rarity: json['rarity'] == null
          ? DecorationRarity.classic
          : DecorationRarity.parse(json['rarity']),
      previewUrl: url(json['preview'] ?? json['previewUrl']),
      assetUrl: url(json['asset'] ?? json['assetUrl']),
      sha256: (sha as String?)?.toLowerCase(),
      size: size as int?,
      style: style == null
          ? const DecorationStyle()
          : style is Map<String, dynamic>
          ? DecorationStyle.fromJson(style)
          : throw const FormatException('style 应为对象'),
    );
  }

  final String id, name, author, description;
  final DecorationCategory category;
  final int price;
  final DecorationRarity rarity;
  final String? previewUrl, assetUrl, sha256;
  final int? size;
  final DecorationStyle style;

  bool get isFree => price == 0;
  bool get hasAsset => assetUrl != null;
  bool get isLocal => assetUrl?.startsWith(kLocalDecorationScheme) ?? false;

  Map<String, dynamic> toJson() => {
    'id': id,
    'category': category.key,
    'name': name,
    'author': author,
    'description': description,
    'price': price,
    'rarity': rarity.name,
    'preview': ?previewUrl,
    'asset': ?assetUrl,
    'sha256': ?sha256,
    'size': ?size,
    'style': style.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is DecorationItem &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode => Object.hash(id, price, assetUrl, sha256);

  @override
  String toString() => 'DecorationItem($id)';
}

/// 本地自定义装扮素材的 URL 前缀，`local:<文件名>` 映射到缓存目录 `local/`。
const kLocalDecorationScheme = 'local:';

/// 当前佩戴的三类装扮 ID；null 表示未佩戴（使用默认/主题样式）。
@immutable
class EquippedDecorations {
  const EquippedDecorations({
    this.avatarFrame,
    this.profileCard,
    this.chatBubble,
  });

  factory EquippedDecorations.fromJson(Object? json) {
    if (json is! Map) return const EquippedDecorations();
    String? id(DecorationCategory c) {
      final value = json[c.key];
      return value is String && value.isNotEmpty ? value : null;
    }

    return EquippedDecorations(
      avatarFrame: id(DecorationCategory.avatarFrame),
      profileCard: id(DecorationCategory.profileCard),
      chatBubble: id(DecorationCategory.chatBubble),
    );
  }

  final String? avatarFrame, profileCard, chatBubble;

  String? operator [](DecorationCategory category) => switch (category) {
    DecorationCategory.avatarFrame => avatarFrame,
    DecorationCategory.profileCard => profileCard,
    DecorationCategory.chatBubble => chatBubble,
  };

  EquippedDecorations withItem(DecorationCategory category, String? itemId) =>
      EquippedDecorations(
        avatarFrame: category == DecorationCategory.avatarFrame
            ? itemId
            : avatarFrame,
        profileCard: category == DecorationCategory.profileCard
            ? itemId
            : profileCard,
        chatBubble: category == DecorationCategory.chatBubble
            ? itemId
            : chatBubble,
      );

  Map<String, dynamic> toJson() => {
    for (final c in DecorationCategory.values) c.key: this[c],
  };

  @override
  bool operator ==(Object other) =>
      other is EquippedDecorations &&
      avatarFrame == other.avatarFrame &&
      profileCard == other.profileCard &&
      chatBubble == other.chatBubble;

  @override
  int get hashCode => Object.hash(avatarFrame, profileCard, chatBubble);
}

/// NAS 钱包与装扮状态（星尘、签到、已拥有、已佩戴）。
@immutable
class WalletDecorationState {
  const WalletDecorationState({
    this.stardust = 0,
    this.today = '',
    this.checkedInToday = false,
    this.checkInStreak = 0,
    this.totalCheckIns = 0,
    this.nextReward = 10,
    this.rewards = kDefaultCheckInRewards,
    this.ownedItems = const {},
    this.equipped = const EquippedDecorations(),
  });

  /// 对缺失字段宽容：服务端未返回的字段使用默认值，避免旧版本接口导致崩溃。
  factory WalletDecorationState.fromJson(Map<String, dynamic> json) {
    int count(String key, [int fallback = 0]) {
      final value = json[key];
      return value is num && value.isFinite
          ? value.toInt().clamp(0, 1 << 31)
          : fallback;
    }

    final rawRewards = json['rewards'];
    final rewards = rawRewards is List
        ? [
            for (final r in rawRewards)
              if (r is num && r.isFinite && r >= 0) r.toInt(),
          ]
        : const <int>[];
    final effectiveRewards = rewards.isEmpty ? kDefaultCheckInRewards : rewards;
    final streak = count('checkInStreak');
    final owned = json['ownedItems'];
    return WalletDecorationState(
      stardust: count('stardust'),
      today: json['today'] is String ? json['today'] as String : '',
      checkedInToday: json['checkedInToday'] == true,
      checkInStreak: streak,
      totalCheckIns: count('totalCheckIns'),
      nextReward: count(
        'nextReward',
        effectiveRewards[streak % effectiveRewards.length],
      ),
      rewards: List.unmodifiable(effectiveRewards),
      ownedItems: Set.unmodifiable({
        if (owned is List)
          for (final id in owned)
            if (id is String && id.isNotEmpty) id,
      }),
      equipped: EquippedDecorations.fromJson(json['equipped']),
    );
  }

  final int stardust, checkInStreak, totalCheckIns, nextReward;
  final String today;
  final bool checkedInToday;
  final List<int> rewards;
  final Set<String> ownedItems;
  final EquippedDecorations equipped;

  bool owns(String itemId) => ownedItems.contains(itemId);

  WalletDecorationState copyWith({
    int? stardust,
    String? today,
    bool? checkedInToday,
    int? checkInStreak,
    int? totalCheckIns,
    int? nextReward,
    List<int>? rewards,
    Set<String>? ownedItems,
    EquippedDecorations? equipped,
  }) => WalletDecorationState(
    stardust: stardust ?? this.stardust,
    today: today ?? this.today,
    checkedInToday: checkedInToday ?? this.checkedInToday,
    checkInStreak: checkInStreak ?? this.checkInStreak,
    totalCheckIns: totalCheckIns ?? this.totalCheckIns,
    nextReward: nextReward ?? this.nextReward,
    rewards: rewards ?? this.rewards,
    ownedItems: ownedItems ?? this.ownedItems,
    equipped: equipped ?? this.equipped,
  );

  Map<String, dynamic> toJson() => {
    'stardust': stardust,
    'today': today,
    'checkedInToday': checkedInToday,
    'checkInStreak': checkInStreak,
    'totalCheckIns': totalCheckIns,
    'nextReward': nextReward,
    'rewards': rewards,
    'ownedItems': ownedItems.toList()..sort(),
    'equipped': equipped.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is WalletDecorationState &&
      jsonEncode(toJson()) == jsonEncode(other.toJson());

  @override
  int get hashCode =>
      Object.hash(stardust, today, checkInStreak, ownedItems.length);
}

/// 内置 12 套首发装扮的轻量元数据（无素材地址），用于断网兜底与快速查表。
/// 由 `decorations/tools/generate_starter.py --dart` 生成，单测对照 `decorations/index.json`。
const kBuiltInStarterDecorations = <DecorationItem>[
  DecorationItem(
    id: 'frame:starlight_ring',
    category: DecorationCategory.avatarFrame,
    name: '星辉微环',
    author: '星辰官方',
    description: '纤细珠光星环，点缀三颗细闪，日常通勤也不喧宾夺主。',
    price: 0,
    rarity: DecorationRarity.classic,
    style: DecorationStyle(
      motif: 'stars',
      gradient: [
        Color(0xFFF6C85F),
        Color(0xFFF29BC5),
        Color(0xFF8EC5FF),
        Color(0xFFF6C85F),
      ],
      glowBlur: 8.0,
      glowColor: Color(0x66F6C85F),
      accentColor: Color(0xFFFFFFFF),
      dark: DecorationStyle(
        gradient: [
          Color(0xFFFFEBA8),
          Color(0xFFFFC2E2),
          Color(0xFFB5D8FF),
          Color(0xFFFFEBA8),
        ],
        glowColor: Color(0x88FFE9A8),
      ),
    ),
  ),
  DecorationItem(
    id: 'frame:sakura_petal',
    category: DecorationCategory.avatarFrame,
    name: '樱风花环',
    author: '星辰官方',
    description: '微风卷起的樱花瓣沿头像半环飘落，柔粉渐变细环收边。',
    price: 30,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'petals',
      gradient: [
        Color(0xFFFFB7D1),
        Color(0xFFFF8FB8),
        Color(0xFFFFD0E1),
        Color(0xFFFFB7D1),
      ],
      glowBlur: 8.0,
      glowColor: Color(0x55FF8FB8),
      accentColor: Color(0xFFFFFFFF),
    ),
  ),
  DecorationItem(
    id: 'frame:aurora_prism',
    category: DecorationCategory.avatarFrame,
    name: '雾光棱镜',
    author: '星辰官方',
    description: '极光色环绕双层光圈，三枚棱镜光斑折射出薄雾流光。',
    price: 60,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'prism',
      gradient: [
        Color(0xFF7AE7C7),
        Color(0xFF8FB8FF),
        Color(0xFFC79BFF),
        Color(0xFFFFA8E0),
        Color(0xFF7AE7C7),
      ],
      glowBlur: 10.0,
      glowColor: Color(0x5598B8FF),
      accentColor: Color(0xFFFFFFFF),
    ),
  ),
  DecorationItem(
    id: 'frame:golden_film',
    category: DecorationCategory.avatarFrame,
    name: '鎏金胶片',
    author: '星辰官方',
    description: '金属质感的鎏金细环外缘缠绕胶片齿孔，像一帧被点亮的电影。',
    price: 120,
    rarity: DecorationRarity.limited,
    style: DecorationStyle(
      motif: 'film',
      gradient: [
        Color(0xFFFFE08A),
        Color(0xFFE7B04A),
        Color(0xFFFFF3C4),
        Color(0xFFC98F2E),
        Color(0xFFFFE08A),
      ],
      glowBlur: 8.0,
      glowColor: Color(0x55E7B04A),
      accentColor: Color(0xFFFFF3C4),
    ),
  ),
  DecorationItem(
    id: 'card:mist_velvet',
    category: DecorationCategory.profileCard,
    name: '轻雾丝绒',
    author: '星辰官方',
    description: '薄雾般的丝绒底色，随浅深色自动切换，安静耐看。',
    price: 0,
    rarity: DecorationRarity.classic,
    style: DecorationStyle(
      motif: 'velvet',
      gradient: [Color(0xFFEEF0F8), Color(0xFFDDE2F2), Color(0xFFE9DFF0)],
      gradientAngle: 30.0,
      borderWidth: 1.0,
      radius: 24.0,
      borderColor: Color(0x33FFFFFF),
      textColor: Color(0xFF2A2F45),
      accentColor: Color(0xFFFFFFFF),
      dark: DecorationStyle(
        gradient: [Color(0xFF2B2F44), Color(0xFF262A3C), Color(0xFF33304A)],
        borderColor: Color(0x26FFFFFF),
        textColor: Color(0xFFF1F2FA),
      ),
    ),
  ),
  DecorationItem(
    id: 'card:sakura_pearl',
    category: DecorationCategory.profileCard,
    name: '樱雾珠光',
    author: '星辰官方',
    description: '樱粉雾面叠加珠光流彩，左侧留白让昵称清晰可读。',
    price: 40,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'pearl',
      gradient: [Color(0xFFFFE3EE), Color(0xFFFFD0E2), Color(0xFFF4DDF6)],
      gradientAngle: 20.0,
      borderWidth: 1.0,
      radius: 24.0,
      borderColor: Color(0x55FFFFFF),
      textColor: Color(0xFF5A2340),
      accentColor: Color(0xFFFFFFFF),
    ),
  ),
  DecorationItem(
    id: 'card:midnight_cinema',
    category: DecorationCategory.profileCard,
    name: '星幕夜场',
    author: '星辰官方',
    description: '深蓝影院夜幕缀满星轨与金色微光，像坐在首映夜的第一排。',
    price: 80,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'cinema',
      gradient: [Color(0xFF0E1330), Color(0xFF1C1F4A), Color(0xFF2B2760)],
      gradientAngle: 20.0,
      borderWidth: 1.0,
      radius: 24.0,
      borderColor: Color(0x33FFE9A8),
      textColor: Color(0xFFF3F1FF),
      accentColor: Color(0xFFFFE9A8),
    ),
  ),
  DecorationItem(
    id: 'card:aurora_sky',
    category: DecorationCategory.profileCard,
    name: '极光漫游',
    author: '星辰官方',
    description: '薄雾极光在夜空缓缓漫游，青绿与洋红交织的柔和光幕。',
    price: 120,
    rarity: DecorationRarity.limited,
    style: DecorationStyle(
      motif: 'aurora',
      gradient: [Color(0xFF12324A), Color(0xFF1B5E6B), Color(0xFF3B3F8F)],
      gradientAngle: 20.0,
      borderWidth: 1.0,
      radius: 24.0,
      borderColor: Color(0x338FFFD9),
      textColor: Color(0xFFF0FBFF),
      accentColor: Color(0xFF8FFFD9),
    ),
  ),
  DecorationItem(
    id: 'bubble:cloud_soft',
    category: DecorationCategory.chatBubble,
    name: '云朵轻语',
    author: '星辰官方',
    description: '像云一样柔软的浅色气泡，深色模式自动转为雾蓝。',
    price: 0,
    rarity: DecorationRarity.classic,
    style: DecorationStyle(
      motif: 'cloud',
      gradient: [Color(0xFFFFFFFF), Color(0xFFEEF3FB)],
      gradientAngle: 60.0,
      borderWidth: 1.0,
      radius: 18.0,
      glowBlur: 10.0,
      borderColor: Color(0x335A7FBF),
      glowColor: Color(0x22A8C4F0),
      textColor: Color(0xFF243047),
      accentColor: Color(0xFFA8C4F0),
      dark: DecorationStyle(
        gradient: [Color(0xFF3A4256), Color(0xFF323A4D)],
        borderColor: Color(0x26FFFFFF),
        glowColor: Color(0x00000000),
        textColor: Color(0xFFEEF2FA),
      ),
    ),
  ),
  DecorationItem(
    id: 'bubble:sakura_whisper',
    category: DecorationCategory.chatBubble,
    name: '樱粉蜜语',
    author: '星辰官方',
    description: '蜜桃樱粉渐变，细描边微微发光，适合说悄悄话。',
    price: 30,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'sakura',
      gradient: [Color(0xFFFFD9E8), Color(0xFFFFC6DD)],
      gradientAngle: 60.0,
      borderWidth: 1.0,
      radius: 18.0,
      glowBlur: 10.0,
      borderColor: Color(0x66FF8FBF),
      glowColor: Color(0x44FF9CC2),
      textColor: Color(0xFF5B1F3E),
      accentColor: Color(0xFFFF9CC2),
      dark: DecorationStyle(
        gradient: [Color(0xFF5A2A44), Color(0xFF4B2840)],
        borderColor: Color(0x55FF9CC2),
        textColor: Color(0xFFFFE6F1),
      ),
    ),
  ),
  DecorationItem(
    id: 'bubble:starlight_glass',
    category: DecorationCategory.chatBubble,
    name: '星辉晶幕',
    author: '星辰官方',
    description: '半透明星幕晶面，细白描边折射微光。',
    price: 60,
    rarity: DecorationRarity.featured,
    style: DecorationStyle(
      motif: 'glass',
      gradient: [Color(0xFFDCE6FF), Color(0xFFEEE6FF)],
      gradientAngle: 60.0,
      borderWidth: 1.0,
      radius: 18.0,
      glowBlur: 12.0,
      borderColor: Color(0x55789AE6),
      glowColor: Color(0x443E5BFF),
      textColor: Color(0xFF1E2A55),
      accentColor: Color(0xFFFFFFFF),
      dark: DecorationStyle(
        gradient: [Color(0xCC2A3566), Color(0xCC3B2F73)],
        borderColor: Color(0x66BFD0FF),
        glowColor: Color(0x553E5BFF),
        textColor: Color(0xFFF2F4FF),
      ),
    ),
  ),
  DecorationItem(
    id: 'bubble:aurora_ribbon',
    category: DecorationCategory.chatBubble,
    name: '极光彩带',
    author: '星辰官方',
    description: '青绿、天蓝、藕紫三色极光彩带，深色模式更加通透。',
    price: 100,
    rarity: DecorationRarity.limited,
    style: DecorationStyle(
      motif: 'ribbon',
      gradient: [Color(0xFFC8F5E8), Color(0xFFC9DCFF), Color(0xFFE6D2FF)],
      gradientAngle: 30.0,
      borderWidth: 1.0,
      radius: 18.0,
      glowBlur: 12.0,
      borderColor: Color(0x66FFFFFF),
      glowColor: Color(0x5578E0C8),
      textColor: Color(0xFF1B3350),
      accentColor: Color(0xFF78E0C8),
      dark: DecorationStyle(
        gradient: [Color(0xFF1E5A57), Color(0xFF2B4C8F), Color(0xFF5A3A8F)],
        textColor: Color(0xFFF0FBFF),
      ),
    ),
  ),
];
