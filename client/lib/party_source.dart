import 'bilibili/bili_models.dart';
import 'live/live_http.dart';
import 'live/live_models.dart';

/// Public identifiers survive a room snapshot, unlike transient playback URLs.
/// Never serialize a LivePlaybackRequest, BiliSelectionResult or HTTP headers.
class PartySource {
  PartySource.video(BiliWatchPayload payload)
    : video = payload,
      title = payload.title,
      platform = null,
      roomId = null;

  PartySource.live(LivePlatform site, String id, String name)
    : platform = site,
      roomId = numericId(id),
      video = null,
      title =
          name.trim().isEmpty ||
              name.length > 256 ||
              RegExp(
                r'//|cookie|sessdata|bili_jct|dedeuserid|token=|[\x00-\x1f]',
                caseSensitive: false,
              ).hasMatch(name)
          ? site.label + '直播'
          : name.trim();

  final BiliWatchPayload? video;
  final LivePlatform? platform;
  final String? roomId;
  final String title;
  bool get isLive => platform != null;

  String get _path {
    final v = video;
    return v == null
        ? platform!.name + '/$roomId'
        : [v.bvid, v.cid, v.page].join('/');
  }

  String get descriptor => (isLive ? 'live://' : 'bili://') + _path;
  Map<String, dynamic> get fields => {
    'quarkPath': descriptor,
    'url': (isLive ? 'https://live.syncwe/' : 'https://bili.syncwe/') + _path,
    'name': title,
    'isLive': isLive,
  };

  static PartySource? parse(Map playback) {
    final id = playback['fileId'];
    if (id is! String || !id.startsWith('remote:')) return null;
    final remote = playback['remote'];
    final name = remote is Map && remote['name'] is String
        ? remote['name'] as String
        : '';
    final path = remote is Map ? remote['quarkPath'] : null;
    final raw = path is String && path.isNotEmpty ? path : id.substring(7);
    final live = RegExp(r'^live://(bilibili|douyu|huya|douyin)/([0-9]{1,20})$')
        .firstMatch(raw);
    if (live != null)
      return PartySource.live(
        LivePlatform.values.byName(live[1]!),
        live[2]!,
        name,
      );
    final vod = RegExp(
      r'^bili://(BV[a-zA-Z0-9]{10})/([1-9]\d{0,17})/([1-9]\d{0,7})$',
    ).firstMatch(raw);
    if (vod == null) return null;
    return PartySource.video(
      BiliWatchPayload(
        bvid: vod[1]!,
        cid: int.parse(vod[2]!),
        page: int.parse(vod[3]!),
        title: name,
        cover: '',
      ),
    );
  }
}
