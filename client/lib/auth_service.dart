import 'dart:async';
import 'dart:io';

import 'room.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;

enum NetworkLogLevel { info, success, warning, error }

class _SocketConnectionTimeoutException implements Exception {}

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
  AuthService._();

  static final instance = AuthService._();

  io.Socket? _socket;
  String? sessionToken;

  final room = ValueNotifier<Room?>(null);
  final signedIn = ValueNotifier(false);
  bool _envelope = false;
  int? _generation;
  String? _serverRoom;
  bool _changing = false;

  void _reset() {
    signedIn.value = false;
    room.value = null;
    sessionToken = null;
    _generation = null;
    _serverRoom = null;
    _envelope = false;
    _changing = false;
  }

  void _acceptRoom(Map<String, dynamic> response, {bool visible = true}) {
    final state = _map(response['roomState'] ?? response['room']);
    if (response['generation'] != null) {
      state['generation'] = response['generation'];
    }
    if (response['roomId'] != null) state['roomId'] = response['roomId'];
    final next = Room.parse(state);
    _serverRoom = next?.id;
    _generation = state['generation'] is int ? state['generation'] : null;
    if (response.containsKey('roomEventEnvelope')) {
      _envelope = response['roomEventEnvelope'] == 1;
    }
    room.value = visible ? next : null;
  }

  void reportPlayer(bool open) {
    if (room.value == null || _socket?.connected != true) return;
    _socket!.emit('client-foreground', {
      'foreground': true,
      'inRoom': open,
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
  }) async {
    final socket = _socket;
    if (socket == null || !socket.connected || !signedIn.value) {
      return '连接已断开，请重新登录';
    }
    if (_changing) return '正在连接房间';
    _changing = true;
    final logs = NetworkLogController.instance;
    logs.add(create ? '正在创建房间' : '正在加入房间');
    try {
      final response = await _emitAck(
        socket,
        create ? 'room-create' : 'room-switch',
        {
          if (create) ...{
            'roomName': input.trim(),
            'maxUsers': 8,
            'customRoomId': '',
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
      if (_socket != socket || !socket.connected) return '连接已断开，请重新登录';
      if (response['success'] != true) {
        logs.add('房间请求被拒绝', level: NetworkLogLevel.warning);
        return _messageFor(response);
      }
      _acceptRoom(response);
      if (room.value == null) return '服务端未返回房间号，请重新加入';
      reportPlayer(false);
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
    return (
      remember: remember,
      server: remember ? prefs.getString('syncwatch_server_url') ?? '' : '',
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
      // Remove legacy room and session data. Only the account is remembered.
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
  }) async {
    final baseUrl = _normalizeServerUrl(serverUrl);
    if (baseUrl == null) {
      NetworkLogController.instance.add(
        '服务器地址无效',
        level: NetworkLogLevel.error,
      );
      return const LoginResult(success: false, message: '请输入有效的服务器地址');
    }

    final logs = NetworkLogController.instance;
    logs.add('准备连接 $baseUrl');

    _socket?.dispose();
    _reset();
    final socket = io.io(
      baseUrl,
      io.OptionBuilder()
          // socket_io_client on Flutter/Dart requires the WebSocket transport.
          // Engine.IO polling works with curl but does not complete in the
          // Dart client used by the Android app.
          .setTransports(['websocket'])
          .enableForceNew()
          .disableAutoConnect()
          .build(),
    );
    _socket = socket;
    socket.onDisconnect((_) {
      if (_socket != socket) return;
      _socket = null;
      _reset();
      socket.dispose();
    });
    for (final event in ['room-state', 'users-list', 'playback-state']) {
      socket.on(event, (raw) {
        if (_socket != socket || _changing || room.value == null) return;
        room.value = room.value!.apply(event, raw, envelope: _envelope);
      });
    }

    try {
      await _connect(socket);
      logs.add('连接成功，发送登录请求', level: NetworkLogLevel.success);
      final response = await _emitLogin(
        socket,
        username: username.trim(),
        password: password,
        roomId: roomId.trim().toUpperCase(),
        roomPassword: roomId.trim().isEmpty ? '' : roomPassword,
      );
      if (response['success'] != true) {
        logs.add(
          '登录被服务端拒绝（${response['code'] ?? 'UNKNOWN'}）',
          level: NetworkLogLevel.warning,
        );
        _disposeSocket(socket);
        if (identical(_socket, socket)) _socket = null;
        return LoginResult(success: false, message: _messageFor(response));
      }

      if (_socket != socket || !socket.connected) {
        return const LoginResult(success: false, message: '连接已断开，请重新登录');
      }
      _acceptRoom(response, visible: roomId.trim().isNotEmpty);
      signedIn.value = true;
      reportPlayer(false);
      logs.add('登录响应成功', level: NetworkLogLevel.success);

      final token = response['token']?.toString();
      sessionToken = token?.isEmpty == true ? null : token;
      return LoginResult(
        success: true,
        token: sessionToken,
        user: _map(response['user'] ?? response['account']),
        room: room.value?.data,
      );
    } on _SocketConnectionTimeoutException {
      logs.add('Socket.IO 连接超时', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '连接服务器超时，请检查地址和网络');
    } on TimeoutException {
      logs.add('登录响应超时', level: NetworkLogLevel.error);
      _disposeSocket(socket);
      return const LoginResult(success: false, message: '登录响应超时，请稍后重试');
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
    logs.add('准备连接 $baseUrl');
    final socket = io.io(
      baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket'])
          .enableForceNew()
          .disableAutoConnect()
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
        logs.add(
          '账号请求被拒绝（${response['code'] ?? 'UNKNOWN'}）',
          level: NetworkLogLevel.warning,
        );
        return LoginResult(success: false, message: _messageFor(response));
      }
      logs.add('账号请求响应成功', level: NetworkLogLevel.success);
      return LoginResult(success: true, status: response['status']?.toString());
    } on _SocketConnectionTimeoutException {
      logs.add('Socket.IO 连接超时', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '连接服务器超时，请检查地址和网络');
    } on TimeoutException {
      logs.add('账号请求响应超时', level: NetworkLogLevel.error);
      return const LoginResult(success: false, message: '账号请求响应超时，请稍后重试');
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

  Future<Map<String, dynamic>> _emitAck(
    io.Socket socket,
    String event,
    Map<String, dynamic> payload,
  ) async {
    final response = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      event,
      payload,
      ack: (raw) {
        if (!response.isCompleted) response.complete(_map(raw));
      },
    );
    return response.future.timeout(const Duration(seconds: 20));
  }

  Future<void> logout() async {
    final socket = _socket;
    if (socket != null) _disposeSocket(socket);
    _socket = null;
    _reset();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('syncwatch_session_token');
    await prefs.remove('syncwatch_room_id');
  }

  Future<void> _connect(io.Socket socket) async {
    final logs = NetworkLogController.instance;
    final connected = Completer<void>();
    void completeError(Object error) {
      if (!connected.isCompleted) connected.completeError(error);
    }

    socket.onConnect((_) {
      logs.setConnected(true);
      logs.add('Socket.IO 已建立连接', level: NetworkLogLevel.success);
      if (!connected.isCompleted) connected.complete();
    });
    socket.onConnectError((error) {
      logs.setConnected(false);
      logs.add(
        'Socket.IO 连接错误：${error.toString()}',
        level: NetworkLogLevel.error,
      );
      completeError(SocketException(error.toString()));
    });
    socket.onError((error) {
      logs.setConnected(false);
      logs.add(
        'Socket.IO 错误：${error.toString()}',
        level: NetworkLogLevel.error,
      );
      completeError(SocketException(error.toString()));
    });
    socket.onDisconnect((reason) {
      logs.setConnected(false);
      logs.add(
        'Socket.IO 连接断开：${reason ?? '未知原因'}',
        level: NetworkLogLevel.warning,
      );
    });
    logs.add('开始 Socket.IO WebSocket 连接');
    socket.connect();
    await connected.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () => throw _SocketConnectionTimeoutException(),
    );
  }

  Future<Map<String, dynamic>> _emitLogin(
    io.Socket socket, {
    required String username,
    required String password,
    required String roomId,
    required String roomPassword,
  }) async {
    final response = Completer<Map<String, dynamic>>();
    socket.emitWithAck(
      'user-login',
      {
        'username': username,
        'password': password,
        'roomId': roomId,
        'roomPassword': roomPassword,
        'clientCapabilities': {'roomEventEnvelope': 1},
        'deviceName': '星辰 Android 客户端',
        'platform': 'Android',
        'browser': '星辰 App',
        'client': 'SyncWatchApp',
        'device': 'android-flutter',
      },
      ack: (raw) {
        if (response.isCompleted) return;
        response.complete(_map(raw));
      },
    );
    return response.future.timeout(const Duration(seconds: 20));
  }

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
    NetworkLogController.instance.setConnected(false);
    socket.dispose();
  }

  static Map<String, dynamic> _map(dynamic value) {
    if (value is Map) {
      return value.map((key, value) => MapEntry(key.toString(), value));
    }
    return <String, dynamic>{};
  }

  static String _messageFor(Map<String, dynamic> response) {
    final code = response['code']?.toString();
    final message = response['message'] ?? response['error'];
    if (message is String && message.trim().isNotEmpty) return message;
    return switch (code) {
      'INVALID_USERNAME' => '用户名需为 1-32 位字母、数字、下划线或中文',
      'INVALID_EMAIL' => '请输入有效的邮箱地址',
      'ACCOUNT_EXISTS' => '用户名已存在',
      'EMAIL_EXISTS' => '邮箱已被注册',
      'INVALID_CREDENTIALS' => '账号或密码错误',
      'ACCOUNT_INACTIVE' => '账号正在审核中或已被禁用',
      'VERIFICATION_INVALID' => '验证码已过期，请重新获取',
      'VERIFICATION_INCORRECT' => '验证码错误，请检查后重试',
      'VERIFICATION_SUPERSEDED' => '验证码已失效，请重新获取',
      'RESET_INVALID' => '验证码无效或已过期，请重新获取',
      'RATE_LIMITED' => '操作频繁，请稍后再试',
      'MAIL_NOT_CONFIGURED' => '服务器未配置邮件服务',
      'MAIL_SEND_FAILED' => '验证码发送失败，请稍后再试',
      'STORE_UNAVAILABLE' => '服务器暂时不可用，请稍后再试',
      'MAINTENANCE' => '服务器正在维护，请稍后再试',
      'ROOM_FULL' => '房间人数已满',
      'ROOM_NOT_FOUND' => '房间不存在',
      'ROOM_PASSWORD_REQUIRED' => '该房间需要密码',
      'ROOM_PASSWORD_INVALID' => '房间密码错误',
      _ => '登录失败，请检查账号、密码和房间信息',
    };
  }
}
