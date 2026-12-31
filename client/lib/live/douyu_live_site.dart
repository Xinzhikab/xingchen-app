import 'douyu_live_danmaku.dart';

import 'package:dio/dio.dart';

import 'live_http.dart';
import 'live_site.dart';

/// Douyu web directory, searchShow, swf_api and H5 playback. Only accept
/// URLs returned by the platform. No downloaded JS is evaluated.
class DouyuLiveSite extends LiveSite {
  DouyuLiveSite({Dio? dio}) : _http = LiveHttp('$_base/', dio: dio);
  static const _base = 'https://www.douyu.com';
  final LiveHttp _http;
  @override
  LivePlatform get platform => LivePlatform.douyu;

  @override
  bool get supportsDanmaku => true;
  @override
  LiveDanmakuClient createDanmakuClient(LiveRoomDetail room) {
    checkRoom(room);
    return DouyuLiveDanmaku(room.roomId);
  }

  LiveRoomItem _item(Json r) => LiveRoomItem(
    roomId: str(r['rid']),
    title: plain(r['rn'] ?? r['roomName']),
    anchor: plain(r['nn'] ?? r['nickName']),
    cover: coverUrl(r['rs16'] ?? r['roomSrc']),
    online: count(r['ol'] ?? r['hot']),
    category: area(r['cid2'], r['c2name'] ?? r['cateName']),
  );

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async {
    final path = category == null
        ? 'japi/weblist/apinc/allpage/6'
        : 'gapi/rkc/directory/mixList/2_${numericId(category.id)}';
    final data = object((await _http.json('$_base/$path/$page'))['data']);
    if (data['rl'] is! List) throw const LiveException(LiveError.format);
    final rows = array(data['rl'])
        .whereType<Json>()
        .where((r) => r['type'] == null || str(r['type']) == '1')
        .toList();
    return roomPage(
      rows,
      _item,
      more: data['pgcnt'] == null ? null : page < count(data['pgcnt']),
    );
  }

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) async {
    final root = await _http.json(
      '$_base/japi/search/api/searchShow',
      query: {'kw': keyword, 'page': page, 'pageSize': 20},
      ref: '$_base/search/',
    );
    return roomPage(object(root['data'])['relateShow'], _item);
  }

  List<String> _lines(Json data) {
    final base = str(data['rtmp_url']);
    final path = str(data['rtmp_live']);
    return [
      absolute(data['hls_url']),
      absolute(data['flv_url']),
      if (path.isNotEmpty && isLiveHttpUrl(base))
        '${base.replaceFirst(RegExp(r'/+$'), '')}/${path.replaceFirst(RegExp(r'^/+'), '')}',
    ].where(isLiveHttpUrl).toList();
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    final id = numericId(roomId);
    final root = await _http.json(
      '$_base/swf_api/h5room/$id',
      ref: '$_base/$id',
    );
    final data = object(root['data']);
    if (data['show_status'] == null) {
      throw const LiveException(LiveError.format);
    }
    final on = str(data['show_status']) == '1' && str(data['videoLoop']) != '1';
    final lines = _lines(data);
    return LiveRoomDetail(
      platform: platform,
      roomId: numericId(data['room_id'] ?? id),
      title: plain(data['room_name']),
      anchor: str(data['nickname'] ?? data['owner_name']),
      isLive: on,
      online: optionalCount(
        data['online'] ?? data['room_online'] ?? data['ol'],
      ),
      cover: coverUrl(data['room_src'] ?? data['room_pic'] ?? data['roomSrc']),
      userAvatar: coverUrl(data['avatar'] ?? data['owner_avatar']),
      description: plain(data['show_details']),
      sources: {
        if (on && lines.isNotEmpty)
          const LivePlayQuality('0', '原画'): LivePlayUrl(lines, _http.headers),
      },
    );
  }

  Future<Json> _h5(LiveRoomDetail room, String rate) async {
    final id = numericId(room.roomId);
    final root = await _http.json(
      '$_base/lapi/live/getH5Play/$id',
      form: {'cdn': '', 'rate': rate, 'iar': 0, 'ive': 0},
      ref: '$_base/$id',
    );
    return object(root['data']);
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualities(LiveRoomDetail room) async {
    checkRoom(room);
    if (room.sources.isNotEmpty) return super.getPlayQualities(room);
    final data = await _h5(room, '0');
    final rates = [
      for (final r in array(data['multirates']).whereType<Json>())
        if (r['rate'] != null)
          LivePlayQuality(
            str(r['rate']),
            str(r['name'] ?? r['rate']),
            bitrate: count(r['bit'] ?? r['bitrate']),
          ),
    ];
    if (rates.isNotEmpty) return preferredQualities(platform, rates);
    if (_lines(data).isEmpty) throw const LiveException(LiveError.unavailable);
    return const [LivePlayQuality('0', '原画')];
  }

  @override
  Future<LivePlayUrl> getPlayUrls(
    LiveRoomDetail room,
    LivePlayQuality quality,
  ) async {
    checkRoom(room);
    if (room.sources.isNotEmpty) return super.getPlayUrls(room, quality);
    return LivePlayUrl(_lines(await _h5(room, quality.id)), _http.headers);
  }
}
