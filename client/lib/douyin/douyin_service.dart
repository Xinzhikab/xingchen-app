import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' show parse;

import '../auth_service.dart' show NetworkLogController;
import '../network_sources/network_source_url.dart';
import '../party_source.dart';
import '../remote_diagnostics.dart';
import '../video_log.dart';
import 'douyin_models.dart';
import 'douyin_parser.dart';

const douyinUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';
const douyinLiveLinkMessage = '这是抖音直播间链接，请前往直播广场打开';
const _help = '抖音暂未返回视频，请先绑定本机抖音 Cookie，或直接粘贴视频链接；也可点击网页内解析并亲自完成验证';

/// No automatic redirects and no persistent cookie jar. The caller owns this
/// account-bound instance; every request obtains fresh fenced local headers.
class DouyinService {
  DouyinService({
    this.localHeaders,
    this.isCurrent,
    HttpClientAdapter? adapter,
  }) {
    if (adapter != null) _http.httpClientAdapter = adapter;
  }
  final Map<String, String> Function(Uri)? localHeaders;
  final bool Function()? isCurrent;
  final _http = Dio(
    BaseOptions(
      followRedirects: false,
      maxRedirects: 0,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': douyinUserAgent,
        'Referer': 'https://www.douyin.com/',
      },
    ),
  );
  final _cancel = CancelToken();
  bool _closed = false;
  void close() {
    _closed = true;
    _cancel.cancel();
    _http.close(force: true);
  }

  void _check() {
    if (_closed || isCurrent?.call() == false) {
      throw const DouyinException('账号已切换，请重新打开抖音片源');
    }
  }

  Future<T> _safe<T>(String stage, Future<T> Function() work) async {
    final revision = RemoteDiagnostics.sessionRevision;
    _check();
    try {
      final result = await work();
      _check();
      return result;
    } catch (error) {
      _check();
      if (revision == RemoteDiagnostics.sessionRevision) _log(stage);
      if (error is DouyinException) rethrow;
      throw const DouyinException('抖音请求失败，请检查网络后重试，或使用网页内解析');
    }
  }

  static void _log(String stage) {
    // Never pass transport errors, server bodies, full URLs or headers to logs.
    const error = FormatException();
    VideoLog.instance.addFailure('抖音 · $stage', error);
    NetworkLogController.instance.addFailure('抖音 · $stage', error);
  }

  Future<Response<String>> _request(Uri uri, {String method = 'GET'}) async {
    _check();
    if (!isDouyinHttpsHost(uri)) throw const DouyinException('抖音链接不安全');
    final supplied = allowsDouyinCookie(uri) ? localHeaders?.call(uri) : null;
    final response = await _http.requestUri<String>(
      uri,
      cancelToken: _cancel,
      options: Options(
        method: method,
        responseType: ResponseType.plain,
        followRedirects: false,
        maxRedirects: 0,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 500,
        headers: {
          if (supplied?['Cookie'] case final String cookie) 'Cookie': cookie,
        },
      ),
    );
    _check();
    return response;
  }

  Future<String> resolveShortLink(String url) => _safe('短链解析', () async {
    var uri = Uri.tryParse(url);
    if (uri == null || !isDouyinHttpsHost(uri)) {
      throw const DouyinException('仅支持安全的 HTTPS 抖音短链');
    }
    final seen = <String>{};
    for (var hop = 0; hop <= 5; hop++) {
      if (isDouyinLiveLink(uri!)) {
        throw const DouyinException(douyinLiveLinkMessage);
      }
      if (!isDouyinHttpsHost(uri)) throw const DouyinException('抖音短链跳转被安全校验拦截');
      if (!seen.add(uri.toString())) {
        throw const DouyinException('抖音短链跳转循环，请复制完整视频链接');
      }
      try {
        final input = parseDouyinInput(uri.toString());
        if (input.kind == DouyinInputKind.videoId) return input.value;
      } on DouyinException {
        /* Some official redirect paths contain no ID. */
      }
      if (hop == 5) break;
      var response = await _request(uri, method: 'HEAD');
      if (response.statusCode == 405 ||
          response.statusCode == 403 ||
          (response.statusCode == 200 &&
              response.headers.value('location') == null)) {
        response = await _request(uri);
      }
      final location = response.headers.value('location');
      if (location == null ||
          !{301, 302, 303, 307, 308}.contains(response.statusCode)) {
        throw const DouyinException('短链未返回作品编号，请复制完整视频链接');
      }
      uri = uri.resolve(location);
      if (isDouyinLiveLink(uri)) {
        throw const DouyinException(douyinLiveLinkMessage);
      }
      if (!isDouyinHttpsHost(uri)) throw const DouyinException('抖音短链跳转被安全校验拦截');
    }
    throw const DouyinException('抖音短链跳转次数过多，请复制完整视频链接');
  });

  Future<DouyinVideoDetail> fetchVideoDetail(String awemeId) =>
      _safe('视频详情', () async {
        if (!isDouyinVideoId(awemeId)) throw const DouyinException('抖音作品编号无效');
        final revision = RemoteDiagnostics.sessionRevision;
        try {
          final page = await _request(
            Uri.https('www.iesdouyin.com', '/share/video/$awemeId/'),
          );
          if (page.statusCode == 200) {
            final detail = parseSharePage(page.data ?? '', awemeId);
            if (detail != null && detail.sources.isNotEmpty) return detail;
          }
        } catch (_) {
          _check();
          if (revision == RemoteDiagnostics.sessionRevision) _log('分享页回退详情接口');
        }
        _check();
        final response = await _request(
          Uri.https('www.douyin.com', '/aweme/v1/web/aweme/detail/', {
            'aweme_id': awemeId,
            'aid': '6383',
            'device_platform': 'webapp',
          }),
        );
        if (response.statusCode != 200) throw const DouyinException(_help);
        final data = _json(response.data ?? '');
        final detail = parseDetailJson(data, awemeId);
        if (detail == null || detail.sources.isEmpty) {
          throw const DouyinException(_help);
        }
        return detail;
      });

  Future<List<DouyinSearchResult>> searchVideos(String keyword) => _safe(
    '视频搜索',
    () async {
      final query = keyword.trim();
      if (query.isEmpty || query.length > 200) {
        throw const DouyinException('请输入 1–200 字的搜索关键词');
      }
      final uri = Uri.https(
        'www.douyin.com',
        '/aweme/v1/web/general/search/single/',
        {
          'keyword': query,
          'search_channel': 'aweme_general',
          'offset': '0',
          'count': '20',
          'aid': '6383',
          'device_platform': 'webapp',
        },
      );
      if (localHeaders?.call(uri)['Cookie'] == null) {
        throw const DouyinException('搜索前请先绑定本机抖音 Cookie，或直接粘贴抖音视频链接');
      }
      final response = await _request(uri);
      if (response.statusCode != 200) throw const DouyinException(_help);
      final data = _json(response.data ?? '');
      if (data is! Map ||
          (data['status_code'] != null && _number(data['status_code']) != 0)) {
        throw const DouyinException(_help);
      }
      final seen = <String>{};
      final results = <DouyinSearchResult>[];
      for (final row in _videos(data)) {
        final id = _id(row);
        if (!isDouyinVideoId(id) || !seen.add(id)) continue;
        final detail = _detail(row, id);
        results.add(
          DouyinSearchResult(
            awemeId: id,
            title: detail.title,
            author: detail.author,
            cover: detail.cover,
            durationSec: detail.durationSec,
          ),
        );
        if (results.length == 50) break;
      }
      if (results.isEmpty) {
        throw const DouyinException('未找到可用视频；如网页提示验证，请亲自完成验证后重试，或粘贴视频链接');
      }
      return List.unmodifiable(results);
    },
  );

  PartySource toPartySource(DouyinVideoDetail detail, DouyinPlaySource source) {
    _check();
    try {
      if (!detail.sources.any((s) => s.url == source.url) ||
          _safeMedia(source.url, playback: true) != source.url) {
        throw const FormatException();
      }
      return PartySource.network(
        url: source.url,
        title: _publicTitle(detail.title),
        referer: 'https://www.douyin.com/',
      );
    } catch (_) {
      throw const DouyinException('当前视频信息无法用于同房一起看，请重新解析');
    }
  }

  /// Public pure parsers are also used by the explicitly opened web fallback.
  static DouyinVideoDetail? parseSharePage(String html, String awemeId) {
    if (html.length > 6 * 1024 * 1024) {
      throw const DouyinException('抖音页面过大，请重试');
    }
    final document = parse(html);
    for (final script in document.querySelectorAll('script')) {
      final text = script.text;
      if (script.id == 'RENDER_DATA') {
        try {
          final detail = parseDetailJson(
            _json(Uri.decodeComponent(text)),
            awemeId,
          );
          if (detail != null && detail.sources.isNotEmpty) return detail;
        } catch (_) {
          /* Try another independent embedded document. */
        }
      }
      if (script.id == '_ROUTER_DATA' || text.contains('_ROUTER_DATA')) {
        final start = script.id == '_ROUTER_DATA'
            ? 0
            : text.indexOf('_ROUTER_DATA');
        final json = _objectText(text, start);
        if (json == null) continue;
        try {
          final detail = parseDetailJson(_json(json), awemeId);
          if (detail != null && detail.sources.isNotEmpty) return detail;
        } catch (_) {
          /* Fall back to the official detail endpoint. */
        }
      }
    }
    return null;
  }

  static DouyinVideoDetail? parseDetailJson(Object? data, String awemeId) {
    for (final row in _videos(data)) {
      if (_id(row) == awemeId) return _detail(row, awemeId);
    }
    return null;
  }

  static Object? _json(String raw) {
    if (raw.length > 6 * 1024 * 1024) throw const FormatException();
    return jsonDecode(raw);
  }
}

