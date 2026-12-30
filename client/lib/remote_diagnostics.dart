import 'dart:convert';
import 'dart:io';

import 'package:package_info_plus/package_info_plus.dart';

import 'artwork_log.dart';
import 'auth_service.dart';
import 'video_log.dart';

/// Builds a bounded, redacted diagnostic payload. It never includes credentials
/// or the user's media URLs and is only uploaded after an explicit user action.
class RemoteDiagnostics {
  RemoteDiagnostics._();

  static const int maxEntries = 60;
  static const int maxBytes = 64 * 1024;
  static Future<void>? _environmentLoad;
  static String _version = 'unknown';

  static Future<void> loadEnvironment() => _environmentLoad ??= _loadVersion();

  static Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (RegExp(r'^\d{1,5}\.\d{1,5}\.\d{1,5}(?:-rc\.\d{1,5})?$')
              .hasMatch(info.version) &&
          RegExp(r'^\d{1,10}$').hasMatch(info.buildNumber)) {
        _version = '${info.version}+${info.buildNumber}';
      }
    } catch (_) {
      // Package metadata is optional on unsupported platforms and in tests.
    }
  }

  static String _environment(AuthService auth) {
    final room = auth.room.value;
    final party = room?.party;
    final type = switch (party?.isLive) {
      true => 'live',
      false => 'bili',
      null
          when room?.currentFile?['isLive'] == true ||
              room?.playback['isLive'] == true =>
        'live',
      null
          when room?.playback['fileId'] != null ||
              room?.playback['remote'] != null =>
        'drive',
      _ => 'empty',
    };
    final role = room == null
        ? 'none'
        : auth.canControl(room)
        ? 'owner'
        : 'member';
    final capabilities = room?.data['capabilities'];
    bool has(String key) => capabilities is Map && capabilities[key] == true;
    return '环境 · version=$_version · platform=${Platform.operatingSystem}'
        ' · role=$role · selection=$type · sourceV2=${has('sourceV2')}'
        ' · libraryActivity=${has('libraryActivity')}'
        ' · drivePairing=${has('drivePairing')} · driveAccess=${auth.canManageDrive}'
        ' · engine=${Platform.isAndroid ? 'Media3' : 'MPV'}'
        ' · biliLogin=${auth.biliAuth.isLoggedIn}';
  }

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
    AuthService? auth,
    NetworkLogController? network,
    VideoLog? playback,
    ArtworkLog? artwork,
    DateTime? now,
  }) {
    final networkLog = network ?? NetworkLogController.instance;
    final videoLog = playback ?? VideoLog.instance;
    final artworkLog = artwork ?? ArtworkLog.instance;
    final timestamp = (now ?? DateTime.now()).toUtc().toIso8601String();
    final n = [
      {
        'time': timestamp,
        'level': 'info',
        'message': _environment(auth ?? AuthService.instance),
      },
      ..._entries(networkLog.entries, limit: maxEntries - 1),
    ];
    final p = _entries(videoLog.entries);
    final a = _entries(artworkLog.entries);
    final result = <String, dynamic>{
      'schema': 1,
      'createdAt': timestamp,
      'connected': networkLog.connected,
      'network': n,
      'playback': p,
      'artwork': a,
    };
    // Account for JSON escaping and UTF-8 bytes. Drop the oldest entries
    // across channels, always keeping the summary and recent entries.
    var bytes = utf8.encode(jsonEncode(result)).length;
    while (bytes > maxBytes) {
      final channels = [
        (n, 1),
        (p, 0),
        (a, 0),
      ].where((channel) => channel.$1.length > channel.$2).toList();
      channels.sort(
        (x, y) => (x.$1[x.$2]['time'] as String).compareTo(
          y.$1[y.$2]['time'] as String,
        ),
      );
      final (entries, index) = channels.first;
      bytes -= utf8.encode(jsonEncode(entries.removeAt(index))).length + 1;
      // Removing a channel's final entry also removes no comma.
      if (entries.isEmpty) bytes++;
    }
    return result;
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
    final environment = loadEnvironment();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    _activeUploads.add(client);
    try {
      final request = await client.postUrl(
        page.resolve('/api/diagnostics/upload'),
      );
      await environment;
      if (!current()) throw StateError('诊断会话已变化');
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      request.write(encode(auth: auth));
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
    AuthService? auth,
    NetworkLogController? network,
    VideoLog? playback,
    ArtworkLog? artwork,
    DateTime? now,
  }) => jsonEncode(
    build(
      auth: auth,
      network: network,
      playback: playback,
      artwork: artwork,
      now: now,
    ),
  );

  static List<Map<String, dynamic>> _entries(
    List<NetworkLogEntry> entries, {
    int limit = maxEntries,
  }) => [
    for (final entry in entries.reversed.take(limit).toList().reversed)
      {
        'time': entry.time.toUtc().toIso8601String(),
        'level': entry.level.name,
        'message': _redact(entry.message),
      },
  ];

  static final _urls = RegExp(
    r'''(?:https?://|(?<!:)//)[^\s<>"'`\[\]{}]+''',
    caseSensitive: false,
  );
  static final _queries = RegExp(
    r'''\?[a-z0-9_.%+-]+=[^\s<>"'`\[\]{}]*''',
    caseSensitive: false,
  );
  static final _cookie = RegExp(
    r'''\b(?:set-cookie|cookie)["']?\s*[=:]\s*[^\r\n]*''',
    caseSensitive: false,
  );
  static final _credentials = RegExp(
    r'''\b(token|password|passwd|secret|auth[_-]?key|sessdata|bili_jct|dedeuserid|cookie|media_ticket|sign|access_key|qrcode_key|w_rid)["']?\s*[=:]\s*(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\s;&|}\]]+)''',
    caseSensitive: false,
  );
  static final _bearer = RegExp(r'\bbearer\s+[^\s,;]+', caseSensitive: false);

  static String _redact(String value) {
    // Decode an escaped URL/query/key before checking it, including JSON
    // slash escapes. Invalid percent sequences stay available to the checks.
    String stripLinks(String text) => text
        .replaceAllMapped(_urls, (match) {
          final raw = match.group(0)!;
          final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
          return uri == null || uri.host.isEmpty ? '[URL]' : 'URL(${uri.host})';
        })
        .replaceAll(_queries, '?[REDACTED]');
    var result = stripLinks(value.replaceAll(r'\/', '/'))
        .replaceAllMapped(RegExp(r'(?:%[0-9a-fA-F]{2})+'), (match) {
          try {
            return Uri.decodeComponent(match.group(0)!);
          } on FormatException {
            return match.group(0)!;
          } on ArgumentError {
            return match.group(0)!;
          }
        });
    result = stripLinks(result);
    result = result.replaceAll(_cookie, 'Cookie: [REDACTED]');
    result = result.replaceAllMapped(
      _credentials,
      (match) => '${match.group(1)}=[REDACTED]',
    );
    result = result.replaceAll(_bearer, 'Bearer [REDACTED]');
    final runes = result.runes;
    return runes.length > 240
        ? '${String.fromCharCodes(runes.take(240))}…'
        : result;
  }
}
