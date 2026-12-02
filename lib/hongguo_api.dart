import 'dart:io';

import 'package:flutter/services.dart';

import 'log.dart';
import 'session.dart';

/// 红果短剧的 Flutter 侧封装。
///
/// 底层是项目里内嵌的 `com.hongguo.api`（Java/Kotlin），通过 MethodChannel
/// 调用。这样做的理由：
///   · 红果的接口签名（SM3 + PureSign）和视频解密（AES-V3）是逆向出来的，
///     自己用 Dart 重写风险高、维护成本大；
///   · 原生包已经过上游验证，跟着项目更新即可；
///   · 只增加约 1.3MB 体积（okhttp + bouncycastle）。
class HongguoApi {
  HongguoApi._();
  static final HongguoApi I = HongguoApi._();

  static const _ch = MethodChannel('top.syncwe.sw_app/hongguo');

  /// 搜索短剧
  ///
  /// 返回每项：{seriesId, title, cover, episodeCount, score, playCount, hot, tags}
  Future<List<Map<String, dynamic>>> search(String query,
      {int limit = 20}) async {
    if (query.trim().isEmpty) return const [];
    try {
      final raw = await _ch.invokeMethod<List<dynamic>>('search', {
        'query': query.trim(),
        'limit': limit,
      });
      if (raw == null) return const [];
      return [
        for (final it in raw)
          if (it is Map) Map<String, dynamic>.from(it),
      ];
    } on PlatformException catch (e) {
      Log.i('hongguo', 'search 失败 ${e.code}: ${e.message}');
      return const [];
    } catch (e) {
      Log.i('hongguo', 'search 异常: $e');
      return const [];
    }
  }

