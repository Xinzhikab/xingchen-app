// Architecture reference only: xiaoyaocz/dart_simple_live simple_live_core
// (GPL-3.0, ca6d7541). Independent adapters for public web responses.
// No upstream player, scripts, cookies or signing services are bundled.
import 'live_models.dart';

export 'live_models.dart';
export 'live_site_registry.dart';

abstract class LiveSite {
  LivePlatform get platform;

  /// Top-level partitions for feeds that omit category metadata on room cards.
  List<LiveCategory> get categories => const [];
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  });
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1});
  Future<LiveRoomDetail> getRoomDetail(String roomId);

  void checkRoom(LiveRoomDetail room) {
    if (room.platform != platform) {
      throw const LiveException(LiveError.notFound);
    }
    if (!room.isLive) throw const LiveException(LiveError.offline);
  }

  Future<List<LivePlayQuality>> getPlayQualities(LiveRoomDetail room) async {
    checkRoom(room);
    if (room.sources.isEmpty) throw const LiveException(LiveError.unavailable);
    return preferredQualities(platform, room.sources.keys);
  }

  Future<LivePlayUrl> getPlayUrls(
    LiveRoomDetail room,
    LivePlayQuality quality,
  ) async {
    checkRoom(room);
    for (final entry in room.sources.entries) {
      if (entry.key.id == quality.id) return entry.value;
    }
    throw const LiveException(LiveError.unavailable);
  }

  bool get supportsDanmaku => false;
  LiveDanmakuClient? createDanmakuClient(LiveRoomDetail room) => null;
}
