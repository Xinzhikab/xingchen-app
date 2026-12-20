import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../live_service.dart';
import '../log.dart';

/// 直播间实时弹幕开关与屏蔽词偏好（持久化，不侵入 AppSession 公共枢纽）。
///
/// 屏蔽规则完全对齐 SimpleLive：
///   · 普通关键词：忽略大小写包含即屏蔽；
///   · 正则表达式：`/pattern/` 形式（首尾 `/` 且长度 > 2），忽略大小写正则匹配；
///   · 支持从 SimpleLive WebDAV (`SimpleLive_blocked_word.json`)、本地备份与伴侣口令同步。
class LiveDanmakuPrefs extends ChangeNotifier {
  LiveDanmakuPrefs._();
  static final LiveDanmakuPrefs I = LiveDanmakuPrefs._();

  static const _prefEnabled = 'live_room_danmaku_enabled_v1';
  static const _prefFlyOnScreen = 'live_room_danmaku_fly_v1';
  static const _prefShieldWords = 'live_danmaku_shield_words_v1';

  bool _loaded = false;
  Future<void>? _loadTask;

  /// 是否接收直播间实时弹幕（默认开启，关闭后彻底断开直播弹幕长连，零流量）
  bool enabled = true;

  /// 收到直播间弹幕时是否同步飘屏到视频画面上（默认开启）
  bool flyOnScreen = true;

  final List<String> _shieldWords = [];
  final List<Pattern> _compiledShields = [];

  List<String> get shieldWords => List.unmodifiable(_shieldWords);
  int get shieldCount => _shieldWords.length;

  /// 判断单条关键词是否符合 SimpleLive 的 `/regex/` 写法
  static bool isRegexWord(String word) =>
      word.length > 2 && word.startsWith('/') && word.endsWith('/');

  static Pattern? _compileWord(String raw) {
    final kw = raw.trim();
    if (kw.isEmpty) return null;
    if (isRegexWord(kw)) {
      final body = kw.substring(1, kw.length - 1);
      if (body.isEmpty) return null;
      try {
        return RegExp(body, caseSensitive: false);
      } catch (_) {
        return null;
      }
    }
    return kw.toLowerCase();
  }

  /// 纯函数匹配（供单元测试和无状态校验使用）
  static bool matchShieldWords(String text, Iterable<String> words) {
    final clean = text.trim();
    if (clean.isEmpty) return false;
    final lower = clean.toLowerCase();
    for (final raw in words) {
      final p = _compileWord(raw);
      if (p == null) continue;
      if (p is RegExp) {
        if (p.hasMatch(clean)) return true;
      } else if (p is String) {
        if (lower.contains(p)) return true;
      }
    }
    return false;
  }

  /// 检查一条直播弹幕是否命中当前屏蔽词表
  bool isShielded(String text) {
    if (_compiledShields.isEmpty) return false;
    final clean = text.trim();
    if (clean.isEmpty) return false;
    final lower = clean.toLowerCase();
    for (final p in _compiledShields) {
      if (p is RegExp) {
        if (p.hasMatch(clean)) return true;
      } else if (p is String) {
        if (lower.contains(p)) return true;
      }
    }
    return false;
  }

  void _rebuildCompiled() {
    _compiledShields.clear();
    for (final w in _shieldWords) {
      final p = _compileWord(w);
      if (p != null) _compiledShields.add(p);
    }
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    try {
      await (_loadTask ??= _loadPreferences());
    } finally {
      _loadTask = null;
    }
  }

  Future<void> _loadPreferences() async {
    try {
      final p = await SharedPreferences.getInstance();
      enabled = p.getBool(_prefEnabled) ?? true;
      flyOnScreen = p.getBool(_prefFlyOnScreen) ?? true;
      final saved = p.getStringList(_prefShieldWords) ?? const <String>[];
      _shieldWords
        ..clear()
        ..addAll(saved.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet());
      _rebuildCompiled();
      _loaded = true;
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _saveShieldWords() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_prefShieldWords, _shieldWords);
    } catch (_) {}
  }

  Future<void> setEnabled(bool v) async {
    await ensureLoaded();
    if (enabled == v) return;
    enabled = v;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_prefEnabled, v);
    } catch (_) {}
  }

  Future<void> setFlyOnScreen(bool v) async {
    await ensureLoaded();
    if (flyOnScreen == v) return;
    flyOnScreen = v;
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_prefFlyOnScreen, v);
    } catch (_) {}
  }

  Future<bool> addShieldWord(String word) async {
    final added = await addShieldWords([word]);
    return added > 0;
  }

  /// 批量合并添加屏蔽词（去重，返回实际新增条数）
  Future<int> addShieldWords(Iterable<String> words) async {
    await ensureLoaded();
    var added = 0;
    for (final raw in words) {
      final kw = raw.trim();
      if (kw.isEmpty) continue;
      if (isRegexWord(kw)) {
        // 拒绝非法正则，避免写入无效规则
        if (_compileWord(kw) == null) continue;
      }
      if (!_shieldWords.contains(kw)) {
        _shieldWords.add(kw);
        added++;
      }
    }
    if (added > 0) {
      _rebuildCompiled();
      notifyListeners();
      await _saveShieldWords();
    }
    return added;
  }

  Future<bool> removeShieldWord(String word) async {
    await ensureLoaded();
    final removed = _shieldWords.remove(word.trim());
    if (removed) {
      _rebuildCompiled();
      notifyListeners();
      await _saveShieldWords();
    }
    return removed;
  }

  Future<void> clearShieldWords() async {
    await ensureLoaded();
    if (_shieldWords.isEmpty) return;
    _shieldWords.clear();
    _compiledShields.clear();
    notifyListeners();
    await _saveShieldWords();
  }
}

