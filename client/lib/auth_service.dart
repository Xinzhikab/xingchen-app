import 'dart:async';
import 'dart:io';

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

  Future<Map<String, String>> loadSavedLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final values = <String, String>{};
    for (final key in const [
      'syncwatch_server_url',
      'syncwatch_username',
      'syncwatch_room_id',
    ]) {
      final value = prefs.getString(key);
      if (value != null && value.isNotEmpty) values[key] = value;
    }
    return values;
  }

  Future<LoginResult> login({
    required String serverUrl,
    required String username,
    required String password,
    String roomId = '',
    String roomPassword = '',
    bool rememberAccount = true,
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

      logs.add('登录响应成功', level: NetworkLogLevel.success);

      final token = response['token']?.toString();
      sessionToken = token?.isEmpty == true ? null : token;
      if (rememberAccount) {
        await _saveLogin(
          serverUrl: baseUrl,
          username: username.trim(),
          token: sessionToken,
          roomId: roomId.trim().toUpperCase(),
        );
      } else {
        await _clearSavedLogin();
      }
      return LoginResult(
        success: true,
        token: sessionToken,
        user: _map(response['user'] ?? response['account']),
        room: _map(response['roomState'] ?? response['room']),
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

  Future<void> _clearSavedLogin() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('syncwatch_server_url');
    await prefs.remove('syncwatch_username');
    await prefs.remove('syncwatch_session_token');
    await prefs.remove('syncwatch_room_id');
  }

  Future<void> logout() async {
    final socket = _socket;
    if (socket != null) _disposeSocket(socket);
    _socket = null;
    sessionToken = null;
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
    logs.add('开始 Socket.IO polling 连接');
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

  Future<void> _saveLogin({
    required String serverUrl,
    required String username,
    required String? token,
    required String roomId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('syncwatch_server_url', serverUrl);
    await prefs.setString('syncwatch_username', username);
    await prefs.setString('syncwatch_room_id', roomId);
    if (token == null) {
      await prefs.remove('syncwatch_session_token');
    } else {
      await prefs.setString('syncwatch_session_token', token);
    }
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
      'ROOM_NOT_FOUND' => '房间不存在',
      'ROOM_PASSWORD_REQUIRED' => '该房间需要密码',
      'ROOM_PASSWORD_INVALID' => '房间密码错误',
      _ => '登录失败，请检查账号、密码和房间信息',
    };
  }
}
