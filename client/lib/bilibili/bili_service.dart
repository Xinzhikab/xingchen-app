import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' show parseFragment;

import '../auth_service.dart';
import '../diagnostic_error.dart';
import '../remote_diagnostics.dart';
import '../video_log.dart';
import 'bili_danmaku.dart';
import 'bili_models.dart';
import 'bili_parser.dart';
import 'bili_wbi.dart';

/// Own one instance per account. Close it on logout or account replacement.
/// The optional cookie stays in memory, outside preferences, backups and logs.
class BiliService {
  BiliService({
    this.accountScope,
    this.localHeaders,
    HttpClientAdapter? adapter,
  }) : _comments =
           adapter ??
           IOHttpClientAdapter(
             createHttpClient: () => HttpClient()..autoUncompress = false,
           ) {
    if (adapter != null) _http.httpClientAdapter = adapter;
  }

  final String? accountScope;
  final Map<String, String> Function(Uri)? localHeaders;
  final HttpClientAdapter _comments;
  final _http = Dio(
    BaseOptions(
      followRedirects: false,
      maxRedirects: 0,
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
      headers: {
        'User-Agent': biliUserAgent,
        'Referer': 'https://www.bilibili.com/',
      },
    ),
  );
  late final _wbi = BiliWbi(() async {
    final data = await _api('/x/web-interface/nav');
    return data['wbi_img'] as Map;
  });
  static final _spi = Uri.https('api.bilibili.com', '/x/frontend/finger/spi');
  static const _fingerKeys = {'buvid3': 'b_3', 'buvid4': 'b_4'};
  static final _fingerValue = RegExp(r"^[a-zA-Z0-9._%+=/~-]{1,512}$");
  static const _riskControl = BiliException(
    'B 站暂时触发风控(412)，请稍后重试或检查 B 站登录',
    code: 412,
  );
  static const _expired = BiliException('账号已切换，请重新打开页面');

  String? _cookie;
  Future<Map<String, String>>? _fingerLookup;
  bool _fingerRefreshed = false;
  bool _closed = false;
  bool get isClosed => _closed;

  void setCookie({required String accountScope, required String? cookie}) {
    if (_closed ||
        accountScope.trim().isEmpty ||
        accountScope != this.accountScope ||
        (cookie != null && RegExp(r'[^\x20-\x7e]').hasMatch(cookie))) {
      throw const BiliException('账号或登录信息无效');
    }
    _cookie = cookie == null || cookie.trim().isEmpty ? null : cookie.trim();
    _wbi.invalidate();
  }

  void close() {
    _closed = true;
    _cookie = null;
    _fingerLookup = null;
    _wbi.invalidate();
    if (!identical(_comments, _http.httpClientAdapter)) {
      _comments.close(force: true);
    }
    _http.close(force: true);
  }

  // Keep transport exceptions, request headers and server messages private.
  Future<T> _safe<T>(String stage, Future<T> Function() work) async {
    final revision = RemoteDiagnostics.sessionRevision;
    if (_closed) throw _expired;
    try {
      final value = await work();
      if (_closed) throw _expired;
      return value;
    } catch (error) {
      if (!_closed && revision == RemoteDiagnostics.sessionRevision) {
        VideoLog.instance.addFailure('B站 · $stage', error);
        if (error is DioException && error.type != DioExceptionType.cancel) {
          NetworkLogController.instance.addFailure('B站 · $stage', error);
        }
      }
      if (error is BiliException) rethrow;
      throw const BiliException('请求失败，请检查网络后重试');
    }
  }

  Future<Map<String, String>> _fetchFinger() async {
    try {
      // This public endpoint never receives an account or visitor cookie.
      final response = await _http.getUri<String>(
        _spi,
        options: Options(responseType: ResponseType.plain),
      );
      if (_closed) return const {};
      if (jsonDecode(response.data!) case {'code': 0, 'data': Map data}) {
        return {
          for (final entry in _fingerKeys.entries)
            if (data[entry.value] case final String value
                when _fingerValue.hasMatch(value))
              entry.key: value,
        };
      }
    } catch (_) {
      // Metadata may still work without a visitor ID. Keep this request private.
    }
    return const {};
  }