/// 一条来自原直播间（B站 / 抖音）的实时弹幕
class LiveDanmakuMessage {
  const LiveDanmakuMessage({
    required this.sender,
    required this.text,
    required this.color,
    required this.receivedAt,
    this.isSuperChat = false,
  });

  final String sender;
  final String text;
  final Color color;
  final DateTime receivedAt;
  final bool isSuperChat;
}

/// 本机授权后的弹幕适配连接，也可注入合成消息流进行离线验证。
abstract interface class LiveDanmakuConnection {
  Stream<LiveDanmakuMessage> get messages;
  Future<void> close();
}

typedef LiveDanmakuConnector = Future<LiveDanmakuConnection> Function(
  LiveRoomInfo room,
);

/// 原生 Dart 直播间弹幕接收客户端（支持 B站 WBI+WS+zlib 与 抖音 WS+Protobuf+gzip）。
///
/// 零额外第三方依赖：完全基于 `dart:io` 的 `WebSocket` / `HttpClient` / `zlib` / `gzip`
/// 与内置轻量 RFC1321 MD5 + Protobuf Wire Reader 实现。
class LiveDanmakuClient {
  LiveDanmakuClient({
    required this.onMessage,
    this.onStatusChanged,
    this.connector,
  });

  final void Function(LiveDanmakuMessage msg) onMessage;
  final void Function(String status)? onStatusChanged;
  final LiveDanmakuConnector? connector;
  LiveDanmakuConnection? _connection;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  /// 对齐 SimpleLive（DouyinSite.kDefaultUserAgent），需与 webmssdk 签名 UA 严格一致
  static const douyinUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/116.0.5845.97 Safari/537.36 '
      'Core/1.116.567.400 QQBrowser/19.7.6764.400';

  /// 对齐 SimpleLive（DouyinSite.kDefaultCookie），访客取不到 ttwid 时的兜底票据
  static const _douyinDefaultCookie =
      'ttwid=1%7CB1qls3GdnZhUov9o2NxOMxxYS2ff6OSvEWbv0ytbES4%7C1680522049%7C280d802d6d478e3e78d0c807f7c487e7ffec0ae4e5fdd6a0fe74c3c6af149511';

  static const _douyinSignChannel = MethodChannel('top.syncwe.sw_app/douyin_sign');

  static const _wbiMixinTab = [
    46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
    27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
  ];

  int _gen = 0;
  String _activeKey = '';
  WebSocket? _ws;
  StreamSubscription? _sub;
  Timer? _hbTimer;
  Timer? _reconnectTimer;
  int _retryCount = 0;
  bool _connecting = false;

  // 限流：高人气直播间可能每秒几十条弹幕，平滑到最多 6 条/秒避免撑爆 UI
  final List<LiveDanmakuMessage> _pending = [];
  Timer? _flushTimer;

  bool get isConnected =>
      _connection != null || (_ws != null && _ws!.readyState == WebSocket.open);
  String get activeKey => _activeKey;

  Future<void> connect(LiveRoomInfo room) async {
    final realId = room.realRoomId.trim().isNotEmpty
        ? room.realRoomId.trim()
        : room.roomId.trim();
    if (realId.isEmpty) return;
    final key = '${room.platform.id}:$realId';
    if (key == _activeKey &&
        (_connecting || isConnected || _reconnectTimer != null)) {
      return;
    }
    final closing = disconnect();
    final gen = _gen;
    await closing;
    if (gen != _gen) return;
    _activeKey = key;
    _retryCount = 0;
    _startFlushTimer();
    unawaited(_connectLoop(room, realId, gen));
  }

  Future<void> disconnect() async {
    _gen++;
    _connecting = false;
    _activeKey = '';
    _retryCount = 0;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _hbTimer?.cancel();
    _hbTimer = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _pending.clear();
    final s = _sub;
    _sub = null;
    final w = _ws;
    _ws = null;
    final connection = _connection;
    _connection = null;
    onStatusChanged?.call('已断开');
    if (s != null) {
      try {
        await s.cancel();
      } catch (_) {}
    }
    if (w != null) {
      try {
        await w.close();
      } catch (_) {}
    }
    if (connection != null) {
      try {
        await connection.close();
      } catch (_) {}
    }
  }

