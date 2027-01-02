enum LivePlatform {
  bilibili('B站'),
  huya('虎牙'),
  douyu('斗鱼'),
  douyin('抖音');

  const LivePlatform(this.label);
  final String label;
}

enum LiveError {
  network('连接失败，请检查网络后重试'),
  verification('平台要求验证，请在平台完成验证或稍后重试'),
  notFound('没有找到直播间，请核对房间号'),
  offline('主播暂未开播'),
  format('平台返回的数据暂时无法识别'),
  unavailable('当前没有可播放的线路，请切换清晰度或稍后重试'),
  danmaku('弹幕连接中断，请重新连接');

  const LiveError(this.message);
  final String message;
}

class LiveException implements Exception {
  const LiveException(this.code);
  final LiveError code;
  @override
  String toString() => code.message;
}

class LiveCategory {
  const LiveCategory(this.id, this.name, {this.parentId = ''});
  final String id, name, parentId;
}

class LiveRoomItem {
  const LiveRoomItem({
    required this.roomId,
    required this.title,
    required this.anchor,
    this.cover = '',
    this.online = 0,
    this.category,
  });
  final String roomId, title, anchor, cover;
  final int online;
  final LiveCategory? category;
}

class LiveRoomPage {
  const LiveRoomPage(this.items, {required this.hasMore});
  final List<LiveRoomItem> items;
  final bool hasMore;
}

class LiveRoomDetail {
  const LiveRoomDetail({
    required this.platform,
    required this.roomId,
    required this.isLive,
    required this.title,
    required this.anchor,
    this.description = '',
    this.cover = '',
    this.userAvatar = '',
    this.online,
    this.danmakuParams = const {},
    this.sources = const {},
  });
  final LivePlatform platform;
  final String roomId, title, anchor, description, cover, userAvatar;
  final bool isLive;
  final int? online;
  // Only public identifiers. Fetch short-lived connection data at connect time.
  final Map<String, String> danmakuParams;
  // Some sites bundle playback with room info. Keep it scoped to this room.
  final Map<LivePlayQuality, LivePlayUrl> sources;
}

List<LivePlayQuality> preferredQualities(
  LivePlatform platform,
  Iterable<LivePlayQuality> input,
) {
  int rank(LivePlayQuality q) {
    final id = q.id.toUpperCase();
    final n = int.tryParse(id) ?? 0;
    return switch (platform) {
      LivePlatform.bilibili => id == '10000' ? 1000000 : n,
      LivePlatform.huya => id == '0' ? 1000000 : n,
      LivePlatform.douyu => id == '0' ? 1000000 : q.bitrate,
      LivePlatform.douyin => switch (id) {
        'ORIGIN' || 'ORIGINAL' => 100,
        'FULL_HD1' || 'UHD' => 90,
        'HD1' || 'HD' => 80,
        'SD1' || 'SD' => 60,
        _ => q.name.contains('原画') ? 100 : 0,
      },
    };
  }

  return input.toList()..sort((a, b) => rank(b).compareTo(rank(a)));
}

class LivePlayQuality {
  const LivePlayQuality(this.id, this.name, {this.bitrate = 0});
  final int bitrate;
  final String id, name;
}

bool isLiveHttpUrl(String value) {
  if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(value) ||
      RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(value)) {
    return false;
  }
  final uri = Uri.tryParse(value);
  return uri != null &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty &&
      (!uri.hasPort || (uri.port > 0 && uri.port <= 65535));
}

class LivePlayUrl {
  // HTTP field names must be tokens. Reject control characters even where
  // a platform HTTP client might accept them as whitespace.
  static final _fieldName = RegExp(r"^[A-Za-z0-9!#$%&'*+.^_`|~-]+$");
  static final _control = RegExp(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]');

  factory LivePlayUrl(
    Iterable<String> candidates,
    Map<String, String> headers,
  ) {
    final checked = Map<String, String>.unmodifiable(headers);
    for (final field in checked.entries) {
      if (!_fieldName.hasMatch(field.key) || _control.hasMatch(field.value)) {
        throw const LiveException(LiveError.format);
      }
    }
    final safe = candidates.where(isLiveHttpUrl).toSet();
    if (safe.isEmpty) throw const LiveException(LiveError.unavailable);
    bool secure(String url) => url.toLowerCase().startsWith('https://');
    return LivePlayUrl._(
      List.unmodifiable([
        ...safe.where(secure),
        ...safe.where((u) => !secure(u)),
      ]),
      checked,
    );
  }
  const LivePlayUrl._(this.urls, this.headers);
  final List<String> urls;
  final Map<String, String> headers;
}

class LivePlaybackRequest {
  const LivePlaybackRequest({
    required this.room,
    required this.quality,
    required this.source,
    required this.line,
    this.publicRoomId,
    this.listCover = '',
  });
  final LiveRoomDetail room;
  final LivePlayQuality quality;
  final LivePlayUrl source;
  final int line;
  final String? publicRoomId;
  final String listCover;
  String get url => source.urls[line];
  Map<String, String> get headers => source.headers;
}

enum LiveDanmakuType { scroll, top, bottom }

class LiveDanmakuMessage {
  const LiveDanmakuMessage(
    this.text, {
    this.color = 0xffffffff,
    this.type = LiveDanmakuType.scroll,
  });
  final String text;

  /// ARGB suitable for Flutter Color(color).
  final int color;
  final LiveDanmakuType type;
}

abstract interface class LiveDanmakuClient {
  Stream<LiveDanmakuMessage> get messages;
  Future<void> connect();
  Future<void> close();
}