  Map<String, String> _localApiHeaders(Uri uri) => {
    ...?localHeaders?.call(uri),
    if (_cookie != null) 'Cookie': _cookie!,
  };

  static Set<String> _cookieKeys(String? cookie) => {
    for (final field in (cookie ?? '').split(';'))
      if (field.contains('=')) field.split('=').first.trim(),
  };

  Future<Response<String>> _getApi(Uri uri) async {
    Future<Response<String>> send(Map<String, String> headers) {
      if (_closed) throw _expired;
      return _http.getUri<String>(
        uri,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) =>
              status == 200 || status == 403 || status == 412,
          headers: headers,
        ),
      );
    }

    if (!allowsBiliVideoApiCookie(uri)) return send(const {});
    Map<String, String> headersWithFinger(Map<String, String> finger) {
      final headers = _localApiHeaders(uri);
      final cookie = headers['Cookie'];
      final keys = _cookieKeys(cookie);
      final extra = [
        for (final entry in finger.entries)
          if (!keys.contains(entry.key)) '${entry.key}=${entry.value}',
      ];
      if (extra.isNotEmpty) {
        headers['Cookie'] = [if (cookie != null) cookie, ...extra].join('; ');
      }
      return headers;
    }

    final keys = _cookieKeys(_localApiHeaders(uri)['Cookie']);
    final lookup = keys.containsAll(_fingerKeys.keys)
        ? null
        : (_fingerLookup ??= _fetchFinger());
    final headers = headersWithFinger(await lookup ?? const {});
    final response = await send(headers);
    if (response.statusCode != 412) return response;
    if (_closed) throw _expired;
    if (!_cookieKeys(headers['Cookie']).contains('buvid3')) {
      // Concurrent failures for the initial lookup share one refresh.
      if (!_fingerRefreshed) {
        _fingerRefreshed = true;
        _fingerLookup = _fetchFinger();
      }
      if (!identical(lookup, _fingerLookup)) {
        final retry = await send(headersWithFinger(await _fingerLookup!));
        if (retry.statusCode != 412) return retry;
      }
    }
    throw _riskControl;
  }

  Future<Map> _api(
    String path, {
    Map<String, Object> params = const {},
    bool signed = false,
  }) async {
    const nav = '/x/web-interface/nav';
    for (var attempt = 0; ; attempt++) {
      final query = signed
          ? await _wbi.query(params)
          : Uri(
              queryParameters: params.map((k, v) => MapEntry(k, v.toString())),
            ).query;
      final uri = Uri.https('api.bilibili.com', path).replace(query: query);
      final response = await _getApi(uri);
      final body = response.statusCode == 403
          ? {'code': -403}
          : jsonDecode(response.data!) as Map;
      final code = body['code'];
      if (attempt == 0 && signed && (code == -403 || code == -352)) {
        _wbi.invalidate();
        continue;
      }
      // Guest nav returns -101 with usable wbi_img keys.
      if (code == -412) throw _riskControl;
      if (code != 0 && !(path == nav && code == -101)) {
        throw BiliException(switch (code) {
          -404 || 62002 => '视频不存在或已下架',
          -101 => 'B 站登录已失效',
          -352 || -403 => 'B 站暂时限制访问，请稍后重试',
          _ => 'B 站暂时无法提供此内容，请重试',
        }, code: int.tryParse(safeDiagnosticCode(code) ?? ''));
      }
      final data = body['data'];
      if (data is! Map) throw const BiliException('B 站返回的数据不完整，请重试');
      return data;
    }
  }

  Future<BiliVideoId?> parse(String input) => _safe(
    '链接解析',
    () => BiliParser((uri) async {
      final res = await _http.getUri<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          validateStatus: (status) =>
              [301, 302, 303, 307, 308].contains(status),
        ),
      );
      return res.headers.value('location');
    }).parse(input),
  );

  Future<List<BiliSearchResult>> search(String keyword) =>
      _safe('搜索', () async {
        final data = await _api(
          '/x/web-interface/wbi/search/type',
          signed: true,
          params: {'keyword': keyword.trim(), 'search_type': 'video'},
        );
        return [
          for (final row in _rows(data['result']))
            if (isBiliBvid(_text(row['bvid'])))
              BiliSearchResult(
                bvid: row['bvid'],
                title: parseFragment(_text(row['title'])).text ?? '',
                author: _text(row['author']),
                cover: biliCover(_text(row['pic'])),
                playCount: _number(row['play']),
                duration: _duration(row['duration']),
              ),
        ];
      });

  Future<BiliVideoDetail> detail({String? bvid, int? aid}) =>
      _safe('详情', () async {
        if (bvid != null ? !isBiliBvid(bvid) : (aid ?? 0) < 1) {
          throw const BiliException('视频编号无效');
        }
        final data = await _api(
          '/x/web-interface/view',
          params: bvid != null ? {'bvid': bvid} : {'aid': aid!},
        );
        final bv = _text(data['bvid']);
        final pages = [
          for (final p in _rows(data['pages']))
            if (_number(p['cid']) > 0 && _number(p['page']) > 0)
              BiliPage(
                cid: _number(p['cid']),
                page: _number(p['page']),
                part: _text(p['part']),
                duration: _number(p['duration']),
              ),
        ];
        if (!isBiliBvid(bv) || (bvid != null && bv != bvid) || pages.isEmpty) {
          throw const BiliException('未找到可播放的分 P');
        }
        return BiliVideoDetail(
          bvid: bv,
          title: _text(data['title']),
          description: _text(data['desc']),
          author: _text(data['owner']?['name']),
          cover: biliCover(_text(data['pic'])),
          pages: List.unmodifiable(pages),
          seasonSections: _seasonSections(data['ugc_season']),
          playCount: data['stat'] is Map
              ? int.tryParse('${data['stat']['view']}')
              : null,
        );
      });

  /// Resolve the actual tracks for this member. Advertised VIP-only quality
  /// numbers without a playable track are intentionally not offered.
  Future<List<BiliPlaySource>> playSources({
    required String bvid,
    required int cid,
    bool mp4Only = false,
  }) => _safe('播放流', () async {
    if (!isBiliBvid(bvid) || cid <= 0) throw const BiliException('视频编号无效');
    Future<Map> load(int fnval) => _api(
      '/x/player/wbi/playurl',
      signed: true,
      params: {
        'bvid': bvid,
        'cid': cid,
        'qn': 127,
        'fnval': fnval,
        'fnver': 0,
        'fourk': 1,
      },
    );
    if (!mp4Only) {
      final revision = RemoteDiagnostics.sessionRevision;
      try {
        final dash = _dash(bvid, await load(4048));
        if (dash.isNotEmpty) return dash;
      } catch (error) {
        if (_closed ||
            error == _riskControl ||
            (error is! BiliException &&
                error is! DioException &&
                error is! FormatException))
          rethrow;
        if (revision == RemoteDiagnostics.sessionRevision) {
          VideoLog.instance.addFailure('B站 DASH · 改试 MP4', error);
        }
      }
    }
    final mp4 = await load(1);
    final files = _rows(mp4['durl']).toList();
    final url = files.length == 1 ? _trackUrl(files.single) : null;
    if (url == null || _text(mp4['format']).contains('flv')) {
      throw const BiliException('当前分 P 没有可用的播放流');
    }
    final qn = _number(mp4['quality']);
    return [
      BiliPlaySource(
        bvid: bvid,
        quality: qn,
        label: _label(mp4, qn),
        codec: 'MP4',
        videoUrl: url,
      ),
    ];
  });

  Future<List<BiliDanmakuItem>> danmaku(
    int cid, {
    int Function()? fallbackSegment,
  }) => _safe('弹幕', () async {
    if (cid <= 0) throw const BiliException('弹幕编号无效');
    final revision = RemoteDiagnostics.sessionRevision;
    void check() {
      if (_closed || revision != RemoteDiagnostics.sessionRevision) {
        throw _expired;
      }
    }

    var emptyXml = false;
    bool limit(Object error) =>
        error == BiliDanmaku.wireLimitError ||
        error == BiliDanmaku.expandedLimitError;
    for (final path in [
      'https://comment.bilibili.com/$cid.xml',
      'https://api.bilibili.com/x/v1/dm/list.so?oid=$cid',
    ]) {
      check();
      try {
        final entries = await _readComments(path);
        if (entries.isNotEmpty) return entries;
        emptyXml = true;
      } on Exception catch (error) {
        // A size trip is terminal, including when replaying a different codec.
        if (limit(error)) rethrow;
      }
    }
    check();
    try {
      return await _segment(cid, fallbackSegment?.call() ?? 1);
    } on Exception catch (error) {
      check();
      // A window-aware caller needs to distinguish failure from an empty segment.
      if (fallbackSegment != null || !emptyXml || limit(error)) rethrow;
      VideoLog.instance.addFailure('B站 · 空弹幕分段补充', error);
      return const [];
    }
  });

  Future<List<BiliDanmakuItem>> danmakuSegment(int cid, int index) =>
      _safe('弹幕分段', () => _segment(cid, index));

  Future<List<BiliDanmakuItem>> _segment(int cid, int index) {
    if (cid <= 0 || index <= 0) throw const BiliException('弹幕编号无效');
    return _readComments(
      'https://api.bilibili.com/x/v2/dm/web/seg.so?type=1&oid=$cid&segment_index=$index',
      binary: true,
    );
  }

  Future<List<BiliDanmakuItem>> _readComments(
    String path, {
    bool binary = false,
  }) async {
    // Consume the raw adapter stream so cancellation reaches the socket and
    // the wire limit applies before any automatic gzip decompression.
    const timeout = Duration(seconds: 15);
    final response = await _comments.fetch(
      RequestOptions(
        path: path,
        responseType: ResponseType.stream,
        followRedirects: false,
        maxRedirects: 0,
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: timeout,
        headers: {
          'User-Agent': biliUserAgent,
          'Referer': 'https://www.bilibili.com/',
        },
      ),
      null,
      null,
    );
    String? header(String name) => response.headers.entries
        .where((entry) => entry.key.toLowerCase() == name)
        .firstOrNull
        ?.value
        .firstOrNull;
    final length = int.tryParse(header(Headers.contentLengthHeader) ?? '');
    if (response.statusCode != 200 ||
        (length ?? 0) > BiliDanmaku.maxWireBytes) {
      await response.stream.listen(null).cancel();
      if (response.statusCode != 200)
        throw BiliException('弹幕请求失败，请重试', code: response.statusCode);
      throw BiliDanmaku.wireLimitError;
    }
    final chunks = response.stream.timeout(timeout);
    final encoding = header(HttpHeaders.contentEncodingHeader);
    if (binary) {
      final bytes = await BiliDanmaku.readSegment(chunks, encoding: encoding);
      return compute(BiliDanmaku.parseSegment, bytes);
    }
    final xml = await BiliDanmaku.readXml(chunks, encoding: encoding);
    return compute(BiliDanmaku.parse, xml);
  }
}

