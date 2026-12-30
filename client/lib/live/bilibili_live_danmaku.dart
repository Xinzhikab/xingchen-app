import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart' show CancelToken;

import 'live_http.dart';
import 'live_models.dart';

/// Bilibili WebSocket protocol (bilibili-API-collect, live message stream).
/// 16-byte big-endian header: size, header size, version, op, sequence.
/// Request version 2 (zlib), never advertise Brotli without a decoder.
abstract final class BilibiliFrames {
  static const _limit = 4 * 1024 * 1024;
  static const _chunkSize = 8 * 1024;

  static Uint8List packet(int op, List<int> body, {int version = 1}) {
    final bytes = Uint8List(16 + body.length);
    ByteData.sublistView(bytes)
      ..setUint32(0, bytes.length)
      ..setUint16(4, 16)
      ..setUint16(6, version)
      ..setUint32(8, op)
      ..setUint32(12, 1);
    bytes.setAll(16, body);
    return bytes;
  }

  static Uint8List auth(int roomId, String key) => packet(
    7,
    utf8.encode(
      jsonEncode({
        'uid': 0,
        'roomid': roomId,
        'protover': 2,
        'platform': 'web',
        'type': 2,
        'key': key,
      }),
    ),
  );
  static Uint8List heartbeat() => packet(2, const []);

  static Iterable<LiveDanmakuMessage> decode(
    List<int> bytes, {
    void Function()? onRejected,
    void Function()? onAuthenticated,
    void Function()? onActivity,
  }) sync* {
    // Reject before copying even a non-typed list. All inner frames of this
    // WebSocket message share one output budget, including nested zlib.
    if (bytes.length > _limit) return;
    final budget = _InflateBudget(_limit);
    Iterable<LiveDanmakuMessage> parse(Uint8List data, int depth) sync* {
      final view = ByteData.sublistView(data);
      int start = 0;
      while (data.length - start >= 16) {
        final size = view.getUint32(start);
        final header = view.getUint16(start + 4);
        final version = view.getUint16(start + 6);
        final op = view.getUint32(start + 8);
        if (header < 16 || size < header || size > data.length - start) return;
        final body = Uint8List.sublistView(data, start + header, start + size);
        start += size;
        if (op == 3 && version <= 1 && body.length >= 4) {
          onActivity?.call();
          continue;
        }
        if (op != 5 && op != 8) continue;
        try {
          if (version == 2 && depth < 2) {
            if (budget.remaining <= 0) return;
            final output = _LimitedSink(budget);
            final decoder = zlib.decoder.startChunkedConversion(output);
            for (var offset = 0; offset < body.length; offset += _chunkSize) {
              final end = (offset + _chunkSize).clamp(0, body.length);
              decoder.addSlice(body, offset, end, false);
            }
            decoder.close();
            yield* parse(output.bytes.takeBytes(), depth + 1);
            if (budget.remaining < 0) return;
          } else if (version == 0 || version == 1) {
            final event = decodeObject(utf8.decode(body));
            if (op == 8) {
              if (str(event['code']) != '0') {
                onRejected?.call();
                return;
              }
              onAuthenticated?.call();
              continue;
            }
            final command = str(event['cmd']);
            if (command.isEmpty) continue;
            onActivity?.call();
            if (command.split(':').first != 'DANMU_MSG') continue;
            final info = array(event['info']);
            if (info.length < 2 || info[1] is! String || str(info[1]).isEmpty) {
              continue;
            }
            final meta = array(info[0]);
            final rgb = meta.length > 3 ? int.tryParse(str(meta[3])) : null;
            final mode = meta.length > 1 ? str(meta[1]) : '1';
            yield LiveDanmakuMessage(
              info[1] as String,
              color: 0xff000000 | ((rgb ?? 0xffffff) & 0xffffff),
              type: switch (mode) {
                '4' => LiveDanmakuType.bottom,
                '5' => LiveDanmakuType.top,
                _ => LiveDanmakuType.scroll,
              },
            );
          }
        } catch (_) {
          // Drop a corrupt payload, preserving later frames with valid bounds.
          if (budget.remaining <= 0) return;
        }
      }
    }

    yield* parse(bytes is Uint8List ? bytes : Uint8List.fromList(bytes), 0);
  }
}

