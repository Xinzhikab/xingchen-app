import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html;

import '../auth_service.dart';
import '../diagnostic_error.dart';
import '../remote_diagnostics.dart';
import 'live_site.dart';

typedef Json = Map<String, dynamic>;
Json object(Object? value) => value is Json ? value : const {};
List<dynamic> array(Object? value) => value is List ? value : const [];
String str(Object? value) =>
    value is String || value is num ? value.toString().trim() : '';
String plain(Object? value) => html.parseFragment(str(value)).text ?? '';
int count(Object? value) => optionalCount(value) ?? 0;

int? optionalCount(Object? value) {
  final raw = str(value).replaceAll(',', '');
  final match = RegExp(r'^(\d+(?:\.\d+)?)\s*([万亿]?)').firstMatch(raw);
  if (match == null) return null;
  final n =
      (double.tryParse(match[1]!) ?? 0) *
      switch (match[2]) {
        '万' => 10000,
        '亿' => 100000000,
        _ => 1,
      };
  return n.isFinite ? n.toInt() : null;
}

String absolute(Object? value) {
  final s = str(value);
  return s.startsWith('//') ? 'https:$s' : s;
}

String coverUrl(Object? value) {
  final url = absolute(value);
  return isLiveHttpUrl(url) ? url : '';
}

bool isHuyaRoomId(String value) =>
    RegExp(r'^[0-9]{1,20}$').hasMatch(value) ||
    (RegExp(r'^[a-zA-Z0-9]{1,32}$').hasMatch(value) &&
        RegExp(r'[a-zA-Z]').hasMatch(value));

String numericId(Object? value) {
  // Never let trim() silently discard control characters in a room id.
  if (value is String && RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(value)) {
    throw const LiveException(LiveError.notFound);
  }
  final id = str(value);
  if (!RegExp(r'^[0-9]{1,20}$').hasMatch(id)) {
    throw const LiveException(LiveError.notFound);
  }
  return id;
}

LiveCategory? area(Object? id, Object? name, [Object? parent]) =>
    str(name).isEmpty
    ? null
    : LiveCategory(str(id), str(name), parentId: str(parent));

Json decodeObject(Object? raw) {
  if (raw is Json) return raw;
  if (raw is String) {
    try {
      return object(jsonDecode(raw));
    } on FormatException {
      return const {};
    }
  }
  return const {};
}

LiveRoomPage roomPage(
  Object? rows,
  LiveRoomItem Function(Json) parse, {
  bool? more,
}) {
  if (rows is! List) throw const LiveException(LiveError.format);
  final rooms = rows
      .whereType<Json>()
      .map(parse)
      .where((r) => r.roomId.isNotEmpty)
      .toList();
  if (rows.isNotEmpty && rooms.isEmpty) {
    throw const LiveException(LiveError.format);
  }
  return LiveRoomPage(rooms, hasMore: rooms.isNotEmpty && (more ?? true));
}

const danmuInfoUrl =
    'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo';
const liveUserAgent =
    'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

class LiveHttp {
  LiveHttp(this.referer, {Dio? dio, this.localHeaders}) : _dio = dio ?? Dio();
  final Dio _dio;
  final Map<String, String> Function(Uri)? localHeaders;
  final String referer;
  Map<String, String> get headers => {
    'User-Agent': liveUserAgent,
    'Referer': referer,
  };

  /// Use a fresh client without account headers, interceptors or a cookie jar.
  /// Only the parser decides whether to follow a Location.
  static Future<String?> redirect(Uri uri, {HttpClientAdapter? adapter}) async {
    const timeout = Duration(seconds: 5);
    final client = Dio(BaseOptions(connectTimeout: timeout));
    if (adapter != null) client.httpClientAdapter = adapter;
    try {
      final response = await client
          .getUri<ResponseBody>(
            uri,
            options: Options(
              headers: {'User-Agent': liveUserAgent},
              followRedirects: false,
              maxRedirects: 0,
              responseType: ResponseType.stream,
              receiveTimeout: timeout,
              validateStatus: (_) => true,
            ),
          )
          .timeout(timeout);
      await response.data?.stream.listen(null).cancel();
      if (!const [301, 302, 303, 307, 308].contains(response.statusCode)) {
        return null;
      }
      final locations = response.headers['location'];
      return locations?.length == 1 ? locations!.single : null;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> read(
    String url, {
    Json? query,
    Json? form,
    String? ref,
    CancelToken? cancelToken,
    String? requestCookie,
    void Function(Headers)? onResponseHeaders,
  }) async {
    if (requestCookie != null && url != danmuInfoUrl) {
      throw const LiveException(LiveError.verification);
    }
    const timeout = Duration(seconds: 10);
    final cancel = cancelToken ?? CancelToken();
    final revision = RemoteDiagnostics.sessionRevision;
    try {
      final response = await _dio
          .request<String>(
            url,
            queryParameters: query,
            data: form,
            options: Options(
              method: form == null ? 'GET' : 'POST',
              headers: {
                ...headers,
                'Referer': ?ref,
                if (requestCookie == null)
                  ...?localHeaders?.call(Uri.parse(url))
                else
                  'Cookie': requestCookie,
              },
              contentType: form == null
                  ? null
                  : Headers.formUrlEncodedContentType,
              responseType: ResponseType.plain,
              receiveTimeout: timeout,
              sendTimeout: timeout,
              followRedirects: false,
            ),
            cancelToken: cancel,
          )
          .timeout(
            timeout,
            onTimeout: () {
              cancel.cancel();
              throw TimeoutException('直播接口超时');
            },
          );
      onResponseHeaders?.call(response.headers);
      return response.data ?? '';
    } catch (e) {
      if (revision == RemoteDiagnostics.sessionRevision &&
          !(e is DioException && e.type == DioExceptionType.cancel)) {
        NetworkLogController.instance.addFailure('直播接口', e);
      }
      final status = e is DioException ? e.response?.statusCode : null;
      throw LiveException(switch (status) {
        404 => LiveError.notFound,
        301 || 302 || 401 || 403 || 412 || 418 || 429 => LiveError.verification,
        _ => LiveError.network,
      });
    }
  }

  Future<Json> json(
    String url, {
    Json? query,
    Json? form,
    String? ref,
    CancelToken? cancelToken,
    String? requestCookie,
  }) async {
    final revision = RemoteDiagnostics.sessionRevision;
    final raw = await read(
      url,
      query: query,
      form: form,
      ref: ref,
      cancelToken: cancelToken,
      requestCookie: requestCookie,
    );
    final data = decodeObject(raw);
    if (data.isEmpty) {
      if (raw.isEmpty ||
          RegExp(
            'blocked|captcha|verify|验证|访问受限',
            caseSensitive: false,
          ).hasMatch(raw)) {
        throw const LiveException(LiveError.verification);
      }
      throw const LiveException(LiveError.format);
    }
    final code = str(data['code'] ?? data['error'] ?? data['status_code']);
    if ((code.isNotEmpty && code != '0' && code != '200') ||
        data['verify_center_decision_conf'] != null) {
      if (revision == RemoteDiagnostics.sessionRevision) {
        NetworkLogController.instance.addFailure(
          '直播接口',
          SourceFailure(safeDiagnosticCode(code)),
        );
      }
      throw LiveException(switch (code) {
        '404' || '-404' || '60004' => LiveError.notFound,
        '60002' || '102' => LiveError.offline,
        '500' || '-500' => LiveError.network,
        _ => LiveError.verification,
      });
    }
    return data;
  }
}