String _text(dynamic value) => value is String ? value : '';
List<BiliEpisodeSection> _seasonSections(Object? season) {
  if (season is! Map) return const [];
  final seen = <(String, int)>{};
  final sections = <BiliEpisodeSection>[];
  for (final section in _rows(season['sections'])) {
    final episodes = <BiliEpisode>[];
    for (final row in _rows(section['episodes'])) {
      final bvid = _text(row['bvid']);
      final arc = row['arc'] is Map ? row['arc'] as Map : const {};
      final page = row['page'] is Map ? row['page'] as Map : const {};
      final cid = _number(row['cid'] ?? page['cid'] ?? arc['first_cid']);
      if (!isBiliBvid(bvid) || cid <= 0 || !seen.add((bvid, cid))) continue;
      final title = _text(row['title']).trim();
      final pageNumber = _number(page['page']);
      final duration = _number(
        arc['duration'] ?? page['duration'] ?? row['duration'],
      );
      episodes.add(
        BiliEpisode(
          bvid: bvid,
          cid: cid,
          page: pageNumber > 0 ? pageNumber : 1,
          title: title.isNotEmpty
              ? title
              : switch (_text(arc['title']).trim()) {
                  '' => '第 ${episodes.length + 1} 集',
                  final fallback => fallback,
                },
          duration: duration < 0 ? 0 : duration,
          cover: biliCover(_text(arc['pic'] ?? row['pic'])),
        ),
      );
    }
    if (episodes.isNotEmpty) {
      final title = _text(section['title']).trim();
      sections.add(
        BiliEpisodeSection(
          title: title.isEmpty ? '合集分区 ${sections.length + 1}' : title,
          episodes: List.unmodifiable(episodes),
        ),
      );
    }
  }
  return List.unmodifiable(sections);
}

