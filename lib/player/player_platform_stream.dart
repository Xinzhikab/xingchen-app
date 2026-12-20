import '../live_service.dart';
import '../platform_stream.dart';

/// Player entry into the shared per-device authorization boundary.
Future<PlatformStreamResult> resolvePlayerLiveStream({
  required PlatformStreamResolver? resolver,
  required LivePlatform platform,
  required String contentId,
  String qualityKey = '',
}) async {
  if (resolver == null) {
    return PlatformStreamResult(
      PlatformStreamStatus.denied,
      error: '授权播放适配尚未接入，请在当前设备完成平台授权',
    );
  }
  return resolver.resolve(
    PlatformStreamRequest(
      type: platform == LivePlatform.bilibili
          ? PlatformContentType.bilibiliLive
          : PlatformContentType.douyinLive,
      contentId: contentId,
      roomGeneration: resolver.roomGeneration,
      qualityKey: qualityKey,
    ),
  );
}
