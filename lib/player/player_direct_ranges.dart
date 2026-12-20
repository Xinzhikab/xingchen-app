import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// One slot always belongs to the earliest missing bytes. Only grow when
/// playback actually waits on the head of the queue, not on cache hits.
final class RangeReadWindow {
  static const maximum = 6;
  int _limit = 4;
  int _pressure = 0, _ahead = 0;
  bool _lowMemory = false;
  int get limit => _limit;

  void delivered(Duration wait) {
    if (_lowMemory) return;
    if (wait >= const Duration(milliseconds: 100)) {
      _ahead = 0;
      if (++_pressure >= 2) {
        _limit = min(maximum, _limit + 1);
        _pressure = 0;
      }
    } else {
      // With parallel reads, a slow head is normally followed by an entire
      // batch of immediately available pieces. Count across these batches.
      if (++_ahead >= 8) {
        _limit = max(2, _limit - 1);
        _pressure = 0;
        _ahead = 0;
      }
    }
  }

  void congested() {
    _limit = max(2, _limit ~/ 2);
    _ahead = _pressure = 0;
  }

  void reduceMemory() {
    _lowMemory = true;
    _limit = 2;
  }
}

typedef _ReadResult = ({Uint8List? bytes, bool transient});
typedef _Piece = ({
  int start,
  int end,
  bool cached,
  Future<_ReadResult> result,
});

/// One freshly authorized provider file. mpv can only read this file, on this
/// device. The upstream URL never appears in the local URI, headers or errors.
class DirectRanges {
  final _window = RangeReadWindow();
  static const _part = 192 * 1024;
  static const _timeout = Duration(seconds: 10);
  // Per grant, in memory only. At most 48 x 192 KiB = 9 MiB of payload.
  static const _maxParts = 48;
  final _recent = <int, Uint8List>{};
  int _capacity = _maxParts;
  void reduceMemory() {
    _recent.clear();
    _capacity = 8;
    _window.reduceMemory();
  }

  HttpServer? _server;
  HttpClient? _client;
  HttpResponse? _active;
  bool _closed = false;
  bool _failed = false;
  bool get failed => _failed;
  late final Uri _source;
  late final String _path;
  late final int _size;
  String? _etag;
  String? _modified;
  ContentType? _type;

  HttpClient _newClient() => HttpClient()
    ..autoUncompress = false
    ..connectionTimeout = const Duration(seconds: 5)
    ..maxConnectionsPerHost = RangeReadWindow.maximum;

  Future<HttpClientResponse> _get(
    HttpClient client,
    int first,
    int last,
  ) async {
    final req = await client.getUrl(_source);
    req.followRedirects = false;
    req.headers.set('accept-encoding', 'identity');
    req.headers.set('range', 'bytes=$first-$last');
    final res = await req.close().timeout(_timeout);
    if (const {408, 500, 502, 503, 504}.contains(res.statusCode) &&
        res.headers.value('retry-after') == null) {
      await res.listen(null).cancel();
      throw const HttpException('Temporary transfer failure');
    }
    if (res.statusCode != 206 ||
        (res.contentLength != -1 && res.contentLength != last - first + 1) ||
        (res.headers.value('content-encoding') ?? 'identity') != 'identity') {
      throw const FormatException();
    }
    return res;
  }