int _number(dynamic value) => int.tryParse('$value') ?? 0;
Iterable<Map> _rows(dynamic value) =>
    value is List ? value.whereType<Map>() : const [];
int _duration(dynamic value) =>
    '$value'.split(':').fold<int>(0, (n, v) => n * 60 + _number(v));

String? _trackUrl(Map track) {
  String? fallback, peer;
  bool inDomain(String host, String domain) =>
      host == domain || host.endsWith('.$domain');
  for (final raw in [
    track['baseUrl'],
    track['base_url'],
    track['url'],
    for (final key in ['backup_url', 'backupUrl'])
      if (track[key] is List) ...track[key],
  ]) {
    if (raw is! String || raw.isEmpty) continue;
    final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
    if (uri != null &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        (uri.scheme == 'http' || uri.scheme == 'https')) {
      final host = uri.host.toLowerCase();
      final url = uri.replace(scheme: 'https').toString();
      if (inDomain(host, 'bilivideo.cn') ||
          inDomain(host, 'szbdyd.com') ||
          host.split('.').first.startsWith('mcdn')) {
        peer ??= url;
      } else if (uri.scheme == 'https' &&
          (inDomain(host, 'bilivideo.com') ||
              (host.startsWith('upos-') && inDomain(host, 'akamaized.net')))) {
        return url;
      } else {
        fallback ??= url;
      }
    }
  }
  return fallback ?? peer;
}

