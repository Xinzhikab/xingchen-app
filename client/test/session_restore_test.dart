import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';

class _MemoryVault extends MethodChannel {
  _MemoryVault() : super('test/session');
  String? saved;
  Completer<void>? reading;

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    switch (method) {
      case 'read':
        final snapshot = saved;
        await reading?.future;
        return snapshot as T?;
      case 'write':
        saved = arguments as String;
      case 'clear':
        saved = null;
      default:
        fail('Unexpected operation');
    }
    return null;
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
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