String _text(Object? value) => value is String ? value : '';
int _number(Object? value) => int.tryParse('$value') ?? 0;
String _id(Map row) => _text(row['aweme_id'] ?? row['awemeId']);

Iterable<Map> _videos(Object? root) sync* {
  final stack = <(Object?, int)>[(root, 0)];
  var visited = 0;
  while (stack.isNotEmpty && visited++ < 30000) {
    final (node, depth) = stack.removeLast();
    if (depth > 40) continue;
    if (node is Map) {
      if (node['video'] is Map && isDouyinVideoId(_id(node))) yield node;
      for (final value in node.values) {
        if (value is Map || value is List) stack.add((value, depth + 1));
      }
    } else if (node is List) {
      for (final value in node.reversed) {
        if (value is Map || value is List) stack.add((value, depth + 1));
      }
    }
  }
}

String? _safeMedia(Object? raw, {bool playback = false}) {
  if (raw is! String) return null;
  try {
    var uri = publicNetworkSourceUri(raw.startsWith('//') ? 'https:$raw' : raw);
    uri = uri.replace(scheme: 'https');
    if (playback) {
      uri = uri.replace(
        path: uri.path.replaceAll(RegExp(r'/playwm(?=/|$)'), '/play'),
      );
    }
    if (uri.toString().length > 2048 || _hasSessionQuery(uri)) return null;
    return uri.removeFragment().toString();
  } catch (_) {
    return null;
  }
}

