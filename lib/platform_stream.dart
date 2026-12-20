import 'live_service.dart';
import 'source_v2.dart';

enum PlatformContentType { bilibiliVideo, bilibiliLive, douyinFeed, douyinLive }

enum PlatformStreamStatus { ready, denied, unsupported, cancelled, failed }

/// 可同步的内容标识。请求不携带账号凭据或个人播放地址。
class PlatformStreamRequest {
  const PlatformStreamRequest({
    required this.type,
    required this.contentId,
    required this.roomGeneration,
    this.qualityKey = '',
  });

  final PlatformContentType type;
  final String contentId;
  final int roomGeneration;
  final String qualityKey;
}

/// 仅供当前设备播放器消费，不可作为房间同步载荷。
class PlatformStreamResult {
  PlatformStreamResult(
    this.status, {
    List<LiveStreamCandidate> streams = const [],
    this.error = '',
    this.livePlay,
    this.expiresAt,
    this.authorization,
  }) : streams = List.unmodifiable(
         streams.map(
           (stream) => LiveStreamCandidate(
             url: stream.url,
             headers: Map.unmodifiable(stream.headers),
             format: stream.format,
             label: stream.label,
           ),
         ),
       );

  final PlatformStreamStatus status;
  final List<LiveStreamCandidate> streams;
  final String error;
  final LivePlayResult? livePlay;
  final DateTime? expiresAt;

  /// 保留公开许可直连与短期授权的差异。公开许可没有可撤回承诺。
  final SourcePlaybackAuthorization? authorization;
}

typedef PlatformStreamAuthorizer = Future<bool> Function(
  PlatformStreamRequest request,
);
typedef PlatformStreamAdapter = Future<PlatformStreamResult> Function(
  PlatformStreamRequest request,
);

/// 每个房间持有一个实例。离房、换账号或撤权时调用 invalidateRoom。
/// 代次失效会丢弃迟到结果，适配器内部的网络取消由具体实现负责。
class PlatformStreamResolver {
  PlatformStreamResolver({
    required this.authorize,
    required Map<PlatformContentType, PlatformStreamAdapter> adapters,
  }) : _adapters = Map.unmodifiable(adapters);

  final PlatformStreamAuthorizer authorize;
  final Map<PlatformContentType, PlatformStreamAdapter> _adapters;
  int _roomGeneration = 0;
  int get roomGeneration => _roomGeneration;

  void invalidateRoom() => _roomGeneration++;

  Future<PlatformStreamResult> resolve(PlatformStreamRequest request) async {
    bool stale() => request.roomGeneration != _roomGeneration;
    PlatformStreamResult cancelled() =>
        PlatformStreamResult(PlatformStreamStatus.cancelled);
    if (stale()) return cancelled();
    if (request.contentId.trim().isEmpty) {
      return PlatformStreamResult(
        PlatformStreamStatus.failed,
        error: '缺少内容 ID',
      );
    }
    final adapter = _adapters[request.type];
    if (adapter == null) {
      return PlatformStreamResult(
        PlatformStreamStatus.unsupported,
        error: '此内容类型尚未接入授权播放接口',
      );
    }
    try {
      final allowed = await authorize(request);
      if (stale()) return cancelled();
      if (!allowed) {
        return PlatformStreamResult(
          PlatformStreamStatus.denied,
          error: '请在当前设备完成平台授权',
        );
      }
      final result = await adapter(request);
      if (stale()) return cancelled();
      if (result.status == PlatformStreamStatus.ready &&
          result.streams.isEmpty) {
        return PlatformStreamResult(
          PlatformStreamStatus.failed,
          error: '未获取到可播放线路',
        );
      }
      return result;
    } catch (_) {
      if (stale()) return cancelled();
      // 平台异常可能含个人 URL 或请求头，边界仅返回固定错误。
      return PlatformStreamResult(
        PlatformStreamStatus.failed,
        error: '平台播放请求失败，请重试',
      );
    }
  }
}

/// 新服已批准的 Resource.id 私有取流。未注入授权 HTTP 时保持未支持。
/// 每台设备独立 resolve，禁止将返回 URL 或请求头传给房间同步。
PlatformStreamResolver createLivePlatformStreamResolver({
  required PlatformStreamAuthorizer authorize,
  SourceV2Post? post,
  DateTime Function()? now,
}) {
  Future<PlatformStreamResult> resolveLive(
    PlatformStreamRequest request,
  ) async {
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(request.contentId)) {
      return PlatformStreamResult(
        PlatformStreamStatus.failed,
        error: '请重新从房间授权直播中选择资源',
      );
    }
    // 现有 resolve 只接受资源 ID，不擅自附加画质或平台私有参数。
    final response = await post!('resolve', {'resourceId': request.contentId});
    if (response['success'] != true) {
      return PlatformStreamResult(
        PlatformStreamStatus.denied,
        error: '直播授权未能取得，请重新选择或检查房间片源配置',
      );
    }
    final authorization = SourcePlaybackAuthorization.fromJson(
      response,
      (now ?? DateTime.now)(),
    );
    final Uri url;
    final DateTime? expiry;
    switch (authorization) {
      case SourceDirectAuthorization():
        url = authorization.url;
        expiry = authorization.expiresAt;
      case SourcePublicAuthorization():
        url = authorization.url;
        expiry = null;
      default:
        return PlatformStreamResult(
          PlatformStreamStatus.unsupported,
          error: '当前资源需要在官方应用中打开',
        );
    }
    return PlatformStreamResult(
      PlatformStreamStatus.ready,
      streams: [
        LiveStreamCandidate(
          url: url.toString(),
          headers: const {},
          format: 'auto',
        ),
      ],
      expiresAt: expiry,
      authorization: authorization,
    );
  }

  return PlatformStreamResolver(
    authorize: authorize,
    adapters: post == null
        ? const {}
        : {
            PlatformContentType.bilibiliLive: resolveLive,
            PlatformContentType.douyinLive: resolveLive,
          },
  );
}
