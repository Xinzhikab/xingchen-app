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
    if (page == null || token == null) throw StateError('未登录');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(
        page.resolve('/api/diagnostics/upload'),
      );
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.write(encode());
      final response = await request.close();
      final body = jsonDecode(await utf8.decoder.bind(response).join());
      if (response.statusCode != 200 ||
          body is! Map ||
          body['success'] != true) {
        throw StateError('诊断上传失败');
      }
      final code = body['code'];
      if (code is! String || code.isEmpty) throw StateError('诊断码无效');
      return code;
    } finally {
      client.close(force: true);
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
