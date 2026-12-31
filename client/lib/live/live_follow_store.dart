import '../account_collection.dart';
import '../party_covers.dart';
import 'live_http.dart';
import 'live_models.dart';

class LiveFollowEntry implements CollectionEntry {
  LiveFollowEntry({
    required String siteId,
    required String roomId,
    required this.anchorName,
    required this.title,
    String cover = '',
    String avatar = '',
    required this.followedAtMs,
  }) : platform = LivePlatform.values.byName(siteId),
       roomId = numericId(roomId),
       cover = publicCover(cover),
       avatar = publicCover(avatar);

  // The public room number (especially Douyin web_rid) survives new broadcasts.
  factory LiveFollowEntry.fromRoom(
    LiveRoomDetail room,
    String publicId, {
    String listCover = '',
  }) => LiveFollowEntry(
    siteId: room.platform.name,
    roomId: publicId,
    anchorName: room.anchor,
    title: room.title,
    cover: PartyCovers.firstSafe([room.cover, listCover]),
    avatar: room.userAvatar,
    followedAtMs: DateTime.now().millisecondsSinceEpoch,
  );

  factory LiveFollowEntry.fromJson(Map<String, dynamic> row) => LiveFollowEntry(
    siteId: row['siteId'],
    roomId: row['roomId'],
    anchorName: row['anchorName'],
    title: row['title'],
    cover: row['cover'],
    avatar: row['avatar'],
    followedAtMs: row['followedAtMs'],
  );

  LiveFollowEntry withMetadata(LiveFollowEntry fresh) => LiveFollowEntry(
    siteId: siteId,
    roomId: roomId,
    followedAtMs: followedAtMs,
    anchorName: fresh.anchorName.isEmpty ? anchorName : fresh.anchorName,
    title: fresh.title.isEmpty ? title : fresh.title,
    cover: fresh.cover.isEmpty ? cover : fresh.cover,
    avatar: fresh.avatar.isEmpty ? avatar : fresh.avatar,
  );

  final LivePlatform platform;
  String get siteId => platform.name;
  final String roomId, anchorName, title, cover, avatar;
  final int followedAtMs;
  @override
  String get key => '$siteId:$roomId';
  @override
  int get timestamp => followedAtMs;
  @override
  Map<String, Object> toJson() => {
    'siteId': siteId,
    'roomId': roomId,
    'anchorName': anchorName,
    'title': title,
    'cover': cover,
    'avatar': avatar,
    'followedAtMs': followedAtMs,
  };
}

class LiveFollowStore extends AccountCollection<LiveFollowEntry> {
  LiveFollowStore._() : super('liveFollows.v1', LiveFollowEntry.fromJson);
  static final instance = LiveFollowStore._();

  bool isFollowed(String siteId, String roomId) => contains('$siteId:$roomId');
  Future<bool> remove(String siteId, String roomId) =>
      change((items) => items.remove('$siteId:$roomId') != null);

  Future<bool> restore(LiveFollowEntry entry) => change((items) {
    if (items.containsKey(entry.key)) return false;
    items[entry.key] = entry;
    return true;
  });

  /// Persist the complete refresh in one write. Never resurrect removed rooms.
  Future<bool> updateMetadata(Iterable<LiveFollowEntry> updates) =>
      change((items) {
        var changed = false;
        for (final entry in updates) {
          final old = items[entry.key];
          if (old == null) continue;
          final next = old.withMetadata(entry);
          if (old.title == next.title &&
              old.anchorName == next.anchorName &&
              old.cover == next.cover &&
              old.avatar == next.avatar) {
            continue;
          }
          items[entry.key] = next;
          changed = true;
        }
        return changed;
      });
}
