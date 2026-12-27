import 'dart:convert';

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