  void _startFlushTimer() {
    _flushTimer?.cancel();
    _flushTimer = Timer.periodic(const Duration(milliseconds: 180), (_) {
      if (_pending.isEmpty) return;
      final item = _pending.removeAt(0);
      if (LiveDanmakuPrefs.I.isShielded(item.text)) return;
      onMessage(item);
    });
  }

  void _enqueue(LiveDanmakuMessage msg) {
    if (msg.text.trim().isEmpty) return;
    if (LiveDanmakuPrefs.I.isShielded(msg.text)) return;
    if (_pending.length >= 40) {
      // 队列拥挤时保留最新弹幕，丢弃积压旧条
      _pending.removeAt(0);
    }
    _pending.add(msg);
  }

  void _scheduleReconnect(LiveRoomInfo room, String realId, int gen) {
    if (gen != _gen) return;
    _pending.clear();
    _hbTimer?.cancel();
    _hbTimer = null;
    _retryCount++;
    if (_retryCount > 6) {
      onStatusChanged?.call('重连失败');
      return;
    }
    final sec = math.min(2 * _retryCount, 12);
    onStatusChanged?.call('${sec}s后重连…');
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: sec), () {
      _reconnectTimer = null;
      if (gen != _gen) return;
      unawaited(_connectLoop(room, realId, gen));
    });
  }

  Future<void> _connectLoop(LiveRoomInfo room, String realId, int gen) async {
    if (gen != _gen) return;
    _connecting = true;
    onStatusChanged?.call('连接中…');
    try {
      if (connector != null) {
        final connection = await connector!(room);
        if (gen != _gen) {
          await connection.close();
          return;
        }
        _connection = connection;
        _retryCount = 0;
        _sub = connection.messages.listen((message) {
          if (gen == _gen && _connection == connection) _enqueue(message);
        }, onError: (Object _) {
          _onAdapterClosed(connection, room, realId, gen);
        }, onDone: () {
          _onAdapterClosed(connection, room, realId, gen);
        });
        onStatusChanged?.call('已连接');
      } else if (room.platform == LivePlatform.bilibili) {
        await _connectBilibili(realId, gen);
      } else {
        await _connectDouyin(room, realId, gen);
      }
    } catch (e) {
      if (gen != _gen) return;
      Log.i('live_dm', '${room.platform.id}/$realId 连接失败');
      _scheduleReconnect(room, realId, gen);
    } finally {
      if (gen == _gen) _connecting = false;
    }
  }

  void _onAdapterClosed(LiveDanmakuConnection connection, LiveRoomInfo room,
      String realId, int gen) {
    if (gen != _gen || _connection != connection) return;
    _connection = null;
    _pending.clear();
    unawaited(_sub?.cancel().catchError((Object _) {}));
    _sub = null;
    unawaited(connection.close().catchError((Object _) {}));
    _scheduleReconnect(room, realId, gen);
  }

  // ============================================================
  //  B站直播弹幕（WBI 签名 getDanmuInfo + WebSocket + zlib）
  // ============================================================

  Future<void> _connectBilibili(String realIdStr, int gen) async {
    final roomId = int.tryParse(realIdStr);
    if (roomId == null || roomId <= 0) {
      onStatusChanged?.call('房间号无效');
      return;
    }
    await LiveService.I.ensureLoaded();
    final http = HttpClient()..userAgent = _ua;
    try {
      var cookie = LiveService.I.biliCookie.trim();
      var buvid3 = _extractCookieValue(cookie, 'buvid3');
      if (buvid3.isEmpty) {
        buvid3 = await _fetchBiliGuestBuvid3(http);
        if (buvid3.isNotEmpty) {
          cookie = cookie.isEmpty ? 'buvid3=$buvid3' : '$cookie; buvid3=$buvid3';
        }
      }
      if (gen != _gen) return;

      final uid = int.tryParse(_extractCookieValue(cookie, 'DedeUserID')) ?? 0;

      // 1. 取 WBI mixinKey
      final mixinKey = await _fetchBiliWbiMixinKey(http, cookie);
      if (gen != _gen) return;

      // 2. 调 getDanmuInfo 拿 host_list 与 token
      final wts = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
      final query = 'id=$roomId&type=0&wts=$wts';
      final wRid = mixinKey.isNotEmpty ? md5Hex('$query$mixinKey') : '';
      final infoUrl = wRid.isNotEmpty
          ? 'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo?$query&w_rid=$wRid'
          : 'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo?id=$roomId&type=0';

      final req = await http.getUrl(Uri.parse(infoUrl));
      if (cookie.isNotEmpty) req.headers.set('Cookie', cookie);
      req.headers.set('Referer', 'https://live.bilibili.com/$roomId');
      final resp = await req.close();
      final body = await utf8.decodeStream(resp);
      if (gen != _gen) return;

      var wsUrl = 'wss://broadcastlv.chat.bilibili.com:443/sub';
      var token = '';
      try {
        final j = jsonDecode(body);
        if (j is Map && j['code'] == 0 && j['data'] is Map) {
          final data = j['data'] as Map;
          token = (data['token'] ?? '').toString();
          final hosts = data['host_list'];
          if (hosts is List && hosts.isNotEmpty && hosts.first is Map) {
            final h = hosts.first as Map;
            final host = (h['host'] ?? '').toString();
            final port = (h['wss_port'] as num?)?.toInt() ?? 443;
            if (host.isNotEmpty) {
              wsUrl = 'wss://$host:$port/sub';
            }
          }
        }
      } catch (_) {}

      final ws = await WebSocket.connect(
        wsUrl,
        headers: {
          'User-Agent': _ua,
          'Origin': 'https://live.bilibili.com',
        },
      );
      if (gen != _gen) {
        await ws.close();
        return;
      }
      _ws = ws;
      _retryCount = 0;

      // 发送认证包（protover=2 强制使用 zlib 压缩，避开 brotli 依赖）
      final authPayload = utf8.encode(jsonEncode({
        'uid': uid,
        'roomid': roomId,
        'protover': 2,
        'buvid': buvid3,
        'platform': 'web',
        'type': 2,
        if (token.isNotEmpty) 'key': token,
      }));
      ws.add(encodeBiliPacket(op: 7, body: Uint8List.fromList(authPayload)));
      // 立刻发一次心跳，随后每 30 秒续命
      ws.add(encodeBiliPacket(
        op: 2,
        body: Uint8List.fromList(utf8.encode('[object Object]')),
      ));
      _hbTimer?.cancel();
      _hbTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (gen != _gen || _ws != ws) return;
        try {
          ws.add(encodeBiliPacket(
            op: 2,
            body: Uint8List.fromList(utf8.encode('[object Object]')),
          ));
        } catch (_) {}
      });

      onStatusChanged?.call('已连接');
      Log.i('live_dm', 'B站弹幕已连接');

      _sub = ws.listen(
        (data) {
          if (gen != _gen || _ws != ws || data is! List<int>) return;
          final parsed = decodeBiliPackets(Uint8List.fromList(data));
          for (final m in parsed) {
            _enqueue(m);
          }
        },
        onError: (e) {
          if (gen != _gen || _ws != ws) return;
          Log.i('live_dm', 'B站弹幕连接异常');
          _ws = null;
          _scheduleReconnect(
            LiveRoomInfo(
              platform: LivePlatform.bilibili,
              roomId: realIdStr,
              realRoomId: realIdStr,
              title: '',
              anchorName: '',
              living: true,
            ),
            realIdStr,
            gen,
          );
        },
        onDone: () {
          if (gen != _gen || _ws != ws) return;
          _ws = null;
          _scheduleReconnect(
            LiveRoomInfo(
              platform: LivePlatform.bilibili,
              roomId: realIdStr,
              realRoomId: realIdStr,
              title: '',
              anchorName: '',
              living: true,
            ),
            realIdStr,
            gen,
          );
        },
      );
    } finally {
      http.close(force: true);
    }
  }

  Future<String> _fetchBiliGuestBuvid3(HttpClient http) async {
    try {
      final req =
          await http.getUrl(Uri.parse('https://api.bilibili.com/x/frontend/finger/spi'));
      final resp = await req.close();
      final j = jsonDecode(await utf8.decodeStream(resp));
      if (j is Map && j['data'] is Map) {
        return (j['data']['b_3'] ?? '').toString().trim();
      }
    } catch (_) {}
    return '';
  }

  Future<String> _fetchBiliWbiMixinKey(HttpClient http, String cookie) async {
    try {
      final req =
          await http.getUrl(Uri.parse('https://api.bilibili.com/x/web-interface/nav'));
      if (cookie.isNotEmpty) req.headers.set('Cookie', cookie);
      final resp = await req.close();
      final j = jsonDecode(await utf8.decodeStream(resp));
      if (j is Map && j['data'] is Map && j['data']['wbi_img'] is Map) {
        final wbi = j['data']['wbi_img'] as Map;
        final imgUrl = (wbi['img_url'] ?? '').toString();
        final subUrl = (wbi['sub_url'] ?? '').toString();
        final imgKey = imgUrl.split('/').last.split('.').first;
        final subKey = subUrl.split('/').last.split('.').first;
        final raw = '$imgKey$subKey';
        if (raw.length >= 64) {
          return _wbiMixinTab.map((i) => raw[i]).join();
        }
      }
    } catch (_) {}
    return '';
  }

  // ============================================================
  //  抖音直播弹幕（对齐 SimpleLive：webmssdk 真签名 + WS push/v2 + Protobuf + gzip）
  // ============================================================

  /// 对齐 SimpleLive `DouyinSign.getMsStub`：拼固定参数串并求 MD5
  static String computeDouyinMsStub(String roomId, String uniqueId) {
    final sigParams = [
      'live_id=1',
      'aid=6383',
      'version_code=180800',
      'webcast_sdk_version=1.3.0',
      'room_id=$roomId',
      'sub_room_id=',
      'sub_channel_id=',
      'did_rule=3',
      'user_unique_id=$uniqueId',
      'device_platform=web',
      'device_type=',
      'ac=',
      'identity=audience',
    ].join(',');
    return md5Hex(sigParams);
  }

  /// 调用 Android 原生 WebView 签名桥执行 SimpleLive 同款 `getMSSDKSignature`
  Future<String> _signDouyinWs(String roomId, String uniqueId) async {
    final msStub = computeDouyinMsStub(roomId, uniqueId);
    try {
      final sig = await _douyinSignChannel.invokeMethod<String>('sign', {
        'msStub': msStub,
        'userAgent': douyinUserAgent,
      });
      final clean = (sig ?? '').trim();
      if (clean.isNotEmpty) return clean;
    } catch (e) {
      Log.i('live_dm', '抖音弹幕原生签名失败');
    }
    return '';
  }

  static String _randomDouyinUserId() {
    final rnd = math.Random.secure();
    final buf = StringBuffer('73');
    for (var i = 0; i < 17; i++) {
      buf.write(rnd.nextInt(10));
    }
    return buf.toString();
  }

  Future<void> _connectDouyin(LiveRoomInfo room, String realId, int gen) async {
    await LiveService.I.ensureLoaded();
    await LiveDanmakuPrefs.I.ensureLoaded();
    if (gen != _gen) return;

    // 抖音弹幕 push/v2 必须使用 19 位长 room_id（id_str），若传入的是短 web_rid 则先换算
    var targetRoomId = realId.trim();
    if (targetRoomId.length < 15) {
      try {
        final detail =
            await LiveService.I.fetchRoomInfo(LivePlatform.douyin, targetRoomId);
        final resolved = (detail?.realRoomId ?? '').trim();
        if (resolved.length >= 15) targetRoomId = resolved;
      } catch (_) {}
    }
    if (gen != _gen) return;

    var cookie = LiveService.I.douyinCookie.trim();
    if (cookie.isEmpty) {
      cookie = await _fetchDouyinGuestCookie();
    }
    if (cookie.isEmpty) {
      cookie = _douyinDefaultCookie;
    }
    if (gen != _gen) return;

    final userUniqueId = _randomDouyinUserId();
    final sign = await _signDouyinWs(targetRoomId, userUniqueId);
    if (gen != _gen) return;
    if (sign.isEmpty) {
      throw StateError('抖音弹幕签名生成失败');
    }

    final ts = DateTime.now().millisecondsSinceEpoch;
    final browserVersion = douyinUserAgent.replaceFirst('Mozilla/', '');
    final hosts = [
      'webcast3-ws-web-lq.douyin.com',
      'webcast5-ws-web-lf.douyin.com',
    ];
    WebSocket? ws;
    Object? lastErr;
    for (final host in hosts) {
      final baseUri = Uri(
        scheme: 'wss',
        host: host,
        path: '/webcast/im/push/v2/',
        queryParameters: {
          'app_name': 'douyin_web',
          'version_code': '180800',
          'webcast_sdk_version': '1.3.0',
          'update_version_code': '1.3.0',
          'compress': 'gzip',
          'cursor': 'h-1_t-${ts}_r-1_d-1_u-1',
          'host': 'https://live.douyin.com',
          'aid': '6383',
          'live_id': '1',
          'did_rule': '3',
          'debug': 'false',
          'maxCacheMessageNumber': '20',
          'endpoint': 'live_pc',
          'support_wrds': '1',
          'im_path': '/webcast/im/fetch/',
          'user_unique_id': userUniqueId,
          'device_platform': 'web',
          'cookie_enabled': 'true',
          'screen_width': '1920',
          'screen_height': '1080',
          'browser_language': 'zh-CN',
          'browser_platform': 'Win32',
          'browser_name': 'Mozilla',
          'browser_version': browserVersion,
          'browser_online': 'true',
          'tz_name': 'Asia/Shanghai',
          'identity': 'audience',
          'room_id': targetRoomId,
          'heartbeatDuration': '0',
        },
      );
      final url = '$baseUri&signature=$sign';
      try {
        ws = await WebSocket.connect(
          url,
          headers: {
            'User-Agent': douyinUserAgent,
            'Cookie': cookie,
            'Origin': 'https://live.douyin.com',
          },
        );
        break;
      } catch (e) {
        lastErr = e;
        Log.i('live_dm', '抖音弹幕节点连接失败');
      }
    }
    if (ws == null) {
      throw lastErr ?? StateError('抖音弹幕连接失败');
    }
    if (gen != _gen) {
      await ws.close();
      return;
    }
    _ws = ws;
    _retryCount = 0;
    onStatusChanged?.call('已连接');
    Log.i('live_dm', '抖音弹幕已连接 room=$targetRoomId');

    // 对齐 SimpleLive joinRoom：连上立刻发首帧心跳触发下发
    try {
      ws.add(encodeDouyinPushFrame(payloadType: 'hb'));
    } catch (_) {}

    _hbTimer?.cancel();
    _hbTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (gen != _gen || _ws != ws) return;
      try {
        ws!.add(encodeDouyinPushFrame(payloadType: 'hb'));
      } catch (_) {}
    });

    _sub = ws.listen(
      (data) {
        if (gen != _gen || _ws != ws || data is! List<int>) return;
        final res = decodeDouyinPushFrame(Uint8List.fromList(data));
        if (res.needAck && res.internalExt.isNotEmpty) {
          try {
            ws!.add(encodeDouyinPushFrame(
              logId: res.logId,
              payloadType: 'ack',
              payload: Uint8List.fromList(utf8.encode(res.internalExt)),
            ));
          } catch (_) {}
        }
        for (final m in res.messages) {
          _enqueue(m);
        }
      },
      onError: (e) {
        if (gen != _gen || _ws != ws) return;
        Log.i('live_dm', '抖音弹幕连接异常');
        _ws = null;
        _scheduleReconnect(room, realId, gen);
      },
      onDone: () {
        if (gen != _gen || _ws != ws) return;
        _ws = null;
        _scheduleReconnect(room, realId, gen);
      },
    );
  }

  Future<String> _fetchDouyinGuestCookie() async {
    final http = HttpClient()..userAgent = _ua;
    try {
      final req = await http.getUrl(Uri.parse('https://live.douyin.com/'));
      final resp = await req.close();
      await resp.drain();
      for (final raw in resp.headers['set-cookie'] ?? const <String>[]) {
        final m = RegExp(r'ttwid=([^;,\s]+)').firstMatch(raw);
        if (m != null) return 'ttwid=${m.group(1)}';
      }
    } catch (_) {
    } finally {
      http.close(force: true);
    }
    return '';
  }

  static String _extractCookieValue(String cookie, String key) {
    final m = RegExp('(?:^|;\\s*)${RegExp.escape(key)}=([^;\\s]+)').firstMatch(cookie);
    return m?.group(1)?.trim() ?? '';
  }

  // ============================================================
  //  协议编解码工具（公开 static 便于单元测试覆盖）
  // ============================================================

  /// 封装 B站 16 字节大端二进制包
  static Uint8List encodeBiliPacket({
    required int op,
    required Uint8List body,
    int protoVer = 1,
    int seq = 1,
  }) {
    final total = 16 + body.length;
    final bd = ByteData(total)
      ..setUint32(0, total, Endian.big)
      ..setUint16(4, 16, Endian.big)
      ..setUint16(6, protoVer, Endian.big)
      ..setUint32(8, op, Endian.big)
      ..setUint32(12, seq, Endian.big);
    final out = bd.buffer.asUint8List();
    out.setRange(16, total, body);
    return out;
  }

  /// 解析 B站二进制弹幕帧（支持 protoVer=0 原始 JSON 与 protoVer=2 zlib 嵌套包）
  static List<LiveDanmakuMessage> decodeBiliPackets(Uint8List raw) {
    final out = <LiveDanmakuMessage>[];
    var off = 0;
    while (off + 16 <= raw.length) {
      final bd = ByteData.sublistView(raw, off);
      final pLen = bd.getUint32(0, Endian.big);
      final hLen = bd.getUint16(4, Endian.big);
      final ver = bd.getUint16(6, Endian.big);
      final op = bd.getUint32(8, Endian.big);
      if (pLen < 16 || hLen < 16 || hLen > pLen || off + pLen > raw.length) {
        break;
      }
      final payload = raw.sublist(off + hLen, off + pLen);
      if (op == 5) {
        if (ver == 0) {
          final msg = _parseBiliJsonPayload(payload);
          if (msg != null) out.add(msg);
        } else if (ver == 2) {
          try {
            final decompressed = Uint8List.fromList(zlib.decode(payload));
            out.addAll(decodeBiliPackets(decompressed));
          } catch (_) {}
        }
      }
      off += pLen;
    }
    return out;
  }

  static LiveDanmakuMessage? _parseBiliJsonPayload(Uint8List payload) {
    try {
      final j = jsonDecode(utf8.decode(payload, allowMalformed: true));
      if (j is! Map) return null;
      final cmd = (j['cmd'] ?? '').toString();
      if (cmd.startsWith('DANMU_MSG')) {
        final info = j['info'];
        if (info is! List || info.length < 3) return null;
        final text = (info[1] ?? '').toString().trim();
        if (text.isEmpty) return null;
        final userArr = info[2];
        final sender = (userArr is List && userArr.length >= 2)
            ? (userArr[1] ?? '').toString().trim()
            : '';
        Color color = Colors.white;
        final meta = info[0];
        if (meta is List && meta.length >= 4 && meta[3] is num) {
          final rgb = (meta[3] as num).toInt() & 0xFFFFFF;
          if (rgb > 0) color = Color(0xFF000000 | rgb);
        }
        return LiveDanmakuMessage(
          sender: sender,
          text: text,
          color: color,
          receivedAt: DateTime.now(),
        );
      }
      if (cmd == 'SUPER_CHAT_MESSAGE' && j['data'] is Map) {
        final data = j['data'] as Map;
        final text = (data['message'] ?? '').toString().trim();
        if (text.isEmpty) return null;
        final user = data['user_info'] is Map
            ? (data['user_info']['uname'] ?? '').toString().trim()
            : '';
        return LiveDanmakuMessage(
          sender: user,
          text: 'SC: $text',
          color: const Color(0xFFFFD54F),
          receivedAt: DateTime.now(),
          isSuperChat: true,
        );
      }
    } catch (_) {}
    return null;
  }

  /// 构造抖音 Protobuf PushFrame（用于心跳 hb 与回执 ack）
  static Uint8List encodeDouyinPushFrame({
    int logId = 0,
    required String payloadType,
    Uint8List? payload,
  }) {
    final buf = BytesBuilder(copy: false);
    if (logId > 0) {
      // field 2, wire type 0 (varint)
      _pbWriteVarint(buf, (2 << 3) | 0);
      _pbWriteVarint(buf, logId);
    }
    final ptBytes = utf8.encode(payloadType);
    // field 7, wire type 2 (length-delimited)
    _pbWriteVarint(buf, (7 << 3) | 2);
    _pbWriteVarint(buf, ptBytes.length);
    buf.add(ptBytes);
    if (payload != null && payload.isNotEmpty) {
      // field 8, wire type 2
      _pbWriteVarint(buf, (8 << 3) | 2);
      _pbWriteVarint(buf, payload.length);
      buf.add(payload);
    }
    return buf.takeBytes();
  }

  /// 解析抖音 Protobuf PushFrame → gzip Response → WebcastChatMessage
  static ({
    int logId,
    bool needAck,
    String internalExt,
    List<LiveDanmakuMessage> messages,
  }) decodeDouyinPushFrame(Uint8List raw) {
    var logId = 0;
    Uint8List? payload;
    final reader = _PbReader(raw);
    while (!reader.eof) {
      final tag = reader.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 2 && wire == 0) {
        logId = reader.readVarint();
      } else if (field == 8 && wire == 2) {
        payload = reader.readBytes();
      } else {
        reader.skip(wire);
      }
    }
    if (payload == null || payload.isEmpty) {
      return (logId: logId, needAck: false, internalExt: '', messages: const []);
    }
    Uint8List body = payload;
    if (body.length >= 2 && body[0] == 0x1F && body[1] == 0x8B) {
      try {
        body = Uint8List.fromList(gzip.decode(body));
      } catch (_) {
        return (logId: logId, needAck: false, internalExt: '', messages: const []);
      }
    }

    var needAck = false;
    var internalExt = '';
    final msgs = <LiveDanmakuMessage>[];
    final r2 = _PbReader(body);
    while (!r2.eof) {
      final tag = r2.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1 && wire == 2) {
        final msgBytes = r2.readBytes();
        final parsed = _decodeDouyinMessage(msgBytes);
        if (parsed != null) msgs.add(parsed);
      } else if (field == 5 && wire == 2) {
        internalExt = utf8.decode(r2.readBytes(), allowMalformed: true);
      } else if (field == 9 && wire == 0) {
        needAck = r2.readVarint() != 0;
      } else {
        r2.skip(wire);
      }
    }
    return (
      logId: logId,
      needAck: needAck,
      internalExt: internalExt,
      messages: msgs,
    );
  }

  static LiveDanmakuMessage? _decodeDouyinMessage(Uint8List raw) {
    var method = '';
    Uint8List? payload;
    final r = _PbReader(raw);
    while (!r.eof) {
      final tag = r.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 1 && wire == 2) {
        method = utf8.decode(r.readBytes(), allowMalformed: true);
      } else if (field == 2 && wire == 2) {
        payload = r.readBytes();
      } else {
        r.skip(wire);
      }
    }
    if (method != 'WebcastChatMessage' || payload == null || payload.isEmpty) {
      return null;
    }
    var sender = '';
    var content = '';
    final rc = _PbReader(payload);
    while (!rc.eof) {
      final tag = rc.readVarint();
      final field = tag >> 3;
      final wire = tag & 0x7;
      if (field == 2 && wire == 2) {
        final userBytes = rc.readBytes();
        final ru = _PbReader(userBytes);
        while (!ru.eof) {
          final ut = ru.readVarint();
          final uf = ut >> 3;
          final uw = ut & 0x7;
          if (uf == 3 && uw == 2) {
            sender = utf8.decode(ru.readBytes(), allowMalformed: true).trim();
          } else {
            ru.skip(uw);
          }
        }
      } else if (field == 3 && wire == 2) {
        content = utf8.decode(rc.readBytes(), allowMalformed: true).trim();
      } else {
        rc.skip(wire);
      }
    }
    if (content.isEmpty) return null;
    return LiveDanmakuMessage(
      sender: sender,
      text: content,
      color: Colors.white,
      receivedAt: DateTime.now(),
    );
  }

  static void _pbWriteVarint(BytesBuilder buf, int value) {
    var v = value;
    while (v < 0 || v >= 0x80) {
      buf.addByte((v & 0x7F) | 0x80);
      v = v >>> 7;
    }
    buf.addByte(v & 0x7F);
  }

  /// 纯 Dart RFC 1321 MD5（供 B站 WBI 签名，零外部包依赖）
  static String md5Hex(String input) {
    final bytes = utf8.encode(input);
    final bitLen = bytes.length * 8;
    final padLen = ((56 - (bytes.length + 1) % 64) + 64) % 64;
    final data = Uint8List(bytes.length + 1 + padLen + 8);
    data.setRange(0, bytes.length, bytes);
    data[bytes.length] = 0x80;
    final bd = ByteData.sublistView(data);
    bd.setUint32(data.length - 8, bitLen & 0xFFFFFFFF, Endian.little);
    bd.setUint32(
        data.length - 4, (bitLen ~/ 0x100000000) & 0xFFFFFFFF, Endian.little);

    const s = [
      7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
      5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
      6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21,
    ];
    const k = [
      0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee,
      0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
      0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
      0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
      0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
      0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
      0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
      0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
      0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
      0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
      0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05,
      0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
      0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039,
      0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
      0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
      0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391,
    ];
    var a0 = 0x67452301;
    var b0 = 0xefcdab89;
    var c0 = 0x98badcfe;
    var d0 = 0x10325476;
    for (var i = 0; i < data.length; i += 64) {
      final m =
          List<int>.generate(16, (j) => bd.getUint32(i + j * 4, Endian.little));
      var a = a0, b = b0, c = c0, d = d0;
      for (var j = 0; j < 64; j++) {
        int f, g;
        if (j < 16) {
          f = (b & c) | ((~b & 0xFFFFFFFF) & d);
          g = j;
        } else if (j < 32) {
          f = (d & b) | ((~d & 0xFFFFFFFF) & c);
          g = (5 * j + 1) % 16;
        } else if (j < 48) {
          f = b ^ c ^ d;
          g = (3 * j + 5) % 16;
        } else {
          f = c ^ (b | (~d & 0xFFFFFFFF));
          g = (7 * j) % 16;
        }
        f = (f + a + k[j] + m[g]) & 0xFFFFFFFF;
        a = d;
        d = c;
        c = b;
        final rot = ((f << s[j]) | (f >> (32 - s[j]))) & 0xFFFFFFFF;
        b = (b + rot) & 0xFFFFFFFF;
      }
      a0 = (a0 + a) & 0xFFFFFFFF;
      b0 = (b0 + b) & 0xFFFFFFFF;
      c0 = (c0 + c) & 0xFFFFFFFF;
      d0 = (d0 + d) & 0xFFFFFFFF;
    }
    String leHex(int v) => [0, 8, 16, 24]
        .map((sh) => ((v >> sh) & 0xFF).toRadixString(16).padLeft(2, '0'))
        .join();
    return '${leHex(a0)}${leHex(b0)}${leHex(c0)}${leHex(d0)}';
  }
}

class _PbReader {
  _PbReader(this.data);
  final Uint8List data;
  int pos = 0;

  bool get eof => pos >= data.length;

  int readVarint() {
    var result = 0;
    var shift = 0;
    while (pos < data.length) {
      final b = data[pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) break;
      shift += 7;
      if (shift > 63) break;
    }
    return result;
  }

  Uint8List readBytes() {
    final len = readVarint();
    if (len <= 0 || pos + len > data.length) {
      pos = data.length;
      return Uint8List(0);
    }
    final slice = data.sublist(pos, pos + len);
    pos += len;
    return slice;
  }

  void skip(int wireType) {
    switch (wireType) {
      case 0:
        readVarint();
      case 1:
        pos = math.min(data.length, pos + 8);
      case 2:
        final len = readVarint();
        pos = math.min(data.length, pos + math.max(0, len));
      case 5:
        pos = math.min(data.length, pos + 4);
      default:
        pos = data.length;
    }
  }
}