  /// A one-byte probe excludes non-seekable streams before replacing the
  /// direct URL. Plain HTTP is limited to synthetic loopback fixtures.
  Future<Uri?> prepare(Uri source) async {
    if (_closed ||
        _client != null ||
        source.userInfo.isNotEmpty ||
        source.host.isEmpty ||
        source.fragment.isNotEmpty ||
        !(source.scheme == 'https' ||
            (source.scheme == 'http' && source.host == '127.0.0.1'))) {
      return null;
    }
    _source = source;
    final client = _client = _newClient();
    try {
      final probe = await _get(
        client,
        0,
        0,
      ).timeout(const Duration(seconds: 4));
      final range = RegExp(r'^bytes 0-0/(\d+)$')
          .firstMatch(probe.headers.value('content-range') ?? '');
      _size = int.parse(range![1]!);
      _etag = probe.headers.value('etag');
      _modified = probe.headers.value('last-modified');
      _type = probe.headers.contentType;
      if (_size < _part ||
          _type?.mimeType.contains('mpegurl') == true ||
          _type?.primaryType == 'text' ||
          _type?.mimeType == 'application/dash+xml') {
        throw const FormatException();
      }
      await _bytes(probe, 1).timeout(const Duration(seconds: 2));
      if (_closed) return null;
      final random = Random.secure();
      final nonce = List.generate(
        24,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      _path = '/$nonce';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_closed) {
        await server.close(force: true);
        return null;
      }
      _server = server;
      server.listen(_serve, onError: (Object _) => close());
      return Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: server.port,
        path: _path,
      );
    } catch (_) {
      close();
      return null;
    }
  }

  static Future<Uint8List> _bytes(HttpClientResponse res, int length) async {
    final result = Uint8List(length);
    var offset = 0;
    await for (final chunk in res.timeout(_timeout)) {
      if (offset + chunk.length > length) throw const FormatException();
      result.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    if (offset != length) throw const FormatException();
    return result;
  }

  Future<_ReadResult> _read(HttpClient client, int start, int end) async {
    try {
      final res = await _get(client, start, end);
      if (res.headers.value('content-range') != 'bytes $start-$end/$_size' ||
          res.headers.value('etag') != _etag ||
          res.headers.value('last-modified') != _modified) {
        return (bytes: null, transient: false);
      }
      final data = await _bytes(res, end - start + 1);
      if (!_closed &&
          !_failed &&
          identical(client, _client) &&
          ((_etag?.startsWith('"') ?? false) ||
              (_modified?.isNotEmpty ?? false))) {
        _recent[start] = data;
        if (_recent.length > _capacity) _recent.remove(_recent.keys.first);
      }
      return (bytes: data, transient: false);
    } catch (error) {
      // A later part may fail before the consumer awaits it.
      return (
        bytes: null,
        transient:
            error is TimeoutException ||
            error is SocketException ||
            error is HttpException,
      );
    }
  }

  // A seek can land inside a cached piece, or just before one. Fetch only
  // the missing prefix and leave the validated suffix for the next iteration.
  _Piece _piece(HttpClient client, int start, int end) {
    for (final entry in _recent.entries) {
      final offset = entry.key;
      if (offset > start) {
        end = min(end, offset - 1);
      } else if (start - offset < entry.value.length) {
        final data = _recent.remove(offset)!;
        _recent[offset] = data;
        final next = min(end + 1, offset + data.length);
        final hit = Uint8List.sublistView(data, start - offset, next - offset);
        return (
          start: start,
          end: next - 1,
          cached: true,
          result: Future<_ReadResult>.value((bytes: hit, transient: false)),
        );
      }
    }
    return (
      start: start,
      end: end,
      cached: false,
      result: _read(client, start, end),
    );
  }

  (int, int)? _range(String? value) {
    if (value == null) return (0, _size - 1);
    final m = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(value);
    if (m == null) return null;
    final a = int.tryParse(m[1]!);
    final b = int.tryParse(m[2]!);
    if (m[1]!.isEmpty) {
      return b == null || b <= 0 ? null : (max(0, _size - b), _size - 1);
    }
    if (a == null || a >= _size || (m[2]!.isNotEmpty && b == null)) return null;
    final last = min(b ?? (_size - 1), _size - 1);
    return last < a ? null : (a, last);
  }

  Future<void> _serve(HttpRequest request) async {
    final out = request.response;
    var sent = false;
    HttpClient? client;
    try {
      if (_closed ||
          request.uri.path != _path ||
          request.uri.hasQuery ||
          !const {'GET', 'HEAD'}.contains(request.method)) {
        out.statusCode = 404;
        return;
      }
      final ranges = request.headers['range'];
      final span = ranges != null && ranges.length != 1
          ? null
          : _range(ranges?.first);
      out.headers.set('cache-control', 'no-store');
      out.headers.set('accept-ranges', 'bytes');
      if (span == null) {
        out.statusCode = 416;
        out.headers.set('content-range', 'bytes */$_size');
        return;
      }
      final (first, last) = span;
      if (ranges != null) {
        out.statusCode = 206;
        out.headers.set('content-range', 'bytes $first-$last/$_size');
      }
      out.contentLength = last - first + 1;
      out.headers.contentType = _type == null
          ? ContentType.binary
          : ContentType(_type!.primaryType, _type!.subType);
      if (request.method == 'HEAD') return;
      if (_failed) throw const FormatException();

      // A seek supersedes the old read. Cancel its upstream requests too.
      if (_active != null) {
        _client?.close(force: true);
        _client = _newClient();
      }
      _active = out;
      client = _client!;
      final queue = Queue<_Piece>();
      var retryAvailable = true;
      var next = first;
      while (!_closed && identical(_active, out)) {
        while (queue.length < _window.limit && next <= last) {
          // Return container metadata promptly, including a seek to the MP4 tail.
          final length = next == first ? 32 * 1024 : _part;
          final end = next + min<int>(length, last - next + 1) - 1;
          final piece = _piece(client, next, end);
          queue.add(piece);
          next = piece.end + 1;
        }
        if (queue.isEmpty) break;
        final head = queue.removeFirst();
        final wait = Stopwatch()..start();
        var result = await head.result;
        if (_closed || !identical(_active, out)) break;
        if (result.transient && retryAvailable) {
          // Never queue retries behind speculative work or replay a rejected
          // grant. A new seek can supersede this read during the backoff.
          retryAvailable = false;
          _window.congested();
          await Future<void>.delayed(const Duration(milliseconds: 200));
          if (_closed || !identical(_active, out)) break;
          result = await _read(client, head.start, head.end);
        } else if (!head.cached && result.bytes != null) {
          _window.delivered(wait.elapsed);
        }
        if (_closed || !identical(_active, out)) break;
        final data = result.bytes;
        if (data == null) {
          _failed = true;
          _recent.clear();
          throw const FormatException();
        }
        sent = true;
        out.add(data);
        await out.flush();
      }
    } catch (_) {
      if (!sent) {
        out.statusCode = 502;
        out.headers.removeAll('content-range');
        out.contentLength = 0;
      }
    } finally {
      if (identical(_active, out)) {
        _active = null;
        client?.close(force: true);
        if (!_closed) _client = _newClient();
      }
      try {
        await out.close();
      } catch (_) {}
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _recent.clear();
    _active = null;
    _client?.close(force: true);
    unawaited(_server?.close(force: true));
  }
}
