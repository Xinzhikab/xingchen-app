import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'log.dart';

/// 一条刮削结果
class ScrapeResult {
  ScrapeResult({
    required this.source,
    required this.title,
    this.year = '',
    this.posterUrl = '',
    this.overview = '',
    this.tags = const [],
    this.score = 0,
  });

  /// 来源：'tmdb' / 'douban'
  final String source;
  final String title;
  final String year;
  final String posterUrl;
  final String overview;
  final List<String> tags;

  /// 匹配度分数，用于多源结果排序（越大越好）
  final double score;

  bool get usable => posterUrl.isNotEmpty || overview.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'source': source,
        'title': title,
        'year': year,
        'posterUrl': posterUrl,
        'overview': overview,
        'tags': tags,
      };
}

/// 影视元数据刮削器：TMDB 主力 + 豆瓣兜底。
///
/// 为什么是这两个（2026-11 实测结论）：
///
///   | 源 | API 连通 | 图床连通 | 需 Key | 备注 |
///   |---|---|---|---|---|
///   | TMDB | ✅ 手机通 | ✅ image.tmdb.org 直连 200 | 需免费 Key | 海报最漂亮，中文数据全 |
///   | 豆瓣 | ✅ 网页可爬 | ❌ 图床 418 防盗链 | 不需 | 只能拿文字，海报加载不出来 |
///   | Bangumi | ❌ api.bgm.tv TLS 阻断 | ❌ lain.bgm.tv 阻断 | 不需 | 番剧数据最好但用不了 |
///   | Jikan(MAL) | ❌ 超时 | ✅ cdn.myanimelist 通 | 不需 | API 不通 |
///   | AniList | ❌ 超时 | ❌ 超时 | 不需 | 用不了 |
///
/// 结论：**TMDB 是唯一 API + 图床都通的源**，所以做主力；
/// 豆瓣 API 通但图床防盗链，只能提供文字（简介/年份），做兜底。
class Scraper {
  Scraper._();

  /// TMDB 凭据。留空则只走豆瓣。
  ///
  /// 申请：https://www.themoviedb.org/settings/api （免费，秒批）
  ///
  /// **支持两种格式，自动识别**：
  ///   - v3 "API Key (auth)"：32 位十六进制 → 走 `?api_key=xxx`
  ///   - v4 "API Read Access Token"：`eyJ...` 开头的 JWT → 走
  ///     `Authorization: Bearer xxx`
  ///
  /// 用户第一次很容易把 v4 Token 填进 v3 的位置，那样 TMDB 会返回
  /// 401 或者直接连不上，所以这里自动判断，两种都收。
  static String tmdbApiKey = '';

  /// 是否是 v4 JWT（Bearer Token）
  static bool get _isV4Token {
    final k = tmdbApiKey.trim();
    return k.startsWith('eyJ') || k.split('.').length == 3;
  }

  /// 取 v3 的 32 位 Key；填的是 v4 Token 时返回空
  static String get _v3Key {
    final k = tmdbApiKey.trim();
    if (k.isEmpty || _isV4Token) return '';
    return k;
  }

  /// 拼 TMDB 请求：v3 用 query 参数，v4 用 Authorization 头
  static ({String url, Map<String, String>? headers}) _tmdbReq(
      String path, Map<String, String> params) {
    final q = params.entries
        .map((e) => '${e.key}=${Uri.encodeComponent(e.value)}')
        .join('&');
    if (_isV4Token) {
      return (
        url: 'https://api.themoviedb.org/3$path?$q',
        headers: {'Authorization': 'Bearer ${tmdbApiKey.trim()}'},
      );
    }
    return (
      url: 'https://api.themoviedb.org/3$path?api_key=${_v3Key}&$q',
      headers: null,
    );
  }

  /// TMDB 中文优先（zh-CN 返回简体中文标题和简介）
  static const String _tmdbLang = 'zh-CN';

