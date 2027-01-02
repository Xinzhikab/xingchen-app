import 'network_sources/network_source_store.dart';
import 'network_sources/network_favorite_store.dart';
import 'network_sources/network_playback_session.dart';

import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'bilibili/bili_auth.dart';
import 'bilibili/bili_favorite_store.dart';
import 'douyin/douyin_auth.dart';
import 'douyin/douyin_favorite_store.dart';
import 'douyin/douyin_models.dart' show DouyinException;
import 'live/live_follow_store.dart';
import 'bilibili/bili_models.dart' show BiliException;

import 'package:flutter/services.dart' show MethodChannel;
import 'package:material_ui/material_ui.dart' show ThemeMode;

import 'background_keepalive.dart';
import 'diagnostic_error.dart';
import 'remote_diagnostics.dart';
import 'room.dart';
import 'room_stream_cache.dart';
import 'party_covers.dart';
import 'official_storage_migration.dart';

import 'package:canvas_danmaku/canvas_danmaku.dart' as canvas;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

enum NetworkLogLevel { info, success, warning, error }

class _SocketConnectionTimeoutException implements Exception {}

class _DnsFailure implements Exception {}

class _SocketRetired implements Exception {}

const officialPrimaryServer = 'https://watch.xin0703.xyz';
const _officialStorageOrigin = 'https://watch.xzkb0703.xyz';
const _legacyOfficialServer = 'https://xc-smoke.xzkb0703.xyz';

const _alternate = {
  officialPrimaryServer: _officialStorageOrigin,
  _officialStorageOrigin: officialPrimaryServer,
  _legacyOfficialServer: officialPrimaryServer,
};

String _storageOrigin(String origin) =>
    _alternate.containsKey(origin) ? _officialStorageOrigin : origin;

String _savedLoginServer(String server) =>
    _alternate.containsKey(server) ? officialPrimaryServer : server;

bool _isConnectionFailure(Object error) =>
    error is _DnsFailure ||
    error is _SocketConnectionTimeoutException ||
    error is SocketException;

String biliScope(String scope) {
  try {
    if (jsonDecode(scope) case [String origin, String user]) {
      final canonical = _storageOrigin(origin);
      if (canonical != origin) return jsonEncode([canonical, user]);
    }
  } on FormatException {
    // Opaque account scopes are already unique.
  }
  return scope;
}

class NetworkLogEntry {
  NetworkLogEntry(this.message, this.level) : time = DateTime.now();

  final DateTime time;
  final String message;
  final NetworkLogLevel level;
}

class NetworkLogController extends ChangeNotifier {
  NetworkLogController._();

  static final instance = NetworkLogController._();

  final List<NetworkLogEntry> _entries = <NetworkLogEntry>[];
  bool connected = false;

  List<NetworkLogEntry> get entries => List.unmodifiable(_entries);

  void setConnected(bool value) {
    if (connected == value) return;
    connected = value;
    notifyListeners();
  }

  void add(String message, {NetworkLogLevel level = NetworkLogLevel.info}) {
    _entries.add(NetworkLogEntry(message, level));
    if (_entries.length > 120) _entries.removeAt(0);
    notifyListeners();
  }

  void addFailure(String operation, Object error) {
    final message = '$operation 失败 · ${diagnosticError(error)}';
    final cutoff = DateTime.now().subtract(const Duration(seconds: 5));
    if (_entries.reversed
        .takeWhile((e) => e.time.isAfter(cutoff))
        .any((e) => e.message == message)) {
      return;
    }
    add(message, level: NetworkLogLevel.warning);
  }

  void clear() {
    _entries.clear();
    notifyListeners();
  }
}

class LoginResult {
  const LoginResult({
    required this.success,
    this.message,
    this.token,
    this.user,
    this.room,
    this.status,
  });

  final bool success;
  final String? message;
  final String? token;
  final Map<String, dynamic>? user;
  final Map<String, dynamic>? room;
  final String? status;
}

enum AccountActionKind { registrationCode, register, resetCode, resetPassword }

class AuthService {
  AuthService._()
    : _vault = const MethodChannel('xingchen/session'),
      _socketFactory = io.io,
      _keepAlive = BackgroundKeepAlive.platform(),
      _now = DateTime.now,
      biliAuth = BiliAuth(),
      douyinAuth = DouyinAuth() {
    _watchNetworkPlayback();
  }
  @visibleForTesting
  AuthService.forTest(
    this._vault, {
    io.Socket Function(String, Map<String, dynamic>)? socketFactory,
    BackgroundKeepAlive? keepAlive,
    DateTime Function()? now,
    BiliAuth? biliAuth,
    DouyinAuth? douyinAuth,
  }) : _socketFactory = socketFactory ?? io.io,
       _keepAlive = keepAlive ?? BackgroundKeepAlive(null),
       _now = now ?? DateTime.now,
       biliAuth = biliAuth ?? BiliAuth(),
       douyinAuth = douyinAuth ?? DouyinAuth() {
    _watchNetworkPlayback();
  }

  void _watchNetworkPlayback() {
    String? id;
    Object? generation;
    room.addListener(() {
      final next = room.value;
      if (next?.id != id || next?.data['generation'] != generation) {
        NetworkPlaybackRegistry.instance.clear();
      }
      id = next?.id;
      generation = next?.data['generation'];
    });
  }

  final io.Socket Function(String, Map<String, dynamic>) _socketFactory;
  final BackgroundKeepAlive _keepAlive;
  final DateTime Function() _now;
  late final _roomStreams = RoomStreamCache(_now);

  final BiliAuth biliAuth;
  final DouyinAuth douyinAuth;
  ({String scope, String descriptor, String quality, int line})? partyChoice;
  final MethodChannel _vault;
  static const _pendingSessionClearKey = 'syncwatch_pending_session_clear';
  Future<void>? _clearing;
  int _epoch = 0;
  String? _savedServer;
  bool _showRoom = false;
  bool get _active => signedIn.value || recovering.value;

  Future<void> _store(String method, [String? value]) async {
    final epoch = _epoch;
    final diagnosticsSession = RemoteDiagnostics.sessionRevision;
    try {
      await _vault.invokeMethod<void>(method, value);
    } catch (_) {
      if (epoch != _epoch ||
          diagnosticsSession != RemoteDiagnostics.sessionRevision) {
        return;
      }
      NetworkLogController.instance.add(
        '无法更新本机登录凭据',
        level: NetworkLogLevel.warning,
      );
    }
  }

  Future<void> _persist() async {
    final epoch = _epoch;
    if (_clearing case final clearing?) await clearing;
    if (epoch != _epoch) return;
    final server = _savedServer;
    final token = sessionToken;
    if (server == null || token == null) return;
    await _store(
      'write',
      jsonEncode({'server': server, 'token': token, 'showRoom': _showRoom}),
    );
  }

  // Manual login waits for local storage only, never for a network retry.
  Future<void>? _reading;
  Future<void>? get readingSession => _reading;

  Future<void> restore() async {
    if (_active || _socket != null || _reading != null) return;
    final epoch = ++_epoch;
    try {
      await (_reading = _readSession(epoch));
    } finally {
      _reading = null;
    }
    final server = _savedServer;
    if (epoch == _epoch && server != null) {
      _watchSession();
      await _resume(server);
    }
  }

  Future<void> _readSession(int epoch) async {
    try {
      if (_clearing case final clearing?) await clearing;
      if (epoch != _epoch) return;
      final prefs = await SharedPreferences.getInstance();
      if (epoch != _epoch) return;
      if (prefs.getBool(_pendingSessionClearKey) == true) {
        await _clearSession();
        return;
      }
      final raw = await _vault.invokeMethod<String>('read');
      if (epoch != _epoch || raw == null) return;
      final record = jsonDecode(raw) as Map;
      final server = _normalizeServerUrl(record['server'] as String);
      final token = record['token'] as String;
      if (server == null || token.isEmpty || !_canPersist(server)) {
        await _clearSession();
        return;
      }
      _savedServer = _savedLoginServer(server);
      sessionToken = token;
      _showRoom = record['showRoom'] == true;
      recovering.value = true;
    } catch (_) {
      if (epoch == _epoch) {
        NetworkLogController.instance.add(
          '未能读取本机登录状态，请手动登录',
          level: NetworkLogLevel.warning,
        );
      }
    }
  }

