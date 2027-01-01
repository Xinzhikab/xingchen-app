import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/plugins/api_rule_config.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';

class NetworkSourceRule {
  NetworkSourceRule({
    required this.id,
    required this.plugin,
    this.enabled = true,
    DateTime? importedAt,
    this.origin,
  }) : importedAt = importedAt ?? DateTime.now();

  final String id;
  final Plugin plugin;
  bool enabled;
  DateTime importedAt;
  String? origin;

  String get name => plugin.name;

  Map<String, dynamic> toJson() => {
    'id': id,
    'plugin': pluginJson(plugin),
    'enabled': enabled,
    'importedAt': importedAt.toUtc().toIso8601String(),
    if (origin != null) 'origin': origin,
  };

  /// Kazumi omits inactive API settings; retain them in local storage/export.
  static Map<String, dynamic> pluginJson(Plugin plugin) {
    Map<String, dynamic> requestJson(ApiRequestConfig request) => {
      ...request.toJson(),
      'headers': request.headers,
      'query': request.query,
      'bodyType': request.bodyType,
      'body': request.body,
    };
    return {
      ...plugin.toJson(),
      'searchApiConfig': {
        ...plugin.searchApiConfig.toJson(),
        'request': requestJson(plugin.searchApiConfig.request),
      },
      'chapterApiConfig': {
        ...plugin.chapterApiConfig.toJson(),
        'request': requestJson(plugin.chapterApiConfig.request),
        'roadSeparator': plugin.chapterApiConfig.roadSeparator,
        'episodeSeparator': plugin.chapterApiConfig.episodeSeparator,
        'fieldSeparator': plugin.chapterApiConfig.fieldSeparator,
      },
    };
  }

  factory NetworkSourceRule.fromJson(Map<String, dynamic> json) {
    final rawPlugin = json['plugin'];
    if (rawPlugin is! Map) {
      throw const FormatException('网络片源规则缺少 plugin 对象');
    }
    return NetworkSourceRule(
      id: json['id']?.toString() ?? '',
      plugin: Plugin.fromJson(Map<String, dynamic>.from(rawPlugin)),
      enabled: json['enabled'] as bool? ?? true,
      importedAt:
          DateTime.tryParse(json['importedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      origin: json['origin']?.toString(),
    );
  }
}

class NetworkSourceGroup {
  NetworkSourceGroup({
    required this.id,
    required this.name,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<NetworkSourceRule>? rules,
  }) : createdAt = createdAt ?? DateTime.now(),
       updatedAt = updatedAt ?? createdAt ?? DateTime.now(),
       rules = rules ?? <NetworkSourceRule>[];

  final String id;
  String name;
  DateTime createdAt;
  DateTime updatedAt;
  List<NetworkSourceRule> rules;

  List<NetworkSourceRule> get enabledRules =>
      List.unmodifiable(rules.where((rule) => rule.enabled));
  int get enabledCount => rules.where((rule) => rule.enabled).length;
  int get ruleCount => rules.length;

  NetworkSourceGroup copyWith({
    String? id,
    String? name,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<NetworkSourceRule>? rules,
  }) => NetworkSourceGroup(
    id: id ?? this.id,
    name: name ?? this.name,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    rules: rules ?? List<NetworkSourceRule>.from(this.rules),
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    'rules': rules.map((rule) => rule.toJson()).toList(),
  };

  factory NetworkSourceGroup.fromJson(Map<String, dynamic> json) {
    final rawRules = json['rules'];
    return NetworkSourceGroup(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? ''),
      rules: rawRules is List
          ? rawRules
                .whereType<Map>()
                .map(
                  (item) => NetworkSourceRule.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                )
                .toList()
          : <NetworkSourceRule>[],
    );
  }
}

class NetworkSearchHit {
  const NetworkSearchHit({
    required this.groupId,
    required this.ruleId,
    required this.ruleName,
    required this.title,
    required this.detailUrl,
    required this.plugin,
  });

  final String groupId;
  final String ruleId;
  final String ruleName;
  final String title;
  final String detailUrl;
  final Plugin plugin;

  factory NetworkSearchHit.fromSearchItem({
    required String groupId,
    required NetworkSourceRule rule,
    required SearchItem item,
  }) => NetworkSearchHit(
    groupId: groupId,
    ruleId: rule.id,
    ruleName: rule.name,
    title: item.name,
    detailUrl: item.src,
    plugin: rule.plugin,
  );
}

class NetworkRuleSearchState {
  const NetworkRuleSearchState({
    required this.ruleId,
    required this.ruleName,
    this.hits = const <NetworkSearchHit>[],
    this.error,
    this.captchaRequired = false,
    this.elapsedMs = 0,
  });

  final String ruleId;
  final String ruleName;
  final List<NetworkSearchHit> hits;
  final Object? error;
  final bool captchaRequired;
  final int elapsedMs;
}

class NetworkResolvedStream {
  const NetworkResolvedStream({
    required this.url,
    this.headers = const <String, String>{},
    required this.title,
    required this.episodeName,
    required this.ruleName,
    required this.detailUrl,
    required this.roadIndex,
    required this.episodeIndex,
    required this.roadName,
  });

  final String url;
  final Map<String, String> headers;
  final String title;
  final String episodeName;
  final String ruleName;
  final String detailUrl;
  final int roadIndex;
  final int episodeIndex;
  final String roadName;
}