  static const String _ua =
      'Mozilla/5.0 (Linux; Android 13; V2527A) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static final HttpClient _client = HttpClient()
    // TMDB 服务器在国外，给 12 秒；配合下面的单次重试，最坏 24 秒。
    // 原来 25 秒 × 2 次 = 50 秒，用户看到「正在搜索…」半天不动，以为卡死。
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 20)
    ..autoUncompress = true;

  /// 统一 GET → JSON，带一次重试。失败返回 null，不抛异常。
  ///
  /// 为什么要重试：TMDB 的 DNS 有时会解析到较慢的节点，
  /// 第一次连接超时、第二次走已建立的连接就通了（实测常见）。
  static Future<dynamic> _getJson(String url,
      {Map<String, String>? headers, int timeoutSec = 12}) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final req = await _client
            .getUrl(Uri.parse(url))
            .timeout(Duration(seconds: timeoutSec));
        req.headers.set('User-Agent', _ua);
        req.headers.set('Accept', 'application/json');
        headers?.forEach(req.headers.set);
        final resp = await req.close().timeout(Duration(seconds: timeoutSec));
        if (resp.statusCode != 200) {
          final body = await resp.transform(utf8.decoder).join();
          Log.i('scraper', 'HTTP ${resp.statusCode} $url body=${body.length > 200 ? body.substring(0, 200) : body}');
          // 401/404 重试没用，直接返回
          if (resp.statusCode == 401 || resp.statusCode == 404) return null;
          continue;
        }
        final body = await resp.transform(utf8.decoder).join();
        return jsonDecode(body);
      } catch (e) {
        Log.i('scraper', 'GET attempt ${attempt + 1} failed $url: $e');
        if (attempt == 1) return null;
      }
    }
    return null;
  }

  /// 统一 GET → 纯文本。失败返回 null。
  static Future<String?> _getText(String url,
      {Map<String, String>? headers, int timeoutSec = 20}) async {
    try {
      final req = await _client
          .getUrl(Uri.parse(url))
          .timeout(Duration(seconds: timeoutSec));
      req.headers.set('User-Agent', _ua);
      headers?.forEach(req.headers.set);
      final resp = await req.close().timeout(Duration(seconds: timeoutSec));
      if (resp.statusCode != 200) {
        Log.i('scraper', 'HTTP ${resp.statusCode} $url');
        return null;
      }
      return await resp.transform(utf8.decoder).join();
    } catch (e) {
      Log.i('scraper', 'GET failed $url: $e');
      return null;
    }
  }

  // ============================================================
  //  TMDB（主力）
  // ============================================================
  static bool get tmdbReady => tmdbApiKey.trim().isNotEmpty;

  /// 搜 TMDB。`search/multi` 同时覆盖电影和剧集。
  static Future<List<ScrapeResult>> tmdb(String keyword,
      {int limit = 8}) async {
    if (!tmdbReady) return const [];
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];

    final req = _tmdbReq('/search/multi', {
      'language': _tmdbLang,
      'query': kw,
      'include_adult': 'false',
    });

    final j = await _getJson(req.url, headers: req.headers);
    if (j is! Map) return const [];
    final list = j['results'];
    if (list is! List) return const [];

    final out = <ScrapeResult>[];
    for (final e in list) {
      if (e is! Map) continue;
      // media_type: movie / tv / person，跳过人物
      final type = (e['media_type'] ?? '').toString();
      if (type == 'person') continue;

      // 标题：电影是 title，剧集是 name
      final title = (e['title'] ?? e['name'] ?? '').toString().trim();
      if (title.isEmpty) continue;

      // 海报：image.tmdb.org 直连可访问，无需防盗链头
      final posterPath = (e['poster_path'] ?? '').toString().trim();
      final poster = posterPath.isEmpty
          ? ''
          : 'https://image.tmdb.org/t/p/w500$posterPath';

      // 年份：电影 release_date，剧集 first_air_date
      var year = '';
      final date =
          (e['release_date'] ?? e['first_air_date'] ?? '').toString().trim();
      if (date.length >= 4) year = date.substring(0, 4);

      // 简介
      final overview = (e['overview'] ?? '').toString().trim();

      // 评分 0–10 → 0–1
      final vote = (e['vote_average'] as num?)?.toDouble() ?? 0;
      final score = (vote / 10).clamp(0.0, 1.0);

      final tags = <String>[if (type == 'tv') '剧集' else if (type == 'movie') '电影'];

      out.add(ScrapeResult(
        source: 'tmdb',
        title: title,
        year: year,
        posterUrl: poster,
        overview: overview,
        tags: tags,
        score: score,
      ));
      if (out.length >= limit) break;
    }
    Log.i('scraper', 'tmdb "$kw" → ${out.length} 条');
    return out;
  }

  // ============================================================
  //  豆瓣（兜底：只取文字，海报不可用）
  // ============================================================
  /// 搜豆瓣网页版。**注意：豆瓣图床有防盗链（418），
  /// 所以这里返回的 posterUrl 只能作为"有海报"的标记，
  /// 真正展示会被 _Poster 组件带上 Referer 才可能成功。**
  ///
  /// 主要价值是简介和年份——TMDB 搜不到的中文小众片，豆瓣往往有。
  static Future<List<ScrapeResult>> douban(String keyword,
      {int limit = 6}) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const [];
    final url = 'https://www.douban.com/search'
        '?q=${Uri.encodeComponent(kw)}&cat=1002';
    final html = await _getText(url, headers: {
      'Referer': 'https://www.douban.com/',
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    });
    if (html == null || html.isEmpty) return const [];

    final out = <ScrapeResult>[];
    final blocks = html.split(RegExp(r'<div class="result">'));
    for (final b in blocks.skip(1)) {
      if (out.length >= limit) break;

      final pm = RegExp(
              r'https://img\d+\.doubanio\.com/view/photo/[^"\s' "'" r']+\.jpg')
          .firstMatch(b);
      final poster = pm?.group(0) ?? '';

      // 标题：h3 里的 <a> 文本（中文名），title= 属性是原名
      var title = '';
      final h3m = RegExp(r'<h3>(.*?)</h3>', dotAll: true).firstMatch(b);
      if (h3m != null) {
        final am = RegExp(r'<a[^>]*>([^<]+)</a>').firstMatch(h3m.group(1)!);
        if (am != null) title = _stripHtml(am.group(1)!);
        title = title.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim();
      }
      if (title.isEmpty) {
        final tm = RegExp(r'title="([^"]+)"').firstMatch(b);
        if (tm != null) title = _stripHtml(tm.group(1)!);
      }
      if (title.isEmpty) continue;

      // 年份：subject-cast 里最后一个年份
      var year = '';
      var castLine = '';
      final castM =
          RegExp(r'<span class="subject-cast">([^<]*)</span>').firstMatch(b);
      if (castM != null) {
        castLine = _stripHtml(castM.group(1)!);
        final years = RegExp(r'(19|20)\d{2}').allMatches(castLine).toList();
        if (years.isNotEmpty) year = years.last.group(0)!;
      }
      // 简介：块末尾的 <p>
      var overview = '';
      final pM = RegExp(r'<p>([^<]+)</p>').firstMatch(b);
      if (pM != null) overview = _stripHtml(pM.group(1)!);
      if (overview.isEmpty) overview = castLine;

      double score = 0;
      final rm = RegExp(r'rating_nums">\s*([\d.]+)').firstMatch(b);
      if (rm != null) {
        final v = double.tryParse(rm.group(1)!) ?? 0;
        score = (v / 10).clamp(0.0, 1.0);
      }
      out.add(ScrapeResult(
        source: 'douban',
        title: title,
        year: year,
        posterUrl: poster,
        overview: overview,
        score: score,
      ));
    }
    Log.i('scraper', 'douban "$kw" → ${out.length} 条');
    return out;
  }

  /// 去掉 HTML 标签和实体，压成纯文本
  static String _stripHtml(String s) {
    var r = s.replaceAll(RegExp(r'<[^>]+>'), ' ');
    r = r
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    return r.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  // ============================================================
  //  合并
  // ============================================================
  /// 同时查 TMDB 和豆瓣，合并去重后按匹配度排序。
  ///
  /// **不等待 TMDB**：TMDB 在国外，经常 10+ 秒甚至超时。豆瓣是国内站点，
  /// 1 秒内必回。所以这里并行发起，但只等先返回的那个：
  ///   - 豆瓣先回（常见）→ 立刻给结果，TMDB 到了再后台补充（[searchAll] 才等）
  ///   - TMDB 先回 → 用 TMDB（海报更好）
  ///
  /// 这样「正在搜索…」最多等 12 秒，而不是 24 秒。
  static Future<List<ScrapeResult>> search(String keyword) async {
    final cleaned = cleanQuery(keyword);
    final results = await _raceSources(cleaned);
    if (results.isNotEmpty) return results;
    // 清洗词没结果 → 用原名重试
    if (cleaned != keyword.trim()) {
      Log.i('scraper', '清洗词 "$cleaned" 无结果，用原名重试');
      return _raceSources(keyword.trim());
    }
    return const [];
  }

  /// 并行发起两个源，等第一个有结果的返回。
  ///
  /// 返回前按标题相关性排序——源头给的顺序是按它们自己的评分，
  /// 直接透传会「相关性为 0」（搜蜡笔小新，第一条是部无关的高分电影）。
  static Future<List<ScrapeResult>> _raceSources(String kw) async {
    final completer = Completer<List<ScrapeResult>>();
    var pending = 2;

    void tryComplete(List<ScrapeResult> r) {
      if (completer.isCompleted) return;
      pending--;
      if (r.isNotEmpty) {
        // 按相关性重排，相关度 0 的排最后
        final sorted = [...r]
          ..sort((a, b) {
            final c = _relevance(b.title, kw).compareTo(_relevance(a.title, kw));
            if (c != 0) return c;
            return b.score.compareTo(a.score);
          });
        completer.complete(sorted);
      } else if (pending == 0) {
        completer.complete(const []);
      }
    }

    unawaited(douban(kw).then(tryComplete).catchError((_) {
      if (!completer.isCompleted) tryComplete(const []);
      return const <ScrapeResult>[];
    }));
    unawaited(tmdb(kw).then(tryComplete).catchError((_) {
      if (!completer.isCompleted) tryComplete(const []);
      return const <ScrapeResult>[];
    }));

    // 兜底超时：13 秒还没结果就返回空，别让界面无限转圈
    return completer.future.timeout(
      const Duration(seconds: 13),
      onTimeout: () => const [],
    );
  }

  /// 计算「结果标题」和「搜索词」的相关性，0.0–1.0。
  ///
  /// 为什么需要：TMDB/豆瓣返回的 `score` 是**影片评分**（vote_average），
  /// 不是匹配度。之前直接按 score 排序，搜「蜡笔小新」会把一部 9.3 分的
  /// 无关电影排到真正的蜡笔小新前面——用户看到的就是「相关性为 0」。
  ///
  /// 打分规则（从高到低）：
  ///   1.00  标题完全等于搜索词
  ///   0.95  标题以搜索词开头（蜡笔小新：xxx）
  ///   0.85  标题包含搜索词
  ///   0.60  搜索词包含标题（结果标题是搜索词的一部分）
  ///   0.30  共享 2 字以上连续片段
  ///   0.00  完全无关
  static double _relevance(String title, String query) {
    final t = title.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    final q = query.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (t.isEmpty || q.isEmpty) return 0;
    if (t == q) return 1.0;
    if (t.startsWith(q)) return 0.95;
    if (t.contains(q)) return 0.85;
    if (q.contains(t) && t.length >= 2) return 0.60;
    // 共享连续片段（至少 2 字）
    var best = 0;
    for (var len = q.length; len >= 2; len--) {
      for (var i = 0; i + len <= q.length; i++) {
        if (t.contains(q.substring(i, i + len))) {
          best = len;
          break;
        }
      }
      if (best > 0) break;
    }
    if (best >= 3) return 0.45;
    if (best >= 2) return 0.30;
    return 0.0;
  }

  /// 等两个源都返回后合并（用户手动选条目时用，质量优先）。
  static Future<List<ScrapeResult>> searchAll(String keyword) async {
    final cleaned = cleanQuery(keyword);
    var results = await Future.wait([
      tmdb(cleaned),
      douban(cleaned),
    ]);
    if (results[0].isEmpty && results[1].isEmpty && cleaned != keyword.trim()) {
      results = await Future.wait([tmdb(keyword.trim()), douban(keyword.trim())]);
    }
    // 去重：标题前 6 字 + 年份
    final merged = <ScrapeResult>[];
    final seen = <String>{};
    for (final list in results) {
      for (final r in list) {
        final norm = r.title.replaceAll(RegExp(r'\s+'), '').toLowerCase();
        final head = norm.length > 6 ? norm.substring(0, 6) : norm;
        final key = '$head|${r.year}';
        if (seen.contains(key)) continue;
        seen.add(key);
        merged.add(r);
      }
    }
    // 按「标题匹配度」排序，评分只作次要参考。
    // 用清洗后的词和原始词取较高的那个相关度，避免清洗过头导致误判。
    final rawKw = keyword.trim();
    merged.sort((a, b) {
      final ra = _relevance(a.title, cleaned) > _relevance(a.title, rawKw)
          ? _relevance(a.title, cleaned)
          : _relevance(a.title, rawKw);
      final rb = _relevance(b.title, cleaned) > _relevance(b.title, rawKw)
          ? _relevance(b.title, cleaned)
          : _relevance(b.title, rawKw);
      final c = rb.compareTo(ra);
      if (c != 0) return c;
      // 相关度相同才看评分
      final s = b.score.compareTo(a.score);
      if (s != 0) return s;
      // 再相同则 TMDB 优先（海报可用）
      if (a.source != b.source) return a.source == 'tmdb' ? -1 : 1;
      return 0;
    });
    // 打日志方便排查排序
    if (merged.isNotEmpty) {
      final top = merged
          .take(5)
          .map((r) => '${r.title}(${_relevance(r.title, cleaned).toStringAsFixed(2)})')
          .join(' | ');
      Log.i('scraper', 'searchAll "$keyword" 排序：$top');
    }
    return merged;
  }

  /// 把剧名清洗成适合搜索的关键词。
  ///
  /// 用户的目录名常常是「蜡笔小新1-10季」「某番 S01-S03 合集」这种，
  /// 直接拿去搜 TMDB/豆瓣是搜不到的（TMDB 的标题里没有 "1-10季"）。
  ///
  /// 清洗规则：
  ///   - 去掉季/集范围标记：`1-10季`、`第1-10季`、`S01-S03`、`全26集`
  ///   - 去掉合集/完结/高清之类的描述词
  ///   - 去掉括号里的补充说明
  ///   - 首尾空格归一
  static String cleanQuery(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return s;

    // 括号内容：（）【】[]() 一律去掉（通常是「台配」「国语」「1080p」这类）
    s = s.replaceAll(RegExp(r'[（(【\[][^）)】\]]*[）)】\]]'), ' ');

    // 季/集范围：1-10季 / 第1-10季 / 1~10季 / S01-S03 / 第1-10集
    s = s.replaceAll(
        RegExp(r'第?\s*\d{1,2}\s*[-~－—]\s*\d{1,2}\s*[季集話话期]'), ' ');
    // 「全26集」「共26集」「26集全」要在单集正则**之前**处理，
    // 否则「集」字先被单集正则吃掉，这里就只剩一个孤零零的「全」。
    s = s.replaceAll(RegExp(r'[全共]\s*\d{1,4}\s*[集话話期]'), ' ');
    s = s.replaceAll(RegExp(r'\d{1,4}\s*[集话話期]\s*全'), ' ');
    // 单季/单集：第10季 / 第十季 / S10 / Season 10
    s = s.replaceAll(
        RegExp(r'第?\s*[一二三四五六七八九十百\d]{1,3}\s*[季集話话期]'), ' ');
    s = s.replaceAll(RegExp(r'[Ss]eason\s*\d{1,2}'), ' ');
    s = s.replaceAll(RegExp(r'(?<![A-Za-z])[Ss]\d{1,2}(?![Ee\d])'), ' ');

    // 描述词
    s = s.replaceAll(
        RegExp(r'(合集|全集|完结|更新中|连载|高清|超清|蓝光|修复|重制|国语|台配|日语|粤语|中字|简繁|内嵌|外挂|无删减|完整版)'),
        ' ');

    // 清理残留标点与多余空格
    s = s.replaceAll(RegExp(r'[\-–—_·•/\\|]+'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

    // 清完为空就退回原串（避免把「S1」这种本来就短的名字清没）
    return s.isEmpty ? raw.trim() : s;
  }

  /// 自动刮削：拿剧名搜一次，返回**相关性最高且有海报**的那条。
  ///
  /// 排序已经按相关性做过（见 searchAll），所以这里只要求：
  /// 相关度 ≥ 0.6 且带海报。低于这个门槛说明搜歪了，
  /// 宁可留空让用户手填，也不要贴一张无关的海报。
  static Future<ScrapeResult?> autoScrape(String title) async {
    final list = await searchAll(title);
    if (list.isEmpty) return null;
    final kw = cleanQuery(title);
    final rawKw = title.trim();
    double rel(ScrapeResult r) {
      final a = _relevance(r.title, kw);
      final b = _relevance(r.title, rawKw);
      return a > b ? a : b;
    }

    for (final r in list) {
      if (rel(r) >= 0.6 && r.posterUrl.trim().isNotEmpty) return r;
    }
    // 没有海报但相关性高的，至少给简介
    for (final r in list) {
      if (rel(r) >= 0.6) return r;
    }
    return null;
  }
}