  Future<void> _clearSession({bool signOut = false}) {
    final previous = _clearing;
    final epoch = _epoch;
    late final Future<void> clearing;
    clearing =
        (() async {
          await previous;
          try {
            if (signOut) {
              final prefs = await SharedPreferences.getInstance();
              if (!await prefs.setBool(_pendingSessionClearKey, true)) {
                throw StateError('Session clear marker could not be saved');
              }
            }
          } catch (_) {
            if (epoch == _epoch) _logSessionClearFailure();
          }
          try {
            await _vault.invokeMethod<void>('clear');
            final prefs = await SharedPreferences.getInstance();
            if (prefs.getBool(_pendingSessionClearKey) == true &&
                !await prefs.remove(_pendingSessionClearKey)) {
              throw StateError('Session clear marker could not be removed');
            }
          } catch (_) {
            if (epoch == _epoch) _logSessionClearFailure();
          }
        })().whenComplete(() {
          if (identical(_clearing, clearing)) _clearing = null;
        });
    return _clearing = clearing;
  }

  void _logSessionClearFailure() {
    NetworkLogController.instance.add(
      '未能清理本机登录状态',
      level: NetworkLogLevel.warning,
    );
  }

  bool _canPersist(String server) {
    final uri = Uri.parse(server);
    return uri.scheme == 'https' ||
        uri.host == '127.0.0.1' ||
        uri.host == 'localhost';
  }

  static final instance = AuthService._();

  io.Socket? _socket;
  String? sessionToken;

  final room = ValueNotifier<Room?>(null);

  /// Recent room danmaku received from the server, capped by the client UI.
  final danmaku = ValueNotifier<List<Map<String, dynamic>>>(const []);
  int _danmakuSequence = 0;
  final danmakuEnabled = ValueNotifier(true);
  final danmakuFollowSpeed = ValueNotifier(false);
  final danmakuBiliBiliSource = ValueNotifier(true);
  final danmakuGamerSource = ValueNotifier(true);
  final danmakuDanDanSource = ValueNotifier(true);
  final themeMode = ValueNotifier(ThemeMode.system);

