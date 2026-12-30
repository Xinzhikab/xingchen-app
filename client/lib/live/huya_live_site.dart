import 'package:dio/dio.dart';

import 'live_site.dart';
import 'live_http.dart';

/// Huya LiveList, Search and the mobile profileRoom API. Use server-issued
/// multiLine addresses directly, without executing scripts or deriving keys.
class HuyaLiveSite extends LiveSite {
  HuyaLiveSite({Dio? dio})
    : _http = LiveHttp('https://www.huya.com/', dio: dio);
  final LiveHttp _http;
  @override
  LivePlatform get platform => LivePlatform.huya;

  LiveRoomItem _item(Json row) => LiveRoomItem(
    roomId: str(row['profileRoom'] ?? row['room_id']),
    title: plain(
      row['introduction'] ??
          row['game_introduction'] ??
          row['roomName'] ??
          row['game_roomName'],
    ),
    anchor: plain(row['nick'] ?? row['game_nick']),
    cover: coverUrl(row['screenshot'] ?? row['game_screenshot']),
    online: count(row['totalCount'] ?? row['game_total_count']),
    category: area(
      row['gid'] ?? row['game_id'],
      row['gameFullName'] ?? row['game_name'],
    ),
  );

  void _check(Json root) {
    final status = str(root['status']);
    if (status == '422' || status == '404') {
      throw const LiveException(LiveError.notFound);
    }
    if (status.isNotEmpty && status != '200' && status != '0') {
      throw const LiveException(LiveError.verification);
    }
  }

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async {
    final root = await _http.json(
      'https://www.huya.com/cache.php',
      query: {
        'm': 'LiveList',
        'do': 'getLiveListByPage',
        'tagAll': 0,
        'page': page,
        if (category != null) 'gameId': category.id,
      },
    );
    _check(root);
    final data = object(root['data']);
    return roomPage(
      data['datas'],
      _item,
      more: data['totalPage'] == null ? null : page < count(data['totalPage']),
    );
  }

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) async {
    final root = await _http.json(
      'https://search.cdn.huya.com/',
      query: {
        'm': 'Search',
        'do': 'getSearchContent',
        'q': keyword,
        'uid': 0,
        'v': 4,
        'typ': -5,
        'livestate': 0,
        'rows': 20,
        'start': (page - 1) * 20,
      },
    );
    _check(root);
    final group = object(object(root['response'])['3']);
    return roomPage(
      group['docs'],
      _item,
      more: array(group['docs']).length == 20,
    );
  }

  Map<LivePlayQuality, LivePlayUrl> _sources(Json stream) {
    final lines = <String, Set<String>>{};
    final names = <String, String>{};
    for (final protocol in ['hls', 'flv']) {
      final group = object(stream[protocol]);
      final rates = array(group['rateArray']).whereType<Json>();
      for (final line in array(group['multiLine']).whereType<Json>()) {
        final url = absolute(line['url']);
        if (!isLiveHttpUrl(url)) continue;
        for (final rate
            in rates.isEmpty
                ? [
                    <String, dynamic>{'iBitRate': 0, 'sDisplayName': '原画'},
                  ]
                : rates) {
          final id = str(rate['iBitRate']);
          if (int.tryParse(id) == null) continue;
          names[id] = str(rate['sDisplayName']);
          final ratio = RegExp(r'([?&])ratio=[^&#]*');
          final address = ratio.hasMatch(url)
              ? url.replaceFirstMapped(ratio, (m) => '${m[1]}ratio=$id')
              : id == '0'
              ? url
              : '$url${url.contains('?') ? '&' : '?'}ratio=$id';
          (lines[id] ??= {}).add(address);
        }
      }
    }
    return {
      for (final entry in lines.entries)
        LivePlayQuality(
          entry.key,
          names[entry.key]!.isEmpty ? entry.key : names[entry.key]!,
        ): LivePlayUrl(
          entry.value,
          _http.headers,
        ),
    };
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    final root = await _http.json(
      'https://mp.huya.com/cache.php',
      query: {'m': 'Live', 'do': 'profileRoom', 'roomid': numericId(roomId)},
    );
    _check(root);
    final data = object(root['data']);
    if (data['liveStatus'] == null) throw const LiveException(LiveError.format);
    if (str(data['isRoomPay']) == '1') {
      throw const LiveException(LiveError.verification);
    }
    final live = object(data['liveData']);
    final profile = object(data['profileInfo']);
    final on = data['liveStatus'] == 'ON';
    return LiveRoomDetail(
      platform: platform,
      roomId: str(live['profileRoom'] ?? profile['profileRoom'] ?? roomId),
      isLive: on,
      title: plain(live['introduction'] ?? live['roomName']),
      anchor: str(profile['nick'] ?? live['nick']),
      description: plain(live['contentIntro'] ?? data['welcomeText']),
      sources: on ? _sources(object(data['stream'])) : const {},
    );
  }
}
