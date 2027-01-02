import 'package:dio/dio.dart';

import 'live_http.dart';
import 'live_site.dart';

/// Douyin web partition and room/enter APIs. A public web_rid is distinct
/// from the current broadcast's id_str. Search embeds room JSON in rawdata.
class DouyinLiveSite extends LiveSite {
  DouyinLiveSite({Dio? dio, this.localHeaders}) {
    _http = LiveHttp('$_base/', dio: dio, localHeaders: _requestHeaders);
  }

  static const _base = 'https://live.douyin.com';
  static const _recommend = '/webcast/web/partition/detail/room/v2/';
  static const _enter = '/webcast/room/web/enter/';
  static const _searchPath = '/aweme/v1/web/live/search/';
  static const _search = 'https://www.douyin.com$_searchPath';
  static final _cookieValue = RegExp(r'^[A-Za-z0-9%._~|+/-]{1,1024}$');
  static final _controls = RegExp(r'[\x00-\x1f\x7f-\x9f]');
  static const _web = {
    'aid': '6383',
    'app_name': 'douyin_web',
    'live_id': '1',
    'device_platform': 'web',
    'language': 'zh-CN',
    'browser_language': 'zh-CN',
    'browser_platform': 'Win32',
    'browser_name': 'Chrome',
    'browser_version': '131.0.0.0',
  };
  late final LiveHttp _http;

  /// Current local credentials; only Cookie is used at allowlisted API URLs.
  final Map<String, String> Function(Uri)? localHeaders;
  String? _ttwid;
  Future<void>? _initializing;

  static bool _allowsCookie(Uri url) =>
      url.scheme == 'https' &&
      url.userInfo.isEmpty &&
      url.port == 443 &&
      ((url.origin == _base &&
              (url.path == _recommend || url.path == _enter)) ||
          (url.origin == 'https://www.douyin.com' && url.path == _searchPath));

  String? _localCookie(Uri url) {
    final cookie = localHeaders?.call(url)['Cookie'];
    if (!_allowsCookie(url) ||
        cookie == null ||
        cookie.trim().isEmpty ||
        _controls.hasMatch(cookie)) {
      return null;
    }
    return cookie;
  }

  static bool _hasTtwid(String cookie) =>
      cookie.split(';').any((pair) => pair.trim().startsWith('ttwid='));

  Map<String, String> _requestHeaders(Uri url) {
    final cookie = _localCookie(url);
    if (!_allowsCookie(url)) return const {};
    final visitor = url.origin == _base ? _ttwid : null;
    return {
      if (cookie != null)
        'Cookie': visitor != null && !_hasTtwid(cookie)
            ? '$cookie; ttwid=$visitor'
            : cookie
      else if (visitor != null)
        'Cookie': 'ttwid=$visitor',
    };
  }

  Future<void> _visitorSession(Uri url) async {
    // Read current credentials, without caching account cookies across logout.
    final cookie = _localCookie(url);
    if (cookie != null && _hasTtwid(cookie)) return;
    if (_ttwid != null) return;
    final request = _initializing ??= _loadVisitorSession();
    try {
      await request;
    } finally {
      if (identical(_initializing, request)) _initializing = null;
    }
  }

  Future<void> _loadVisitorSession() async {
    String? visitor;
    final body = await _http.read(
      '$_base/',
      onResponseHeaders: (headers) {
        for (final header in headers['set-cookie'] ?? const <String>[]) {
          final pair = header.split(';').first.trim();
          if (!pair.startsWith('ttwid=')) continue;
          final value = pair.substring('ttwid='.length);
          if (_cookieValue.hasMatch(value)) {
            visitor = value;
            break;
          }
        }
      },
    );
    if (RegExp(
      r'^\s*(captcha|verify|验证|访问受限|blocked)\b|'
      r'<title[^>]*>[^<]*(captcha|verify|验证|访问受限|blocked)',
      caseSensitive: false,
    ).hasMatch(body)) {
      throw const LiveException(LiveError.verification);
    }
    _ttwid = visitor;
  }

  @override
  LivePlatform get platform => LivePlatform.douyin;

  // Public live.douyin.com categoryData, type 4 is a top-level partition.
  @override
  List<LiveCategory> get categories => const [
    LiveCategory('101', '聊天', parentId: '4'),
    LiveCategory('102', '音乐', parentId: '4'),
    LiveCategory('103', '游戏', parentId: '4'),
    LiveCategory('104', '二次元', parentId: '4'),
    LiveCategory('105', '舞蹈', parentId: '4'),
    LiveCategory('106', '文化', parentId: '4'),
    LiveCategory('107', '生活', parentId: '4'),
    LiveCategory('108', '运动', parentId: '4'),
  ];

  LiveRoomItem _item(Json item) {
    final room = object(item['room'] ?? item);
    final owner = object(room['owner']);
    final partition = object(room['partition']);
    return LiveRoomItem(
      roomId: str(item['web_rid'] ?? owner['web_rid'] ?? room['web_rid']),
      title: plain(room['title']),
      anchor: plain(owner['nickname']),
      cover: coverUrl(array(object(room['cover'])['url_list']).firstOrNull),
      online: count(
        object(room['room_view_stats'])['display_value'] ??
            room['user_count'] ??
            object(room['stats'])['total_user'],
      ),
      category: area(
        partition['id_str'] ?? partition['id'] ?? room['partition_id'],
        partition['title'] ?? room['partition_name'],
        partition['type'],
      ),
    );
  }

