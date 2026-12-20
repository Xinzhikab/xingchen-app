import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'log.dart';
import 'player/live_danmaku_client.dart';

/// 支持的直播平台（独立于影视点播通道）
enum LivePlatform {
  bilibili('bilibili', 'B站'),
  douyin('douyin', '抖音');

  const LivePlatform(this.id, this.label);
  final String id;
  final String label;

  static LivePlatform? fromId(String raw) {
    final v = raw.trim().toLowerCase();
    for (final p in values) {
      if (p.id == v) return p;
    }
    return null;
  }
}

/// 单个解析到的直播流候选项（带播放所需 HTTP 头）
class LiveStreamCandidate {
  const LiveStreamCandidate({
    required this.url,
    required this.headers,
    required this.format,
    this.label = '',
  });

  final String url;
  final Map<String, String> headers;

  /// e.g. hls / flv
  final String format;
  final String label;
}

/// 某一档清晰度及其可用线路列表
class LiveQualityOption {
  const LiveQualityOption({
    required this.key,
    required this.label,
    required this.streams,
  });

  /// B站为 `qn` 字符串（如 `10000` / `400` / `250`）；抖音为清晰度键（如 `ORIGIN` / `FULL_HD1` / `HD1`）
  final String key;
  final String label;
  final List<LiveStreamCandidate> streams;
}

enum LiveQualityPreference { automatic, highest, smooth }

enum LiveLatencyPreference { balanced, lowDelay }

/// 只影响本机选档和候选顺序，不承诺平台端到端延迟。
class LivePlaybackPolicy {
  const LivePlaybackPolicy({
    this.quality = LiveQualityPreference.automatic,
    this.latency = LiveLatencyPreference.balanced,
  });

  final LiveQualityPreference quality;
  final LiveLatencyPreference latency;

  String requestedQuality(LivePlatform platform, String explicitKey) {
    if (explicitKey.isNotEmpty) return explicitKey;
    if (platform == LivePlatform.bilibili) {
      return switch (quality) {
        LiveQualityPreference.automatic => '',
        LiveQualityPreference.highest => '10000',
        LiveQualityPreference.smooth => '80',
      };
    }
    return switch (quality) {
      LiveQualityPreference.automatic => '',
      LiveQualityPreference.highest => 'ORIGIN',
      LiveQualityPreference.smooth => 'SD1',
    };
  }

  List<LiveStreamCandidate> orderStreams(List<LiveStreamCandidate> streams) {
    if (latency == LiveLatencyPreference.balanced) return List.of(streams);
    return [
      ...streams.where((stream) => stream.format.toLowerCase() == 'flv'),
      ...streams.where((stream) => stream.format.toLowerCase() != 'flv'),
    ];
  }
}

/// 直播间详情快照
class LiveRoomInfo {
  const LiveRoomInfo({
    required this.platform,
    required this.roomId,
    this.realRoomId = '',
    required this.title,
    required this.anchorName,
    this.anchorAvatar = '',
    this.cover = '',
    this.areaName = '',
    this.online = 0,
    required this.living,
  });

  final LivePlatform platform;

  /// 用户可见 / 用于拼接同步描述符的房间号（B站 roomId / shortId，抖音 web_rid）
  final String roomId;

  /// 平台内部真实房间 ID（B站 real room_id，抖音 room.id_str）
  final String realRoomId;
  final String title;
  final String anchorName;
  final String anchorAvatar;
  final String cover;
  final String areaName;
  final int online;
  final bool living;

  String get displayAnchor =>
      anchorName.trim().isEmpty ? '${platform.label} $roomId' : anchorName.trim();

  String get displayTitle =>
      title.trim().isEmpty ? displayAnchor : title.trim();

  Map<String, dynamic> toFavJson() => {
        'platform': platform.id,
        'roomId': roomId,
        'anchorName': anchorName,
        'title': title,
        'avatar': anchorAvatar,
        'cover': cover,
        'areaName': areaName,
      };

  static LiveRoomInfo? fromFavJson(Map<String, dynamic> m) {
    final p = LivePlatform.fromId((m['platform'] ?? '').toString());
    final rid = (m['roomId'] ?? '').toString().trim();
    if (p == null || rid.isEmpty) return null;
    return LiveRoomInfo(
      platform: p,
      roomId: rid,
      title: (m['title'] ?? '').toString(),
      anchorName: (m['anchorName'] ?? '').toString(),
      anchorAvatar: (m['avatar'] ?? '').toString(),
      cover: (m['cover'] ?? '').toString(),
      areaName: (m['areaName'] ?? '').toString(),
      living: m['living'] == true,
    );
  }
}

/// 解析得到的完整可播结果
class LivePlayResult {
  const LivePlayResult({
    required this.room,
    required this.qualities,
    required this.activeQuality,
    this.error = '',
  });

  final LiveRoomInfo room;
  final List<LiveQualityOption> qualities;
  final LiveQualityOption? activeQuality;
  final String error;

  List<LiveStreamCandidate> get activeStreams =>
      activeQuality?.streams ?? const [];
}

/// 从 Simple Live WebDAV / 导出包导入的结果统计
class LiveImportSummary {
  const LiveImportSummary({
    required this.added,
    required this.updated,
    required this.biliCount,
    required this.douyinCount,
    required this.skippedOther,
    this.cookiesImported = false,
    this.shieldWordsAdded = 0,
    this.shieldWordsTotal = 0,
    this.sourceName = '',
  });

  final int added;
  final int updated;
  final int biliCount;
  final int douyinCount;
  final int skippedOther;
  final bool cookiesImported;
  final int shieldWordsAdded;
  final int shieldWordsTotal;
  final String sourceName;

  int get totalImported => biliCount + douyinCount;
}

/// 独立「一起看直播」解析与收藏服务（B站 + 抖音）。
///
/// 同步原理（无需改动服务端）：
///   与红果短剧的 `https://hongguo.cdn/...` 相同，这里使用虚拟公网域名
///   `https://live.syncwe/<platform>/<roomId>` 经 `play-remote` 广播；
///   服务端只转发房间当前直播间标识，两台手机收到后各自在本机向 B站/抖音
///   换取最新鲜的直播流直链 + 防盗链请求头（Referer/UA），由 `libmpv` 播放。
class LiveService {
  LiveService._();
  static final LiveService I = LiveService._();

  static const String fakeHost = 'live.syncwe';
  static const String shareCodePrefix = 'SWLIVE1:';
  static const String _prefFavs = 'live_favorites_v1';
  static String Function() profileScope=()=>'';
  static const _vault=MethodChannel('top.syncwe.sw_app/accounts');
  static const String _prefDouyinTtwid = 'live_guest_douyin_ttwid';
  static const String _prefBiliBuvid3 = 'live_guest_bili_buvid3';
  static const String _prefDavUrl = 'live_webdav_url';
  static const String _prefDavDir = 'live_webdav_dir';
  static const String _prefDavUser = 'live_webdav_user';
  static const String _prefDavPass = 'live_webdav_pass';

