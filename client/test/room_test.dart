import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';

void main() {
  test('房间快照与推送只接受当前房号和代次', () {
    final room = Room.parse({'roomId': 'A', 'generation': 2})!;
    Room update(String id, int generation) => room.apply('users-list', {
      'roomId': id,
      'generation': generation,
      'payload': [
        {'username': 'Alice'},
      ],
    }, envelope: true);
    expect(update('B', 2), same(room));
    expect(update('A', 1), same(room));
    expect(update('A', 2).members.single['username'], 'Alice');
    expect(room.apply('room-state', {'id': 'B'}, envelope: false), same(room));
    expect(
      room.apply('playback-state', {'playing': true}, envelope: false).status,
      '房间正在播放',
    );
  });
  test('本地 Socket.IO 登录、加入、错误密码、邀请切房、建房、成员更新及断线', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final auth = AuthService.instance;
    final peer = Completer<WebSocket>();
    addTearDown(() async {
      await auth.logout();
      await server.close(force: true);
    });
    server.listen((req) async {
      final ws = await WebSocketTransformer.upgrade(req);
      peer.complete(ws);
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
        final body = args[1];
        if (args[0] == 'client-foreground') return;
        final result = switch (args[0]) {
          'user-login' => {
            'success': true,
            'roomEventEnvelope': 1,
            'generation': 1,
            'room': {'id': 'OLD'},
          },
          'room-switch' when body['roomId'] == 'BAD' => {
            'success': false,
            'code': 'ROOM_PASSWORD_INVALID',
          },
          'room-switch'
              when body['roomId'] == 'A' &&
                  body['generation'] == 1 &&
                  body['roomPassword'] == 'sample' =>
            {
              'success': true,
              'generation': 2,
              'roomState': {'id': 'A'},
            },
          'room-switch'
              when body['inviteCode'] == 'invite' && body['generation'] == 2 =>
            {
              'success': true,
              'generation': 3,
              'room': {'id': 'B'},
            },
          'room-create'
              when body['roomName'] == '新房间' &&
                  body['roomId'] == 'B' &&
                  body['generation'] == 3 =>
            {'success': true, 'generation': 4, 'roomId': 'C'},
          _ => {'success': false},
        };
        ws.add('43${msg.substring(2, i)}${jsonEncode([result])}');
      });
    });
    final login = await auth.login(
      serverUrl: 'http://127.0.0.1:${server.port}',
      username: 'test',
      password: '',
    );
    expect(login.success, isTrue);
    expect(auth.room.value, isNull);
    expect(await auth.changeRoom('a', 'sample'), isNull);
    expect(await auth.changeRoom('bad', ''), '房间密码错误');
    expect(auth.room.value?.id, 'A');
    expect(await auth.changeRoom('invite', '', invite: true), isNull);
    expect(auth.room.value?.id, 'B');
    expect(await auth.changeRoom('新房间', '', create: true), isNull);
    expect(auth.room.value?.id, 'C');
    final updated = Completer<void>();
    void onUpdate() {
      if (!updated.isCompleted) updated.complete();
    }

    auth.room.addListener(onUpdate);
    final socket = await peer.future;
    socket.add(
      '42["users-list",{"roomId":"C","generation":4,"payload":[{"username":"Alex"}]}]',
    );
    await updated.future.timeout(const Duration(seconds: 3));
    auth.room.removeListener(onUpdate);
    expect(auth.room.value?.members.single['username'], 'Alex');
    final closed = Completer<void>();
    void onClose() {
      closed.complete();
    }

    auth.signedIn.addListener(onClose);
    await socket.close();
    await closed.future.timeout(const Duration(seconds: 3));
    auth.signedIn.removeListener(onClose);
    expect(auth.room.value, isNull);
    expect(auth.signedIn.value, isFalse);
  });
}