  @override
  Future<LiveRoomPage> getRecommendRooms({
    int page = 1,
    LiveCategory? category,
  }) async {
    await _visitorSession(Uri.parse('$_base$_recommend'));
    final root = await _http.json(
      '$_base$_recommend',
      query: {
        ..._web,
        'partition': category?.id ?? '720',
        'partition_type': (category?.parentId.isNotEmpty ?? false)
            ? category!.parentId
            : '1',
        'count': 15,
        'offset': (page - 1) * 15,
        'req_from': 2,
        'enter_from': 'link_share',
      },
    );
    final rows = object(root['data'])['data'];
    return roomPage(rows, _item, more: array(rows).length >= 15);
  }

  @override
  Future<LiveRoomPage> searchRooms(String keyword, {int page = 1}) async {
    final root = await _http.json(
      _search,
      query: {
        'aid': '6383',
        'device_platform': 'webapp',
        'channel': 'channel_pc_web',
        'search_channel': 'aweme_live',
        'keyword': keyword,
        'search_source': 'switch_tab',
        'offset': (page - 1) * 10,
        'count': 10,
      },
      ref:
          'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?type=live',
    );
    if (root['data'] == null) throw const LiveException(LiveError.verification);
    return roomPage(
      root['data'],
      (row) => _item(decodeObject(object(row['lives'])['rawdata'] ?? row)),
      more: str(root['has_more']) == '1' || root['has_more'] == true,
    );
  }

  Map<LivePlayQuality, LivePlayUrl> _sources(Json stream) {
    final pull = object(object(stream['live_core_sdk_data'])['pull_data']);
    final data = object(decodeObject(pull['stream_data'])['data']);
    final flv = object(stream['flv_pull_url']);
    final hls = object(stream['hls_pull_url_map']);
    final names = <String, String>{
      for (final q in array(
        object(pull['options'])['qualities'],
      ).whereType<Json>())
        str(q['sdk_key']): str(q['name']),
    };
    final sources = <LivePlayQuality, LivePlayUrl>{};
    for (final id in {...names.keys, ...data.keys, ...flv.keys, ...hls.keys}) {
      final track = object(data[id]);
      final lines = [
        for (final route in [
          object(track['main']),
          object(track['backup']),
        ]) ...[route['hls'], route['flv']],
        hls[id],
        flv[id],
      ].map(absolute).where(isLiveHttpUrl);
      if (lines.isEmpty) continue;
      sources[LivePlayQuality(
        id,
        (names[id] ?? '').isEmpty ? id : names[id]!,
      )] = LivePlayUrl(
        lines,
        _http.headers,
      );
    }
    final fallback = absolute(stream['hls_pull_url']);
    if (sources.isEmpty && isLiveHttpUrl(fallback)) {
      sources[const LivePlayQuality('auto', '自动')] = LivePlayUrl([
        fallback,
      ], _http.headers);
    }
    return sources;
  }

  /// Convert the broadcast id from a mobile reflow share before entering the
  /// web room. No share parameters or visitor cookies go to the mobile API.
  Future<String> resolveWebRid(String broadcastId) async {
    final root = await _http.json(
      'https://webcast.amemv.com/webcast/room/reflow/info/',
      query: {
        'app_id': '1128',
        'type_id': '0',
        'live_id': '1',
        'room_id': numericId(broadcastId),
      },
    );
    final data = object(root['data']);
    final room = object(data['room']);
    return numericId(
      object(room['owner'])['web_rid'] ?? room['web_rid'] ?? data['web_rid'],
    );
  }

  @override
  Future<LiveRoomDetail> getRoomDetail(String roomId) async {
    final id = numericId(roomId);
    await _visitorSession(Uri.parse('$_base$_enter'));
    final root = await _http.json(
      '$_base$_enter',
      query: {..._web, 'web_rid': id},
      ref: '$_base/$id',
    );
    final data = object(root['data']);
    final room = object(array(data['data']).firstOrNull);
    final owner = object(room['owner'] ?? data['user']);
    if (room.isEmpty && owner.isEmpty) {
      throw const LiveException(LiveError.notFound);
    }
    final on = str(room['status']) == '2';
    return LiveRoomDetail(
      platform: platform,
      roomId: numericId(room['id_str'] ?? room['id'] ?? id),
      online: optionalCount(
        object(room['room_view_stats'])['display_value'] ??
            room['user_count'] ??
            object(room['stats'])['user_count'],
      ),
      title: plain(room['title']),
      anchor: str(owner['nickname']),
      cover: coverUrl(array(object(room['cover'])['url_list']).firstOrNull),
      userAvatar: coverUrl(
        array(object(owner['avatar_thumb'])['url_list']).firstOrNull,
      ),
      description: plain(owner['signature']),
      isLive: on,
      sources: on ? _sources(object(room['stream_url'])) : const {},
    );
  }
}
