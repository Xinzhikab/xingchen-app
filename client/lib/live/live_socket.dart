import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart' show CancelToken;

import 'live_http.dart';
import 'live_models.dart';

typedef LiveSocketFactory = Future<WebSocket> Function(Uri uri);
typedef LiveHandshake = ({Uri uri, List<int> registration});

/// Single-use connection. Only an acknowledged registration can lift the
/// initial deadline. Sending a heartbeat never counts as peer activity.
abstract class LiveSocket implements LiveDanmakuClient {
  LiveSocket({LiveSocketFactory? socketFactory}) : _factory = socketFactory {
    _messages.onCancel = () => unawaited(close());
  }
  String get origin;
  int get maxFrame;
  Duration get heartbeatInterval;
  Duration get idleTimeout =>
      heartbeatInterval * 2 + const Duration(seconds: 15);
  Future<LiveHandshake> prepare();
  List<int> heartbeat();
  Iterable<LiveDanmakuMessage> decode(List<int> data);
  void Function()? onAuthenticated;
  bool get closed => _closed;
  bool get authenticated => _authenticated;
  final LiveSocketFactory? _factory;
  final cancelToken = CancelToken();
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
            maxPayloadLength: maxFrame,
            headers: {'Origin': origin, 'User-Agent': liveUserAgent},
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
      final handshake = await prepare();
      if (_closed) return;
      final socket = await _dial(handshake.uri);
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
      socket.add(handshake.registration);
      if (_closed) return;
      _pulse = Timer.periodic(heartbeatInterval, (_) {
        if (_closed) return;
        try {
          socket.add(heartbeat());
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

  void acknowledge() {
    if (_closed || _authenticated) return;
    _authenticated = true;
    activity();
    onAuthenticated?.call();
  }

  void activity() {
    if (!_closed && _authenticated) _watch(idleTimeout);
  }

  void send(List<int> bytes) {
    if (!_closed) _socket?.add(bytes);
  }

  void reject() => _fail(LiveError.verification);

  void _receive(dynamic data) {
    if (_closed || data is! List<int>) return;
    if (data.length > maxFrame) return _fail(LiveError.format);
    try {
      for (final message in decode(data)) {
        if (_closed) return;
        if (_authenticated) _messages.add(message);
      }
    } on FormatException {
      // Corrupt payloads do not count as activity.
    } catch (_) {
      _fail(LiveError.danmaku);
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
    onAuthenticated = null;
    return _closing ??= _release();
  }

  Future<void> _release() async {
    cancelToken.cancel();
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
