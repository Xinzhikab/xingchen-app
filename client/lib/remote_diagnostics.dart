import 'dart:convert';
import 'dart:io';

import 'artwork_log.dart';
import 'auth_service.dart';
import 'video_log.dart';

/// Builds a bounded, redacted diagnostic payload. It never includes credentials
/// or the user's media URLs and is only uploaded after an explicit user action.
class RemoteDiagnostics {
  RemoteDiagnostics._();

  static const int maxEntries = 60;
  static int _sessionRevision = 0;
  static int get sessionRevision => _sessionRevision;
  static final _activeUploads = Set<HttpClient>.identity();

  /// Retire the previous session's logs and any upload using that snapshot.
  static void clearSessionLogs() {
    _sessionRevision++;
    final clients = _activeUploads.toList();
    _activeUploads.clear();
    for (final client in clients) {
      client.close(force: true);
    }
    NetworkLogController.instance.clear();
    VideoLog.instance.clear();
    ArtworkLog.instance.clear();
  }

  static Map<String, dynamic> build({
    NetworkLogController? network,
    VideoLog? playback,
    ArtworkLog? artwork,
    DateTime? now,
  }) {
    final networkLog = network ?? NetworkLogController.instance;
    final videoLog = playback ?? VideoLog.instance;
    final artworkLog = artwork ?? ArtworkLog.instance;
    return {
      'schema': 1,
      'createdAt': (now ?? DateTime.now()).toUtc().toIso8601String(),
      'connected': networkLog.connected,
      'network': _entries(networkLog.entries),
      'playback': _entries(videoLog.entries),
      'artwork': _entries(artworkLog.entries),
    };
  }

  /// Uploads one user-approved bundle. The server returns a short-lived code.
  /// The endpoint is deliberately separate from feedback and requires the
  /// current session bearer token.
  static Future<String> upload(AuthService auth) async {
    final page = auth.adminPage;
    final token = auth.sessionToken;
    final scope = auth.accountScope;
    final revision = _sessionRevision;
    if (page == null || token == null) throw StateError('未登录');
    bool current() =>
        revision == _sessionRevision &&
        page == auth.adminPage &&
        token == auth.sessionToken &&
        scope == auth.accountScope;
    final payload = encode();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    _activeUploads.add(client);
    try {
      final request = await client.postUrl(
        page.resolve('/api/diagnostics/upload'),
      );
      if (!current()) throw StateError('诊断会话已变化');
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.write(payload);
      final response = await request.close();
      final body = jsonDecode(await utf8.decoder.bind(response).join());
      if (!current()) throw StateError('诊断会话已变化');
      if (response.statusCode != 200 ||
          body is! Map ||
          body['success'] != true) {
        throw StateError('诊断上传失败');
      }
      final code = body['code'];
      if (code is! String || code.isEmpty) throw StateError('诊断码无效');
      return code;
    } catch (_) {
      if (!current()) throw StateError('诊断会话已变化');
      rethrow;
    } finally {
      if (_activeUploads.remove(client)) client.close(force: true);
    }
  }

  static String encode({
    NetworkLogController? network,
    VideoLog? playback,
    ArtworkLog? artwork,
    DateTime? now,
  }) => jsonEncode(
    build(network: network, playback: playback, artwork: artwork, now: now),
  );

  static List<Map<String, dynamic>> _entries(List<NetworkLogEntry> entries) => [
    for (final entry in entries.reversed.take(maxEntries).toList().reversed)
      {
        'time': entry.time.toUtc().toIso8601String(),
        'level': entry.level.name,
        'message': _redact(entry.message),
      },
  ];

  static String _redact(String value) {
    var result = value;
    result = result.replaceAllMapped(
      RegExp(
        r'(bearer\s+[^\s,;]+|(token|password|passwd|secret|auth[_-]?key)\s*[=:]\s*[^\s,;]+)',
        caseSensitive: false,
      ),
      (match) => match.group(1)!.toLowerCase().startsWith('bearer')
          ? 'Bearer [REDACTED]'
          : '${match.group(2)}=[REDACTED]',
    );
    result = result.replaceAllMapped(RegExp(r'https?://[^\s)]+'), (match) {
      final uri = Uri.tryParse(match.group(0)!);
      return uri == null
          ? '[URL]'
          : '${uri.scheme}://${uri.host}${uri.hasPort ? ':${uri.port}' : ''}';
    });
    return result.length > 240 ? '${result.substring(0, 240)}…' : result;
  }
}
