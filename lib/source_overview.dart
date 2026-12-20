import 'source_v2.dart';

const sourceKinds = <String, Set<String>>{
  'drive': {'openlist'},
  'rules': {'kazumi', 'tvbox'},
  'live': {'iptv', 'bilibili-live', 'douyin-live'},
  'apps': {'bilibili-app'},
};

enum SourceOverviewKind {
  unknown,
  loading,
  denied,
  failed,
  expired,
  unconfigured,
  configured,
  unavailable,
}

enum SourceProbeState { ready, unknown, denied, expired, unsupported }

class SourceOverview {
  const SourceOverview(this.kind, this.title, this.detail);
  final SourceOverviewKind kind;
  final String title;
  final String detail;
}

bool sourceProvidersFresh(SourceV2Controller model) =>
    model.providersLoaded &&
    model.providersUpdatedAt != null &&
    model.now().difference(model.providersUpdatedAt!) <
        const Duration(minutes: 5);
SourceProbeState sourceProbeState(SourceV2Controller model, String category) {
  if (!model.enabled) return SourceProbeState.unknown;
  if (!model.owner || model.code == 'FORBIDDEN') return SourceProbeState.denied;
  if (!model.providersLoaded) return SourceProbeState.unknown;
  if (!sourceProvidersFresh(model)) return SourceProbeState.expired;
  return category == 'drive' && model.allowsProviderAction('openlist', 'probe')
      ? SourceProbeState.ready
      : SourceProbeState.unsupported;
}

String sourceProbeMessage(SourceProbeState state) => switch (state) {
  SourceProbeState.ready => '仅测元数据响应',
  SourceProbeState.denied => '当前无测速权限',
  SourceProbeState.expired => '状态已过期，请刷新后测速',
  SourceProbeState.unknown => '状态待确认，请刷新',
  SourceProbeState.unsupported => '暂不支持测速',
};
SourceOverview sourceOverview(SourceV2Controller model, String category) {
  if (!model.enabled) {
    return const SourceOverview(
      SourceOverviewKind.unknown,
      '状态未知',
      '连接当前房间后确认来源与权限',
    );
  }
  if (model.code == 'FORBIDDEN') {
    return const SourceOverview(SourceOverviewKind.denied, '无权限', '当前无权读取来源状态');
  }
  if (!model.providersLoaded) {
    if (model.busy) {
      return const SourceOverview(
        SourceOverviewKind.loading,
        '正在确认',
        '正在读取本房来源状态',
      );
    }
    if (model.code.isNotEmpty) {
      return const SourceOverview(
        SourceOverviewKind.failed,
        '读取失败',
        '读取来源失败，请刷新重试',
      );
    }
    return const SourceOverview(
      SourceOverviewKind.unknown,
      '状态未知',
      '尚未读取来源状态，请刷新',
    );
  }
  if (!sourceProvidersFresh(model)) {
    return const SourceOverview(
      SourceOverviewKind.expired,
      '状态已过期',
      '请刷新确认当前授权',
    );
  }
  final providers = model.providers
      .where((p) => sourceKinds[category]!.contains(p.kind))
      .toList();
  if (providers.isEmpty) {
    return const SourceOverview(
      SourceOverviewKind.unconfigured,
      '未配置',
      '本房未登记此类来源，请联系管理员开通',
    );
  }
  final unavailable = providers.where((p) => p.status == 'unavailable').length;
  final configured = providers
      .where((p) => p.configured && p.status == 'available')
      .length;
  final pending = providers
      .where(
        (p) =>
            p.status == 'authorization-required' ||
            p.status == 'not-configured',
      )
      .length;
  return SourceOverview(
    unavailable > 0
        ? SourceOverviewKind.unavailable
        : configured > 0
        ? SourceOverviewKind.configured
        : SourceOverviewKind.unconfigured,
    unavailable > 0
        ? '存在失效来源'
        : configured > 0
        ? '已配置'
        : '未配置',
    '$configured 项已配置 · $pending 项待授权${unavailable > 0 ? ' · $unavailable 项不可用' : ''}',
  );
}
