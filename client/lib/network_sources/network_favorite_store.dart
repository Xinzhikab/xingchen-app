import 'dart:convert';

import '../account_collection.dart';
import 'network_source_models.dart';
import 'network_source_url.dart';

final _controlCharacters = RegExp(r'[\x00-\x1f\x7f-\x9f]');

String _cleanLabel(String value, int maxLength) {
  final result = value.replaceAll(_controlCharacters, '').trim();
  if (result.isEmpty || result.length > maxLength) {
    throw const FormatException('收藏名称为空或超过长度上限');
  }
  return result;
}

String _cleanDetailUrl(String value) {
  final result = value.trim();
  if (_controlCharacters.hasMatch(value) ||
      result.isEmpty ||
      result.length > 16384) {
    throw const FormatException('收藏详情地址为空、含控制字符或超过长度上限');
  }
  return result;
}

String _cleanCover(String value) {
  try {
    return publicNetworkSourceUri(value).toString();
  } on FormatException {
    return '';
  }
}

class NetworkFavoriteEntry implements CollectionEntry {
  NetworkFavoriteEntry({
    required this.groupId,
    required String groupName,
    required this.ruleId,
    required String ruleName,
    required String title,
    required String detailUrl,
    required this.savedAtMs,
    String cover = '',
    this.ruleType = '',
  }) : groupName = _cleanLabel(groupName, 256),
       ruleName = _cleanLabel(ruleName, 256),
       title = _cleanLabel(title, 512),
       detailUrl = _cleanDetailUrl(detailUrl),
       cover = _cleanCover(cover);

  factory NetworkFavoriteEntry.fromJson(Map<String, dynamic> row) =>
      NetworkFavoriteEntry(
        groupId: row['groupId'] as String,
        groupName: row['groupName'] as String,
        ruleId: row['ruleId'] as String,
        ruleName: row['ruleName'] as String,
        title: row['title'] as String,
        detailUrl: row['detailUrl'] as String,
        savedAtMs: row['savedAtMs'] as int,
        cover: row['cover'] as String? ?? '',
        ruleType: row['ruleType'] as String? ?? '',
      );

  final String groupId, groupName, ruleId, ruleName, title, detailUrl, cover;
  final String ruleType;
  final int savedAtMs;

  /// The tuple encoding avoids delimiter collisions and survives rule imports.
  static String makeKey(String ruleName, String detailUrl) =>
      jsonEncode([ruleName.trim().toLowerCase(), detailUrl.trim()]);

  @override
  String get key => makeKey(ruleName, detailUrl);

  @override
  int get timestamp => savedAtMs;

  @override
  Map<String, Object> toJson() => {
    'groupId': groupId,
    'groupName': groupName,
    'ruleId': ruleId,
    'ruleName': ruleName,
    'title': title,
    'detailUrl': detailUrl,
    'savedAtMs': savedAtMs,
    'cover': cover,
    'ruleType': ruleType,
  };

  ({NetworkSourceGroup group, NetworkSourceRule rule})? resolveRule(
    List<NetworkSourceGroup> groups,
  ) {
    for (final group in groups) {
      if (group.id != groupId) continue;
      for (final rule in group.enabledRules) {
        if (rule.id == ruleId) return (group: group, rule: rule);
      }
    }
    for (final group in groups) {
      for (final rule in group.enabledRules) {
        if (rule.id == ruleId) return (group: group, rule: rule);
      }
    }
    final name = ruleName.trim().toLowerCase();
    for (final group in groups) {
      for (final rule in group.enabledRules) {
        if (rule.name.trim().toLowerCase() == name) {
          return (group: group, rule: rule);
        }
      }
    }
    return null;
  }

  /// True when a matching rule exists but none of the candidates is enabled.
  bool hasDisabledRule(List<NetworkSourceGroup> groups) =>
      resolveRule(groups) == null &&
      groups.any(
        (group) => group.rules.any(
          (rule) =>
              !rule.enabled &&
              (rule.id == ruleId ||
                  rule.name.trim().toLowerCase() ==
                      ruleName.trim().toLowerCase()),
        ),
      );

  NetworkSearchHit toSearchHit(
    NetworkSourceGroup group,
    NetworkSourceRule rule,
  ) => NetworkSearchHit(
    groupId: group.id,
    ruleId: rule.id,
    ruleName: rule.name,
    title: title,
    detailUrl: detailUrl,
    plugin: rule.plugin,
  );
}

class NetworkFavoriteStore extends AccountCollection<NetworkFavoriteEntry> {
  NetworkFavoriteStore()
    : super('network_favorites_v1', NetworkFavoriteEntry.fromJson);

  static final NetworkFavoriteStore instance = NetworkFavoriteStore();

  bool isFavorite(String ruleName, String detailUrl) =>
      contains(NetworkFavoriteEntry.makeKey(ruleName, detailUrl));

  Future<bool> removeByKey(String key) =>
      change((items) => items.remove(key) != null);

  Future<bool> removeEntry(String ruleName, String detailUrl) =>
      removeByKey(NetworkFavoriteEntry.makeKey(ruleName, detailUrl));

  List<NetworkFavoriteEntry> search(String query) {
    final keyword = query.trim().toLowerCase();
    return entries
        .where(
          (entry) =>
              entry.title.toLowerCase().contains(keyword) ||
              entry.ruleName.toLowerCase().contains(keyword) ||
              entry.groupName.toLowerCase().contains(keyword),
        )
        .toList();
  }
}
