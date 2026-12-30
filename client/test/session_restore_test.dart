import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/bilibili/bili_models.dart' show BiliException;
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/video_log.dart';

class _MemoryVault extends MethodChannel {
  _MemoryVault() : super('test/session');
  String? saved;
  Completer<void>? reading;
  Completer<void>? writing;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    switch (method) {
      case 'read':
        final snapshot = saved;
        await reading?.future;
        return snapshot as T?;
      case 'write':
        saved = arguments as String;
        final pending = writing;
        writing = null;
        await pending?.future;
      case 'clear':
        saved = null;
      default:
        fail('Unexpected operation');
    }
    return null;
  }
}

class _TestSocket extends io.Socket {
  _TestSocket(
    String url,
    Map<String, dynamic> options,
    this.error, {
    this.signIn = false,
    this.resumeUser,
  }) : super(io.io(url, options).io, '/', options);
  final String? error;
  final bool signIn;
  final String? resumeUser;

  @override
  io.Socket connect() {
    if (error != null) {
      emitReserved('connect_error', SocketException(error!));
      emitReserved('error', SocketException(error!));
    } else {
      connected = true;
      emitReserved('connect');
    }
    return this;
  }

  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    if (signIn && event == 'user-login') {
      ack!({'success': true, 'username': data['username'], 'token': 'fixture'});
      return;
    }
    expect(event, anyOf('session-resume', 'user-logout'));
    expect(data, isNot(contains('password')));
    ack!({
      'success': true,
      if (event == 'session-resume' && resumeUser != null) ...{
        'username': resumeUser,
        'roomId': 'LOBBY',
      },
    });
  }

  @override
  void dispose() {
    connected = false;
    clearListeners();
  }
}