  Future<void> restoreThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    themeMode.value = switch (prefs.getString('themeMode')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    final previous = themeMode.value;
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      _ => 'system',
    };
    try {
      await (await SharedPreferences.getInstance()).setString(
        'themeMode',
        value,
      );
      themeMode.value = mode;
    } catch (_) {
      themeMode.value = previous;
      rethrow;
    }
  }

  Future<void> restoreDanmakuSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final option = danmakuOption.value;
    double read(String key, double fallback, double min, double max) =>
        (prefs.getDouble(key) ?? fallback).clamp(min, max).toDouble();
    danmakuOption.value = option.copyWith(
      fontSize: read('danmakuFontSize', option.fontSize, 10, 48),
      opacity: read('danmakuOpacity', option.opacity, .1, 1),
      area: read('danmakuArea', option.area, 0, 1),
      lineHeight: read('danmakuLineHeight', option.lineHeight, 0, 3),
      duration: read('danmakuDuration', option.duration, 2, 16),
      hideScroll: !(prefs.getBool('danmakuScroll') ?? true),
      hideTop: !(prefs.getBool('danmakuTop') ?? true),
      hideBottom: !(prefs.getBool('danmakuBottom') ?? true),
    );
    danmakuFollowSpeed.value = prefs.getBool('danmakuFollowSpeed') ?? false;
    danmakuEnabled.value = prefs.getBool('danmakuEnabled') ?? true;
    danmakuBiliBiliSource.value =
        prefs.getBool('danmakuBiliBiliSource') ?? true;
    danmakuGamerSource.value = prefs.getBool('danmakuGamerSource') ?? true;
    danmakuDanDanSource.value = prefs.getBool('danmakuDanDanSource') ?? true;
  }

  final danmakuOption = ValueNotifier(
    const canvas.DanmakuOption(
      area: 0.55,
      opacity: 1,
      fontSize: 18,
      duration: 8,
      lineHeight: 1.2,
      strokeWidth: 2,
    ),
  );
  final signedIn = ValueNotifier(false);
  bool _envelope = false;
  int? _generation;
  String? _serverRoom;
  String? _ownedRoomId;
  String? get ownedRoomId => _ownedRoomId;
  bool _ownershipConfirmed = false;
  bool get ownsRoom => _ownershipConfirmed;
  static const _alreadyOwns = '你已有自建房。请用原房号加入，忘记房号可请管理员查询。';
  Uri? _adminPage;
  Uri? get adminPage => _adminPage;
  bool _changing = false;

  final recovering = ValueNotifier(false);
  final networkGroupsRevision = ValueNotifier<int>(0);
  Timer? _retry;
  String? _pendingServer;
  String? _connectedServer;
  DateTime? _lastTraffic;
  Future<void>? _probe;
  final _socketOperations = <io.Socket, Set<VoidCallback>>{};
  static const _staleAfter = Duration(seconds: 30);
  static const _probeTimeout = Duration(milliseconds: 2500);

  Future<void> retryNow() async {
    final server = _pendingServer;
    if (server == null ||
        !recovering.value ||
        _socket != null ||
        _keepAlive.networkAvailable == false) {
      return;
    }
    _retry?.cancel();
    _retry = null;
    _pendingServer = null;
    await _resume(server);
  }

  void _watchSession() {
    _keepAlive.observe(
      onForeground: (foreground) {
        if (!_active) return;
        NetworkLogController.instance.add(foreground ? '应用返回前台' : '应用进入后台');
        if (foreground) {
          _sentActivity = null;
          _sendMemberActivity();
          if (signedIn.value) unawaited(_startKeepAlive());
          unawaited(_checkConnection());
        } else {
          _reportPresence();
        }
      },
      onNetwork: (available) {
        if (!_active) return;
        NetworkLogController.instance.add(available ? '系统网络可用或已切换' : '系统网络不可用');
        if (available) {
          unawaited(_checkConnection(networkChanged: true));
        } else {
          _retry?.cancel();
          _retry = null;
          final socket = _socket;
          final server = _connectedServer;
          if (socket != null && server != null) {
            _retryLater(socket, server);
          }
        }
      },
    );
  }

  Future<void> _startKeepAlive() async {
    final epoch = _epoch;
    final started = await _keepAlive.start();
    if (epoch == _epoch && started == false) {
      NetworkLogController.instance.add(
        '当前无法启动房间后台保活，将在下次返回前台时重试',
        level: NetworkLogLevel.warning,
      );
    }
  }

  Future<void> _checkConnection({bool networkChanged = false}) async {
    if (!_active || _keepAlive.networkAvailable == false) return;
    final socket = _socket;
    final server = _connectedServer;
    if (socket == null) return retryNow();
    if (recovering.value || server == null) return;
    if (!socket.connected) {
      _retryLater(socket, server, immediately: true);
      return retryNow();
    }
    final traffic = _lastTraffic;
    final age = traffic == null ? null : _now().difference(traffic);
    if (!networkChanged &&
        age != null &&
        !age.isNegative &&
        age < _staleAfter) {
      _reportPresence();
      return;
    }
    final running = _probe;
    if (running != null) return running;
    final pending = _probe = _probeConnection(socket, server);
    try {
      await pending;
    } finally {
      if (identical(_probe, pending)) _probe = null;
    }
  }

  Future<void> _probeConnection(io.Socket socket, String server) async {
    try {
      // Use an existing read-only Socket.IO event so older servers also ACK.
      await _emitAck(socket, 'feedback', {
        'op': 'list',
        if (_serverRoom != null) 'roomId': _serverRoom,
        if (_generation != null) 'generation': _generation,
      }, timeout: _probeTimeout);
      if (_socket != socket) return;
      _reportPresence();
    } catch (_) {
      if (_socket != socket || !_active) return;
      NetworkLogController.instance.add(
        '房间连接探活失败，重建连接',
        level: NetworkLogLevel.warning,
      );
      _retryLater(socket, server, immediately: true);
      await retryNow();
    }
  }

  void _received(io.Socket socket) {
    if (_socket == socket) _lastTraffic = _now();
  }

  void _stopTracking(io.Socket socket) {
    socket.io.off('ping', _onEngineTraffic);
    socket.io.off('packet', _onEngineTraffic);
    _lastTraffic = null;
  }

  // Manager events cover Engine.IO heartbeat and all Socket.IO packets, including ACKs.
  void _onEngineTraffic(dynamic _) => _lastTraffic = _now();

  int _attempt = 0;
  bool _playerOpen = false;

  static const _device = {
    'clientCapabilities': {'roomEventEnvelope': 1},
    'deviceName': '星辰 Android 客户端',
    'platform': 'Android',
    'browser': '星辰 App',
    'client': 'SyncWatchApp',
    'device': 'android-flutter',
  };

  io.Socket _newSocket(String baseUrl) {
    // One retry owner. A new transport must authenticate before room events.
    final socket = _socketFactory(
      baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableForceNew()
          .disableAutoConnect()
          .disableReconnection()
          .build(),
    );
    _socket = socket;
    _sentActivity = null;
    _connectedServer = baseUrl;
    socket.io.on('ping', _onEngineTraffic);
    socket.io.on('packet', _onEngineTraffic);
    socket.onConnect((_) => _received(socket));
    socket.on('owned-room-deleted', (raw) {
      if (_socket != socket || !signedIn.value || raw is! Map) return;
      final payload = _envelope ? raw['payload'] : raw;
      if (_envelope &&
          (raw['generation'] != _generation || raw['roomId'] != _serverRoom)) {
        return;
      }
      if (payload is! Map ||
          payload['roomId'] == null ||
          (_ownedRoomId != null && payload['roomId'] != _ownedRoomId)) {
        return;
      }
      _ownedRoomId = null;
      _ownershipConfirmed = false;
    });
    socket.on('network-groups-updated', (raw) {
      final active = room.value;
      if (_socket != socket ||
          recovering.value ||
          _changing ||
          active == null ||
          raw is! Map) {
        return;
      }
      if (raw['roomId']?.toString().toUpperCase() != active.id ||
          raw['roomGeneration'] == null ||
          raw['roomGeneration'] != active.data['generation']) {
        return;
      }
      NetworkSourceController.instance.markRoomRefreshPending(
        cacheScope: cacheScope(active),
        roomId: active.id,
        roomGeneration: active.data['generation'],
      );
      networkGroupsRevision.value++;
    });
    socket.onDisconnect((_) {
      if (_socket == socket && _active) {
        scheduleMicrotask(() => _retryLater(socket, baseUrl));
      }
    });
    for (final event in [
      'room-state',
      'room-renamed',
      'auto-next-updated',
      'users-list',
      'users',
      'playback-state',
      'playback-sync',
      'playback-command',
      'selection-vote',
      'queue-state',
    ]) {
      socket.on(event, (raw) {
        if (_socket != socket ||
            recovering.value ||
            _changing ||
            room.value == null) {
          return;
        }
        room.value = room.value!.apply(event, raw, envelope: _envelope);
      });
    }
    for (final event in ['danmaku', 'chat-message']) {
      socket.on(event, (raw) {
        if (_socket != socket ||
            recovering.value ||
            _changing ||
            room.value == null) {
          return;
        }
        if (_envelope &&
            (raw is! Map ||
                raw['generation'] != _generation ||
                raw['roomId']?.toString().toUpperCase() != _serverRoom)) {
          return;
        }
        final value = _envelope && raw is Map ? raw['payload'] : raw;
        if (value is! Map ||
            value['roomId']?.toString().toUpperCase() != room.value!.id ||
            value['text'] is! String) {
          return;
        }
        // The server has separate chat-message and danmaku channels. Keep a
        // normalized destination so the chat panel never renders video-only
        // danmaku as a conversation message.
        final message = <String, dynamic>{
          ...Map<String, dynamic>.from(value),
          '_mine': false,
          'destination': event == 'chat-message' ? 'chat' : 'video',
          if (value['username'] == null && value['from'] != null)
            'username': value['from'],
          '_clientSequence': ++_danmakuSequence,
        };
        if (event == 'danmaku' &&
            ((message['selectionVersion'] != null &&
                    message['selectionVersion'] != room.value!.selection) ||
                (message['fileId'] != null &&
                    message['fileId'] != room.value!.playback['fileId']))) {
          return;
        }
        final localIndex = event == 'chat-message'
            ? danmaku.value.indexWhere(
                (item) =>
                    item['_localEcho'] == true &&
                    item['roomId']?.toString().toUpperCase() ==
                        message['roomId']?.toString().toUpperCase() &&
                    item['text'] == message['text'] &&
                    item['username'] == message['username'],
              )
            : -1;
        if (localIndex >= 0) {
          message['_mine'] = true;
          message['_alreadyDisplayed'] = true;
          message['_localSequence'] =
              danmaku.value[localIndex]['_clientSequence'];
          if (danmaku.value[localIndex]['_localPendingId'] != null) {
            message['_localPendingId'] =
                danmaku.value[localIndex]['_localPendingId'];
          }
          final next = [...danmaku.value];
          next[localIndex] = message;
          danmaku.value = next;
          return;
        }
        final next = [...danmaku.value, message];
        danmaku.value = next.length > 80
            ? next.sublist(next.length - 80)
            : next;
      });
    }

    return socket;
  }

  void _retryLater(
    io.Socket socket,
    String baseUrl, {
    bool immediately = false,
  }) {
    if (_socket != socket || !_active) return;
    _socket = null;
    _roomStreams.clear();
    _probe = null;
    _stopTracking(socket);
    _disposeSocket(socket);
    _changing = false;
    recovering.value = true;
    final logs = NetworkLogController.instance;
    logs.setConnected(false);
    if (sessionToken == null) {
      _endSession();
      logs.add('缺少会话信息，请重新登录', level: NetworkLogLevel.warning);
      return;
    }
    _retry?.cancel();
    _retry = null;
    _pendingServer = baseUrl;
    if (immediately || _keepAlive.networkAvailable == false) return;
    final delay = const [1, 2, 4, 8, 16, 30][_attempt.clamp(0, 5)];
    _attempt++;
    logs.add('连接中断，$delay 秒后重试', level: NetworkLogLevel.warning);
    final epoch = _epoch;
    _retry = Timer(Duration(seconds: delay), () {
      if (_epoch == epoch) unawaited(retryNow());
    });
  }

  Future<void> _resume(String baseUrl, {String? switchedFrom}) async {
    final token = sessionToken;
    if (token == null || !recovering.value || _socket != null) return;
    final elapsed = Stopwatch()..start();
    final socket = _newSocket(baseUrl);
    final logs = NetworkLogController.instance;
    try {
      await _connect(socket, timeout: const Duration(seconds: 6));
      if (_socket != socket || !socket.connected) return;
      final response = await _emitAck(socket, 'session-resume', {
        ..._device,
        'token': token,
        'foreground': _keepAlive.foreground,
        'inRoom': _playerOpen,
      }, timeout: const Duration(seconds: 6));
      if (_socket != socket || !socket.connected) return;
      if (response['success'] != true) {
        if (const {
              'SESSION_EXPIRED',
              'INVALID_SESSION',
              'UNAUTHORIZED',
              'ACCOUNT_INACTIVE',
            }.contains(response['code']) ||
            response['message'] == '登录已失效' ||
            response['error'] == '登录已失效') {
          final reason = switch (response['code']) {
            'ACCOUNT_INACTIVE' => '账号未激活或已停用',
            'UNAUTHORIZED' => '服务器未授权恢复登录',
            'SESSION_EXPIRED' => '登录会话已过期',
            _ => '服务器确认登录会话已失效',
          };
          final cleared = _endSession();
          logs.add('$reason，请重新登录', level: NetworkLogLevel.warning);
          await cleared;
          return;
        }
        _retryLater(socket, baseUrl);
        return;
      }
      final renewed = response['token'];
      if (renewed is String && renewed.isNotEmpty) sessionToken = renewed;
      final origin = Uri.parse(baseUrl);
      final nextAdminPage = origin.scheme == 'https'
          ? origin.resolve('/admin')
          : null;
      await _migrateOfficialPreferences(
        origin: nextAdminPage,
        response: response,
        allowCurrentUser: true,
      );
      if (_socket != socket || !socket.connected) return;
      if (_adminPage != null && _adminPage != nextAdminPage) {
        RemoteDiagnostics.clearSessionLogs();
        if (switchedFrom != null) _logAlternate(baseUrl);
      }
      _adminPage = nextAdminPage;
      if (response.containsKey('roomState') ||
          response.containsKey('room') ||
          response.containsKey('roomId')) {
        _acceptRoom(response, visible: _showRoom);
      } else {
        _acceptUsername(response);
      }
      _attempt = 0;
      unawaited(_syncBiliAccount(accountScope));
      signedIn.value = true;
      recovering.value = false;
      unawaited(_startKeepAlive());
      if (_savedServer != null) _savedServer = baseUrl;
      await _persist();
      if (_socket != socket) return;
      reportPlayer(_playerOpen && room.value != null);
      logs.add(
        '登录会话已恢复，用时 ${elapsed.elapsedMilliseconds} 毫秒',
        level: NetworkLogLevel.success,
      );
    } catch (error) {
      if (_socket != socket) return;
      final alternate = switchedFrom == null && _isConnectionFailure(error)
          ? _alternate[baseUrl]
          : null;
      if (alternate == null) {
        _retryLater(socket, baseUrl);
        return;
      }
      if (error is _SocketConnectionTimeoutException) {
        logs.add('Socket.IO 连接超时', level: NetworkLogLevel.warning);
      }
      _disposeSocket(socket);
      _logAlternate(alternate);
      await _resume(alternate, switchedFrom: baseUrl);
    }
  }

  void _logAlternate(String server) {
    NetworkLogController.instance.add('切换至备用入口 ${Uri.parse(server).host}');
  }

  Future<void> _migrateOfficialPreferences({
    required Uri? origin,
    required Map response,
    bool allowCurrentUser = false,
  }) async {
    if (origin == null || !_alternate.containsKey(origin.origin)) return;
    final user =
        _map(response['user'])['username'] ??
        response['username'] ??
        (allowCurrentUser ? _sourceUser : null);
    if (user is! String || user.isEmpty) {
      return;
    }
    final epoch = _epoch;
    try {
      await OfficialStorageMigration.copyLegacyPreferences(
        username: user,
        legacyOrigin: _legacyOfficialServer,
        canonicalOrigin: _officialStorageOrigin,
      );
    } catch (_) {
      if (_epoch == epoch) {
        NetworkLogController.instance.add(
          '暂未完成旧入口的本机数据迁移，下次连接时会重试',
          level: NetworkLogLevel.warning,
        );
      }
    }
  }

  Future<void> _clearBiliAccount() async {
    try {
      await biliAuth.logout(detach: true);
    } on BiliException {
      // BiliAuth retries a failed vault clear before the next restore.
    }
  }

  Future<void> _clearDouyinAccount() async {
    try {
      await douyinAuth.logout(detach: true);
    } on DouyinException {
      // Keep the Star account independent. The next bind retries the vault.
    }
  }

  String? _collectionsScope;

  void _bindCollections(String? scope) {
    // Room binding uses a more specific cache scope; compare account scopes
    // here so a same-account reconnect preserves that room binding.
    if (scope == null || scope != _collectionsScope) {
      _collectionsScope = scope;
      unawaited(NetworkSourceController.instance.bind(scope));
    }
    unawaited(LiveFollowStore.instance.load(scope));
    unawaited(BiliFavoriteStore.instance.load(scope));
    unawaited(DouyinFavoriteStore.instance.load(scope));
    unawaited(NetworkFavoriteStore.instance.load(scope));
  }

  Future<void> _syncBiliAccount(String? scope) async {
    _bindCollections(scope);
    try {
      await biliAuth.bind(scope);
    } on BiliException {
      // BiliAuth has detached the previous account and retains the failure
      // on ready. Keep the room session independent until the next bind retries.
    }
    try {
      await douyinAuth.bind(scope);
      await DouyinFavoriteStore.instance.load(scope);
    } on DouyinException {
      // Keep the room session independent until the next bind retries.
    }
  }

  Future<void> _endSession({bool signOut = false}) {
    NetworkPlaybackRegistry.instance.clear();
    _roomStreams.clear();
    partyChoice = null;
    PartyCovers.shared.clear();
    _bindCollections(null);
    final biliCleared = signOut ? _clearBiliAccount() : Future<void>.value();
    final douyinCleared = signOut
        ? _clearDouyinAccount()
        : Future<void>.value();
    if (!signOut) {
      biliAuth.detach();
      douyinAuth.detach();
    }
    _sourceUser = null;
    _pendingServer = null;
    _epoch++;
    _savedServer = null;
    _showRoom = false;
    _retry?.cancel();
    _retry = null;
    _probe = null;
    _connectedServer = null;
    _activity = null;
    _sentActivity = null;
    _attempt = 0;
    _playerOpen = false;
    final socket = _socket;
    _socket = null;
    if (socket != null) {
      _stopTracking(socket);
      _disposeSocket(socket);
    }
    _adminPage = null;
    sessionToken = null;
    RemoteDiagnostics.clearSessionLogs();
    final cleared = Future.wait([
      biliCleared,
      douyinCleared,
      if (signOut) DouyinFavoriteStore.instance.load(null),
      _clearSession(signOut: signOut),
      _keepAlive.stop(),
    ]);
    recovering.value = false;
    signedIn.value = false;
    room.value = null;
    _generation = null;
    _serverRoom = null;
    _ownedRoomId = null;
    _ownershipConfirmed = false;
    _envelope = false;
    _changing = false;
    danmaku.value = const [];
    return cleared.then((_) {});
  }

  void _acceptUsername(Map response) {
    final user = _map(response['user']);
    final username = user['username'] ?? response['username'];
    if (username is String && username != _sourceUser) {
      NetworkPlaybackRegistry.instance.clear();
      final previous = _sourceUser;
      _roomStreams.clear();
      _sourceUser = username;
      if (_adminPage != null) unawaited(_syncBiliAccount(accountScope));
      if (previous != null) RemoteDiagnostics.clearSessionLogs();
    }
  }

  bool _acceptRoom(
    Map<String, dynamic> response, {
    bool visible = true,
    bool requireRoom = false,
    bool created = false,
  }) {
    final state = _map(response['roomState'] ?? response['room']);
    if (response['generation'] != null) {
      state['generation'] = response['generation'];
    }
    if (response['roomId'] != null) state['roomId'] = response['roomId'];
    for (final key in ['members', 'users', 'offlineMembers']) {
      if (response[key] is List) state[key] ??= response[key];
    }
    final next = Room.parse(state);
    if (requireRoom && next == null) return false;
    if (next?.id != room.value?.id ||
        next?.data['generation'] != room.value?.data['generation']) {
      _roomStreams.clear();
      unawaited(NetworkSourceController.instance.bind(null));
      _sentActivity = null;
      danmaku.value = const [];
      PartyCovers.shared.clear();
    }
    _serverRoom = next?.id;
    // A login without a room can still return the owner's last room.
    _acceptUsername(response);
    final user = _map(response['user']);
    final username = user['username'] ?? response['username'];
    final owner =
        state['ownerUsername'] ?? state['owner'] ?? user['ownerUsername'];
    if (response.containsKey('ownedRoomId')) {
      final owned = response['ownedRoomId'];
      _ownedRoomId = owned is String && owned.isNotEmpty ? owned : null;
      _ownershipConfirmed = _ownedRoomId != null;
    } else if (next != null &&
        next.id != 'LOBBY' &&
        (created ||
            (username is String && username.isNotEmpty && username == owner))) {
      _ownedRoomId = next.id;
      _ownershipConfirmed = true;
    }
    _generation = state['generation'] is int ? state['generation'] : null;
    if (response.containsKey('roomEventEnvelope')) {
      _envelope = response['roomEventEnvelope'] == 1;
    }
    // Keep the lobby generation for subsequent room commands, never show it as a private room.
    final lobby = response['inLobby'] == true || next?.id == 'LOBBY';
    _showRoom = visible && next != null && !lobby;
    if (!_showRoom) _playerOpen = false;
    if (!_showRoom) PartyCovers.shared.clear();
    room.value = _showRoom ? next : null;
    return true;
  }

  String? _sourceUser;
  String? get username => _sourceUser;
  String? get accountScope => _sourceUser == null || _adminPage == null
      ? null
      : jsonEncode([_storageOrigin(_adminPage!.origin), _sourceUser]);
  String? cacheScope(Room expected) {
    final origin = _adminPage?.origin;
    if (origin == null ||
        _sourceUser == null ||
        expected.id != room.value?.id ||
        expected.data['generation'] != _generation) {
      return null;
    }
    return jsonEncode([
      _storageOrigin(origin),
      _sourceUser,
      expected.id,
      expected.data['ownerUsername'],
    ]);
  }

  Future<Map<String, dynamic>> libraryRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) => _sourceRequest('library', fields, () {
    final caps = room.value?.data['capabilities'];
    return caps is Map &&
        caps['libraryActivity'] == true &&
        cacheScope(expected) != null;
  });

  bool get canSearchAnime =>
      room.value?.managesSource(_sourceUser, 'kazumiPlus') == true;
  bool get canManageDrive =>
      room.value?.managesSource(_sourceUser, 'drivePairing') == true;
  bool get isDriveOwner =>
      canManageDrive && room.value?.data['ownerUsername'] == _sourceUser;

  Future<Map<String, dynamic>> anime({String? query, String? series}) =>
      _sourceRequest('kazumi-plus', {
        'query': ?query,
        'series': ?series,
      }, () => canSearchAnime);

  Future<Map<String, dynamic>> driveRequest(
    Room expected,
    Map<String, dynamic> fields,
  ) {
    final metadata = fields.containsKey('op');
    return _sourceRequest(
      metadata ? 'tmdb-key' : 'room-drive',
      fields,
      () =>
          (metadata ? isDriveOwner : canManageDrive) &&
          room.value?.id == expected.id &&
          expected.data['generation'] == _generation,
    );
  }

  Future<Map<String, dynamic>> networkGroupsRequest(
    Room r,
    Map<String, dynamic> fields, {
    bool write = false,
  }) => _sourceRequest(
    'network-groups',
    fields,
    () => cacheScope(r) != null && (!write || canManageDrive),
    deniedCode: () => cacheScope(r) == null ? 'NOT_CONNECTED' : 'FORBIDDEN',
  );

  Future<Map<String, dynamic>> _sourceRequest(
    String endpoint,
    Map<String, dynamic> fields,
    bool Function() allowed, {
    String Function()? deniedCode,
    bool silent = false,
  }) async {
    final origin = _adminPage,
        token = sessionToken,
        socket = _socket,
        generation = _generation,
        id = room.value?.id,
        revision = RemoteDiagnostics.sessionRevision;
    final label = _sourceLogLabel(endpoint, fields);
    bool current() =>
        allowed() &&
        !_changing &&
        !recovering.value &&
        socket == _socket &&
        socket?.connected == true &&
        generation == _generation &&
        room.value?.id == id &&
        token == sessionToken;
    HttpClient? http;
    try {
      if (origin == null ||
          token == null ||
          id == null ||
          generation == null ||
          !current()) {
        throw SourceFailure(
          allowed() ? 'NOT_CONNECTED' : deniedCode?.call() ?? 'FORBIDDEN',
        );
      }
      final client = http = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      Future<Map<String, dynamic>> send() async {
        final request = await client.postUrl(
          origin.resolve('/api/source-v2/$endpoint'),
        );
        if (!current()) throw const SourceFailure('STALE_REQUEST');
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        request.write(
          jsonEncode({...fields, 'roomId': id, 'generation': generation}),
        );
        final response = await request.close();
        Map<String, dynamic> data;
        try {
          data = _map(jsonDecode(await utf8.decoder.bind(response).join()));
        } on FormatException {
          throw SourceFailure('INVALID_RESPONSE', status: response.statusCode);
        }
        if (!current()) throw const SourceFailure('STALE_REQUEST');
        if (response.statusCode != 200 || data['success'] != true) {
          throw _sourceFailure(data, status: response.statusCode);
        }
        return data;
      }

      return await send().timeout(
        silent ? RoomStreamCache.prewarmTimeout : const Duration(seconds: 22),
      );
    } catch (error) {
      if (!silent) _logRequestFailure(revision, label, error);
      rethrow;
    } finally {
      http?.close(force: true);
    }
  }

  static SourceFailure _sourceFailure(Map result, {int? status}) =>
      SourceFailure(
        safeDiagnosticCode(result['code']) ??
            safeDiagnosticCode(result['error']),
        status: status,
      );

  static String _sourceLogLabel(String endpoint, Map fields) {
    final route =
        const {
          'tmdb-key',
          'room-drive',
          'providers',
          'browse',
          'import',
          'catalog',
          'resolve',
          'resolve-version',
          'kazumi-plus',
          'library',
        }.contains(endpoint)
        ? endpoint
        : '请求';
    final action = fields['action'] ?? fields['op'];
    return '/api/source-v2/$route${const {'rules', 'ruleSearch', 'rulePlay', 'search', 'history', 'bind', 'status', 'list', 'scan', 'refresh', 'save', 'delete', 'pair', 'poll'}.contains(action) ? ' · $action' : ''}';
  }

  // Repeated background requests should leave space for other failure stages.
  void _logRequestFailure(int revision, String operation, Object error) {
    if (revision != RemoteDiagnostics.sessionRevision) return;
    NetworkLogController.instance.addFailure(operation, error);
  }

  Future<Map<String, dynamic>> provider(
    Room r,
    String endpoint,
    Map<String, dynamic> fields,
  ) => _sourceRequest(
    endpoint,
    fields,
    () =>
        cacheScope(r) != null &&
        r.data['capabilities']?['sourceV2'] == true &&
        canControl(r),
    deniedCode: () => cacheScope(r) == null
        ? 'NOT_CONNECTED'
        : !canControl(r)
        ? 'FORBIDDEN'
        : 'SOURCE_V2_UNAVAILABLE',
  );
  void mergeEntries(Room r, List entries) {
    if (cacheScope(r) == null) return;
    final current = room.value!;
    final merged = {
      for (final f in current.files)
        if (f['party'] != true) f['id']: f,
    };
    for (final entry in entries.whereType<Map>()) {
      if (entry['id'] is String) merged[entry['id']] = entry;
    }
    room.value = current.apply('room-state', {
      'files': merged.values.toList(),
    }, envelope: false);
  }

  int _operation = 0;
  bool canControl(Room r) =>
      username != null && r.data['ownerUsername'] == username;

  Future<String> createRoomShareCode(Room room) async {
    if (!canControl(room)) throw const SourceFailure('FORBIDDEN');
    final result = await playerRequest(room, 'room-share', const {});
    final code = result['code'];
    if (code is! String || !RegExp(r'^[a-fA-F0-9]{64}$').hasMatch(code)) {
      throw const SourceFailure('INVALID_RESPONSE');
    }
    return code;
  }

  Future<void> setRoomAutoNext(
    Room room, {
    required String seriesKey,
    required int leadSeconds,
  }) async {
    RangeError.checkValueInInterval(leadSeconds, 0, 600, 'leadSeconds');
    await playerRequest(room, 'series-auto-next', {
      'seriesKey': seriesKey,
      'leadSeconds': leadSeconds,
    });
  }

  Future<Map<String, dynamic>> playerRequest(
    Room r,
    String event,
    Map<String, dynamic> fields,
  ) async {
    final socket = _socket;
    final revision = RemoteDiagnostics.sessionRevision;
    final label =
        const {
          'play-remote',
          'select-file',
          'playback-command',
          'playback-progress',
          'queue-action',
          'resolve-stream',
        }.contains(event)
        ? event
        : 'player-request';
    try {
      bool valid() =>
          socket == _socket &&
          socket?.connected == true &&
          !_changing &&
          !recovering.value &&
          cacheScope(r) != null;
      if (!valid()) throw const SourceFailure('NOT_CONNECTED');
      final result = await _emitAck(socket!, event, {
        'roomId': r.id,
        'generation': _generation,
        'selectionVersion': r.selection,
        if (event != 'playback-progress' && event != 'queue-action')
          'operationId': 'mobile.${++_operation}',
        ...fields,
      });
      if (!valid()) throw const SourceFailure('STALE_REQUEST');
      if (result['playback'] is Map) {
        room.value = room.value!.apply(
          'playback-state',
          result['playback'],
          envelope: false,
        );
      }
      if (result['success'] != true) throw _sourceFailure(result);
      return result;
    } catch (error) {
      _logRequestFailure(revision, label, error);
      rethrow;
    }
  }

  Future<String> submitFeedback(String text) async {
    final socket = _socket;
    if (socket == null || !socket.connected || recovering.value) {
      throw StateError('未连接');
    }
    final result = await _emitAck(socket, 'feedback', {
      'op': 'submit',
      if (_serverRoom != null) 'roomId': _serverRoom,
      if (_generation != null) 'generation': _generation,
      'text': text.trim(),
    });
    if (result['success'] != true || result['id'] == null) {
      throw StateError(result['code']?.toString() ?? '提交失败');
    }
    return result['id'].toString();
  }

  Future<List<Map<String, dynamic>>> listFeedback() async {
    final socket = _socket;
    if (socket == null || !socket.connected || recovering.value) {
      throw StateError('未连接');
    }
    final result = await _emitAck(socket, 'feedback', {
      'op': 'list',
      if (_serverRoom != null) 'roomId': _serverRoom,
      if (_generation != null) 'generation': _generation,
    });
    if (result['success'] != true || result['items'] is! List) {
      throw StateError(result['code']?.toString() ?? '加载失败');
    }
    return (result['items'] as List)
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList(growable: false);
  }

  Future<void> sendDanmaku(
    Room r,
    String text, {
    String color = '#ffffff',
    String destination = 'chat',
    Object? localPendingId,
  }) async {
    if (destination != 'chat' && destination != 'video') {
      throw ArgumentError.value(destination, 'destination', '仅支持聊天室或视频弹幕');
    }
    final socket = _socket;
    if (socket == null ||
        !socket.connected ||
        recovering.value ||
        _changing ||
        _generation == null ||
        cacheScope(r) == null ||
        room.value?.selection != r.selection ||
        room.value?.playback['fileId'] != r.playback['fileId']) {
      throw StateError('未连接');
    }
    final isChat = destination == 'chat';
    Map<String, dynamic>? localEcho;
    if (isChat) {
      localEcho = <String, dynamic>{
        'roomId': r.id,
        'text': text.trim(),
        'username': username ?? '我',
        'destination': 'chat',
        '_localEcho': true,
        '_mine': true,
        '_clientSequence': ++_danmakuSequence,
        '_localPendingId': ?localPendingId,
      };
      // The server may broadcast before the acknowledgement callback. Add
      // the local echo first so the incoming handler can replace it.
      danmaku.value = [...danmaku.value, localEcho];
    }
    try {
      final result = await _emitAck(
        socket,
        isChat ? 'chat-message' : 'danmaku',
        {
          'roomId': r.id,
          'generation': _generation,
          if (!isChat) 'selectionVersion': r.selection,
          'text': text.trim(),
          'color': color,
        },
      );
      if (result['success'] != true) {
        throw StateError(result['code']?.toString() ?? '弹幕发送失败');
      }
    } catch (_) {
      if (localEcho != null) {
        danmaku.value = danmaku.value
            .where((item) => item != localEcho)
            .toList();
      }
      rethrow;
    }
  }

  Object? _roomStreamKey(Room room, String fileId) {
    final scope = cacheScope(room), origin = adminPage, socket = _socket;
    if (scope == null ||
        origin == null ||
        socket?.connected != true ||
        _changing ||
        recovering.value ||
        !signedIn.value ||
        room.data['generation'] != _generation) {
      return null;
    }
    return (scope, origin.origin, _epoch, socket, _generation, room.id, fileId);
  }

  Future<void> prewarmRoomStream(Room r, Map file) async {
    final id = file['id'];
    if (id is! String || id.isEmpty) return;
    final key = _roomStreamKey(r, id);
    if (key == null) return;
    Map? target() =>
        room.value?.files.where((row) => row['id'] == id).firstOrNull;
    bool allowed() {
      final row = target();
      return _roomStreamKey(r, id) == key &&
          row != null &&
          row['provider'] == 'openlist' &&
          row['directory'] != true &&
          row['isLive'] != true &&
          row['syncOnly'] != true &&
          row['unavailable'] != true;
    }

    if (!allowed()) return;
    // resolve-version can only resolve an already-selected version. resolve
    // checks the same room membership and resolves the requested resource.
    await _roomStreams.prewarm(
      key,
      origin: adminPage!,
      fileId: id,
      load: () =>
          _sourceRequest('resolve', {'resourceId': id}, allowed, silent: true),
    );
  }

  void invalidateRoomStream(Room r) {
    final id = r.playback['fileId'];
    if (id is! String) return;
    if (_roomStreamKey(r, id) case final key?) _roomStreams.invalidate(key);
  }

  Future<Map<String, dynamic>> streamFor(Room r) async {
    final id = r.playback['fileId'];
    final version =
        r.currentFile?['work'] != null &&
        r.data['capabilities']?['libraryVersions'] == true;
    bool current() =>
        cacheScope(r) != null &&
        room.value?.selection == r.selection &&
        room.value?.playback['fileId'] == id;
    Future<Map<String, dynamic>> load() =>
        _sourceRequest(version ? 'resolve-version' : 'resolve', {
          'resourceId': id,
          if (version) ...{
            'fileId': id,
            'selectionVersion': r.selection,
            'fallback': true,
          },
        }, current);
    if (id is! String) return load();
    final key = _roomStreamKey(r, id);
    if (key == null ||
        r.currentFile?['provider'] != 'openlist' ||
        r.currentFile?['isLive'] == true ||
        r.playback['isLive'] == true) {
      return load();
    }
    void checkCurrent() {
      if (_roomStreamKey(r, id) != key || !current()) {
        throw const SourceFailure('STALE_REQUEST');
      }
    }

    checkCurrent();
    final response = await _roomStreams.resolve(
      key,
      origin: adminPage!,
      fileId: id,
      selectionVersion: r.selection,
      checkCurrent: checkCurrent,
      load: () {
        checkCurrent();
        return load();
      },
    );
    checkCurrent();
    // The selected version's offset can change while its URL is cached.
    return {
      ...response,
      if (room.value?.currentFile?['delayMs'] case final num delay
          when !response.containsKey('delayMs'))
        'delayMs': delay,
    };
  }

  String get channelLabel {
    final host = adminPage?.host ?? Uri.tryParse(_connectedServer ?? '')?.host;
    if (host == Uri.parse(officialPrimaryServer).host) return '主通道';
    if (host == Uri.parse(_officialStorageOrigin).host) return '备用通道';
    return '自定义通道';
  }

  MemberActivity? _activity;
  MemberActivity? _sentActivity;

  void reportMemberActivity(MemberActivity activity) {
    _activity = activity;
    _sendMemberActivity();
  }

  void _sendMemberActivity() {
    final activity = _activity;
    final socket = _socket;
    if (activity == null ||
        activity == _sentActivity ||
        !signedIn.value ||
        recovering.value ||
        room.value == null ||
        socket == null ||
        !socket.connected) {
      return;
    }
    _sentActivity = activity;
    socket.emit('member_activity', {'activity': activity.name});
  }

  void reportPlayer(bool open) {
    _playerOpen = open;
    _reportPresence();
    _sendMemberActivity();
  }

  void _reportPresence() {
    if (recovering.value) return;
    if (room.value == null || _socket?.connected != true) return;
    _socket!.emit('client-foreground', {
      'foreground': _keepAlive.foreground,
      'inRoom': _playerOpen,
      if (_generation != null) ...{
        'roomId': _serverRoom,
        'generation': _generation,
      },
    });
  }

  Future<String?> changeRoom(
    String input,
    String password, {
    bool create = false,
    bool invite = false,
    String creationCode = '',
    String customRoomId = '',
    bool couple = false,
  }) async {
    if (create && ownsRoom) return _alreadyOwns;
    if (create && creationCode.trim().isEmpty) return '请输入管理员发放的建房码';
    if (create &&
        customRoomId.trim().isNotEmpty &&
        !RegExp(r'^[a-zA-Z0-9]{4,32}$').hasMatch(customRoomId.trim())) {
      return '房号需为 4 至 32 位英文字母或数字';
    }
    if (recovering.value) return '正在恢复连接，请稍后重试';
    final socket = _socket;
    if (socket == null || !socket.connected || !signedIn.value) {
      return '连接已断开，请重新登录';
    }
    if (_changing) return '正在连接房间';
    _changing = true;
    _roomStreams.clear();
    final logs = NetworkLogController.instance;
    logs.add(create ? '正在创建房间' : '正在加入房间');
    try {
      final response = await _emitAck(
        socket,
        create ? 'room-create' : 'room-switch',
        {
          if (create) ...{
            'roomName': input.trim(),
            'roomType': couple ? 'couple' : 'ordinary',
            'inviteCode': creationCode.trim(),
            if (customRoomId.trim().isNotEmpty)
              'customRoomId': customRoomId.trim().toUpperCase(),
            if (_envelope && _generation != null && _serverRoom != null)
              'roomId': _serverRoom,
          } else if (invite)
            'inviteCode': input.trim()
          else
            'roomId': input.trim().toUpperCase(),
          'roomPassword': password,
          if (_envelope && _generation != null) 'generation': _generation,
        },
      );
      if (_socket != socket || !socket.connected) return '连接已变化，请重试';
      if (response['success'] != true) {
        final error = response['error'] ?? response['message'];
        if (create && error == '每账号最多拥有一间房间') {
          _ownershipConfirmed = true;
        }
        // Never copy arbitrary server text or request data into the overlay.
        final reason = switch (response['code'] ?? error) {
          '每账号最多拥有一间房间' => _alreadyOwns,
          '房号非法或已存在或已退休' => '房号不可用，请更换房号',
          'INVALID_INVITE' =>
            create ? '建房码无效、已使用或已过期，请联系管理员' : '入房口令无效、已使用或已过期',
          'STALE_REQUEST' => '房间状态已变化，请重新连接后再试',
          'UNAUTHORIZED' || '请先登录' => '服务器未确认登录状态',
          'ROOM_PASSWORD_INVALID' || '房间密码错误' => '房间密码错误',
          'ROOM_FULL' || '房间人数已满' => '房间人数已满',
          'ROOM_NOT_FOUND' || '房间号不存在' => '房间不存在',
          _ => null,
        };
        logs.add(
          '${create ? '建房' : '入房'}失败：${reason ?? '服务器拒绝请求'}',
          level: NetworkLogLevel.warning,
        );
        return reason ??
            _messageFor(
              response,
              fallback: create
                  ? '创建房间失败，请稍后重试'
                  : invite
                  ? '加入失败，请检查邀请口令后重试'
                  : '加入失败，请检查房号和密码后重试',
            );
      }
      if (!_acceptRoom(response, requireRoom: true, created: create)) {
        return '服务端未返回房间号，请重新加入';
      }
      reportPlayer(false);
      await _persist();
      logs.add('已加入房间', level: NetworkLogLevel.success);
      return null;
    } on TimeoutException {
      return '房间响应超时，请重试';
    } catch (_) {
      return '连接房间失败，请稍后重试';
    } finally {
      if (_socket == socket) _changing = false;
    }
  }

  Future<({bool remember, String server, String username})>
  loadSavedLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final remember = prefs.getBool('syncwatch_remember_account') ?? true;
    final stored = remember
        ? prefs.getString('syncwatch_server_url') ?? ''
        : '';
    final normalized = _normalizeServerUrl(stored);
    return (
      remember: remember,
      server: normalized != null && _alternate.containsKey(normalized)
          ? _savedLoginServer(normalized)
          : stored,
      username: remember ? prefs.getString('syncwatch_username') ?? '' : '',
    );
  }

  Future<void> saveLoginPreferences({
    required bool remember,
    required String serverUrl,
    required String username,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final server = _normalizeServerUrl(serverUrl);
    final results = await Future.wait([
      prefs.setBool('syncwatch_remember_account', remember),
      if (remember && server != null)
        prefs.setString('syncwatch_server_url', server)
      else
        prefs.remove('syncwatch_server_url'),
      if (remember)
        prefs.setString('syncwatch_username', username.trim())
      else
        prefs.remove('syncwatch_username'),
      // Never keep credentials in unencrypted preferences.
      prefs.remove('syncwatch_room_id'),
      prefs.remove('syncwatch_session_token'),
    ]);
    if (results.contains(false)) throw StateError('登录偏好保存失败');
  }

  Future<LoginResult> login({
    required String serverUrl,
    required String username,
    required String password,
    String roomId = '',
    String roomPassword = '',
    bool remember = false,
  }) async {
    final requestedServer = _normalizeServerUrl(serverUrl);
    if (requestedServer == null) {
      NetworkLogController.instance.add(
        '服务器地址无效',
        level: NetworkLogLevel.error,
      );
      return const LoginResult(success: false, message: '请输入有效的服务器地址');
    }

    final logs = NetworkLogController.instance;
    unawaited(_endSession());
    final epoch = _epoch;
    var baseUrl = requestedServer == _legacyOfficialServer
        ? officialPrimaryServer
        : requestedServer;
    logs.add('准备连接 ${Uri.parse(baseUrl).host}');
    var socket = _newSocket(baseUrl);

    try {
      try {
        await _connect(socket);
      } catch (error) {
        final alternate = _isConnectionFailure(error)
            ? _alternate[baseUrl]
            : null;
        if (_epoch != epoch || _socket != socket) throw _SocketRetired();
        if (alternate == null) rethrow;
        if (error is _SocketConnectionTimeoutException) {
          logs.add('Socket.IO 连接超时', level: NetworkLogLevel.warning);
        }
        _disposeSocket(socket);
        _logAlternate(alternate);
        baseUrl = alternate;
        socket = _newSocket(baseUrl);
        await _connect(socket);
      }
      if (_epoch != epoch || _socket != socket || !socket.connected) {
        throw _SocketRetired();
      }
      logs.add('连接成功，发送登录请求', level: NetworkLogLevel.success);
      final response = await _emitLogin(
        socket,
        username: username.trim(),
        password: password,
        roomId: roomId.trim().toUpperCase(),
        roomPassword: roomId.trim().isEmpty ? '' : roomPassword,
      );
      if (response['success'] != true) {
        logs.add('登录被服务端拒绝', level: NetworkLogLevel.warning);
        _disposeSocket(socket);
        if (identical(_socket, socket)) _socket = null;
        return LoginResult(success: false, message: _messageFor(response));
      }

      if (_socket != socket || !socket.connected) {
        return const LoginResult(success: false, message: '连接已断开，请重新登录');
      }
      final origin = Uri.parse(baseUrl);
      final admin = origin.scheme == 'https' ? origin.resolve('/admin') : null;
      await _migrateOfficialPreferences(origin: admin, response: response);
      if (_epoch != epoch || _socket != socket || !socket.connected) {
        throw _SocketRetired();
      }
      _acceptRoom(response, visible: roomId.trim().isNotEmpty);

      logs.add('登录响应成功', level: NetworkLogLevel.success);

      final token = response['token']?.toString();
      sessionToken = token?.isEmpty == true ? null : token;
      _adminPage = admin;
      unawaited(_syncBiliAccount(accountScope));
      signedIn.value = true;
      _watchSession();
      unawaited(_startKeepAlive());
      if (remember && _canPersist(baseUrl)) {
        _savedServer = baseUrl;
        await _persist();
      }
      reportPlayer(false);
      return LoginResult(
        success: true,
        token: sessionToken,
        user: _map(response['user'] ?? response['account']),
        room: room.value?.data,
      );
    } on _SocketRetired {
      return const LoginResult(success: false, message: '连接已变化，请重试');
    } on _SocketConnectionTimeoutException {
      logs.add('Socket.IO 连接超时', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '连接服务器超时，请检查地址和网络');
    } on TimeoutException {
      logs.add('登录响应超时', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '登录响应超时，请稍后重试');
    } on _DnsFailure {
      _disposeSocket(socket);
      return const LoginResult(
        success: false,
        message: '无法解析服务器域名，请检查网络或服务器地址',
      );
    } on SocketException {
      logs.add('网络连接失败', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '无法连接服务器，请检查地址和网络');
    } catch (_) {
      logs.add('连接异常', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '连接失败，请确认这是星辰服务端');
    }
  }

  Future<LoginResult> requestRegistrationCode({
    required String serverUrl,
    required String username,
    required String email,
  }) => _accountAction(serverUrl, AccountActionKind.registrationCode, {
    'username': username.trim(),
    'email': email.trim(),
  });

  Future<LoginResult> register({
    required String serverUrl,
    required String username,
    required String email,
    required String password,
    required String verificationCode,
    String inviteCode = '',
  }) => _accountAction(serverUrl, AccountActionKind.register, {
    'username': username.trim(),
    'email': email.trim(),
    'password': password,
    'emailVerificationCode': verificationCode.trim(),
    if (inviteCode.trim().isNotEmpty) 'inviteCode': inviteCode.trim(),
  });

  Future<LoginResult> requestPasswordReset({
    required String serverUrl,
    required String username,
    required String email,
  }) => _accountAction(serverUrl, AccountActionKind.resetCode, {
    'username': username.trim(),
    'email': email.trim(),
  });

  Future<LoginResult> confirmPasswordReset({
    required String serverUrl,
    required String username,
    required String email,
    required String verificationCode,
    required String password,
  }) => _accountAction(serverUrl, AccountActionKind.resetPassword, {
    'username': username.trim(),
    'email': email.trim(),
    'emailVerificationCode': verificationCode.trim(),
    'password': password,
  });

  Future<LoginResult> _accountAction(
    String serverUrl,
    AccountActionKind kind,
    Map<String, dynamic> payload,
  ) async {
    final baseUrl = _normalizeServerUrl(serverUrl);
    if (baseUrl == null) {
      NetworkLogController.instance.add(
        '服务器地址无效',
        level: NetworkLogLevel.error,
      );
      return const LoginResult(success: false, message: '请输入有效的服务器地址');
    }
    final logs = NetworkLogController.instance;
    logs.add('准备连接 ${Uri.parse(baseUrl).host}');
    final socket = _socketFactory(
      baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .enableForceNew()
          .disableAutoConnect()
          .disableReconnection()
          .build(),
    );
    try {
      await _connect(socket);
      logs.add('连接成功，发送账号请求', level: NetworkLogLevel.success);
      final event = switch (kind) {
        AccountActionKind.registrationCode => 'registration-email-code-request',
        AccountActionKind.register => 'user-register',
        AccountActionKind.resetCode => 'password-reset-request',
        AccountActionKind.resetPassword => 'password-reset-confirm',
      };
      final response = await _emitAck(socket, event, payload);
      if (response['success'] != true) {
        logs.add('账号请求被拒绝', level: NetworkLogLevel.warning);
        return LoginResult(
          success: false,
          message: _messageFor(response, fallback: '账号操作失败，请稍后重试'),
        );
      }
      logs.add('账号请求响应成功', level: NetworkLogLevel.success);
      return LoginResult(success: true, status: response['status']?.toString());
    } on _SocketConnectionTimeoutException {
      logs.add('Socket.IO 连接超时', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '连接服务器超时，请检查地址和网络');
    } on TimeoutException {
      logs.add('账号请求响应超时', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '账号请求响应超时，请稍后重试');
    } on _DnsFailure {
      return const LoginResult(
        success: false,
        message: '无法解析服务器域名，请检查网络或服务器地址',
      );
    } on SocketException {
      logs.add('网络连接失败', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '无法连接服务器，请检查地址和网络');
    } catch (_) {
      logs.add('连接异常', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '连接失败，请确认这是星辰服务端');
    } finally {
      _disposeSocket(socket);
    }
  }

  Future<T> _socketOperation<T>(
    io.Socket socket,
    Duration timeout,
    Object timeoutError,
    void Function(Completer<T>) start,
  ) async {
    final response = Completer<T>();
    void fail(Object error, [StackTrace? stack]) {
      if (!response.isCompleted) response.completeError(error, stack);
    }

    void cancel() => fail(_SocketRetired());
    final operations = _socketOperations.putIfAbsent(socket, () => {});
    operations.add(cancel);
    final timer = Timer(timeout, () => fail(timeoutError));
    try {
      return await Future<T>.sync(() {
        try {
          start(response);
        } catch (error, stack) {
          fail(error, stack);
        }
        return response.future;
      });
    } finally {
      timer.cancel();
      operations.remove(cancel);
      if (operations.isEmpty &&
          identical(_socketOperations[socket], operations)) {
        _socketOperations.remove(socket);
      }
    }
  }

  void _cancelSocketOperations(io.Socket socket) {
    for (final cancel in _socketOperations.remove(socket) ?? <VoidCallback>{}) {
      cancel();
    }
  }

  Future<Map<String, dynamic>> _emitAck(
    io.Socket socket,
    String event,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 20),
  }) => _socketOperation<Map<String, dynamic>>(
    socket,
    timeout,
    TimeoutException('Socket.IO 响应超时'),
    (response) => socket.emitWithAck(
      event,
      payload,
      ack: (raw) {
        if (response.isCompleted) return;
        _received(socket);
        response.complete(_map(raw));
      },
    ),
  );

  Future<void> logout() async {
    final socket = _socket;
    // Even a hidden room is part of the server's connection context.
    final context = <String, dynamic>{
      if (_serverRoom != null) 'roomId': _serverRoom,
      if (_generation != null) 'generation': _generation,
    };
    final notify = socket != null && signedIn.value && socket.connected;
    if (notify) {
      _socket = null;
      _stopTracking(socket);
      _cancelSocketOperations(socket);
    }
    final cleared = _endSession(signOut: true);
    final epoch = _epoch;
    if (notify) {
      NetworkLogController.instance.setConnected(false);
      try {
        final response = await _emitAck(
          socket,
          'user-logout',
          context,
          timeout: const Duration(seconds: 2),
        );
        if (response['success'] != true) throw StateError('退出未确认');
      } catch (_) {
        if (epoch == _epoch) {
          NetworkLogController.instance.add(
            '本机已退出，服务器未确认',
            level: NetworkLogLevel.warning,
          );
        }
      } finally {
        _closeTransport(socket);
      }
    }
    await cleared;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('syncwatch_session_token');
    await prefs.remove('syncwatch_room_id');
  }

  Future<void> _connect(
    io.Socket socket, {
    Duration timeout = const Duration(seconds: 15),
  }) => _socketOperation<void>(
    socket,
    timeout,
    _SocketConnectionTimeoutException(),
    (connected) {
      final logs = NetworkLogController.instance;
      void failed(dynamic error) {
        if (connected.isCompleted) return;
        final message = error.toString().toLowerCase();
        final dns =
            message.contains('failed host lookup') ||
            message.contains('no address associated with hostname');
        logs.setConnected(false);
        logs.add(
          dns ? '域名解析失败，请检查网络或 DNS' : 'Socket.IO 连接失败',
          level: NetworkLogLevel.error,
        );
        connected.completeError(
          dns ? _DnsFailure() : const SocketException('连接失败'),
        );
      }

      socket.onConnect((_) {
        logs.setConnected(true);
        logs.add('Socket.IO 已建立连接', level: NetworkLogLevel.success);
        if (!connected.isCompleted) connected.complete();
      });
      socket.onConnectError(failed);
      socket.onError(failed);
      socket.onDisconnect((reason) {
        if (reason == 'io client disconnect') return;
        logs.setConnected(false);
        logs.add('Socket.IO 连接断开', level: NetworkLogLevel.warning);
      });
      logs.add('开始 Socket.IO 连接');
      socket.connect();
    },
  );

  Future<Map<String, dynamic>> _emitLogin(
    io.Socket socket, {
    required String username,
    required String password,
    required String roomId,
    required String roomPassword,
  }) => _emitAck(socket, 'user-login', {
    'username': username,
    'password': password,
    'roomId': roomId,
    'roomPassword': roomPassword,
    ..._device,
  });

  String? _normalizeServerUrl(String raw) {
    var value = raw.trim();
    if (value.isEmpty) return null;
    if (!value.startsWith('http://') && !value.startsWith('https://')) {
      value = 'https://$value';
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  void _disposeSocket(io.Socket socket) {
    if (_socket == socket) {
      _socket = null;
      _stopTracking(socket);
    }
    _cancelSocketOperations(socket);
    NetworkLogController.instance.setConnected(false);
    _closeTransport(socket);
  }

  void _closeTransport(io.Socket socket) {
    socket.acks.clear();
    final engine = socket.io.engine;
    socket.dispose();
    // Engine.IO's graceful close can wait on a buffered write or upgrade.
    // Once the socket is retired, stop that transport before dialing again.
    if (engine?.readyState == 'closing' && engine?.transport != null) {
      engine!.onClose('forced close');
    }
  }

  static Map<String, dynamic> _map(dynamic value) {
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }

  static String _messageFor(
    Map<String, dynamic> response, {
    String fallback = '登录失败，请检查账号、密码和房间信息',
  }) {
    // Some server versions echo the protocol code in message or error.
    final fields = [response['code'], response['message'], response['error']];
    for (final field in fields.whereType<String>()) {
      final translated = _translateCode(field);
      if (translated != null) return translated;
    }
    return fields
            .skip(1)
            .whereType<String>()
            .where(_isChineseMessage)
            .firstOrNull ??
        fallback;
  }

  static bool _isChineseMessage(String value) =>
      RegExp(r'[一-鿿]').hasMatch(value) &&
      !RegExp(r'[A-Z]+_[A-Z_]+').hasMatch(value);

  static String accountErrorMessage(String? message, String fallback) {
    if (message == null) return fallback;
    return _translateCode(message) ??
        (_isChineseMessage(message) ? message : fallback);
  }

  static String? _translateCode(String value) =>
      switch (value.trim().toUpperCase()) {
        'INVALID_USERNAME' => '用户名需为 1-32 位字母、数字、下划线或中文',
        'INVALID_EMAIL' => '请输入有效的邮箱地址',
        'ACCOUNT_EXISTS' => '用户名已存在',
        'EMAIL_EXISTS' => '邮箱已被注册',
        'INVALID_CREDENTIALS' => '账号或密码错误',
        'ACCOUNT_INACTIVE' => '账号正在审核中或已被禁用',
        'VERIFICATION_INVALID' => '验证码已失效或与当前用户名/邮箱不匹配，请重新获取',
        'VERIFICATION_INCORRECT' => '验证码不正确，请核对邮件中的 8 位数字',
        'VERIFICATION_SUPERSEDED' => '验证码已失效，请重新获取',
        'RESET_INVALID' => '重置密码验证码无效或已过期，请重新获取',
        'RATE_LIMITED' => '操作频繁，请稍后再试',
        'MAIL_NOT_CONFIGURED' => '服务器未配置邮件服务',
        'MAIL_SEND_FAILED' => '验证码发送失败，请稍后再试',
        'STORE_UNAVAILABLE' => '服务器暂时不可用，请稍后再试',
        'MAINTENANCE' => '服务器正在维护，请稍后再试',
        'ROOM_FULL' => '房间人数已满',
        'ROOM_NOT_FOUND' => '房间不存在',
        'ROOM_PASSWORD_REQUIRED' => '该房间需要密码',
        'ROOM_PASSWORD_INVALID' => '房间密码错误',
        _ => null,
      };
}

class SourceFailure implements Exception {
  const SourceFailure(this.code, {this.status});
  final String? code;
  final int? status;
}