List<Object?> _urls(Object? value) {
  if (value is String) return [value];
  if (value is Map) {
    final list = value['url_list'] ?? value['urlList'];
    return list is List ? list : [value['uri']];
  }
  return const [];
}

DouyinVideoDetail _detail(Map row, String id) {
  final video = row['video'] as Map;
  final sources = <DouyinPlaySource>[];
  final seen = <String>{};
  void add(Map track, String label) {
    final address = track['play_addr'] ?? track['playAddr'] ?? track;
    final width = _number(
      track['width'] ??
          (address is Map ? address['width'] : null) ??
          video['width'],
    );
    final height = _number(
      track['height'] ??
          (address is Map ? address['height'] : null) ??
          video['height'],
    );
    for (final raw in _urls(address)) {
      final url = _safeMedia(raw, playback: true);
      if (url == null || !seen.add(url)) continue;
      sources.add(
        DouyinPlaySource(
          label: label.isEmpty ? (height > 0 ? '${height}P' : '自动') : label,
          url: url,
          width: width,
          height: height,
          bitrate: _number(track['bit_rate'] ?? track['bitRate']),
        ),
      );
    }
  }

  final rates = video['bit_rate'] ?? video['bitRate'];
  if (rates is List) {
    for (final track in rates.whereType<Map>()) {
      add(track, _text(track['gear_name'] ?? track['gearName']));
    }
  }
  for (final key in [
    'play_addr',
    'playAddr',
    'play_addr_h264',
    'play_addr_265',
    'playApi',
  ]) {
    final address = video[key];
    if (address is Map) add(address, '');
    if (address is String) {
      add({
        'url_list': [address],
      }, '');
    }
  }
  sources.sort((a, b) {
    final size = b.height.compareTo(a.height);
    return size == 0 ? b.bitrate.compareTo(a.bitrate) : size;
  });
  final author = row['author'];
  final covers = _urls(
    video['cover'] ?? video['origin_cover'] ?? video['originCover'],
  );
  final cover = covers.map(_safeMedia).whereType<String>().firstOrNull ?? '';
  final duration = _number(video['duration'] ?? row['duration']);
  return DouyinVideoDetail(
    awemeId: id,
    title: _publicTitle(_text(row['desc'] ?? row['title'])),
    author: author is Map ? _text(author['nickname']) : _text(author),
    cover: cover,
    durationSec: duration > 0 ? (duration / 1000).ceil() : 0,
    sources: List.unmodifiable(sources),
  );
}

