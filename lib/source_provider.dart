/// 服务端受信注册项的公开投影，不保存地址、规则代码或凭据值。
class SourceProvider {
  factory SourceProvider.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final kind = json['kind'];
    final status = json['status'];
    final fields = json['credentialFields'];
    final actions = json['ownerActions'];
    final features = json['features'];
    if (id is! String ||
        !RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id) ||
        kind is! String ||
        status is! String ||
        !const [
          'available',
          'authorization-required',
          'not-configured',
          'unavailable',
        ].contains(status) ||
        json['configured'] is! bool ||
        fields is! List ||
        actions is! List ||
        !fields.every(
          (field) => const [
            'token',
            'cookie',
            'grant',
            'directoryPassword',
          ].contains(field),
        ) ||
        !actions.every((action) => action is String) ||
        features is! Map ||
        !const [
          'browse',
          'import',
          'search',
          'contentSync',
          'live',
        ].every((key) => features[key] is bool) ||
        features['playbackMode'] is! String) {
      throw const FormatException('Invalid provider');
    }
    return SourceProvider(
      id: id,
      kind: kind,
      status: status,
      configured: json['configured'],
      credentialFields: List<String>.unmodifiable(fields),
      ownerActions: List<String>.unmodifiable(actions),
      features: Map<String, dynamic>.unmodifiable({
        for (final key in [
          'browse',
          'import',
          'search',
          'contentSync',
          'live',
          'playbackMode',
        ])
          key: features[key],
      }),
    );
  }
  const SourceProvider({
    required this.id,
    required this.kind,
    required this.status,
    required this.configured,
    required this.credentialFields,
    required this.ownerActions,
    required this.features,
  });
  final String id;
  final String kind;
  final String status;
  final bool configured;
  final List<String> credentialFields;
  final List<String> ownerActions;
  final Map<String, dynamic> features;
  bool get usesProviderDirect => features['playbackMode'] == 'provider-direct';

  static const providerDirectGuidance =
      '设备直连网盘，NAS 不转发视频；重取时间不代表链接到期，已签发链接无法主动撤回';
  bool permits(String action) =>
      ownerActions.contains(action) &&
      (switch (action) {
        'browse' => features['browse'] == true,
        'import' => features['import'] == true,
        'content' => features['contentSync'] == true,
        _ => true,
      }) &&
      (status == 'available' ||
          action == 'configure' && status == 'authorization-required');
  String get label => switch (kind) {
    'openlist' => '房间网盘',
    'kazumi' => 'Kazumi 规则',
    'tvbox' => 'TVBox 规则',
    'iptv' => '授权直播',
    'hongguo-app' => '红果同步',
    'bilibili-app' => 'B站同步',
    'douyin-feed' => '抖音一起刷',
    'bilibili-live' => 'B站直播',
    'douyin-live' => '抖音直播',
    _ => '授权来源',
  };
  String get guidance => switch (status) {
    'available' when usesProviderDirect => providerDirectGuidance,
    'available' => '来源已登记；播放仍需独立授权',
    'authorization-required' => '请房主选择此来源，填写本房授权后提交',
    'not-configured' => '请联系管理员登记受信来源并分配到本房间',
    _ => '来源暂不可用，请联系管理员检查授权服务',
  };
}

/// Only translate known public codes. Never display a raw upstream message or URL.
String? sourceProviderDirectFailure(Object? code) => switch (code) {
  'OPENLIST_DIRECT_UNAVAILABLE' => '网盘未提供可用的原始直链，请稍后重试或联系房主',
  'OPENLIST_DIRECT_UNVERIFIED' => '网盘原始直链未通过验证，请联系房主检查网盘配置',
  _ => null,
};