String _label(Map data, int qn) {
  for (final row in _rows(data['support_formats'])) {
    if (_number(row['quality']) == qn &&
        _text(row['new_description']).isNotEmpty) {
      return row['new_description'];
    }
  }
  final qualities = data['accept_quality'], labels = data['accept_description'];
  if (qualities is List && labels is List) {
    final i = qualities.indexOf(qn);
    if (i >= 0 && i < labels.length && _text(labels[i]).isNotEmpty) {
      return labels[i];
    }
  }
  return const {
        127: '8K',
        126: '杜比视界',
        125: 'HDR',
        120: '4K',
        116: '1080P 60帧',
        112: '1080P+',
        80: '1080P',
        74: '720P 60帧',
        64: '720P',
        32: '480P',
        16: '360P',
      }[qn] ??
      (qn > 0 ? '画质 $qn' : '自动');
}

enum _VideoCodec {
  avc('AVC'),
  hevc('HEVC'),
  av1('AV1');

  const _VideoCodec(this.label);
  final String label;

  static _VideoCodec? of(Map track) {
    final name = _text(track['codecs']).trim().toLowerCase().split('.').first;
    return switch (name) {
      'avc1' || 'avc3' => avc,
      'hev1' || 'hvc1' => hevc,
      'av01' => av1,
      _ => null,
    };
  }
}

List<BiliPlaySource> _dash(String bvid, Map data) {
  final dash = data['dash'];
  if (dash is! Map) return [];
  int byBitrate(Map a, Map b) =>
      _number(b['bandwidth']).compareTo(_number(a['bandwidth']));
  final audio = _rows(dash['audio']).where((a) => _trackUrl(a) != null).toList()
    ..sort(byBitrate);
  if (audio.isEmpty) return [];
  final audioUrl = _trackUrl(audio.first);
  final video =
      [
        for (final track in _rows(dash['video']))
          if (_VideoCodec.of(track) case final codec?)
            (track: track, codec: codec),
      ]..sort((a, b) {
        final quality = _number(b.track['id'])
            .compareTo(_number(a.track['id']));
        if (quality != 0) return quality;
        final codec = a.codec.index.compareTo(b.codec.index);
        return codec != 0 ? codec : byBitrate(a.track, b.track);
      });
  final sources = <int, BiliPlaySource>{};
  for (final (:track, :codec) in video) {
    final qn = _number(track['id']);
    final url = _trackUrl(track);
    if (qn <= 0 || url == null) continue;
    sources.putIfAbsent(
      qn,
      () => BiliPlaySource(
        bvid: bvid,
        quality: qn,
        label: _label(data, qn),
        videoUrl: url,
        audioUrl: audioUrl,
        codec: codec.label,
      ),
    );
  }
  return sources.values.toList();
}