  /// 取剧集详情
  ///
  /// 返回：{seriesId, title, cover, abstract, status, total, episodes}
  /// episodes 每项：{index, episode, vid, title, duration, cover}
  /// **vid 是取流的关键**，没有它就播不了。
  Future<Map<String, dynamic>?> detail(String seriesId) async {
    if (seriesId.trim().isEmpty) return null;
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('detail', {
        'seriesId': seriesId.trim(),
      });
      return raw == null ? null : Map<String, dynamic>.from(raw);
    } on PlatformException catch (e) {
      Log.i('hongguo', 'detail 失败 ${e.code}: ${e.message}');
      return null;
    } catch (e) {
      Log.i('hongguo', 'detail 异常: $e');
      return null;
    }
  }

  /// 红果的「虚拟播放地址」域名。
  ///
  /// 为什么需要这个：
  ///   两台手机各自本地解密、各自播本地文件，服务器只当遥控器同步进度。
  ///   但服务端的 `play-remote` 要求一个 https 公网地址才肯广播
  ///   （index.js normalizeRemoteVideoUrl）。所以用一个假域名占位：
  ///   · 服务端只做格式校验，不会真的去请求它
  ///   · 客户端识别这个域名后，走「本地解密 → 播本地」那条路
  ///
  /// 形如：https://hongguo.cdn/7675673932682251326/7675690091511041048
  ///                       ↑ seriesId            ↑ vid
  static const String fakeHost = 'hongguo.cdn';

  /// 拼虚拟地址
  ///
  /// seriesId 为空时会拼出 `https://hongguo.cdn//{vid}`（双斜杠），
  /// 对面手机解析出来的 pathSegments 只有 1 段，parseFakeUrl 直接返回 null，
  /// 于是片库匹配失败、徽标显示 0、分集面板空白。
  /// 这里在 seriesId 为空时改用 `_` 占位，保证地址结构合法。
  static String fakeUrl(String seriesId, String vid) {
    final sid = seriesId.trim().isEmpty ? '_' : seriesId.trim();
    return 'https://$fakeHost/$sid/${vid.trim()}';
  }

  /// 解析虚拟地址；不是红果的返回 null。
  ///
  /// 兼容三种历史形态：
  ///   · `https://hongguo.cdn/<sid>/<vid>`  正常
  ///   · `https://hongguo.cdn//<vid>`       老版本 seriesId 为空（双斜杠）
  ///   · `https://hongguo.cdn/_/<vid>`      新版本占位 sid
  static ({String seriesId, String vid})? parseFakeUrl(String url) {
    if (!url.contains(fakeHost)) return null;
    try {
      final u = Uri.parse(url);
      // 手工切分，不用 pathSegments——后者会把空段丢掉，
      // 导致 `//<vid>` 只剩 1 段而解析失败。
      var p = u.path;
      if (p.startsWith('/')) p = p.substring(1);
      final raw = p.split('/');
      // 去掉空段，但保留位置信息用于判断 sid 是否缺失
      final segs = raw.where((e) => e.trim().isNotEmpty).toList();
      if (segs.isEmpty) return null;
      if (segs.length == 1) {
        // 只有 vid：seriesId 缺失
        final vid = segs[0].trim();
        return vid.isEmpty ? null : (seriesId: '', vid: vid);
      }
      final sid = segs[0].trim();
      final vid = segs[1].trim();
      if (vid.isEmpty) return null;
      return (seriesId: sid == '_' ? '' : sid, vid: vid);
    } catch (_) {
      return null;
    }
  }

  /// 取流（AppSource 路线）：下载 + 解密成标准 mp4，返回本地路径。
  ///
  /// 这是**慢路径**（红果单集 2-5 分钟，约 3-10 秒下载解密），
  /// 但付费集也能拿到，画质可选。返回的 url 是 `file://` 形式。
  ///
  /// 同一集重复调用会命中本地缓存（Stream.cachedPath），秒返回。
  Future<Map<String, dynamic>?> play(String vid, {String quality = 'best'}) async {
    if (vid.trim().isEmpty) return null;
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('play', {
        'vid': vid.trim(),
        'quality': quality,
      });
      if (raw == null) return null;
      final m = Map<String, dynamic>.from(raw);
      Log.i('hongguo', 'play 就绪 ${m['path']}');
      return m;
    } on PlatformException catch (e) {
      Log.i('hongguo', 'play 失败 ${e.code}: ${e.message}');
      return null;
    } catch (e) {
      Log.i('hongguo', 'play 异常: $e');
      return null;
    }
  }

  /// 官网分集（免签，快）
  /// 直接从 hongguoduanju.com 的 SSR 页面抓 vid 列表，不需要签名。
  /// 返回：{seriesId, title, cover, total, webAccessible, episodes}
  /// episodes 每项：{index, episode, vid, webAvailable}
  ///
  /// webAvailable=false 表示这集在官网拿不到直链（付费集）。
  Future<Map<String, dynamic>?> webEpisodes(String seriesId) async {
    if (seriesId.trim().isEmpty) return null;
    try {
      final raw =
          await _ch.invokeMethod<Map<dynamic, dynamic>>('webEpisodes', {
        'seriesId': seriesId.trim(),
      });
      return raw == null ? null : Map<String, dynamic>.from(raw);
    } on PlatformException catch (e) {
      Log.i('hongguo', 'webEpisodes 失败 ${e.code}: ${e.message}');
      return null;
    } catch (e) {
      Log.i('hongguo', 'webEpisodes 异常: $e');
      return null;
    }
  }

  /// 官网单集直链（免签，明文 mp4，无需解密）
  ///
  /// 返回 {url, quality}。付费集返回 null（官网只给免费集 360p）。
  Future<Map<String, dynamic>?> webUrl(String seriesId, String vid) async {
    if (seriesId.trim().isEmpty || vid.trim().isEmpty) return null;
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('webUrl', {
        'seriesId': seriesId.trim(),
        'vid': vid.trim(),
      });
      if (raw == null) return null;
      final m = Map<String, dynamic>.from(raw);
      Log.i('hongguo', 'webUrl 命中 ${m['url']}');
      return m;
    } on PlatformException catch (e) {
      Log.i('hongguo', 'webUrl 失败 ${e.code}: ${e.message}');
      return null;
    } catch (e) {
      Log.i('hongguo', 'webUrl 异常: $e');
      return null;
    }
  }

  /// NAS 上的红果代理服务地址（含端口）。
  ///
  /// 为什么要有这一层：
  ///   · AppSource 的本地解密产物是 `file://`，另一台手机拿不到，
  ///     一起看根本不可能；
  ///   · 服务端 play-remote 只接受公网地址（现已放开 20312 端口的 http）；
  ///   · 所以解密搬到 NAS 上做一次，两台手机拉同一个地址。
  ///
  /// 留空表示用本地解密（单机看可以，一起看不行）。
  static String serverBase = '';

  /// 从服务端地址推导红果代理地址。
  ///
  /// 服务端是 http://xzkb0703.xyz:20311，红果代理在同主机的 20312。
  /// 这样用户不用再填一次地址。
  static String get effectiveServerBase {
    if (serverBase.trim().isNotEmpty) return serverBase.trim();
    final base = AppSession.I.baseUrl.trim();
    if (base.isEmpty) return '';
    try {
      final u = Uri.parse(base);
      if (u.host.isEmpty) return '';
      return '${u.scheme}://${u.host}:20312';
    } catch (_) {
      return '';
    }
  }

  /// 把一集解析成可直接播放的 URL。
  ///
  /// 优先级：
  ///   ① NAS 代理（两台手机都能拉，一起看可用）
  ///   ② 本地解密（只有本机能看）
  ///   ③ 官网 360p 预览（免签，但只有约 10 秒）
  Future<Map<String, dynamic>?> resolvePlayUrl(
    String seriesId,
    String vid, {
    String quality = 'best',
  }) async {
    if (vid.trim().isEmpty) return null;

    // ① NAS 代理
    final srv = effectiveServerBase;
    if (srv.isNotEmpty) {
      final url = '$srv/hg/stream/${vid.trim()}?q=$quality';
      // 探一下服务在不在，别把死地址丢给播放器
      final ok = await _probe(url);
      if (ok) {
        Log.i('hongguo', 'NAS 代理就绪 $url');
        return {'url': url, 'via': 'NAS代理', 'quality': quality};
      }
      Log.i('hongguo', 'NAS 代理不可达 $srv，退回本地解密');
    }

    // ② 本地解密
    final local = await play(vid, quality: quality);
    if (local != null) {
      return {
        'url': (local['url'] ?? '').toString(),
        'via': '本地解密',
        'quality': quality,
      };
    }

    // ③ 官网预览
    final w = await webUrl(seriesId, vid);
    if (w != null) {
      return {
        'url': (w['url'] ?? '').toString(),
        'via': '官网预览',
        'quality': w['quality'] ?? '360p',
      };
    }
    return null;
  }

  /// 探活：HEAD 请求，2 秒超时。
  Future<bool> _probe(String url) async {
    try {
      final resp = await HttpClient()
          .headUrl(Uri.parse(url))
          .timeout(const Duration(seconds: 2))
          .then((req) => req.close())
          .timeout(const Duration(seconds: 2));
      // 200/206 都算活（206 是 Range 响应）
      final ok = resp.statusCode == 200 || resp.statusCode == 206;
      await resp.drain<void>();
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// 查询本机红果解密缓存占用（字节数 + 文件数）
  Future<({int bytes, int count})> cacheStats() async {
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('cacheStats');
      final bytes = (raw?['bytes'] as num?)?.toInt() ?? 0;
      final count = (raw?['count'] as num?)?.toInt() ?? 0;
      return (bytes: bytes, count: count);
    } catch (e) {
      Log.i('hongguo', 'cacheStats 异常: $e');
      return (bytes: 0, count: 0);
    }
  }

  /// 清理本机红果解密缓存（返回删除文件数与释放字节数）
  Future<({int removed, int freedBytes})> clearCache() async {
    try {
      final raw = await _ch.invokeMethod<Map<dynamic, dynamic>>('clearCache');
      final removed = (raw?['removed'] as num?)?.toInt() ?? 0;
      final freedBytes = (raw?['freedBytes'] as num?)?.toInt() ?? 0;
      Log.i('hongguo', '清理缓存 removed=$removed freedBytes=$freedBytes');
      return (removed: removed, freedBytes: freedBytes);
    } catch (e) {
      Log.i('hongguo', 'clearCache 异常: $e');
      return (removed: 0, freedBytes: 0);
    }
  }
}
