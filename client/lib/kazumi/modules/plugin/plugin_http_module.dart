class PluginHTTPItem {
  String name;
  String version;
  bool useNativePlayer;
  String author;
  int lastUpdate;
  bool antiCrawlerEnabled;

  PluginHTTPItem({
    required this.name,
    required this.version,
    required this.useNativePlayer,
    required this.author,
    required this.lastUpdate,
    this.antiCrawlerEnabled = false,
  });

  factory PluginHTTPItem.fromJson(Map<String, dynamic> json) {
    final name = json['name'];
    if (name is! String || name.trim().isEmpty) {
      throw const FormatException('规则名称 name 不能为空');
    }
    final dynamic rawConfig = json['antiCrawlerConfig'];
    final bool antiCrawlerEnabled = rawConfig is Map<String, dynamic>
        ? (rawConfig['enabled'] as bool? ?? false)
        : (json['antiCrawlerEnabled'] as bool? ?? false);
    return PluginHTTPItem(
      name: name,
      version: json['version']?.toString() ?? '',
      useNativePlayer: json['useNativePlayer'] is bool
          ? json['useNativePlayer'] as bool
          : true,
      author: json['author']?.toString() ?? '',
      lastUpdate: json['lastUpdate'] is int
          ? json['lastUpdate'] as int
          : int.tryParse(json['lastUpdate']?.toString() ?? '') ?? 0,
      antiCrawlerEnabled: antiCrawlerEnabled,
    );
  }
}
