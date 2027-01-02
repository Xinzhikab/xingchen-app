import 'dart:async';
import 'dart:io';

/// Holds server-validated direct links for a short time in memory only.
class RoomStreamCache {
  RoomStreamCache(this._now);

  static const prewarmTimeout = Duration(seconds: 6);
  static const _capacity = 16;
  static const _ttl = Duration(seconds: 90);
  final DateTime Function() _now;
  final _ready = <Object, ({Map<String, dynamic> stream, DateTime expires})>{};
  // Only foreground requests depend on the current selection. Validated
  // links and prewarms are shared by file across selection changes.
  final _pending =
      <Object, ({int? selection, Future<Map<String, dynamic>?> result})>{};

  void clear() {
    _ready.clear();
    _pending.clear();
  }

  void invalidate(Object key) {
    _ready.remove(key);
    _pending.remove(key);
  }

  Future<Map<String, dynamic>> resolve(
    Object key, {
    required Uri origin,
    required String fileId,
    required int selectionVersion,
    required Future<Map<String, dynamic>> Function() load,
    void Function()? checkCurrent,
  }) async {
    if (_read(key) case final saved?) return saved;
    final pending = _pending[key];
    if (pending != null &&
        (pending.selection == null || pending.selection == selectionVersion)) {
      try {
        if (await pending.result case final stream?) return stream;
      } catch (_) {
        // A shared request may have lost its selection or connection.
      }
      checkCurrent?.call();
      // Other waiters may already have started the one foreground retry.
      final retry = _pending[key];
      if (retry != null && retry.selection == selectionVersion) {
        return (await retry.result)!;
      }
    }
    return (await _start(
      key,
      origin,
      fileId,
      load,
      selection: selectionVersion,
    ))!;
  }

  Future<void> prewarm(
    Object key, {
    required Uri origin,
    required String fileId,
    required Future<Map<String, dynamic>> Function() load,
  }) async {
    if (_read(key) != null) return;
    try {
      if (_pending[key] case final existing?) {
        await existing.result;
      } else if (_pending.length < _capacity) {
        await _start(key, origin, fileId, load);
      }
    } catch (_) {
      // The drawer has no loading or error state for speculative requests.
    }
  }

  Map<String, dynamic>? _read(Object key) {
    final now = _now();
    _ready.removeWhere((_, value) => !now.isBefore(value.expires));
    final saved = _ready.remove(key);
    if (saved == null) return null;
    _ready[key] = saved;
    return saved.stream;
  }

  Future<Map<String, dynamic>?> _start(
    Object key,
    Uri origin,
    String fileId,
    Future<Map<String, dynamic>> Function() load, {
    int? selection,
  }) {
    final speculative = selection == null;
    late final Future<Map<String, dynamic>?> pending;
    pending = Future<void>.value().then((_) async {
      try {
        final response = await (speculative
            ? load().timeout(prewarmTimeout)
            : load());
        if (!identical(_pending[key]?.result, pending)) {
          if (speculative) return null;
          return _cleanResponse(response);
        }
        final saved = _validate(response, origin, fileId);
        if (saved == null) return speculative ? null : _cleanResponse(response);
        _ready[key] = saved;
        if (_ready.length > _capacity) _ready.remove(_ready.keys.first);
        return speculative
            ? saved.stream
            : _cleanResponse(response, saved.stream);
      } catch (_) {
        if (!speculative) rethrow;
        return null;
      } finally {
        if (identical(_pending[key]?.result, pending)) _pending.remove(key);
      }
    });
    _pending[key] = (selection: selection, result: pending);
    return pending;
  }

  Map<String, dynamic> _cleanResponse(
    Map<String, dynamic> response, [
    Map<String, dynamic>? saved,
  ]) {
    if (response['mode'] != 'provider-direct') return response;
    final clean = Map<String, dynamic>.from(response)..remove('headers');
    final headers =
        saved?['headers'] ?? providerDirectHeaders(response['headers']);
    if (headers is Map) {
      clean['headers'] = headers;
    }
    return clean;
  }

  ({Map<String, dynamic> stream, DateTime expires})? _validate(
    Map<String, dynamic> response,
    Uri origin,
    String fileId,
  ) {
    final mode = response['mode'];
    final path = response['url'];
    if ((mode != 'provider-direct' && mode != 'authorized-direct') ||
        (mode == 'authorized-direct' && response['expiresAt'] is! int) ||
        (response['resourceId'] != null && response['resourceId'] != fileId) ||
        path is! String) {
      return null;
    }
    final uri = Uri.tryParse(path);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.origin == origin.origin) {
      return null;
    }
    final now = _now();
    var expires = now.add(_ttl);
    for (final key in ['expiresAt', 'refreshAt']) {
      final max = response[key];
      if (max == null) continue;
      if (max is! int || max <= now.millisecondsSinceEpoch) return null;
      if (max < expires.millisecondsSinceEpoch) {
        expires = DateTime.fromMillisecondsSinceEpoch(max);
      }
    }
    final headers = mode == 'provider-direct'
        ? providerDirectHeaders(response['headers'])
        : null;
    return (
      stream: Map<String, dynamic>.unmodifiable({
        'url': uri.toString(),
        'mode': mode,
        'resourceId': fileId,
        if (headers != null) 'headers': headers,
      }),
      expires: expires,
    );
  }
}

Map<String, String>? providerDirectHeaders(Object? raw) {
  if (raw is! Map) return null;
  final matches = raw.entries.where(
    (entry) =>
        entry.key is String &&
        (entry.key as String).toLowerCase() == 'user-agent',
  );
  if (matches.length != 1) return null;
  final rawValue = matches.single.value;
  if (rawValue is! String ||
      rawValue.length > 512 ||
      rawValue.codeUnits.any((unit) => unit < 0x20 || unit > 0x7e)) {
    return null;
  }
  final value = rawValue.trim();
  if (value.isEmpty) return null;
  return Map<String, String>.unmodifiable({'User-Agent': value});
}

// Accept player diagnostics as well as Dart transport exceptions. Raw messages
// are only inspected here and never emitted to the logs.
bool roomStreamNeedsRefresh(Object error) =>
    error is TimeoutException ||
    error is SocketException ||
    error is HandshakeException ||
    error is HttpException ||
    (error is String && _staleStreamIssue.hasMatch(error));

final _staleStreamIssue = RegExp(
  r'\b(?:403|408|410|429)\b|\bHTTP\s+5\d\d\b|\bMedia3 2\d{3}\b|timed?\s*out|timeout|network|socket|'
  r'connection (?:reset|refused|closed)|failed to open|网络|超时|续传',
  caseSensitive: false,
);