/// Linear balanced JSON extraction; braces in quoted strings are ignored.
String? _objectText(String text, int start) {
  final begin = text.indexOf('{', start);
  if (begin < 0) return null;
  var depth = 0, quoted = false, escaped = false;
  for (var i = begin; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (quoted) {
      if (escaped) {
        escaped = false;
      } else if (c == 92) {
        escaped = true;
      } else if (c == 34) {
        quoted = false;
      }
    } else if (c == 34) {
      quoted = true;
    } else if (c == 123) {
      depth++;
    } else if (c == 125 && --depth == 0) {
      return text.substring(begin, i + 1);
    }
  }
  return null;
}

String _publicTitle(String value) {
  final title = value.trim();
  if (title.isEmpty ||
      title.length > 256 ||
      RegExp(
        r'https?://|[\x00-\x1f\x7f]|cookie|token|authorization|bearer|sessionid|sessionid_ss|sid_tt|uid_tt|ttwid|odin_tt|passport_csrf_token|s_v_web_id|uifid|__ac_',
        caseSensitive: false,
      ).hasMatch(title)) {
    return '抖音作品';
  }
  return title;
}

// Signed CDN playback parameters are needed by peers; local login parameters
// must never be mistaken for playback authorization and enter a room URL.
bool _hasSessionQuery(Uri uri) => uri.queryParameters.keys.any(
  (key) => const {
    'cookie',
    'sessionid',
    'sessionid_ss',
    'sid_tt',
    'uid_tt',
    'ttwid',
    'odin_tt',
    'passport_csrf_token',
    's_v_web_id',
    'mstoken',
    'uifid',
    'passport_fe_beating_status',
    '__ac_nonce',
    '__ac_signature',
  }.contains(key.toLowerCase()),
);
