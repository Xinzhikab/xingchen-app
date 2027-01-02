import 'package:dio/dio.dart';

import 'bilibili_live_danmaku.dart';
import 'live_http.dart';
import 'live_site.dart';

/// Public web room API. The short id must be resolved before any stream or
/// danmaku request. The room/v3 list also supports the all-areas feed (0/0).
class BilibiliLiveSite extends LiveSite {
  BilibiliLiveSite({Dio? dio, Map<String, String> Function(Uri)? localHeaders})
    : _http = LiveHttp(
        'https://live.bilibili.com/',
        dio: dio,
        localHeaders: localHeaders,
      );
  final LiveHttp _http;
  static const _api = 'https://api.live.bilibili.com';
  @override
  LivePlatform get platform => LivePlatform.bilibili;

  LiveRoomItem _item(Json r) => LiveRoomItem(
    roomId: str(r['roomid'] ?? r['room_id']),
    title: plain(r['title']),
    anchor: plain(r['uname']),
    cover: coverUrl(r['cover'] ?? r['user_cover'] ?? r['system_cover']),
    online: count(r['online']),
    category: area(
      r['area_v2_id'] ?? r['area_id'],
      r['area_v2_name'] ?? r['area_name'] ?? r['cate_name'],
      r['area_v2_parent_id'] ?? r['parent_id'],
    ),
  );

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async {
    final root = await _http.json(
      '$_api/room/v3/area/getRoomList',
      query: {
        'platform': 'web',
        'parent_area_id': category?.parentId ?? 0,
        'area_id': category?.id ?? 0,
        'sort_type': 'online',
        'page': page,
        'page_size': 30,
      },
    );
    final data = object(root['data']);
    return roomPage(
      data['list'],
      _item,
      more: data['count'] == null ? null : page * 30 < count(data['count']),
    );
  }

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) async {
    final root = await _http.json(
      'https://api.bilibili.com/x/web-interface/search/type',
      query: {
        'search_type': 'live',
        'keyword': keyword,
        'page': page,
        'cover_type': 'user_cover',
        'highlight': 0,
      },
    );
    final data = object(root['data']);
    final result = data['result'];
    final rows = result is List ? result : object(result)['live_room'];
    return roomPage(
      rows ?? (result is Json ? [] : null),
      _item,
      more: data['numPages'] == null ? null : page < count(data['numPages']),
    );
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    final init = object(
      (await _http.json(
        '$_api/room/v1/Room/room_init',
        query: {'id': numericId(roomId)},
      ))['data'],
    );
    if ([
      init['is_locked'],
      init['is_hidden'],
      init['encrypted'],
    ].any((flag) => flag == true || str(flag) == '1')) {
      throw const LiveException(LiveError.verification);
    }
    final id = numericId(init['room_id']);
    final results = await Future.wait([
      _http.json('$_api/room/v1/Room/get_info', query: {'room_id': id}),
      // Anchor metadata is optional and must not prevent playback.
      _http
          .json(
            '$_api/live_user/v1/UserInfo/get_anchor_in_room',
            query: {'roomid': id},
          )
          .onError<LiveException>((_, _) => <String, dynamic>{}),
    ]);
    final info = object(results.first['data']);
    final anchor = object(object(results.last['data'])['info']);
    if (info.isEmpty) throw const LiveException(LiveError.format);
    return LiveRoomDetail(
      platform: platform,
      roomId: id,
      isLive: str(info['live_status'] ?? init['live_status']) == '1',
      title: plain(info['title']),
      online: optionalCount(info['online']),
      anchor: str(anchor['uname'] ?? info['uname']),
      cover: [
        info['user_cover'],
        info['keyframe'],
        info['cover'],
        info['system_cover'],
      ].map(coverUrl).firstWhere((s) => s.isNotEmpty, orElse: () => ''),
      userAvatar: coverUrl(anchor['face'] ?? info['face']),
      description: plain(info['description']),
      danmakuParams: {'id': id, 'type': '0'},
    );
  }

  Future<Json> _play(LiveRoomDetail room, String qn) async {
    checkRoom(room);
    final root = await _http.json(
      '$_api/xlive/web-room/v2/index/getRoomPlayInfo',
      query: {
        'room_id': room.roomId,
        'protocol': '0,1',
        'format': '0,1,2',
        'codec': '0,1',
        'qn': qn,
        'platform': 'web',
        'ptype': 8,
      },
    );
    final data = object(root['data']);
    if (data['live_status'] != null && str(data['live_status']) != '1') {
      throw const LiveException(LiveError.offline);
    }
    final play = object(object(data['playurl_info'])['playurl']);
    if (play.isEmpty) throw const LiveException(LiveError.unavailable);
    return play;
  }

  Iterable<({String protocol, String format, Json codec})> _tracks(
    Json play,
  ) sync* {
    for (final stream in array(play['stream']).whereType<Json>()) {
      for (final format in array(stream['format']).whereType<Json>()) {
        for (final codec in array(format['codec']).whereType<Json>()) {
          yield (
            protocol: str(stream['protocol_name']).toLowerCase(),
            format: str(format['format_name']).toLowerCase(),
            codec: codec,
          );
        }
      }
    }
  }

  Iterable<Json> _codecs(Json play) => _tracks(play).map((t) => t.codec);

  @override
  Future<List<LivePlayQuality>> getPlayQualities(LiveRoomDetail room) async {
    final play = await _play(room, '10000');
    final names = {
      for (final q in array(play['g_qn_desc']).whereType<Json>())
        str(q['qn']): str(q['desc']),
    };
    // Guest accounts can see 10000 in accept_qn even when the original
    // stream is restricted. Prefer the actual AVC quality for first play.
    final ids = <String>{for (final c in _codecs(play)) str(c['current_qn'])}
      ..remove('');
    final originalRestricted = ids.isNotEmpty && !ids.contains('10000');
    for (final c in _codecs(play)) {
      ids.addAll(array(c['accept_qn']).map(str));
    }
    if (originalRestricted) {
      final highest = _codecs(play)
          .map((c) => count(c['current_qn']))
          .fold<int>(0, (a, b) => a > b ? a : b);
      ids.removeWhere(
        (id) => id == '10000' || (highest > 0 && count(id) > highest),
      );
    }
    ids.remove('');
    if (ids.isEmpty) ids.addAll(names.keys.where((id) => id.isNotEmpty));
    if (ids.isEmpty) throw const LiveException(LiveError.unavailable);
    return preferredQualities(platform, [
      for (final id in ids)
        LivePlayQuality(id, (names[id] ?? '').isEmpty ? '清晰度 $id' : names[id]!),
    ]);
  }

  @override
  Future<LivePlayUrl> getPlayUrls(
    LiveRoomDetail room,
    LivePlayQuality quality,
  ) async {
    final play = await _play(room, quality.id);
    // Stable buckets preserve the CDN order within a format.
    final lines = List.generate(4, (_) => <String>[]);
    // Keep CDN query strings byte-for-byte. A codec may silently fall back
    // to a different qn. Do not label that stream as the requested quality.
    for (final track in _tracks(play)) {
      final c = track.codec;
      if (c['current_qn'] != null && str(c['current_qn']) != quality.id) {
        continue;
      }
      final path = str(c['base_url']);
      if (!path.startsWith('/')) continue;
      final extension = path.split('?').first.toLowerCase();
      final flv = track.format == 'flv' || extension.endsWith('.flv');
      // Unlabelled legacy streams keep their advertised order. An extension
      // alone doesn't establish the transport or the codec.
      final hls =
          track.protocol == 'http_hls' ||
          (track.protocol.isEmpty &&
              (track.format == 'ts' || track.format == 'fmp4') &&
              extension.endsWith('.m3u8'));
      final priority = switch (str(c['codec_name']).toLowerCase()) {
        'hevc' when flv => 3,
        _ when hls => 0,
        'avc' when track.protocol == 'http_stream' && flv => 1,
        _ => 2,
      };
      for (final cdn in array(c['url_info']).whereType<Json>()) {
        final host = absolute(cdn['host']);
        if (!isLiveHttpUrl(host)) continue;
        lines[priority].add(
          '${host.endsWith('/') ? host.substring(0, host.length - 1) : host}$path${str(cdn['extra'])}',
        );
      }
    }
    return LivePlayUrl(lines.expand((group) => group), _http.headers);
  }

  @override
  bool get supportsDanmaku => true;

  @override
  LiveDanmakuClient createDanmakuClient(LiveRoomDetail room) {
    checkRoom(room);
    return BilibiliLiveDanmaku(_http, room.roomId);
  }
}