  static const String _desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 12),
      headers: const {'User-Agent': _desktopUa},
      validateStatus: (code) => code != null && code < 500,
    ),
  );

  bool _prefsLoaded = false;
  Future<void>? _prefsLoadTask;
  LivePlaybackPolicy playbackPolicy = const LivePlaybackPolicy();
  List<LiveRoomInfo> favorites = [];
  String? _profile;
  String _bili='',_douyin='';
  String get biliCookie=>_profile==profileScope()?_bili:'';
  String get douyinCookie=>_profile==profileScope()?_douyin:'';
  Future<void> loadAccounts()async{
    final key=profileScope();
    if(key==_profile)return;
    if(!Platform.isAndroid||key.isEmpty){_profile=key;_bili=_douyin='';return;}
    Future<String> read(String site)async=>await _vault.invokeMethod<String>('read',{'scope':'$key\n$site'})??'';
    final data=await Future.wait([read('bilibili'),read('douyin')]);
    if(key!=profileScope())return;
    _profile=key;_bili=data.first;_douyin=data.last;
  }
  String _guestBuvid3 = '';
  String _guestTtwid = '';
  Future<String>? _biliBuvidTask;
  Future<String>? _douyinTtwidTask;
  String webdavUrl = '';
  String webdavDir = '/simple_live_app';
  String webdavUser = '';
  String webdavPass = '';

  // ============================================================
  //  同步描述符编解码
  // ============================================================

  /// 供 `play-remote(url: ...)` 广播的虚拟 https 描述符
  static String fakeUrl(LivePlatform platform, String roomId) =>
      'https://$fakeHost/${platform.id}/${roomId.trim()}';

  /// 供 `play-remote(quarkPath: ...)` 存档在房间快照里的紧凑描述符
  static String quarkDescriptor(LivePlatform platform, String roomId) =>
      'live://${platform.id}/${roomId.trim()}';

  /// 展示给房间的标题
  static String formatSyncTitle(LiveRoomInfo info) =>
      '📺 [${info.platform.label}] ${info.displayAnchor} · ${info.displayTitle}';

  /// 从 `https://live.syncwe/<platform>/<roomId>` 或 `live://<platform>/<roomId>` 解析直播目标
  static ({LivePlatform platform, String roomId})? parseDescriptor(
    String? raw,
  ) {
    final s = (raw ?? '').trim();
    if (s.isEmpty) return null;
    if (!s.contains(fakeHost) && !s.startsWith('live://')) return null;
    try {
      final uri = Uri.parse(s);
      if (s.startsWith('live://')) {
        final p = LivePlatform.fromId(uri.host);
        final segs = uri.pathSegments.where((e) => e.trim().isNotEmpty).toList();
        if (p == null || segs.isEmpty) return null;
        return (platform: p, roomId: segs.first.trim());
      }
      if (uri.host.toLowerCase() != fakeHost) return null;
      final segs = uri.pathSegments.where((e) => e.trim().isNotEmpty).toList();
      if (segs.length < 2) return null;
      final p = LivePlatform.fromId(segs[0]);
      final rid = segs[1].trim();
      if (p == null || rid.isEmpty) return null;
      return (platform: p, roomId: rid);
    } catch (_) {
      return null;
    }
  }

  static bool isLiveDescriptor(String? raw) => parseDescriptor(raw) != null;

  // ============================================================
  //  用户输入解析（房间号 / 直播间链接 / 分享短链口令）
  // ============================================================

  /// 从纯房间号、完整网页链接、或抖音/B站分享文本中解析平台与房间号。
  /// 若遇到 `v.douyin.com` / `b23.tv` 短链，会自动追踪一次跳转拿到真实房间号。
  Future<({LivePlatform platform, String roomId})?> parseUserInput(
    String raw, {
    LivePlatform? preferredPlatform,
  }) async {
    final text = raw.trim();
    if (text.isEmpty) return null;

    // 1. 先查同步描述符
    final desc = parseDescriptor(text);
    if (desc != null) return desc;

    // 2. 纯数字房间号（依赖用户当前选择的平台标签，默认 B站）
    if (RegExp(r'^\d{2,20}$').hasMatch(text)) {
      return (
        platform: preferredPlatform ?? LivePlatform.bilibili,
        roomId: text,
      );
    }

    // 3. 直接匹配标准直播间链接（B站 / 抖音 web_rid）
    final direct = _matchKnownLiveUrl(text);
    if (direct != null) return direct;

    // 3.5 直接匹配抖音 App 分享的 reflow / share/live 长 room_id，再换取永久 web_rid
    final directReflowId = matchDouyinReflowRoomId(text);
    if (directReflowId != null) {
      final webRid = await _douyinWebRidFromRoomId(directReflowId);
      return (
        platform: LivePlatform.douyin,
        roomId: webRid.isNotEmpty ? webRid : directReflowId,
      );
    }

    // 4. 从分享文案中抽 URL 并追踪短链跳转（v.douyin.com / b23.tv / 其他）
    final urlMatch = RegExp(r'https?://[^\s\u4e00-\u9fa5]+').firstMatch(text);
    if (urlMatch != null) {
      var extracted = urlMatch.group(0) ?? '';
      extracted = extracted.replaceAll(RegExp(r'[，。,;；)）\]】>》]+$'), '');
      final hitBeforeRedirect = _matchKnownLiveUrl(extracted);
      if (hitBeforeRedirect != null) return hitBeforeRedirect;

      final resolved = await _resolveShortUrl(extracted);
      if (resolved.isNotEmpty) {
        final hitAfter = _matchKnownLiveUrl(resolved);
        if (hitAfter != null) return hitAfter;

        final reflowAfter = matchDouyinReflowRoomId(resolved);
        if (reflowAfter != null) {
          final webRid = await _douyinWebRidFromRoomId(reflowAfter);
          return (
            platform: LivePlatform.douyin,
            roomId: webRid.isNotEmpty ? webRid : reflowAfter,
          );
        }
      }
    }

    return null;
  }

  /// 从抖音 App 分享链接（`webcast.amemv.com/douyin/webcast/reflow/<roomId>`、
  /// `iesdouyin.com/share/live/<roomId>`、`?room_id=<roomId>` 等）提取内部 room_id。
  static String? matchDouyinReflowRoomId(String text) {
    final pathMatch = RegExp(
      r'(?:webcast\.amemv\.com|iesdouyin\.com|live\.douyin\.com)[^\s]*?/(?:reflow|share/live|room)/(\d{10,22})',
      caseSensitive: false,
    ).firstMatch(text);
    if (pathMatch != null) {
      final id = pathMatch.group(1) ?? '';
      if (id.isNotEmpty) return id;
    }
    final queryMatch = RegExp(
      r'(?:webcast\.amemv\.com|iesdouyin\.com|live\.douyin\.com)[^\s]*?[?&]room_id=(\d{10,22})',
      caseSensitive: false,
    ).firstMatch(text);
    if (queryMatch != null) {
      final id = queryMatch.group(1) ?? '';
      if (id.isNotEmpty) return id;
    }
    return null;
  }

  static ({LivePlatform platform, String roomId})? _matchKnownLiveUrl(
    String text,
  ) {
    final bili = RegExp(
      r'live\.bilibili\.com/(?:h5/|blanc/)?(\d+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (bili != null) {
      final id = bili.group(1) ?? '';
      if (id.isNotEmpty) return (platform: LivePlatform.bilibili, roomId: id);
    }

    final douyinWeb = RegExp(
      r'(?:m\.)?live\.douyin\.com/(?:h5/)?(\d+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (douyinWeb != null) {
      final id = douyinWeb.group(1) ?? '';
      if (id.isNotEmpty) return (platform: LivePlatform.douyin, roomId: id);
    }

    final douyinWebRidParam = RegExp(
      r'(?:webcast\.amemv\.com|iesdouyin\.com|live\.douyin\.com)[^\s]*?[?&]web_rid=(\d+)',
      caseSensitive: false,
    ).firstMatch(text);
    if (douyinWebRidParam != null) {
      final id = douyinWebRidParam.group(1) ?? '';
      if (id.isNotEmpty) return (platform: LivePlatform.douyin, roomId: id);
    }

    return null;
  }

  /// 通过抖音 reflow 信息接口将一次性 19 位 `room_id` 换算为永久 `web_rid`（免 Cookie / 免签名）。
  Future<String> _douyinWebRidFromRoomId(String roomId) async {
    try {
      final resp = await _dio.get<dynamic>(
        'https://webcast.amemv.com/webcast/room/reflow/info/',
        queryParameters: {
          'type_id': 0,
          'live_id': 1,
          'room_id': roomId,
          'app_id': 1128,
        },
        options: Options(headers: const {
          'User-Agent':
              'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1',
        }),
      );
      final root = _asMap(resp.data);
      final room = _asMap(_asMap(root['data'])['room']);
      final owner = _asMap(room['owner']);
      final direct = (owner['web_rid'] ?? room['web_rid'] ?? '').toString().trim();
      if (RegExp(r'^\d+$').hasMatch(direct)) {
        Log.i('live', '抖音 room_id=$roomId → web_rid=$direct');
        return direct;
      }
      final raw = '${resp.data ?? ''}';
      final m = RegExp(r'"web_rid"\s*:\s*"?(\d+)"?').firstMatch(raw);
      if (m != null) {
        final v = m.group(1) ?? '';
        if (v.isNotEmpty) {
          Log.i('live', '抖音 room_id=$roomId → web_rid=$v');
          return v;
        }
      }
      Log.i('live', '抖音 reflow/info 未找到 web_rid room_id=$roomId len=${raw.length}');
    } catch (e) {
      Log.i('live', '抖音 reflow/info 异常 room_id=$roomId');
    }
    return '';
  }

  Future<String> _resolveShortUrl(String url) async {
    try {
      var cur = url;
      for (var hop = 0; hop < 6; hop++) {
        final resp = await _dio.get<String>(
          cur,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
            validateStatus: (s) => s != null && s < 500,
          ),
        );
        final loc = (resp.headers.value('location') ?? '').trim();
        if (loc.isEmpty) {
          // 有些抖音短链会把 webcast_rid / reflow room_id 放在 HTML canonical / script 里
          final body = resp.data ?? '';
          final bodyHit = _matchKnownLiveUrl(body);
          if (bodyHit != null) {
            return bodyHit.platform == LivePlatform.douyin
                ? 'https://live.douyin.com/${bodyHit.roomId}'
                : 'https://live.bilibili.com/${bodyHit.roomId}';
          }
          final webRid = RegExp(r'\\?"web_rid\\?"\s*:\s*\\?"(\d+)\\?"').firstMatch(body);
          if (webRid != null) {
            return 'https://live.douyin.com/${webRid.group(1)}';
          }
          final reflowHit = matchDouyinReflowRoomId(body);
          if (reflowHit != null) {
            return 'https://webcast.amemv.com/douyin/webcast/reflow/$reflowHit';
          }
          Log.i('live', '短链解析止步');
          return cur;
        }
        cur = Uri.parse(cur).resolve(loc).toString();
        Log.i('live', '短链跳转');
        if (_matchKnownLiveUrl(cur) != null ||
            matchDouyinReflowRoomId(cur) != null) {
          return cur;
        }
      }
      return cur;
    } catch (e) {
      Log.i('live', '短链跳转失败');
      return '';
    }
  }

  // ============================================================
  //  收藏与配置持久化
  // ============================================================

  Future<void> ensureLoaded() async {
    if (_prefsLoaded) return;
    await (_prefsLoadTask ??= _loadPreferences());
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      playbackPolicy = LivePlaybackPolicy(
        quality: LiveQualityPreference.values.firstWhere(
          (value) => value.name == prefs.getString('live_quality_preference_v1'),
          orElse: () => LiveQualityPreference.automatic,
        ),
        latency: LiveLatencyPreference.values.firstWhere(
          (value) => value.name == prefs.getString('live_latency_preference_v1'),
          orElse: () => LiveLatencyPreference.balanced,
        ),
      );
      _guestBuvid3 = (prefs.getString(_prefBiliBuvid3) ?? '').trim();
      _guestTtwid = (prefs.getString(_prefDouyinTtwid) ?? '').trim();
      webdavUrl = (prefs.getString(_prefDavUrl) ?? '').trim();
      final savedDir = (prefs.getString(_prefDavDir) ?? '').trim();
      webdavDir = savedDir.isEmpty ? '/simple_live_app' : savedDir;
      webdavUser = (prefs.getString(_prefDavUser) ?? '').trim();
      webdavPass = prefs.getString(_prefDavPass) ?? '';

      final rawFavs = prefs.getString(_prefFavs) ?? '';
      if (rawFavs.isNotEmpty) {
        final list = jsonDecode(rawFavs);
        if (list is List) {
          favorites = list
              .whereType<Map>()
              .map((e) =>
                  LiveRoomInfo.fromFavJson(Map<String, dynamic>.from(e)))
              .whereType<LiveRoomInfo>()
              .toList();
        }
      }
    } catch (e) {
      Log.i('live', '读取直播配置失败');
    } finally {
      _prefsLoaded = true;
    }
  }

  Future<void> _saveFavs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefFavs,
        jsonEncode(favorites.map((e) => e.toFavJson()).toList()),
      );
    } catch (_) {}
  }

  bool isFavorite(LivePlatform platform, String roomId) =>
      favorites.any((e) => e.platform == platform && e.roomId == roomId);

  Future<void> toggleFavorite(LiveRoomInfo info) async {
    await ensureLoaded();
    final idx = favorites.indexWhere(
      (e) => e.platform == info.platform && e.roomId == info.roomId,
    );
    if (idx >= 0) {
      favorites.removeAt(idx);
    } else {
      favorites.insert(0, info);
    }
    await _saveFavs();
  }

  Future<void> upsertFavoriteMeta(LiveRoomInfo info) async {
    await ensureLoaded();
    final idx = favorites.indexWhere(
      (e) => e.platform == info.platform && e.roomId == info.roomId,
    );
    if (idx >= 0) {
      favorites[idx] = info;
      await _saveFavs();
    }
  }

  Future<void> saveCookies({
    String? bilibili,
    String? douyin,
  }) async {
    final key=profileScope();
    if(Platform.isAndroid&&key.isEmpty)throw StateError('NO_ACCOUNT');
    await loadAccounts();
    Future<void> write(String site,String value)async{
      if(key!=profileScope())throw StateError('STALE_ACCOUNT');
      if(Platform.isAndroid)await _vault.invokeMethod<void>('write',{'scope':'$key\n$site','value':value});
      if(key!=profileScope())throw StateError('STALE_ACCOUNT');
    }
    if(bilibili!=null){await write('bilibili',bilibili.trim());_bili=bilibili.trim();}
    if(douyin!=null){await write('douyin',douyin.trim());_douyin=douyin.trim();}
  }

  /// 刷新全部收藏主播的实时开播状态（直播中排最前）。
  ///
  /// B站走 `getRoomBaseInfo` 单次批量接口（彻底避开 `-352` 并发风控）；
  /// 抖音走限流并发池（4 并发）防止触发高频封锁。
  Future<void> refreshFavoritesStatus() async {
    await ensureLoaded();
    if (favorites.isEmpty) return;

    final biliIds = favorites
        .where((e) => e.platform == LivePlatform.bilibili)
        .map((e) => e.roomId)
        .toSet()
        .toList();
    final biliMap = await _fetchBilibiliRoomsBatch(biliIds);

    final douyinTargets = favorites
        .where((e) => e.platform == LivePlatform.douyin)
        .map((e) => e.roomId)
        .toSet()
        .toList();
    final douyinMap = <String, LiveRoomInfo>{};
    const batchSize = 4;
    for (var i = 0; i < douyinTargets.length; i += batchSize) {
      final chunk = douyinTargets.skip(i).take(batchSize).toList();
      final resList = await Future.wait(chunk.map((rid) async {
        final d = await _fetchDouyinRoomData(rid);
        return d?.room;
      }));
      for (final r in resList) {
        if (r != null) douyinMap[r.roomId] = r;
      }
    }

    final updated = favorites.map((fav) {
      final fresh = fav.platform == LivePlatform.bilibili
          ? biliMap[fav.roomId]
          : douyinMap[fav.roomId];
      if (fresh == null) return fav;
      return LiveRoomInfo(
        platform: fresh.platform,
        roomId: fresh.roomId,
        realRoomId: fresh.realRoomId,
        title: fresh.title.isEmpty ? fav.title : fresh.title,
        anchorName: fresh.anchorName.isEmpty ? fav.anchorName : fresh.anchorName,
        anchorAvatar:
            fresh.anchorAvatar.isEmpty ? fav.anchorAvatar : fresh.anchorAvatar,
        cover: fresh.cover.isEmpty ? fav.cover : fresh.cover,
        areaName: fresh.areaName.isEmpty ? fav.areaName : fresh.areaName,
        online: fresh.online,
        living: fresh.living,
      );
    }).toList();

    updated.sort((a, b) {
      if (a.living != b.living) return a.living ? -1 : 1;
      return b.online.compareTo(a.online);
    });
    favorites = updated;
    await _saveFavs();
    final livingCnt = updated.where((e) => e.living).length;
    Log.i('live', '开播状态刷新完成：总计 ${updated.length}，正在直播 $livingCnt');
  }

  // ============================================================
  //  统一对上层接口：房间信息 / 搜索 / 取流
  // ============================================================

  Future<LiveRoomInfo?> fetchRoomInfo(
    LivePlatform platform,
    String roomId,
  ) async {
    await ensureLoaded();
    switch (platform) {
      case LivePlatform.bilibili:
        return _fetchBilibiliRoom(roomId);
      case LivePlatform.douyin:
        final res = await _fetchDouyinRoomData(roomId);
        return res?.room;
    }
  }

  /// 搜索直播间（B站支持关键词搜索；抖音可传房间号或链接）
  Future<List<LiveRoomInfo>> searchLiveRooms(
    LivePlatform platform,
    String keyword,
  ) async {
    await ensureLoaded();
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    if (platform == LivePlatform.bilibili) {
      return _searchBilibili(q);
    }
    // 抖音关键词搜索在无浏览器签名环境下易受限，先尝试短链/房间号直接解析
    final parsed = await parseUserInput(q, preferredPlatform: LivePlatform.douyin);
    if (parsed != null && parsed.platform == LivePlatform.douyin) {
      final info = await fetchRoomInfo(LivePlatform.douyin, parsed.roomId);
      return info == null ? const [] : [info];
    }
    return const [];
  }

  /// 保存当前设备的直播选档策略。
  Future<void> setPlaybackPolicy(LivePlaybackPolicy policy) async {
    await ensureLoaded();
    playbackPolicy = policy;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('live_quality_preference_v1', policy.quality.name);
    await prefs.setString('live_latency_preference_v1', policy.latency.name);
  }

  /// 获取某直播间的真实可播线路与清晰度列表。
  Future<LivePlayResult> resolvePlayStream(
    LivePlatform platform,
    String roomId, {
    String qualityKey = '',
  }) async {
    await ensureLoaded();
    final policy = playbackPolicy;
    final key = policy.requestedQuality(platform, qualityKey);
    final result = switch (platform) {
      LivePlatform.bilibili => await _resolveBilibiliPlay(roomId, qualityKey: key),
      LivePlatform.douyin => await _resolveDouyinPlay(roomId, qualityKey: key),
    };
    LiveQualityOption reorder(LiveQualityOption option) => LiveQualityOption(
      key: option.key, label: option.label,
      streams: policy.orderStreams(option.streams),
    );
    return LivePlayResult(
      room: result.room,
      qualities: result.qualities.map(reorder).toList(),
      activeQuality: result.activeQuality == null ? null : reorder(result.activeQuality!),
      error: result.error,
    );
  }

  // ============================================================
  //  B站直播解析
  // ============================================================

  Future<String> _effectiveBiliCookie() async {
    await loadAccounts();
    if (biliCookie.isNotEmpty) return biliCookie;
    if (_guestBuvid3.isNotEmpty) return 'buvid3=$_guestBuvid3';
    final existing = _biliBuvidTask;
    if (existing != null) return existing;
    final fut = () async {
      try {
        final resp = await _dio.get<dynamic>(
          'https://api.bilibili.com/x/frontend/finger/spi',
          options: Options(headers: const {'Referer': 'https://live.bilibili.com/'}),
        );
        final data = _asMap(resp.data)['data'];
        if (data is Map) {
          final b3 = (data['b_3'] ?? '').toString().trim();
          if (b3.isNotEmpty) {
            _guestBuvid3 = b3;
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString(_prefBiliBuvid3, b3);
            return 'buvid3=$b3';
          }
        }
      } catch (_) {}
      return '';
    }();
    _biliBuvidTask = fut;
    try {
      return await fut;
    } finally {
      if (identical(_biliBuvidTask, fut)) _biliBuvidTask = null;
    }
  }

  /// 批量查询 B站直播间基础状态（免 WBI、不触发 `getInfoByRoom` 的 `-352` 风控）
  Future<Map<String, LiveRoomInfo>> _fetchBilibiliRoomsBatch(
    List<String> roomIds,
  ) async {
    final result = <String, LiveRoomInfo>{};
    if (roomIds.isEmpty) return result;
    final cookie = await _effectiveBiliCookie();
    const chunkLimit = 25;
    for (var i = 0; i < roomIds.length; i += chunkLimit) {
      final chunk = roomIds.skip(i).take(chunkLimit).toList();
      try {
        final qs = chunk.map((id) => 'room_ids=${Uri.encodeQueryComponent(id)}').join('&');
        final resp = await _dio.get<dynamic>(
          'https://api.live.bilibili.com/xlive/web-room/v1/index/getRoomBaseInfo?req_biz=video&$qs',
          options: Options(headers: {
            'Referer': 'https://live.bilibili.com/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          }),
        );
        final root = _asMap(resp.data);
        if (root['code'] != 0) {
          Log.i('live', 'B站批量查状态失败');
          continue;
        }
        final byRoom = _asMap(_asMap(root['data'])['by_room_ids']);
        for (final reqId in chunk) {
          Map<String, dynamic>? item;
          if (byRoom[reqId] is Map) {
            item = Map<String, dynamic>.from(byRoom[reqId] as Map);
          } else {
            for (final v in byRoom.values) {
              if (v is Map &&
                  ('${v['room_id']}' == reqId || '${v['short_id']}' == reqId)) {
                item = Map<String, dynamic>.from(v);
                break;
              }
            }
          }
          if (item == null) continue;
          final realId = (item['room_id'] ?? reqId).toString();
          final cover = _fixScheme((item['cover'] ?? '').toString());
          result[reqId] = LiveRoomInfo(
            platform: LivePlatform.bilibili,
            roomId: reqId,
            realRoomId: realId,
            title: (item['title'] ?? '').toString(),
            anchorName: (item['uname'] ?? '').toString(),
            cover: cover,
            areaName: (item['area_name'] ?? '').toString(),
            online: _toInt(item['online']),
            living: _toInt(item['live_status']) == 1,
          );
        }
      } catch (e) {
        Log.i('live', 'B站批量请求异常');
      }
    }
    return result;
  }

  Future<LiveRoomInfo?> _fetchBilibiliRoom(String roomId) async {
    final rid = roomId.trim();
    if (rid.isEmpty) return null;
    // 优先用无 `-352` 风控的 `getRoomBaseInfo`
    final batch = await _fetchBilibiliRoomsBatch([rid]);
    if (batch[rid] != null) return batch[rid];

    try {
      final cookie = await _effectiveBiliCookie();
      final resp = await _dio.get<dynamic>(
        'https://api.live.bilibili.com/xlive/web-room/v1/index/getInfoByRoom',
        queryParameters: {'room_id': rid},
        options: Options(headers: {
          'Referer': 'https://live.bilibili.com/$rid',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        }),
      );
      final root = _asMap(resp.data);
      if (root['code'] != 0) {
        Log.i('live', 'B站房间信息失败');
        return null;
      }
      final data = _asMap(root['data']);
      final roomInfo = _asMap(data['room_info']);
      final anchorInfo = _asMap(_asMap(data['anchor_info'])['base_info']);
      final realId = (roomInfo['room_id'] ?? rid).toString();
      final cover = (roomInfo['user_cover'] ?? roomInfo['cover'] ?? '')
          .toString()
          .trim();
      final keyframe = (roomInfo['keyframe'] ?? '').toString().trim();
      return LiveRoomInfo(
        platform: LivePlatform.bilibili,
        roomId: rid,
        realRoomId: realId,
        title: (roomInfo['title'] ?? '').toString(),
        anchorName: (anchorInfo['uname'] ?? '').toString(),
        anchorAvatar: (anchorInfo['face'] ?? '').toString(),
        cover: cover.isNotEmpty ? cover : keyframe,
        areaName: (roomInfo['area_name'] ?? '').toString(),
        online: _toInt(roomInfo['online']),
        living: _toInt(roomInfo['live_status']) == 1,
      );
    } catch (e) {
      Log.i('live', 'B站房间请求异常($rid)');
      return null;
    }
  }

  Future<List<LiveRoomInfo>> _searchBilibili(String keyword) async {
    try {
      final cookie = await _effectiveBiliCookie();
      final resp = await _dio.get<dynamic>(
        'https://api.bilibili.com/x/web-interface/search/type',
        queryParameters: {
          'search_type': 'live',
          'keyword': keyword,
          'page': 1,
        },
        options: Options(headers: {
          'Referer': 'https://search.bilibili.com/',
          if (cookie.isNotEmpty) 'Cookie': cookie,
        }),
      );
      final root = _asMap(resp.data);
      if (root['code'] != 0) {
        Log.i('live', 'B站搜索失败');
        return const [];
      }
      final resultMap = _asMap(root['data'])['result'];
      final rawRooms =
          resultMap is Map ? (resultMap['live_room'] as List? ?? const []) : const [];
      final out = <LiveRoomInfo>[];
      for (final raw in rawRooms) {
        if (raw is! Map) continue;
        final m = Map<String, dynamic>.from(raw);
        final rid = (m['roomid'] ?? '').toString().trim();
        if (rid.isEmpty) continue;
        final title = _stripHtmlTags((m['title'] ?? '').toString());
        final uname = _stripHtmlTags((m['uname'] ?? '').toString());
        out.add(LiveRoomInfo(
          platform: LivePlatform.bilibili,
          roomId: rid,
          realRoomId: rid,
          title: title,
          anchorName: uname,
          anchorAvatar: _fixScheme((m['uface'] ?? '').toString()),
          cover: _fixScheme((m['cover'] ?? '').toString()),
          areaName: (m['cate_name'] ?? '').toString(),
          online: _toInt(m['online']),
          living: _toInt(m['live_status']) == 1,
        ));
      }
      return out;
    } catch (e) {
      Log.i('live', 'B站搜索异常');
      return const [];
    }
  }

  Future<LivePlayResult> _resolveBilibiliPlay(
    String roomId, {
    String qualityKey = '',
  }) async {
    final room = await _fetchBilibiliRoom(roomId) ??
        LiveRoomInfo(
          platform: LivePlatform.bilibili,
          roomId: roomId,
          realRoomId: roomId,
          title: 'B站直播间 $roomId',
          anchorName: 'B站 $roomId',
          living: true,
        );
    if (!room.living) {
      return LivePlayResult(
        room: room,
        qualities: const [],
        activeQuality: null,
        error: '主播当前未开播',
      );
    }

    final realId = room.realRoomId.isEmpty ? room.roomId : room.realRoomId;
    final wantQn = int.tryParse(qualityKey) ?? (biliCookie.isNotEmpty ? 10000 : 150);
    final cookie = await _effectiveBiliCookie();
    final playHeaders = <String, String>{
      'User-Agent': _desktopUa,
      'Referer': 'https://live.bilibili.com/$realId',
    };

    try {
      final resp = await _dio.get<dynamic>(
        'https://api.live.bilibili.com/xlive/web-room/v2/index/getRoomPlayInfo',
        queryParameters: {
          'room_id': realId,
          'protocol': '0,1',
          'format': '0,1,2',
          'codec': '0',
          'qn': wantQn,
          'platform': 'web',
          'ptype': 8,
        },
        options: Options(headers: {
          ...playHeaders,
          if (cookie.isNotEmpty) 'Cookie': cookie,
        }),
      );
      final root = _asMap(resp.data);
      if (root['code'] != 0) {
        return LivePlayResult(
          room: room,
          qualities: const [],
          activeQuality: null,
          error: (root['message'] ?? '获取 B站 直播流失败').toString(),
        );
      }

      final playUrl = _asMap(_asMap(_asMap(root['data'])['playurl_info'])['playurl']);
      final gQnDesc = (playUrl['g_qn_desc'] as List?) ?? const [];
      final qnDescMap = <int, String>{};
      for (final item in gQnDesc) {
        if (item is Map) {
          final qn = _toInt(item['qn']);
          final desc = (item['desc'] ?? '').toString().trim();
          if (qn > 0 && desc.isNotEmpty) qnDescMap[qn] = desc;
        }
      }

      // 从当前请求返回的 stream 中提取所有实际可用的播放线路（按 codec/format/url_info 拼装）
      final candidatesByQn = <int, List<LiveStreamCandidate>>{};
      int? returnedCurrentQn;
      final streams = (playUrl['stream'] as List?) ?? const [];
      for (final st in streams) {
        if (st is! Map) continue;
        final proto = (st['protocol_name'] ?? '').toString();
        final formats = (st['format'] as List?) ?? const [];
        for (final fmt in formats) {
          if (fmt is! Map) continue;
          final fmtName = (fmt['format_name'] ?? '').toString();
          final codecs = (fmt['codec'] as List?) ?? const [];
          for (final cdc in codecs) {
            if (cdc is! Map) continue;
            final curQn = _toInt(cdc['current_qn']);
            if (curQn > 0) returnedCurrentQn ??= curQn;
            final baseUrl = (cdc['base_url'] ?? '').toString();
            final urlInfos = (cdc['url_info'] as List?) ?? const [];
            if (baseUrl.isEmpty || urlInfos.isEmpty) continue;
            final targetQn = curQn > 0 ? curQn : wantQn;
            final list = candidatesByQn.putIfAbsent(targetQn, () => []);
            for (final ui in urlInfos) {
              if (ui is! Map) continue;
              final host = (ui['host'] ?? '').toString();
              final extra = (ui['extra'] ?? '').toString();
              if (host.isEmpty) continue;
              list.add(LiveStreamCandidate(
                url: '$host$baseUrl$extra',
                headers: playHeaders,
                format: proto == 'http_hls' ? 'hls' : 'flv',
                label: '$fmtName (${list.length + 1})',
              ));
            }
          }
        }
      }

      // 构建清晰度列表：高画质排前，当前返回的真实流绑定到对应 qn 上，其它清晰度切换时按 qn 再请求
      final allQns = qnDescMap.keys.toList()..sort((a, b) => b.compareTo(a));
      final curKeyQn = returnedCurrentQn ?? wantQn;
      if (!allQns.contains(curKeyQn) && candidatesByQn.containsKey(curKeyQn)) {
        allQns.insert(0, curKeyQn);
      }

      // 对 B站 来说：优先用 http_stream (flv) / http_hls，排在前面便于秒开
      final activeStreams = candidatesByQn[curKeyQn] ??
          candidatesByQn.values.expand((e) => e).toList();
      activeStreams.sort((a, b) {
        if (a.format == b.format) return 0;
        return a.format == 'hls' ? -1 : 1;
      });

      final qualities = allQns
          .map((qn) => LiveQualityOption(
                key: '$qn',
                label: qnDescMap[qn] ?? '画质 $qn',
                streams: qn == curKeyQn ? activeStreams : const [],
              ))
          .toList();

      LiveQualityOption? active;
      for (final q in qualities) {
        if (q.key == '$curKeyQn' && q.streams.isNotEmpty) {
          active = q;
          break;
        }
      }
      active ??= activeStreams.isNotEmpty
          ? LiveQualityOption(
              key: '$curKeyQn',
              label: qnDescMap[curKeyQn] ?? '默认',
              streams: activeStreams,
            )
          : null;

      Log.i('live',
          'B站取流 room=$realId qn=$curKeyQn lines=${activeStreams.length} living=${room.living}');

      return LivePlayResult(
        room: room,
        qualities: qualities,
        activeQuality: active,
        error: active == null ? '未获取到 B站 播放线路' : '',
      );
    } catch (e) {
      Log.i('live', 'B站取流异常($realId)');
      return LivePlayResult(
        room: room,
        qualities: const [],
        activeQuality: null,
        error: '获取直播流失败：$e',
      );
    }
  }

  // ============================================================
  //  抖音直播解析（无需用户配 Cookie，自动取 ttwid，也支持粘贴自定义 Cookie）
  // ============================================================

  Future<String> _effectiveDouyinCookie({bool forceRefresh = false}) async {
    await loadAccounts();
    if (douyinCookie.isNotEmpty && !forceRefresh) return douyinCookie;
    if (!forceRefresh && _guestTtwid.isNotEmpty) return 'ttwid=$_guestTtwid';
    final existing = _douyinTtwidTask;
    if (existing != null) return existing;
    final fut = () async {
      Future<String> saveTtwid(String v) async {
        _guestTtwid = v;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefDouyinTtwid, v);
        Log.i('live', '抖音已自动获取访客 ttwid');
        return 'ttwid=$v';
      }

      try {
        final resp = await _dio.get<String>(
          'https://live.douyin.com/',
          options: Options(
            responseType: ResponseType.plain,
            headers: const {
              'Accept':
                  'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            },
          ),
        );
        final setCookies = resp.headers.map['set-cookie'] ?? const [];
        for (final raw in setCookies) {
          final m = RegExp(r'ttwid=([^;,\s]+)').firstMatch(raw);
          if (m != null) {
            final v = (m.group(1) ?? '').trim();
            if (v.isNotEmpty) return await saveTtwid(v);
          }
        }
      } catch (e) {
        Log.i('live', '抖音获取首页 ttwid 异常');
      }

      // 兜底：若 live.douyin.com 首页未下发 Set-Cookie，向 ttwid 注册接口申请访客票据
      try {
        final resp = await _dio.post<dynamic>(
          'https://ttwid.bytedance.com/ttwid/union/register/',
          data: {
            'region': 'cn',
            'aid': 6383,
            'needFid': false,
            'service': 'www.ixigua.com',
            'migrate_info': {'ticket': '', 'source': 'node'},
            'cbUrlProtocol': 'https',
            'union': true,
          },
          options: Options(contentType: Headers.jsonContentType),
        );
        final setCookies = resp.headers.map['set-cookie'] ?? const [];
        for (final raw in setCookies) {
          final m = RegExp(r'ttwid=([^;,\s]+)').firstMatch(raw);
          if (m != null) {
            final v = (m.group(1) ?? '').trim();
            if (v.isNotEmpty) return await saveTtwid(v);
          }
        }
      } catch (e) {
        Log.i('live', '抖音兜底获取 ttwid 异常');
      }
      return '';
    }();
    _douyinTtwidTask = fut;
    try {
      return await fut;
    } finally {
      if (identical(_douyinTtwidTask, fut)) _douyinTtwidTask = null;
    }
  }

  Future<Response<dynamic>> _requestDouyinWebEnter(
    String rid,
    String cookie,
  ) {
    return _dio.get<dynamic>(
      'https://live.douyin.com/webcast/room/web/enter/',
      queryParameters: {
        'aid': 6383,
        'app_name': 'douyin_web',
        'live_id': 1,
        'device_platform': 'web',
        'enter_from': 'web_live',
        'cookie_enabled': 'true',
        'screen_width': 1920,
        'screen_height': 1080,
        'browser_language': 'zh-CN',
        'browser_platform': 'Win32',
        'browser_name': 'Chrome',
        'browser_version': '131.0.0.0',
        'web_rid': rid,
      },
      options: Options(headers: {
        'Referer': 'https://live.douyin.com/$rid',
        if (cookie.isNotEmpty) 'Cookie': cookie,
      }),
    );
  }

  Future<({LiveRoomInfo room, Map<String, dynamic> streamUrl})?>
      _fetchDouyinRoomData(String webRid) async {
    var rid = webRid.trim();
    if (rid.isEmpty) return null;
    try {
      // 若传入的是 16~22 位一次性 room_id（而非 10~12 位永久 web_rid），先换算成 web_rid
      if (rid.length >= 16 && RegExp(r'^\d+$').hasMatch(rid)) {
        final mapped = await _douyinWebRidFromRoomId(rid);
        if (mapped.isNotEmpty) rid = mapped;
      }
      var cookie = await _effectiveDouyinCookie();
      var resp = await _requestDouyinWebEnter(rid, cookie);
      var root = _asMap(resp.data);

      // 若缓存的访客 ttwid 已过期或为空，导致 web/enter 返回空包，强制刷新一次 ttwid 后重试
      if (root.isEmpty && douyinCookie.isEmpty) {
        final refreshed = await _effectiveDouyinCookie(forceRefresh: true);
        if (refreshed.isNotEmpty && refreshed != cookie) {
          cookie = refreshed;
          resp = await _requestDouyinWebEnter(rid, cookie);
          root = _asMap(resp.data);
        }
      }

      final dataWrap = _asMap(root['data']);
      final list = dataWrap['data'];
      Map<String, dynamic> roomJson = {};
      if (list is List && list.isNotEmpty && list.first is Map) {
        roomJson = Map<String, dynamic>.from(list.first as Map);
      }

      // 兜底：若 web/enter 未返回有效房间对象，从 live.douyin.com/$rid HTML 括号配平提取
      if (roomJson.isEmpty) {
        final htmlRoom = await _fetchDouyinRoomFromHtml(rid, cookie);
        if (htmlRoom != null) {
          roomJson = htmlRoom;
        }
      }

      if (roomJson.isEmpty) {
        final rawLen = '${resp.data ?? ''}'.length;
        Log.i('live',
            '抖音房间数据为空 web_rid=$rid webStatus=${resp.statusCode} webLen=$rawLen');
        return null;
      }

      final owner = _asMap(roomJson['owner']);
      final userFallback = _asMap(dataWrap['user']);
      final nickname = (owner['nickname'] ??
              userFallback['nickname'] ??
              '抖音主播 $rid')
          .toString();
      final avatar = _firstUrlFromThumb(owner['avatar_thumb']) ??
          _firstUrlFromThumb(userFallback['avatar_thumb']) ??
          '';
      final cover = _firstUrlFromThumb(roomJson['cover']) ?? '';
      final streamUrl = _asMap(roomJson['stream_url']);
      final status = _toInt(roomJson['status']);
      final living = status == 2 && streamUrl.isNotEmpty;
      final realId = (roomJson['id_str'] ?? roomJson['id'] ?? rid).toString();
      final stats = _asMap(roomJson['room_view_stats']);
      final viewCount = _toInt(stats['display_value']);

      return (
        room: LiveRoomInfo(
          platform: LivePlatform.douyin,
          roomId: rid,
          realRoomId: realId,
          title: (roomJson['title'] ?? '').toString(),
          anchorName: nickname,
          anchorAvatar: avatar,
          cover: cover,
          areaName: '抖音直播',
          online: viewCount,
          living: living,
        ),
        streamUrl: streamUrl,
      );
    } catch (e) {
      Log.i('live', '抖音房间解析异常($rid)');
      return null;
    }
  }

  /// 网页 hydration 兜底：从 `https://live.douyin.com/$rid` HTML 内嵌脚本里
  /// 按花括号配平提取完整 `room` / `stream_url` JSON。
  Future<Map<String, dynamic>?> _fetchDouyinRoomFromHtml(
    String rid,
    String cookie,
  ) async {
    try {
      final resp = await _dio.get<String>(
        'https://live.douyin.com/$rid',
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            'Referer': 'https://live.douyin.com/',
            if (cookie.isNotEmpty) 'Cookie': cookie,
          },
        ),
      );
      final html = resp.data ?? '';
      if (html.isEmpty) return null;
      return parseDouyinRoomFromHtml(html, rid);
    } catch (e) {
      Log.i('live', '抖音 HTML 兜底失败($rid)');
      return null;
    }
  }

  /// 纯解析方法（便于单测）：从抖音直播间 HTML 文本中用花括号配平完整解析
  /// `stream_url` 与房间元信息（解决老版正则被嵌套 `}}` 截断导致 FormatException 的问题）。
  static Map<String, dynamic>? parseDouyinRoomFromHtml(
    String html,
    String rid,
  ) {
    // 优先尝试完整 `\"roomInfo\":{\"room\":{...}}`
    for (final marker in const [
      r'\"roomInfo\":{\"room\":{',
      '"roomInfo":{"room":{',
    ]) {
      var searchFrom = 0;
      while (true) {
        final idx = html.indexOf(marker, searchFrom);
        if (idx < 0) break;
        final bracePos = idx + marker.length - 1;
        final obj = _extractBalancedJsonAt(
          html,
          bracePos,
          escapedQuotes: marker.startsWith(r'\"'),
        );
        if (obj != null && obj['stream_url'] is Map) {
          return obj;
        }
        searchFrom = bracePos + 1;
      }
    }

    // 退一步仅提取完整的 `\"stream_url\":{...}` + 邻近标题/主播名
    for (final marker in const [r'\"stream_url\":{', '"stream_url":{']) {
      var searchFrom = 0;
      while (true) {
        final idx = html.indexOf(marker, searchFrom);
        if (idx < 0) break;
        final bracePos = idx + marker.length - 1;
        final streamObj = _extractBalancedJsonAt(
          html,
          bracePos,
          escapedQuotes: marker.startsWith(r'\"'),
        );
        if (streamObj != null &&
            (streamObj['flv_pull_url'] is Map ||
                streamObj['hls_pull_url_map'] is Map)) {
          final ctxStart = (idx - 1200).clamp(0, html.length);
          final ctxEnd = (idx + 2000).clamp(0, html.length);
          final around = html.substring(ctxStart, ctxEnd);
          final titleMatch =
              RegExp(r'\\?"title\\?"\s*:\s*\\?"([^\\"]+)\\?"').firstMatch(around);
          final nickMatch =
              RegExp(r'\\?"nickname\\?"\s*:\s*\\?"([^\\"]+)\\?"').firstMatch(around);
          final idMatch =
              RegExp(r'\\?"id_str\\?"\s*:\s*\\?"(\d+)\\?"').firstMatch(around);
          final coverMatch = RegExp(
            r'\\?"cover\\?"\s*:\s*\{\\?"url_list\\?"\s*:\s*\[\\?"([^\\"]+)\\?"',
          ).firstMatch(around);
          return {
            'status': 2,
            if (idMatch != null) 'id_str': idMatch.group(1),
            'title': _unescapeDouyinField(titleMatch?.group(1) ?? '抖音直播 $rid'),
            if (coverMatch != null)
              'cover': {
                'url_list': [_unescapeDouyinField(coverMatch.group(1)!)]
              },
            'owner': {
              'nickname':
                  _unescapeDouyinField(nickMatch?.group(1) ?? '抖音主播 $rid'),
            },
            'stream_url': streamObj,
          };
        }
        searchFrom = bracePos + 1;
      }
    }
    return null;
  }

  static String _unescapeDouyinField(String raw) =>
      raw.replaceAll(r'\u0026', '&').replaceAll(r'\/', '/');

  static final RegExp _reJsEscape = RegExp(r'\\(.)');

  static String _unescapeJsStringLayer(String raw) {
    return raw.replaceAllMapped(_reJsEscape, (m) {
      final g = m.group(1)!;
      switch (g) {
        case '"':
          return '"';
        case r'\':
          return r'\';
        case '/':
          return '/';
        case 'n':
        case 'r':
        case 't':
          return ' ';
        default:
          return '\\$g';
      }
    });
  }

  static Map<String, dynamic>? _extractBalancedJsonAt(
    String text,
    int braceStart, {
    required bool escapedQuotes,
  }) {
    if (braceStart < 0 || braceStart >= text.length || text[braceStart] != '{') {
      return null;
    }
    var depth = 0;
    var inString = false;
    final limit = (braceStart + 120000).clamp(0, text.length);

    for (var i = braceStart; i < limit; i++) {
      final ch = text.codeUnitAt(i);
      if (escapedQuotes) {
        // Next.js Flight 字符串字面量里：
        //   bsCount % 4 == 1 (如 \" 或 \\\\\") -> JSON 引号边界（反转义后前导偶数个反斜杠）
        //   bsCount % 4 == 3 (如 \\\")       -> 内嵌 JSON 字符串里的转义引号
        if (ch == 0x5C /* \ */ && i + 1 < limit) {
          var bsCount = 1;
          while (i + bsCount < limit && text.codeUnitAt(i + bsCount) == 0x5C) {
            bsCount++;
          }
          final afterPos = i + bsCount;
          final afterCh = afterPos < limit ? text.codeUnitAt(afterPos) : -1;
          if (afterCh == 0x22 /* " */) {
            if (bsCount % 4 == 1) {
              inString = !inString;
            }
            i = afterPos;
            continue;
          }
          i = bsCount.isOdd ? afterPos : afterPos - 1;
          continue;
        }
      } else {
        if (ch == 0x5C && inString) {
          i++;
          continue;
        }
        if (ch == 0x22) {
          inString = !inString;
          continue;
        }
      }

      if (inString) continue;
      if (ch == 0x7B /* { */) {
        depth++;
      } else if (ch == 0x7D /* } */) {
        depth--;
        if (depth == 0) {
          var slice = text.substring(braceStart, i + 1);
          if (escapedQuotes) {
            slice = _unescapeJsStringLayer(slice);
          }
          try {
            final dec = jsonDecode(slice);
            if (dec is Map) return Map<String, dynamic>.from(dec);
          } catch (_) {
            return null;
          }
          return null;
        }
      }
    }
    return null;
  }

  Future<LivePlayResult> _resolveDouyinPlay(
    String webRid, {
    String qualityKey = '',
  }) async {
    final data = await _fetchDouyinRoomData(webRid);
    if (data == null) {
      return LivePlayResult(
        room: LiveRoomInfo(
          platform: LivePlatform.douyin,
          roomId: webRid,
          title: '抖音直播 $webRid',
          anchorName: '抖音 $webRid',
          living: false,
        ),
        qualities: const [],
        activeQuality: null,
        error: '取不到抖音直播间信息，可点右上角「Cookie设置」粘贴网页 Cookie 后重试',
      );
    }

    final room = data.room;
    if (!room.living) {
      Log.i('live', '抖音未开播 webRid=$webRid anchor=${room.anchorName}');
      return LivePlayResult(
        room: room,
        qualities: const [],
        activeQuality: null,
        error: '主播当前未开播',
      );
    }

    final su = data.streamUrl;
    final hlsMap = _asMap(su['hls_pull_url_map']);
    final flvMap = _asMap(su['flv_pull_url']);
    final playHeaders = <String, String>{
      'User-Agent': _desktopUa,
      'Referer': 'https://live.douyin.com/',
    };

    const order = <(String key, String label)>[
      ('ORIGIN', '原画'),
      ('FULL_HD1', '超清'),
      ('HD1', '高清'),
      ('SD1', '标清'),
      ('SD2', '流畅'),
    ];

    final qualities = <LiveQualityOption>[];
    final seenKeys = <String>{};

    void addKey(String key, String label) {
      if (!seenKeys.add(key)) return;
      final streams = <LiveStreamCandidate>[];
      final hlsUrl = (hlsMap[key] ?? '').toString().trim();
      final flvUrl = (flvMap[key] ?? '').toString().trim();
      if (hlsUrl.isNotEmpty) {
        streams.add(LiveStreamCandidate(
          url: hlsUrl,
          headers: playHeaders,
          format: 'hls',
          label: '$label HLS',
        ));
      }
      if (flvUrl.isNotEmpty) {
        streams.add(LiveStreamCandidate(
          url: flvUrl,
          headers: playHeaders,
          format: 'flv',
          label: '$label FLV',
        ));
      }
      if (streams.isNotEmpty) {
        qualities.add(LiveQualityOption(
          key: key,
          label: label,
          streams: streams,
        ));
      }
    }

    for (final (k, lbl) in order) {
      addKey(k, lbl);
    }
    for (final k in {...hlsMap.keys, ...flvMap.keys}) {
      addKey(k, k);
    }

    // 兜底单链
    if (qualities.isEmpty) {
      final fallback = <LiveStreamCandidate>[];
      final hls = (su['hls_pull_url'] ?? '').toString().trim();
      final rtmp = (su['rtmp_pull_url'] ?? '').toString().trim();
      if (hls.isNotEmpty) {
        fallback.add(LiveStreamCandidate(
          url: hls,
          headers: playHeaders,
          format: 'hls',
          label: '默认 HLS',
        ));
      }
      if (rtmp.isNotEmpty) {
        fallback.add(LiveStreamCandidate(
          url: rtmp,
          headers: playHeaders,
          format: 'flv',
          label: '默认 FLV',
        ));
      }
      if (fallback.isNotEmpty) {
        qualities.add(LiveQualityOption(
          key: 'DEFAULT',
          label: '默认',
          streams: fallback,
        ));
      }
    }

    LiveQualityOption? active;
    if (qualityKey.isNotEmpty) {
      for (final q in qualities) {
        if (q.key == qualityKey) {
          active = q;
          break;
        }
      }
    }
    if (active == null && qualityKey == 'SD1' && qualities.isNotEmpty) {
      active = qualities.last;
    }
    active ??= qualities.isNotEmpty ? qualities.first : null;

    Log.i('live',
        '抖音取流 webRid=$webRid qualities=${qualities.length} active=${active?.key}');

    return LivePlayResult(
      room: room,
      qualities: qualities,
      activeQuality: active,
      error: active == null ? '未获取到抖音播放线路' : '',
    );
  }

  // ============================================================
  //  小工具
  // ============================================================

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    if (raw is String && raw.trim().isNotEmpty) {
      try {
        final d = jsonDecode(raw);
        if (d is Map) return Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    return {};
  }

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse('${v ?? ''}') ?? 0;
  }

  static String? _firstUrlFromThumb(dynamic raw) {
    if (raw is! Map) return null;
    final list = raw['url_list'];
    if (list is List && list.isNotEmpty) {
      final s = list.first.toString().trim();
      return s.isEmpty ? null : s;
    }
    return null;
  }

  static String _stripHtmlTags(String s) =>
      s.replaceAll(RegExp(r'<[^>]+>'), '').trim();

  static String _fixScheme(String s) {
    final t = s.trim();
    if (t.startsWith('//')) return 'https:$t';
    return t;
  }

  // ============================================================
  //  Simple Live WebDAV 同步（只导入 B站 + 抖音关注）
  // ============================================================

  Future<void> saveWebDavConfig({
    required String url,
    required String dir,
    required String user,
    required String pass,
  }) async {
    await ensureLoaded();
    webdavUrl = url.trim();
    webdavDir = dir.trim().isEmpty ? '/simple_live_app' : dir.trim();
    webdavUser = user.trim();
    webdavPass = pass;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefDavUrl, webdavUrl);
    await prefs.setString(_prefDavDir, webdavDir);
    await prefs.setString(_prefDavUser, webdavUser);
    await prefs.setString(_prefDavPass, webdavPass);
  }

  /// 连接 WebDAV（坚果云 / OpenList / AList 等），拉取 Simple Live 的关注备份，
  /// 并仅导入 `bilibili` 和 `douyin` 的主播（其它平台自动跳过并统计提示）。
  Future<({LiveImportSummary? summary, String error})> syncFromSimpleLiveWebDav({
    String? url,
    String? dir,
    String? user,
    String? pass,
  }) async {
    await ensureLoaded();
    final rawUrl = (url ?? webdavUrl).trim();
    final rawDir = (dir ?? webdavDir).trim();
    final rawUser = (user ?? webdavUser).trim();
    final rawPass = pass ?? webdavPass;
    if (rawUrl.isEmpty) {
      return (summary: null, error: '请先填写 WebDAV 地址');
    }

    await saveWebDavConfig(
      url: rawUrl,
      dir: rawDir,
      user: rawUser,
      pass: rawPass,
    );

    final headers = <String, String>{};
    if (rawUser.isNotEmpty || rawPass.isNotEmpty) {
      final token = base64Encode(utf8.encode('$rawUser:$rawPass'));
      headers['Authorization'] = 'Basic $token';
    }

    try {
      final lowUrl = rawUrl.toLowerCase();
      // 若用户直接填了备份文件直链（.json 或 .zip），直接下载解析
      if (lowUrl.endsWith('.json') || lowUrl.endsWith('.zip')) {
        final got = await _downloadWebDavBytes(rawUrl, headers);
        if (got.error.isNotEmpty) return (summary: null, error: got.error);
        return await importFromSimpleLiveBytes(
          got.bytes!,
          filename: rawUrl.split('/').last,
        );
      }

      // 组合待尝试目录列表（用户目录 + 若 url 已带目录则直接搜该目录）
      final dirCandidates = <String>[];
      final cleanedBase = rawUrl.replaceAll(RegExp(r'/+$'), '');
      final normSub = rawDir.replaceAll(RegExp(r'^/+|/+$'), '');
      if (normSub.isNotEmpty &&
          !cleanedBase.toLowerCase().endsWith('/${normSub.toLowerCase()}')) {
        dirCandidates.add('$cleanedBase/$normSub');
      }
      dirCandidates.add(cleanedBase);

      final discoveredFiles = <String>[];
      String lastAuthErr = '';

      for (final baseDir in dirCandidates) {
        final propResp = await _dio.request<String>(
          '$baseDir/',
          options: Options(
            method: 'PROPFIND',
            responseType: ResponseType.plain,
            headers: {
              ...headers,
              'Depth': '1',
              'Content-Type': 'application/xml; charset=utf-8',
            },
            validateStatus: (c) => c != null && c < 600,
          ),
        );
        if (propResp.statusCode == 401 || propResp.statusCode == 403) {
          lastAuthErr = 'WebDAV 账号或密码验证失败（HTTP ${propResp.statusCode}）';
          continue;
        }
        if ((propResp.statusCode ?? 500) >= 200 &&
            (propResp.statusCode ?? 500) < 300) {
          final hrefs = _extractDavHrefs(propResp.data ?? '', baseDir);
          for (final h in hrefs) {
            final lower = h.toLowerCase();
            if (lower.endsWith('follow.json') ||
                lower.endsWith('simple_live_profile.json') ||
                lower.endsWith('simple_live_config.json') ||
                lower.endsWith('blocked_word.json') ||
                lower.endsWith('shield_list.json') ||
                lower.endsWith('.zip')) {
              if (!discoveredFiles.contains(h)) discoveredFiles.add(h);
            }
          }
        }
        // 兜底：部分 WebDAV 服务不允许 PROPFIND 或返回相对路径不同，顺便直接试常见文件名
        for (final name in const [
          'backup.zip',
          'simple_live_backup.zip',
          'simple_live_profile.json',
          'follow.json',
          'SimpleLive_blocked_word.json',
        ]) {
          final u = '$baseDir/$name';
          if (!discoveredFiles.contains(u)) discoveredFiles.add(u);
        }
      }

      if (lastAuthErr.isNotEmpty && discoveredFiles.isEmpty) {
        return (summary: null, error: lastAuthErr);
      }

      // 优先尝试最可能包含完整数据（关注+屏蔽词）的备份文件
      discoveredFiles.sort((a, b) => _davPriority(a).compareTo(_davPriority(b)));

      LiveImportSummary? primary;
      for (final fileUrl in discoveredFiles) {
        final got = await _downloadWebDavBytes(fileUrl, headers);
        if (got.bytes == null || got.bytes!.isEmpty) continue;
        final res = await importFromSimpleLiveBytes(
          got.bytes!,
          filename: fileUrl.split('/').last,
        );
        if (res.summary != null) {
          primary = res.summary;
          break;
        }
      }

      // 若主文件未含屏蔽词（如单独的 follow.json），顺带再拉一次独立的 SimpleLive_blocked_word.json
      if (primary != null && primary.shieldWordsTotal == 0) {
        final base = primary;
        for (final fileUrl in discoveredFiles) {
          final low = fileUrl.toLowerCase();
          if (!low.endsWith('blocked_word.json') &&
              !low.endsWith('shield_list.json')) {
            continue;
          }
          final got = await _downloadWebDavBytes(fileUrl, headers);
          if (got.bytes == null || got.bytes!.isEmpty) continue;
          final extraWords = extractShieldWordsFromBackupBytes(got.bytes!);
          if (extraWords.isNotEmpty) {
            final addedW = await LiveDanmakuPrefs.I.addShieldWords(extraWords);
            primary = LiveImportSummary(
              added: base.added,
              updated: base.updated,
              biliCount: base.biliCount,
              douyinCount: base.douyinCount,
              skippedOther: base.skippedOther,
              cookiesImported: base.cookiesImported,
              shieldWordsAdded: addedW,
              shieldWordsTotal: extraWords.length,
              sourceName: base.sourceName,
            );
            break;
          }
        }
      }

      if (primary != null) {
        return (summary: primary, error: '');
      }

      return (
        summary: null,
        error: lastAuthErr.isNotEmpty
            ? lastAuthErr
            : '在 WebDAV 目录中没有找到 Simple Live 的备份文件（backup.zip / simple_live_profile.json / follow.json）',
      );
    } catch (e) {
      Log.i('live', 'WebDAV 同步异常');
      return (summary: null, error: '连接 WebDAV 失败：$e');
    }
  }

  static int _davPriority(String url) {
    final l = url.toLowerCase();
    if (l.endsWith('simple_live_profile.json')) return 0;
    if (l.endsWith('follow.json')) return 1;
    if (l.endsWith('simple_live_backup.zip')) return 2;
    if (l.endsWith('backup.zip')) return 3;
    if (l.endsWith('.zip')) return 4;
    return 5;
  }

  Future<({Uint8List? bytes, String error})> _downloadWebDavBytes(
    String url,
    Map<String, String> headers,
  ) async {
    try {
      final resp = await _dio.get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: headers,
          validateStatus: (c) => c != null && c < 600,
        ),
      );
      if (resp.statusCode == 401 || resp.statusCode == 403) {
        return (bytes: null, error: 'WebDAV 鉴权失败（HTTP ${resp.statusCode}）');
      }
      if ((resp.statusCode ?? 500) < 200 || (resp.statusCode ?? 500) >= 300) {
        return (bytes: null, error: 'HTTP ${resp.statusCode}');
      }
      final raw = resp.data;
      if (raw == null || raw.isEmpty) {
        return (bytes: null, error: '空文件');
      }
      return (bytes: Uint8List.fromList(raw), error: '');
    } catch (e) {
      return (bytes: null, error: '$e');
    }
  }

  static List<String> _extractDavHrefs(String xml, String baseUrl) {
    final out = <String>[];
    final baseUri = Uri.tryParse('$baseUrl/');
    if (baseUri == null) return out;
    final matches = RegExp(
      r'<(?:[A-Za-z0-9_]+:)?href[^>]*>([^<]+)</(?:[A-Za-z0-9_]+:)?href>',
      caseSensitive: false,
    ).allMatches(xml);
    for (final m in matches) {
      final rawHref = (m.group(1) ?? '').trim();
      if (rawHref.isEmpty || rawHref.endsWith('/')) continue;
      final resolved = baseUri.resolve(rawHref).toString();
      if (!out.contains(resolved)) out.add(resolved);
    }
    return out;
  }

  /// 解析 Simple Live 的 JSON 或 ZIP 备份字节，仅导入 B站 & 抖音主播并持久化收藏。
  /// 仅迁入关注和屏蔽词，已有本机凭据保持原值。
  Future<({LiveImportSummary? summary, String error})>
      importFromSimpleLiveBytes(
    Uint8List bytes, {
    String filename = '',
  }) async {
    await ensureLoaded();
    await LiveDanmakuPrefs.I.ensureLoaded();

    final foundShields = extractShieldWordsFromBackupBytes(bytes);
    var shieldWordsAdded = 0;
    if (foundShields.isNotEmpty) {
      shieldWordsAdded = await LiveDanmakuPrefs.I.addShieldWords(foundShields);
      Log.i('live',
          '从 Simple Live 备份同步屏蔽词 total=${foundShields.length} added=$shieldWordsAdded');
    }

    const cookiesImported = false;

    final parsed = parseSimpleLiveFollowBytes(bytes);
    final hasFollows = parsed.rooms.isNotEmpty || parsed.skippedOther > 0;
    if (!hasFollows) {
      // 允许单独导入 SimpleLive_blocked_word.json（只有屏蔽词、无关注列表）
      if (foundShields.isNotEmpty) {
        return (
          summary: LiveImportSummary(
            added: 0,
            updated: 0,
            biliCount: 0,
            douyinCount: 0,
            skippedOther: 0,
            cookiesImported: cookiesImported,
            shieldWordsAdded: shieldWordsAdded,
            shieldWordsTotal: foundShields.length,
            sourceName: filename,
          ),
          error: '',
        );
      }
      if (parsed.error.isNotEmpty) {
        return (summary: null, error: parsed.error);
      }
      return (summary: null, error: '备份文件中没有发现任何关注主播或屏蔽词');
    }

    final merged = await _mergeImportedFavorites(
      parsed.rooms,
      biliCount: parsed.biliCount,
      douyinCount: parsed.douyinCount,
      skippedOther: parsed.skippedOther,
      cookiesImported: cookiesImported,
      shieldWordsAdded: shieldWordsAdded,
      shieldWordsTotal: foundShields.length,
      sourceName: filename,
    );
    return (summary: merged, error: '');
  }

  /// 从 Simple Live 的 JSON 或 ZIP 备份中提取弹幕屏蔽词列表。
  ///
  /// 兼容格式：
  ///   · `backup.zip` 中的 `SimpleLive_blocked_word.json`（`{"data": ["词1", "/regex/"]}`）；
  ///   · 独立的 `SimpleLive_blocked_word.json` 或纯字符串数组 `["词1", "词2"]`；
  ///   · 含 `shieldList` / `shieldWords` / `blockedWords` / `blocked_word` 字段的配置 JSON。
  static List<String> extractShieldWordsFromBackupBytes(Uint8List bytes) {
    final entries = <({String name, String content})>[];
    if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      entries.addAll(_extractAllJsonEntriesFromZip(bytes));
    } else {
      try {
        entries.add((name: '', content: utf8.decode(bytes)));
      } catch (_) {}
    }

    final result = <String>[];
    void addAllStrings(dynamic raw) {
      if (raw is! List) return;
      for (final item in raw) {
        if (item is String) {
          final w = item.trim();
          if (w.isNotEmpty && !result.contains(w)) result.add(w);
        }
      }
    }

    for (final entry in entries) {
      try {
        final dec = jsonDecode(entry.content);
        if (dec is List) {
          if (dec.isNotEmpty && dec.every((e) => e is String)) {
            addAllStrings(dec);
          }
          continue;
        }
        if (dec is! Map) continue;
        final m = Map<String, dynamic>.from(dec);
        final lowerName = entry.name.toLowerCase();
        // SimpleLive_blocked_word.json 标准结构：{"data": ["词1", "/regex/"]}
        if (m['data'] is List) {
          final dataList = m['data'] as List;
          final isShieldFile = lowerName.contains('blocked_word') ||
              lowerName.contains('shield');
          final allStrings =
              dataList.isNotEmpty && dataList.every((e) => e is String);
          if (isShieldFile || allStrings) {
            addAllStrings(dataList);
          }
        }
        for (final key in const [
          'shieldList',
          'shield_list',
          'shieldWords',
          'shield_words',
          'blockedWords',
          'blocked_words',
          'blocked_word',
        ]) {
          addAllStrings(m[key]);
        }
      } catch (_) {}
    }
    return result;
  }

  /// 检查备份 JSON/ZIP 是否恰好带有 B站/抖音 Cookie 字段（official Simple Live 默认不写 Cookie）。
  static ({String bili, String douyin}) extractCookiesFromBackupBytes(
    Uint8List bytes,
  ) {
    final texts = <String>[];
    if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      texts.addAll(_extractAllJsonTextsFromZip(bytes));
    } else {
      try {
        texts.add(utf8.decode(bytes));
      } catch (_) {}
    }

    var bili = '';
    var douyin = '';
    for (final txt in texts) {
      try {
        final dec = jsonDecode(txt);
        if (dec is! Map) continue;
        final m = Map<String, dynamic>.from(dec);
        bili = _pickNonEmpty(m, const [
          'bilibiliCookie',
          'bilibili_cookie',
          'biliCookie',
          'BiliBiliCookie',
        ]);
        douyin = _pickNonEmpty(m, const [
          'douyinCookie',
          'douyin_cookie',
          'DouyinCookie',
        ]);
        final cookiesMap = m['cookies'];
        if (cookiesMap is Map) {
          if (bili.isEmpty) bili = '${cookiesMap['bilibili'] ?? ''}'.trim();
          if (douyin.isEmpty) douyin = '${cookiesMap['douyin'] ?? ''}'.trim();
        }
        final bSub = m['bilibili'];
        if (bili.isEmpty && bSub is Map) {
          bili = '${bSub['cookie'] ?? ''}'.trim();
        }
        final dSub = m['douyin'];
        if (douyin.isEmpty && dSub is Map) {
          douyin = '${dSub['cookie'] ?? ''}'.trim();
        }
      } catch (_) {}
    }
    return (bili: bili, douyin: douyin);
  }

  static String _pickNonEmpty(Map<String, dynamic> m, List<String> keys) {
    for (final k in keys) {
      final v = (m[k] ?? '').toString().trim();
      if (v.isNotEmpty) return v;
    }
    return '';
  }

  static List<String> _extractAllJsonTextsFromZip(Uint8List bytes) =>
      _extractAllJsonEntriesFromZip(bytes).map((e) => e.content).toList();

  static List<({String name, String content})> _extractAllJsonEntriesFromZip(
    Uint8List bytes,
  ) {
    final bd = ByteData.sublistView(bytes);
    var eocdOffset = -1;
    final minStart = (bytes.length - 65557).clamp(0, bytes.length);
    for (var i = bytes.length - 22; i >= minStart; i--) {
      if (bd.getUint32(i, Endian.little) == 0x06054b50) {
        eocdOffset = i;
        break;
      }
    }
    if (eocdOffset < 0 || eocdOffset + 22 > bytes.length) return const [];
    final cdSize = bd.getUint32(eocdOffset + 12, Endian.little);
    final cdOffset = bd.getUint32(eocdOffset + 16, Endian.little);
    var ptr = cdOffset;
    final end = (cdOffset + cdSize).clamp(0, bytes.length);
    final out = <({String name, String content})>[];
    while (ptr + 46 <= end &&
        bd.getUint32(ptr, Endian.little) == 0x02014b50) {
      final method = bd.getUint16(ptr + 10, Endian.little);
      final compSize = bd.getUint32(ptr + 20, Endian.little);
      final nameLen = bd.getUint16(ptr + 28, Endian.little);
      final extraLen = bd.getUint16(ptr + 30, Endian.little);
      final commentLen = bd.getUint16(ptr + 32, Endian.little);
      final localOffset = bd.getUint32(ptr + 42, Endian.little);
      final nameEnd = (ptr + 46 + nameLen).clamp(0, bytes.length);
      final name = utf8.decode(
        Uint8List.sublistView(bytes, ptr + 46, nameEnd),
        allowMalformed: true,
      );
      if (name.toLowerCase().endsWith('.json') &&
          localOffset + 30 <= bytes.length &&
          bd.getUint32(localOffset, Endian.little) == 0x04034b50) {
        final lfNameLen = bd.getUint16(localOffset + 26, Endian.little);
        final lfExtraLen = bd.getUint16(localOffset + 28, Endian.little);
        final dataStart = localOffset + 30 + lfNameLen + lfExtraLen;
        if (dataStart >= 0 && dataStart + compSize <= bytes.length) {
          final slice =
              Uint8List.sublistView(bytes, dataStart, dataStart + compSize);
          try {
            final plain = method == 0
                ? slice
                : (method == 8 ? ZLibCodec(raw: true).decode(slice) : null);
            if (plain != null) {
              out.add((name: name, content: utf8.decode(plain)));
            }
          } catch (_) {}
        }
      }
      ptr += 46 + nameLen + extraLen + commentLen;
    }
    return out;
  }

  /// 纯解析方法（供单测与 WebDAV/本地导入共用）：
  /// 自动识别 ZIP（`backup.zip` 内含 `follow.json` / `simple_live_profile.json`）或纯 JSON，
  /// **只保留 `bilibili` 与 `douyin` 主播**。
  static ({
    List<LiveRoomInfo> rooms,
    int biliCount,
    int douyinCount,
    int skippedOther,
    String error,
  }) parseSimpleLiveFollowBytes(Uint8List bytes) {
    if (bytes.length < 2) {
      return (
        rooms: const [],
        biliCount: 0,
        douyinCount: 0,
        skippedOther: 0,
        error: '文件内容为空',
      );
    }

    String jsonText = '';
    // 检测 ZIP 魔数 "PK" (0x50 0x4B)
    if (bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      final extracted = _extractSimpleLiveJsonFromZip(bytes);
      if (extracted == null) {
        return (
          rooms: const [],
          biliCount: 0,
          douyinCount: 0,
          skippedOther: 0,
          error: 'ZIP 压缩包内未找到 Simple Live 关注清单',
        );
      }
      jsonText = extracted;
    } else {
      try {
        jsonText = utf8.decode(bytes);
      } catch (_) {
        return (
          rooms: const [],
          biliCount: 0,
          douyinCount: 0,
          skippedOther: 0,
          error: '文件不是有效的 UTF-8 JSON',
        );
      }
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return (
        rooms: const [],
        biliCount: 0,
        douyinCount: 0,
        skippedOther: 0,
        error: 'JSON 格式无法识别',
      );
    }

    final rawList = _extractFollowListFromJson(decoded);
    if (rawList == null) {
      return (
        rooms: const [],
        biliCount: 0,
        douyinCount: 0,
        skippedOther: 0,
        error: '不是 Simple Live 的关注/配置备份',
      );
    }

    final rooms = <LiveRoomInfo>[];
    final seen = <String>{};
    var bili = 0;
    var douyin = 0;
    var skipped = 0;

    for (final item in rawList) {
      if (item is! Map) continue;
      final m = Map<String, dynamic>.from(item);
      final siteRaw = (m['siteId'] ?? m['platform'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      var rid = (m['roomId'] ?? '').toString().trim();
      final combinedId = (m['id'] ?? '').toString().trim();
      LivePlatform? platform;
      if (siteRaw == 'bilibili' || siteRaw == 'bili') {
        platform = LivePlatform.bilibili;
      } else if (siteRaw == 'douyin' || siteRaw == 'dy') {
        platform = LivePlatform.douyin;
      } else if (siteRaw.isEmpty && combinedId.contains('_')) {
        final parts = combinedId.split('_');
        final prefix = parts.first.toLowerCase();
        if (prefix == 'bilibili') platform = LivePlatform.bilibili;
        if (prefix == 'douyin') platform = LivePlatform.douyin;
        if (rid.isEmpty && parts.length >= 2) rid = parts.sublist(1).join('_');
      }

      if (platform == null) {
        if (siteRaw.isNotEmpty || rid.isNotEmpty || combinedId.isNotEmpty) {
          skipped++;
        }
        continue;
      }
      if (rid.isEmpty && combinedId.startsWith('${platform.id}_')) {
        rid = combinedId.substring(platform.id.length + 1);
      }
      if (rid.isEmpty) continue;
      if (!seen.add('${platform.id}:$rid')) continue;

      final anchor = (m['userName'] ?? m['anchorName'] ?? m['name'] ?? '')
          .toString()
          .trim();
      final face = (m['face'] ?? m['avatar'] ?? '').toString().trim();
      final tag = (m['tag'] ?? '').toString().trim();

      rooms.add(LiveRoomInfo(
        platform: platform,
        roomId: rid,
        title: (m['title'] ?? '').toString().trim(),
        anchorName: anchor.isEmpty ? '${platform.label} $rid' : anchor,
        anchorAvatar: face,
        cover: (m['cover'] ?? face).toString().trim(),
        areaName: tag.isNotEmpty && tag != '全部' ? tag : '${platform.label}直播',
        living: false,
      ));
      if (platform == LivePlatform.bilibili) {
        bili++;
      } else {
        douyin++;
      }
    }

    return (
      rooms: rooms,
      biliCount: bili,
      douyinCount: douyin,
      skippedOther: skipped,
      error: '',
    );
  }

  static List<dynamic>? _extractFollowListFromJson(dynamic decoded) {
    if (decoded is List) return decoded;
    if (decoded is! Map) return null;
    for (final k in const [
      'follows',
      'follow',
      'followList',
      'followUsers',
      'data',
      'favorites',
    ]) {
      final v = decoded[k];
      if (v is List) return v;
      if (v is Map && v['follows'] is List) return v['follows'] as List;
    }
    return null;
  }

  /// 纯 Dart 解析 ZIP 中央目录/条目，提取 `follow.json` 或 `simple_live_profile.json`
  static String? _extractSimpleLiveJsonFromZip(Uint8List bytes) {
    final bd = ByteData.sublistView(bytes);
    // 先找 End of Central Directory (0x06054b50) 拿精确大小，兼容流式 data descriptor
    var eocdOffset = -1;
    final minStart = (bytes.length - 65557).clamp(0, bytes.length);
    for (var i = bytes.length - 22; i >= minStart; i--) {
      if (bd.getUint32(i, Endian.little) == 0x06054b50) {
        eocdOffset = i;
        break;
      }
    }

    final candidates = <({String name, int priority, String content})>[];

    void tryEntry(
      String name,
      int method,
      int compSize,
      int dataStart,
    ) {
      final lower = name.toLowerCase();
      if (!lower.endsWith('.json')) return;
      if (dataStart < 0 || dataStart + compSize > bytes.length) return;
      final slice = Uint8List.sublistView(bytes, dataStart, dataStart + compSize);
      List<int> plain;
      try {
        if (method == 0) {
          plain = slice;
        } else if (method == 8) {
          plain = ZLibCodec(raw: true).decode(slice);
        } else {
          return;
        }
        final txt = utf8.decode(plain);
        var prio = 9;
        if (lower.endsWith('follow.json') || lower.endsWith('/follow.json')) {
          prio = 0;
        } else if (lower.contains('simple_live_profile')) {
          prio = 1;
        } else if (lower.contains('follow')) {
          prio = 2;
        }
        candidates.add((name: name, priority: prio, content: txt));
      } catch (_) {}
    }

    if (eocdOffset >= 0 && eocdOffset + 22 <= bytes.length) {
      final cdSize = bd.getUint32(eocdOffset + 12, Endian.little);
      final cdOffset = bd.getUint32(eocdOffset + 16, Endian.little);
      var ptr = cdOffset;
      final end = (cdOffset + cdSize).clamp(0, bytes.length);
      while (ptr + 46 <= end &&
          bd.getUint32(ptr, Endian.little) == 0x02014b50) {
        final method = bd.getUint16(ptr + 10, Endian.little);
        final compSize = bd.getUint32(ptr + 20, Endian.little);
        final nameLen = bd.getUint16(ptr + 28, Endian.little);
        final extraLen = bd.getUint16(ptr + 30, Endian.little);
        final commentLen = bd.getUint16(ptr + 32, Endian.little);
        final localOffset = bd.getUint32(ptr + 42, Endian.little);
        final nameEnd = (ptr + 46 + nameLen).clamp(0, bytes.length);
        final name = utf8.decode(
          Uint8List.sublistView(bytes, ptr + 46, nameEnd),
          allowMalformed: true,
        );
        if (localOffset + 30 <= bytes.length &&
            bd.getUint32(localOffset, Endian.little) == 0x04034b50) {
          final lfNameLen = bd.getUint16(localOffset + 26, Endian.little);
          final lfExtraLen = bd.getUint16(localOffset + 28, Endian.little);
          final dataStart = localOffset + 30 + lfNameLen + lfExtraLen;
          tryEntry(name, method, compSize, dataStart);
        }
        ptr += 46 + nameLen + extraLen + commentLen;
      }
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.priority.compareTo(b.priority));
    for (final c in candidates) {
      try {
        final dec = jsonDecode(c.content);
        if (_extractFollowListFromJson(dec) != null) return c.content;
      } catch (_) {}
    }
    return candidates.first.content;
  }

  Future<LiveImportSummary> _mergeImportedFavorites(
    List<LiveRoomInfo> incoming, {
    required int biliCount,
    required int douyinCount,
    required int skippedOther,
    bool cookiesImported = false,
    int shieldWordsAdded = 0,
    int shieldWordsTotal = 0,
    required String sourceName,
  }) async {
    var added = 0;
    var updated = 0;
    for (final item in incoming) {
      final idx = favorites.indexWhere(
        (e) => e.platform == item.platform && e.roomId == item.roomId,
      );
      if (idx < 0) {
        favorites.add(item);
        added++;
      } else {
        final prev = favorites[idx];
        favorites[idx] = LiveRoomInfo(
          platform: prev.platform,
          roomId: prev.roomId,
          realRoomId: prev.realRoomId,
          title: prev.title.isNotEmpty ? prev.title : item.title,
          anchorName: item.anchorName.isNotEmpty ? item.anchorName : prev.anchorName,
          anchorAvatar:
              item.anchorAvatar.isNotEmpty ? item.anchorAvatar : prev.anchorAvatar,
          cover: prev.cover.isNotEmpty ? prev.cover : item.cover,
          areaName: prev.areaName.isNotEmpty ? prev.areaName : item.areaName,
          online: prev.online,
          living: prev.living,
        );
        updated++;
      }
    }
    await _saveFavs();
    Log.i('live',
        '导入直播关注 added=$added updated=$updated bili=$biliCount douyin=$douyinCount skip=$skippedOther cookies=$cookiesImported');
    return LiveImportSummary(
      added: added,
      updated: updated,
      biliCount: biliCount,
      douyinCount: douyinCount,
      skippedOther: skippedOther,
      cookiesImported: cookiesImported,
      shieldWordsAdded: shieldWordsAdded,
      shieldWordsTotal: shieldWordsTotal,
      sourceName: sourceName,
    );
  }

  // ============================================================
  //  B站 App 官方扫码登录（免手工查 Cookie）
  // ============================================================

  /// 申请 B站 网页登录二维码
  Future<({String url, String qrcodeKey, String error})>
      startBiliQrLogin() async {
    try {
      final resp = await _dio.get<dynamic>(
        'https://passport.bilibili.com/x/passport-login/web/qrcode/generate',
        options: Options(headers: const {'Referer': 'https://passport.bilibili.com/'}),
      );
      final root = _asMap(resp.data);
      final data = _asMap(root['data']);
      final url = (data['url'] ?? '').toString().trim();
      final key = (data['qrcode_key'] ?? '').toString().trim();
      if (root['code'] != 0 || url.isEmpty || key.isEmpty) {
        return (
          url: '',
          qrcodeKey: '',
          error: (root['message'] ?? '获取登录二维码失败').toString(),
        );
      }
      return (url: url, qrcodeKey: key, error: '');
    } catch (e) {
      return (url: '', qrcodeKey: '', error: '请求 B站 扫码接口失败：$e');
    }
  }

  /// 轮询 B站 二维码状态；成功时自动提取 set-cookie 中的 `SESSDATA` 等凭据并保存。
  Future<({int code, String message, bool done})> pollBiliQrLogin(
    String qrcodeKey,{bool Function()? valid}
  ) async {
    try {
      final resp = await _dio.get<dynamic>(
        'https://passport.bilibili.com/x/passport-login/web/qrcode/poll',
        queryParameters: {'qrcode_key': qrcodeKey},
        options: Options(headers: const {'Referer': 'https://passport.bilibili.com/'}),
      );
      final root = _asMap(resp.data);
      final data = _asMap(root['data']);
      final code = _toInt(data['code']);
      final msg = (data['message'] ?? '').toString();
      if (code != 0) {
        return (code: code, message: msg, done: false);
      }

      final cookieParts = <String, String>{};
      for (final raw in resp.headers.map['set-cookie'] ?? const <String>[]) {
        final semi = raw.indexOf(';');
        final kv = semi >= 0 ? raw.substring(0, semi) : raw;
        final eq = kv.indexOf('=');
        if (eq <= 0) continue;
        final k = kv.substring(0, eq).trim();
        final v = kv.substring(eq + 1).trim();
        if (k.isNotEmpty && v.isNotEmpty) cookieParts[k] = v;
      }
      if ((cookieParts['SESSDATA']??'').isEmpty) {
        return (code:-1,message:'登录未返回有效会话',done:false);
      }
      if(valid!=null&&!valid())return (code:-1,message:'登录已取消',done:false);
      // 补齐 buvid3，确保与直播流/API 同会话可用
      if (!cookieParts.containsKey('buvid3')) {
        await _effectiveBiliCookie();
        if (_guestBuvid3.isNotEmpty) cookieParts['buvid3'] = _guestBuvid3;
      }
      final cookieStr =
          cookieParts.entries.map((e) => '${e.key}=${e.value}').join('; ');
      if (cookieStr.isEmpty) {
        return (code: -1, message: '登录成功但未拿到 Cookie', done: false);
      }
      if(valid!=null&&!valid())return (code:-1,message:'登录已取消',done:false);
      await saveCookies(bilibili: cookieStr);
      return (code: 0, message: 'B站登录成功，已自动保存 Cookie', done: true);
    } catch (e) {
      return (code: -1, message: '检查扫码状态异常：$e', done: false);
    }
  }

  // ============================================================
  //  伴侣零门槛「一键分享/导入直播配置口令」
  // ============================================================

  /// 打包关注和屏蔽词。旧的凭据选项保留调用兼容性，均不导出凭据。
  Future<String> exportShareCode({
    bool includeFavorites = true,
    bool includeWebDav = false,
    bool includeCookies = false,
    bool includeShieldWords = true,
  }) async {
    await ensureLoaded();
    await LiveDanmakuPrefs.I.ensureLoaded();
    final shields = LiveDanmakuPrefs.I.shieldWords;
    final payload = <String, dynamic>{
      'v': 1,
      if (includeFavorites)
        'favorites': favorites.map((e) => e.toFavJson()).toList(),
      if (includeShieldWords && shields.isNotEmpty) 'shieldWords': shields,
    };
    final compressed = zlib.encode(utf8.encode(jsonEncode(payload)));
    return '$shareCodePrefix${base64UrlEncode(compressed)}';
  }

  /// 从文本/剪贴板内容中提取并解析 `SWLIVE1:...`（不做写入，供预览确认）。
  static Map<String, dynamic>? previewShareCode(String raw) {
    final m = RegExp(r'SWLIVE1:[A-Za-z0-9_\-=]+').firstMatch(raw.trim());
    if (m == null) return null;
    try {
      final token = m.group(0)!.substring(shareCodePrefix.length);
      final normalized = base64Url.normalize(token);
      final rawBytes = zlib.decode(base64Url.decode(normalized));
      final dec = jsonDecode(utf8.decode(rawBytes));
      if (dec is! Map) return null;
      return Map<String, dynamic>.from(dec);
    } catch (_) {
      return null;
    }
  }

  /// 一键导入伴侣发来的 `SWLIVE1:...` 配置口令。
  Future<
      ({
        LiveImportSummary? summary,
        bool hasWebDav,
        bool hasCookies,
        int shieldWordsAdded,
        String error,
      })> importShareCode(String raw) async {
    await ensureLoaded();
    await LiveDanmakuPrefs.I.ensureLoaded();
    final data = previewShareCode(raw);
    if (data == null) {
      return (
        summary: null,
        hasWebDav: false,
        hasCookies: false,
        shieldWordsAdded: 0,
        error: '口令格式无效或已损坏',
      );
    }

    const hasDav = false;
    const hasCookies = false;

    var shieldWordsAdded = 0;
    final rawShields = data['shieldWords'];
    if (rawShields is List && rawShields.isNotEmpty) {
      final words = rawShields
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty);
      shieldWordsAdded = await LiveDanmakuPrefs.I.addShieldWords(words);
    }

    LiveImportSummary? summary;
    final favList = data['favorites'];
    if (favList is List && favList.isNotEmpty) {
      final rooms = <LiveRoomInfo>[];
      var bili = 0;
      var douyin = 0;
      for (final rawFav in favList) {
        if (rawFav is! Map) continue;
        final info = LiveRoomInfo.fromFavJson(Map<String, dynamic>.from(rawFav));
        if (info == null) continue;
        rooms.add(info);
        if (info.platform == LivePlatform.bilibili) {
          bili++;
        } else {
          douyin++;
        }
      }
      summary = await _mergeImportedFavorites(
        rooms,
        biliCount: bili,
        douyinCount: douyin,
        skippedOther: 0,
        shieldWordsAdded: shieldWordsAdded,
        shieldWordsTotal: rawShields is List ? rawShields.length : 0,
        sourceName: '伴侣分享',
      );
    }

    return (
      summary: summary,
      hasWebDav: hasDav,
      hasCookies: hasCookies,
      shieldWordsAdded: shieldWordsAdded,
      error: '',
    );
  }
}