void main() {
  void seedDiagnostics() {
    NetworkLogController.instance.add('previous network entry');
    VideoLog.instance.add('previous playback entry');
    ArtworkLog.instance.add('previous artwork entry');
  }

  void expectDiagnosticsIsolated() {
    final report = RemoteDiagnostics.build();
    expect(jsonEncode(report), isNot(contains('previous ')));
    expect(report['playback'], isEmpty);
    expect(report['artwork'], isEmpty);
  }

  testWidgets('重新登录同一星辰账号恢复加密槽，切换账号后清理', (t) async {
    const channel = MethodChannel('xingchen/bili');
    final messenger = t.binding.defaultBinaryMessenger;
    var present = true;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'clear') present = false;
      if (call.method == 'read' && present)
        return jsonEncode({
          'scope': jsonEncode(['https://first.example.test', 'alice']),
          'nickname': '星光',
          'values': {'SESSDATA': 'fixture'},
        });
      return null;
    });
    final auth = AuthService.forTest(
      _MemoryVault(),
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    for (final name in ['alice', 'alice', 'bob']) {
      final result = await auth.login(
        serverUrl: 'https://first.example.test',
        username: name,
        password: 'test',
      );
      expect(result.success, isTrue);
      await auth.biliAuth.ready;
      expect(auth.biliAuth.isLoggedIn, name == 'alice');
      expect(present, name == 'alice');
    }
    await auth.logout();
  });

  testWidgets('B站存储清理失败不阻塞星辰登录和退出，下次绑定先重试清理', (tester) async {
    const channel = MethodChannel('xingchen/bili');
    final messenger = tester.binding.defaultBinaryMessenger;
    var failClear = true;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'clear' && failClear) {
        throw PlatformException(code: 'CLEAR_FAILED');
      }
      return null;
    });
    final auth = AuthService.forTest(
      _MemoryVault(),
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    final result = await auth.login(
      serverUrl: 'https://first.example.test',
      username: 'alice',
      password: 'test',
    );
    expect(result.success, isTrue);
    await auth.biliAuth.ready;
    expect(auth.biliAuth.nickname, isNull);
    expect(calls, ['read']);
    await auth.logout();
    expect(auth.signedIn.value, isFalse);
    expect(auth.biliAuth.available, isFalse);
    await expectLater(auth.biliAuth.ready, throwsA(isA<BiliException>()));

    failClear = false;
    calls.clear();
    await auth.biliAuth.bind('another');
    expect(calls, ['clear', 'read']);
    expect(auth.biliAuth.nickname, isNull);
  });

  testWidgets('登出、换账号和换服清空三类日志，保留新会话日志', (tester) async {
    final auth = AuthService.forTest(
      _MemoryVault(),
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    Future<void> signIn(String host, String user) async {
      final result = await auth.login(
        serverUrl: 'https://$host',
        username: user,
        password: 'fixture',
      );
      expect(result.success, isTrue);
      expect(auth.adminPage?.host, host);
      expect(auth.username, user);
    }

    await signIn('first.example.test', 'alice');
    seedDiagnostics();
    await signIn('first.example.test', 'bob');
    expectDiagnosticsIsolated();
    expect(RemoteDiagnostics.encode(), contains('登录响应成功'));
    seedDiagnostics();
    await signIn('second.example.test', 'bob');
    expectDiagnosticsIsolated();
    seedDiagnostics();
    await auth.logout();
    expectDiagnosticsIsolated();
    expect(NetworkLogController.instance.entries, isEmpty);
    final network =
        (RemoteDiagnostics.build(auth: auth)['network'] as List).single as Map;
    expect(network['message'], contains('role=none'));
  });

  testWidgets('旧账号的迟到凭据写入失败不会进入新会话日志', (tester) async {
    final failedWrite = Completer<void>();
    final vault = _MemoryVault()..writing = failedWrite;
    final auth = AuthService.forTest(
      vault,
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    final oldLogin = auth.login(
      serverUrl: 'https://first.example.test',
      username: 'alice',
      password: 'fixture',
      remember: true,
    );
    await tester.pump();
    expect(vault.writing, isNull);
    final newLogin = await auth.login(
      serverUrl: 'https://second.example.test',
      username: 'bob',
      password: 'fixture',
    );
    expect(newLogin.success, isTrue);
    failedWrite.completeError(PlatformException(code: 'fixture'));
    await oldLogin;
    expect(auth.username, 'bob');
    expect(RemoteDiagnostics.encode(), isNot(contains('无法更新本机登录凭据')));
    await auth.logout();
  });

  group('网络恢复', () {
    const primary = 'https://watch.xzkb0703.xyz';
    const alternate = 'https://xc-smoke.xzkb0703.xyz';
    const dns = 'Failed host lookup';
    late _MemoryVault vault;
    late AuthService auth;
    late List<String> attempts;
    late List<String?> errors;
    void prepare(List<String?> outcomes, {String server = primary}) {
      NetworkLogController.instance.clear();
      attempts = [];
      errors = outcomes;
      vault = _MemoryVault()
        ..saved = jsonEncode({'server': server, 'token': 'fixture'});
      auth = AuthService.forTest(
        vault,
        socketFactory: (url, options) {
          attempts.add(url);
          return _TestSocket(url, options, errors.removeAt(0));
        },
      );
    }

    testWidgets('解析失败只记录一次，备用入口恢复成功后保存', (tester) async {
      prepare([dns, null]);
      await auth.restore();
      expect(attempts, [primary, alternate]);
      expect(
        NetworkLogController.instance.entries.where(
          (e) => e.message.contains('域名解析失败'),
        ),
        hasLength(1),
      );
      expect(auth.signedIn.value, isTrue);
      expect(jsonDecode(vault.saved!)['server'], alternate);
      await auth.logout();
    });
    testWidgets('已登录后重连切到备用服务器，隔离旧入口日志', (tester) async {
      final sockets = <_TestSocket>[];
      final outcomes = <String?>[null, dns, null];
      final auth = AuthService.forTest(
        _MemoryVault(),
        socketFactory: (url, options) {
          final socket = _TestSocket(
            url,
            options,
            outcomes.removeAt(0),
            signIn: true,
            resumeUser: 'alice',
          );
          sockets.add(socket);
          return socket;
        },
      );
      final login = await auth.login(
        serverUrl: primary,
        username: 'alice',
        password: 'fixture',
      );
      expect(login.success, isTrue);
      seedDiagnostics();
      sockets.first
        ..connected = false
        ..emitReserved('disconnect');
      await tester.pump();
      await auth.retryNow();
      expect(sockets, hasLength(3));
      expect(auth.adminPage?.origin, alternate);
      expectDiagnosticsIsolated();
      await auth.logout();
    });
    testWidgets('双失败按秒退避，前台唤醒仅重试一次并取消旧计时器', (tester) async {
      prepare([dns, dns, dns, dns, null]);
      await auth.restore();
      expect(jsonDecode(vault.saved!)['server'], primary);
      await tester.pump(const Duration(milliseconds: 999));
      expect(attempts, [primary, alternate]);
      await tester.pump(const Duration(milliseconds: 1));
      expect(attempts, [primary, alternate, alternate, primary]);
      await tester.pump(const Duration(seconds: 1));
      expect(attempts, hasLength(4));
      final resumed = auth.retryNow();
      auth.retryNow();
      await resumed;
      expect(attempts, hasLength(5));
      expect(auth.signedIn.value, isTrue);
      await tester.pump(const Duration(seconds: 31));
      expect(attempts, hasLength(5));
      await auth.logout();
    });
    for (final (server, error) in [
      (primary, 'Connection refused'),
      ('https://example.invalid', dns),
    ]) {
      testWidgets('$server 保持原入口，退出后停止重试', (tester) async {
        prepare([error, error], server: server);
        await auth.restore();
        await tester.pump(const Duration(seconds: 1));
        expect(auth.recovering.value, isTrue);
        await auth.logout();
        auth.retryNow();
        await tester.pump(const Duration(seconds: 31));
        expect(attempts, [server, server]);
        expect(vault.saved, isNull);
      });
    }
    testWidgets('手动登录与注册请求解析失败均不切入口', (tester) async {
      prepare([dns, dns]);
      await auth.login(
        serverUrl: primary,
        username: 'test',
        password: 'fixture',
      );
      await auth.requestRegistrationCode(
        serverUrl: primary,
        username: 'test',
        email: 'test@example.invalid',
      );
      expect(attempts, [primary, primary]);
    });
  });
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    const channel = MethodChannel('xingchen/bili');
    messenger.setMockMethodCallHandler(channel, (_) async => null);
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  });
  test('退出后忽略迟到的读取结果', () async {
    final vault = _MemoryVault()
      ..reading = Completer<void>()
      ..saved = jsonEncode({
        'server': 'https://example.invalid',
        'token': 'fixture',
        'showRoom': true,
      });
    final auth = AuthService.forTest(vault);
    final pending = auth.restore();
    await auth.logout();
    vault.reading!.complete();
    await pending;
    expect(vault.saved, isNull);
    expect(auth.sessionToken, isNull);
    expect(auth.recovering.value, isFalse);
  });

  test('重新启动验证会话，恢复房间、更新凭据、处理过期和不记住账号', () async {
    final vault = _MemoryVault();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${server.port}';
    final clients = <AuthService>[];
    AuthService start() {
      final client = AuthService.forTest(vault);
      clients.add(client);
      return client;
    }

    final peers = <WebSocket>[];
    addTearDown(() async {
      for (final client in clients) {
        await client.logout();
      }
      for (final peer in peers) {
        await peer.close();
      }
      await server.close(force: true);
    });
    int resumes = 0;
    Map? logoutContext;
    server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      peers.add(ws);
      ws.add(
        '0{"sid":"local","upgrades":[],"pingInterval":25000,"pingTimeout":20000,"maxPayload":1000000}',
      );
      ws.listen((msg) {
        if (msg == '40') {
          ws.add('40{"sid":"local"}');
          return;
        }
        if (!msg.startsWith('42')) return;
        final i = msg.indexOf('[');
        final args = jsonDecode(msg.substring(i));
        if (args[0] == 'client-foreground') return;
        if (args[0] == 'user-logout') logoutContext = args[1];
        if (args[0] == 'session-resume') {
          resumes++;
          expect(args[1].containsKey('password'), isFalse);
          expect(
            args[1]['token'] == (resumes == 3 ? 'updated' : 'initial'),
            isTrue,
          );
        }
        final response = switch (args[0]) {
          'room-create' when args[1]['roomName'] == 'existing' => {
            'success': false,
            'error': '每账号最多拥有一间房间',
          },
          'room-create' => {
            'success': false,
            'code': 'INVALID_INVITE',
            'error': 'private-test-data',
          },
          'session-resume' when resumes == 1 => {
            'success': false,
            'code': 'REQUEST_FAILED',
          },
          'session-resume' when resumes == 3 => {
            'success': false,
            'error': '登录已失效',
          },
          'session-resume' => {
            'success': true,
            'token': 'updated',
            'generation': 3,
            'roomEventEnvelope': 1,
            'roomId': 'B',
          },
          'room-switch' => {'success': true, 'roomId': 'B'},
          _ => {'success': true, 'token': 'initial', 'roomId': 'OLD'},
        };
        ws.add("43${msg.substring(2, i)}${jsonEncode([response])}");
      });
    });
    Future<void> login(AuthService auth, bool remember) async {
      final result = await auth.login(
        serverUrl: url,
        username: 'demo',
        password: 'test',
        remember: remember,
      );
      expect(result.success, isTrue);
    }

    final first = start();
    await login(first, true);
    expect(
      (jsonDecode(vault.saved!) as Map).keys,
      unorderedEquals(['server', 'token', 'showRoom']),
    );
    expect(await first.changeRoom('B', ''), isNull);
    final restored = start();
    await restored.restore();
    expect(restored.signedIn.value, isFalse);
    expect(restored.recovering.value, isTrue);
    expect(vault.saved, isNotNull);
    final ready = Completer<void>();
    restored.signedIn.addListener(() {
      if (restored.signedIn.value) ready.complete();
    });
    await ready.future.timeout(const Duration(seconds: 5));
    expect(restored.room.value?.id, 'B');
    final expired = start();
    await expired.restore();
    expect(expired.signedIn.value, isFalse);
    expect(vault.saved, isNull);
    await login(start(), true);
    final noRoom = start();
    await noRoom.restore();
    expect(noRoom.signedIn.value, isTrue);
    expect(noRoom.room.value, isNull);
    final logs = NetworkLogController.instance;
    logs.clear();
    expect(
      await noRoom.changeRoom(
        'demo',
        '',
        create: true,
        creationCode: 'private-test-data',
      ),
      contains('建房码无效'),
    );
    expect(logs.entries.last.message, contains('建房码无效'));
    expect(
      logs.entries.any((e) => e.message.contains('private-test-data')),
      isFalse,
    );
    expect(noRoom.ownsRoom, isFalse);
    expect(
      await noRoom.changeRoom(
        'existing',
        '',
        create: true,
        creationCode: 'fixture',
      ),
      contains('原房号'),
    );
    expect(logs.entries.last.message, contains('已有自建房'));
    expect(noRoom.ownsRoom, isTrue);
    expect(noRoom.ownedRoomId, isNull);
    expect(noRoom.signedIn.value, isTrue);
    expect(noRoom.room.value, isNull);
    expect(vault.saved, isNotNull);
    await noRoom.logout();
    expect(noRoom.ownsRoom, isFalse);
    expect(
      logs.entries.any((e) => e.message.contains('io client disconnect')),
      isFalse,
    );
    expect(logoutContext, {'roomId': 'B', 'generation': 3});
    expect(vault.saved, isNull);
    await login(start(), false);
    expect(vault.saved, isNull);
    await start().restore();
    expect(resumes, 4);
  });
}