class _InflateBudget {
  _InflateBudget(this.remaining);
  int remaining;
}

class _LimitedSink implements Sink<List<int>> {
  _LimitedSink(this.budget);
  final _InflateBudget budget;
  final bytes = BytesBuilder(copy: false);
  @override
  void add(List<int> data) {
    // Throw synchronously from the output sink before retaining excess bytes.
    // This interrupts the decoder even in the middle of an input slice.
    budget.remaining -= data.length;
    if (budget.remaining < 0) throw const FormatException();
    bytes.add(data);
  }

  @override
  void close() {}
}

typedef LiveSocketFactory = Future<WebSocket> Function(Uri uri);

/// One client per room. Subscribe before connect. Close before replacing the
/// room. Cancellation of the last listener also releases the connection.
class BilibiliLiveDanmaku implements LiveDanmakuClient {
  BilibiliLiveDanmaku(
    this._http,
    this.roomId, {
    LiveSocketFactory? socketFactory,
  }) : _factory = socketFactory {
    _messages.onCancel = () => unawaited(close());
  }
  final LiveHttp _http;
  final String roomId;
  final LiveSocketFactory? _factory;
  final _cancel = CancelToken();
  final _messages = StreamController<LiveDanmakuMessage>.broadcast();
  @override
  Stream<LiveDanmakuMessage> get messages => _messages.stream;
  WebSocket? _socket;
  HttpClient? _handshake;
  StreamSubscription<dynamic>? _listener;
  Timer? _pulse;
  Timer? _watchdog;
  bool _authenticated = false;
  Future<void>? _connecting;
  Future<void>? _closing;
  bool _closed = false;

  @override
  Future<void> connect() => _closed
      ? Future.error(const LiveException(LiveError.danmaku))
      : _connecting ??= _open();

  Future<WebSocket?> _dial(Uri uri) async {
    const timeout = Duration(seconds: 10);
    final client = _handshake = HttpClient()..connectionTimeout = timeout;
    try {
      final pending =
          _factory?.call(uri) ??
          WebSocket.connect(
            uri.toString(),
            // Only the bounded application-level zlib decoder should inflate.
            compression: CompressionOptions.compressionOff,
            maxPayloadLength: BilibiliFrames._limit,
            headers: {
              'Origin': 'https://live.bilibili.com',
              'User-Agent': liveUserAgent,
            },
            customClient: client,
          );
      return await pending
          .then((socket) async {
            if (_closed) {
              await _shutdown(socket);
              return null;
            }
            return socket;
          })
          .timeout(timeout);
    } finally {
      client.close(force: true);
      _handshake = null;
    }
  }

  Future<void> _open() async {
    try {
      final id = int.tryParse(numericId(roomId));
      if (id == null) throw const LiveException(LiveError.notFound);
      final query = await _danmuQuery(_http, roomId, _cancel);
      if (_closed) return;
      final root = await _http.json(
        'https://api.live.bilibili.com/xlive/web-room/v1/index/getDanmuInfo',
        query: query,
        cancelToken: _cancel,
      );
      if (_closed) return;
      final data = object(root['data']);
      final key = str(data['token']);
      final host = array(data['host_list']).whereType<Json>().where((row) {
        final name = str(row['host']).toLowerCase();
        return RegExp(
          r'^[a-z0-9.-]+\.(bilibili\.com|bilivideo\.com|chat\.bilibili\.com)$',
        ).hasMatch(name);
      }).firstOrNull;
      if (host == null || key.isEmpty) {
        throw const LiveException(LiveError.verification);
      }
      final port = int.tryParse(str(host['wss_port'])) ?? 443;
      if (port < 1 || port > 65535) throw const LiveException(LiveError.format);
      final socket = await _dial(
        Uri(scheme: 'wss', host: str(host['host']), port: port, path: '/sub'),
      );
      if (socket == null) return;
      if (_closed) {
        await _shutdown(socket);
        return;
      }
      _socket = socket;
      _listener = socket.listen(
        _receive,
        onError: (Object _) => _fail(LiveError.danmaku),
        onDone: () => unawaited(close()),
        cancelOnError: true,
      );
      _watch(const Duration(seconds: 10));
      socket.add(BilibiliFrames.auth(id, key));
      if (_closed) return;
      _pulse = Timer.periodic(const Duration(seconds: 30), (_) {
        if (_closed) return;
        try {
          socket.add(BilibiliFrames.heartbeat());
        } catch (_) {
          _fail(LiveError.danmaku);
        }
      });
    } catch (e) {
      if (_closed) return;
      await close();
      throw e is LiveException ? e : const LiveException(LiveError.danmaku);
    }
  }

