import 'live_http.dart';
import 'live_models.dart';

class LiveRoomLink {
  const LiveRoomLink(this.platform, this.roomId, {this.isBroadcastId = false});

  final LivePlatform platform;
  final String roomId;

  // Douyin mobile shares can identify a single broadcast, not the public room.
  final bool isBroadcastId;
}

class LiveLinkException implements Exception {
  const LiveLinkException(this.message);
  final String message;
}

class LiveLinkParser {
  const LiveLinkParser({this.redirect = LiveHttp.redirect});

  /// Read just one Location header. Every hop is checked here before use.
  final Future<String?> Function(Uri) redirect;

  static final _url = RegExp(
    r'''(?:[a-z][a-z0-9+.-]{0,15}://|(?:[a-z0-9-]{1,63}\.){1,6}[a-z]{2,24}/)[^\s<>"'\x7f-\uffff]*''',
    caseSensitive: false,
  );
  static final _digits = RegExp(r'^[0-9]{1,20}$');
  static const _unsupported = LiveLinkException('请粘贴 B站、虎牙、斗鱼或抖音的直播间链接');
  static const _failed = LiveLinkException('无法解析直播短链，请重试或粘贴直播间完整链接');

  /// Null means the original room-number or keyword search should handle it.
  static String? extract(String text) {
    final match = _url.firstMatch(text);
    if (match == null) return null;
    final url = match[0]!.replaceFirst(RegExp(r'[.,!;)\]]+$'), '');
    return url.contains('://') ? url : 'https://$url';
  }

  Future<LiveRoomLink> resolve(String url) async {
    LivePlatform? origin;
    try {
      var uri = Uri.parse(url);
      // Plain HTTP shares are only parsed locally. Never send an HTTP request.
      if (uri.scheme == 'http' && !uri.hasPort) {
        uri = uri.replace(scheme: 'https');
      }
      final visited = <Uri>{};
      while (true) {
        if (uri.scheme != 'https' || uri.hasPort || uri.userInfo.isNotEmpty) {
          break;
        }
        final platform = switch (uri.host) {
          'live.bilibili.com' || 'b23.tv' => LivePlatform.bilibili,
          'huya.com' ||
          'www.huya.com' ||
          'm.huya.com' ||
          's.huya.com' => LivePlatform.huya,
          'www.douyu.com' || 'm.douyu.com' || 'douyu.com' => LivePlatform.douyu,
          'live.douyin.com' ||
          'v.douyin.com' ||
          'webcast.amemv.com' => LivePlatform.douyin,
          _ => null,
        };
        if (platform == null || (origin != null && origin != platform)) break;

        final path = uri.pathSegments.toList();
        if (path.lastOrNull == '') path.removeLast();
        final short = switch (uri.host) {
          'b23.tv' || 'v.douyin.com' || 's.huya.com' => true,
          _ => platform == LivePlatform.huya && path.firstOrNull == 'share',
        };
        if (!short) {
          final link = _room(platform, uri, path);
          if (link != null) return link;
          break;
        }
        origin = platform;
        if (path.isEmpty || visited.length >= 3 || !visited.add(uri)) break;
        final next = await redirect(uri);
        if (next == null || next.trim().isEmpty) break;
        uri = uri.resolve(next.trim());
      }
    } on Exception {
      // Never include a share URL or the underlying HTTP error in UI or logs.
    }
    throw origin == null ? _unsupported : _failed;
  }

  LiveRoomLink? _room(LivePlatform platform, Uri uri, List<String> path) {
    final query = uri.queryParameters;
    LiveRoomLink? number(String? id, {bool broadcast = false}) =>
        id != null && _digits.hasMatch(id)
        ? LiveRoomLink(platform, id, isBroadcastId: broadcast)
        : null;

    switch (platform) {
      case LivePlatform.bilibili:
        return switch (path) {
          [final id] || ['h5' || 'blanc', final id] => number(id),
          _ => null,
        };
      case LivePlatform.huya:
        if (path.length != 1 || !isHuyaRoomId(path.single)) return null;
        return LiveRoomLink(platform, path.single);
      case LivePlatform.douyu:
        return number(query['rid'] ?? (path.length == 1 ? path.single : null));
      case LivePlatform.douyin:
        final web = number(query['web_rid'] ?? query['webRid']);
        if (web != null) return web;
        if (uri.host == 'live.douyin.com' && path.length == 1) {
          final room = number(path.single);
          if (room != null) return room;
        }
        final id = query['room_id'] ?? query['roomId'] ?? query['room_id_str'];
        return number(
          id ??
              switch (path) {
                ['douyin', 'webcast', 'reflow', final id] ||
                ['webcast', 'reflow', final id] ||
                ['reflow', final id] ||
                ['share', 'live', final id] ||
                [final id] => id,
                _ => null,
              },
          broadcast: true,
        );
    }
  }
}