  void _watch(Duration timeout) {
    _watchdog?.cancel();
    _watchdog = Timer(timeout, () => _fail(LiveError.danmaku));
  }

  void _receive(dynamic data) {
    if (_closed || data is! List<int>) return;
    var active = false;
    for (final msg in BilibiliFrames.decode(
      data,
      onRejected: () => _fail(LiveError.verification),
      onAuthenticated: () {
        _authenticated = true;
        active = true;
      },
      onActivity: () => active = true,
    )) {
      if (_closed) return;
      if (_authenticated) _messages.add(msg);
    }
    // No traffic other than a successful op 8 can lift the auth deadline.
    // Sending a heartbeat never proves that the peer is still reachable.
    if (!_closed && _authenticated && active) {
      _watch(const Duration(seconds: 75));
    }
  }

  void _fail(LiveError code) {
    if (_closed) return;
    _messages.addError(LiveException(code));
    unawaited(close());
  }

  static Future<void> _shutdown(WebSocket socket) async {
    try {
      await socket
          .close(WebSocketStatus.normalClosure)
          .timeout(const Duration(seconds: 2));
    } catch (_) {}
  }

  @override
  Future<void> close() {
    _closed = true;
    return _closing ??= _release();
  }

  Future<void> _release() async {
    _cancel.cancel();
    _pulse?.cancel();
    _pulse = null;
    _watchdog?.cancel();
    _watchdog = null;
    _handshake?.close(force: true);
    final socket = _socket;
    _socket = null;
    final listener = _listener;
    _listener = null;
    // A paused consumer must not keep the socket or the timer alive.
    unawaited(_messages.close());
    // Do not wait for the subscription's cleanup future before initiating
    // the close handshake on a half-open connection.
    final shutdown = socket == null ? null : _shutdown(socket);
    try {
      await listener?.cancel();
    } catch (_) {}
    await shutdown;
  }
}

/// Public WBI request format documented by bilibili-API-collect (WBI).
/// The guest nav response (-101) still includes the rotating asset names.
/// No login cookies or persistent identifiers are read or stored.
Future<Json> _danmuQuery(LiveHttp http, String id, CancelToken cancel) async {
  final nav = decodeObject(
    await http.read(
      'https://api.bilibili.com/x/web-interface/nav',
      cancelToken: cancel,
    ),
  );
  final images = object(object(nav['data'])['wbi_img']);
  String basename(String field) =>
      str(images[field]).split('/').last.split('.').first;
  final assets = basename('img_url') + basename('sub_url');
  final query = {'id': id, 'type': '0'};
  if (assets.length != 64) return query;
  const positions = [
    46,
    47,
    18,
    2,
    53,
    8,
    23,
    32,
    15,
    50,
    10,
    31,
    58,
    3,
    45,
    35,
    27,
    43,
    5,
    49,
    33,
    9,
    42,
    19,
    29,
    28,
    14,
    39,
    12,
    38,
    41,
    13,
  ];
  final mix = positions.map((i) => assets[i]).join();
  query['wts'] = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
  final encoded = Uri(queryParameters: query).query;
  query['w_rid'] = md5.convert(utf8.encode(encoded + mix)).toString();
  return query;
}
