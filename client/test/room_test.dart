import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';

// The client still enforces its HTTPS-only origin rule. Only the local fixture
// transport is replaced, so tests can inspect actual source request handling.
class _SourceClient extends Fake implements HttpClient {
  _SourceClient(this.client, this.port);
  final HttpClient client;
  final int port;

  @override
  set connectionTimeout(Duration? timeout) =>
      client.connectionTimeout = timeout;

  @override
  Future<HttpClientRequest> postUrl(Uri url) {
    expect(url.scheme, 'https');
    return client.postUrl(Uri.http('127.0.0.1:$port', url.path));
  }

  @override
  void close({bool force = false}) => client.close(force: force);
}

void main() {
  test('新旧成员的页面动态和离线相对时间', () {
    expect(MemberActivity.values.map((e) => memberActivityLabel(e.name)), [
      '在放映厅',
      '在逛片库',
      '在挑片源',
      '在看主页',
      '在调设置',
      '正在观影',
    ]);
    expect(memberActivityLabel(null), '在线');
    expect(memberActivityLabel('future'), '在线');
    final now = DateTime(2026, 12, 31, 12);
    for (final (age, expected) in [
      (Duration.zero, '刚刚'),
      (const Duration(minutes: 3), '3 分钟前'),
      (const Duration(hours: 5), '5 小时前'),
      (const Duration(days: 1), '昨天'),
      (const Duration(days: 3), '3 天前'),
    ]) {
      expect(
        memberLastSeenLabel(
          now.subtract(age).toUtc().toIso8601String(),
          now: now,
        ),
        '离线 · $expected',
      );
    }
    expect(memberLastSeenLabel(null, now: now), '离线');
    expect(memberLastSeenLabel('invalid', now: now), '离线');
    final old = Room.parse({
      'id': 'A',
      'generation': 2,
      'members': [
        {'username': 'a'},
      ],
    })!;
    expect(old.offlineMembers, isEmpty);
    final current = old.apply('room-state', {
      'roomId': 'A',
      'generation': 2,
      'payload': {
        'members': [
          {'username': 'a', 'activity': 'library'},
        ],
        'offlineMembers': [
          {'username': 'b', 'isHost': true},
          null,
          {'username': 'a'},
        ],
      },
    }, envelope: true);
    expect(current.members.single['activity'], 'library');
    expect(current.memberRole(current.offlineMembers.single), '房主');
    expect(
      current.apply('users-list', {
        'offlineMembers': [],
      }, envelope: false).offlineMembers,
      isEmpty,
    );
  });

  test('延迟的 users-list 保留同名在线成员资料，显式清空和降权仍生效', () {
    final profile = {
      'username': 'a',
      'nickname': '海',
      'avatarUrl': '/a',
      'avatarPalette': 3,
      'avatarGlyph': 2,
      'isAdmin': true,
      'activity': 'home',
    };
    final full = Room.parse({'roomId': 'A'})!.apply('users', [
      profile,
      {'username': 'b'},
    ], envelope: false);
    final legacy = full.apply('users-list', [
      {'username': 'a'},
      {'username': 'c'},
    ], envelope: false);
    expect(legacy.members, [
      profile,
      {'username': 'c'},
    ]);
    final changed = legacy.apply('users-list', [
      {'username': 'a', 'nickname': '', 'avatarUrl': null, 'isAdmin': false},
    ], envelope: false);
    expect(changed.members.single, {
      ...profile,
      'nickname': '',
      'avatarUrl': null,
      'isAdmin': false,
    });
  });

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
    expect(
      room.apply('users', {
        'roomId': 'A',
        'generation': 1,
        'payload': {'members': []},
      }, envelope: true),
      same(room),
    );
    expect(room.apply('room-state', {'id': 'B'}, envelope: false), same(room));
    expect(
      room.apply('playback-state', {'playing': true}, envelope: false).status,
      '房间正在播放',
    );
  });
  test('本地 Socket.IO 登录、加入、错误密码、邀请切房、建房、成员更新及断线', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final auth = AuthService.forTest(
      const MethodChannel('test/room-session'),
      socketFactory: (_, options) =>
          io.io('http://127.0.0.1:${server.port}', options),
    );
    Future<T> httpRequest<T>(Future<T> Function() request) {
      final client = HttpClient();
      return HttpOverrides.runZoned(
        request,
        createHttpClient: (_) => _SourceClient(client, server.port),
      );
    }

    final peer = Completer<WebSocket>();
    final restored = Completer<void>();
    final expired = Completer<void>();
    int resumes = 0;
    final disconnected = Completer<void>();
    final noRoomRestored = Completer<void>();
    late WebSocket latest;
    WebSocket? closing;
    void observe() {
      if (auth.recovering.value && !disconnected.isCompleted) {
        disconnected.complete();
      }
      if (!auth.recovering.value &&
          resumes == 4 &&
          !noRoomRestored.isCompleted) {
        noRoomRestored.complete();
      }
      if (!auth.recovering.value &&
          auth.room.value?.data['generation'] == 5 &&
          !restored.isCompleted) {
        restored.complete();
      }
    }

    void signedOut() {
      if (!auth.signedIn.value && !expired.isCompleted) expired.complete();
    }

    auth.recovering.addListener(observe);
    auth.signedIn.addListener(signedOut);
    addTearDown(() {
      auth.recovering.removeListener(observe);
      auth.signedIn.removeListener(signedOut);
    });
    addTearDown(() async {
      await auth.logout();
      await server.close(force: true);
    });
    const driveFile = {
      'id': 'cloud-file',
      'provider': 'openlist',
      'work': 'work',
      'delayMs': 170,
    };
    final streamCalls = <(String, Object?, Object?)>[];
    final warmStarted = Completer<void>();
    final releaseWarm = Completer<void>();
    server.listen((req) async {
      if (req.uri.path == '/api/source-v2/resolve' ||
          req.uri.path == '/api/source-v2/resolve-version') {
        final data = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
        streamCalls.add((req.uri.path, data['resourceId'], data['roomId']));
        final ordinal = streamCalls.length;
        if (ordinal == 1) {
          warmStarted.complete();
          await releaseWarm.future;
        }
        req.response.write(
          jsonEncode({
            'success': true,
            'mode': 'provider-direct',
            'url': 'https://media.invalid/file-$ordinal',
            if (req.uri.path.endsWith('/resolve-version'))
              'resourceId': data['resourceId'],
          }),
        );
        await req.response.close();
        return;
      }
      if (req.uri.path.startsWith('/api/source-v2/')) {
        await req.drain<void>();
        req.response.statusCode = req.uri.path.endsWith('/room-drive')
            ? 403
            : 501;
        req.response.write(
          jsonEncode({
            'success': false,
            'error': req.response.statusCode == 403
                ? 'FORBIDDEN'
                : 'NOT_IMPLEMENTED',
            'message': 'fixture-must-not-appear',
          }),
        );
        await req.response.close();
        return;
      }
      final ws = await WebSocketTransformer.upgrade(req);
      latest = ws;
      if (!peer.isCompleted) peer.complete(ws);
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
        // Logout can race the deliberate transport close at the end of this test.
        if (args[0] == 'user-logout' && identical(ws, closing)) return;
        if (args[0] == 'session-resume') {
          resumes++;
          expect(body.containsKey('password'), isFalse);
          expect(body.containsKey('roomId'), isFalse);
          expect(body['token'], resumes != 3 ? 'initial' : 'renewed');
        }
        final result = switch (args[0]) {
          'user-logout' => {'success': true},
          'session-resume' when resumes == 1 => {
            'success': false,
            'code': 'REQUEST_FAILED',
          },
          'session-resume' when resumes == 2 => {
            'success': true,
            'token': 'renewed',
            'generation': 5,
            'roomState': {'id': 'C', 'name': '已恢复'},
          },
          'session-resume' when resumes == 4 => {
            'success': true,
            'user': {'username': 'test'},
            'roomState': {'id': 'OLD', 'owner': 'test'},
            'generation': 6,
          },
          'session-resume' => {'success': false, 'code': 'SESSION_EXPIRED'},
          'user-login' => {
            'token': 'initial',
            'success': true,
            'user': {'username': 'test'},
            'roomEventEnvelope': 1,
            'generation': 1,
            'room': {'id': 'OLD'},
          },
          'play-remote' => {
            'success': false,
            'error': 'FORBIDDEN',
            'message': 'fixture-must-not-appear',
          },
          'room-switch' when body['roomId'] == 'EMPTY' => {'success': true},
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
              'roomState': {
                'id': 'A',
                'ownerUsername': 'test',
                'capabilities': {
                  'sourceV2': true,
                  'drivePairing': true,
                  'libraryVersions': true,
                },
                'files': [driveFile],
                'playback': {'fileId': 'previous', 'selectionVersion': 1},
              },
            },
          'room-switch'
              when body['inviteCode'] == 'invite' && body['generation'] == 2 =>
            {
              'success': true,
              'generation': 3,
              'room': {
                'id': 'B',
                'files': [driveFile],
                'playback': {'fileId': 'cloud-file', 'selectionVersion': 1},
              },
            },
          'room-create'
              when body['roomName'] == '新房间' &&
                  body['inviteCode'] == 'fixture' &&
                  body['customRoomId'] == 'AB12' &&
                  body['roomType'] == 'couple' &&
                  body['roomId'] == 'B' &&
                  body['generation'] == 3 =>
            {'success': true, 'generation': 4, 'roomId': 'C'},
          _ => {'success': false},
        };
        ws.add('43${msg.substring(2, i)}${jsonEncode([result])}');
      });
    });
    final login = await auth.login(
      serverUrl: 'https://fixture.example.test',
      username: 'test',
      password: '',
    );
    expect(login.success, isTrue);
    expect(auth.room.value, isNull);
    expect(await auth.changeRoom('a', 'sample'), isNull);
    final activeRoom = auth.room.value!;
    final warming = httpRequest(
      () => auth.prewarmRoomStream(activeRoom, driveFile),
    );
    await warmStarted.future.timeout(const Duration(seconds: 3));
    final selected = Completer<Room>();
    void observeFile() {
      final room = auth.room.value!;
      if (room.playback['fileId'] == 'cloud-file' && !selected.isCompleted) {
        selected.complete(room);
      }
    }

    auth.room.addListener(observeFile);
    final initialPeer = await peer.future;
    initialPeer.add(
      '42["playback-state",${jsonEncode({
        'roomId': 'A',
        'generation': 2,
        'payload': {'fileId': 'cloud-file', 'selectionVersion': 2, 'revision': 1},
      })}]',
    );
    final selectedRoom = await selected.future.timeout(
      const Duration(seconds: 3),
    );
    auth.room.removeListener(observeFile);

    final opening = httpRequest(() => auth.streamFor(selectedRoom));
    releaseWarm.complete();
    await warming;
    final opened = await opening;
    expect(opened['url'], 'https://media.invalid/file-1');
    expect(opened['delayMs'], 170);
    expect(streamCalls, [('/api/source-v2/resolve', 'cloud-file', 'A')]);
    expect(
      (await httpRequest(() => auth.streamFor(selectedRoom)))['url'],
      opened['url'],
    );

    auth.invalidateRoomStream(selectedRoom);
    expect(
      (await httpRequest(() => auth.streamFor(selectedRoom)))['url'],
      'https://media.invalid/file-2',
    );
    expect(streamCalls.last, (
      '/api/source-v2/resolve-version',
      'cloud-file',
      'A',
    ));

    await expectLater(
      auth.playerRequest(activeRoom, 'play-remote', {}),
      throwsA(isA<SourceFailure>().having((e) => e.code, 'code', 'FORBIDDEN')),
    );
    await expectLater(
      httpRequest(() => auth.provider(activeRoom, 'providers', {})),
      throwsA(isA<SourceFailure>().having((e) => e.status, 'status', 501)),
    );
    await expectLater(
      httpRequest(() => auth.driveRequest(activeRoom, {'action': 'rulePlay'})),
      throwsA(isA<SourceFailure>().having((e) => e.status, 'status', 403)),
    );
    final messages = NetworkLogController.instance.entries.map(
      (e) => e.message,
    );
    expect(
      messages,
      contains('play-remote 失败 · SourceFailure · code=FORBIDDEN'),
    );
    expect(
      messages,
      contains(
        '/api/source-v2/providers 失败 · SourceFailure · HTTP 501 · code=NOT_IMPLEMENTED',
      ),
    );
    expect(
      messages,
      contains(
        '/api/source-v2/room-drive · rulePlay 失败 · SourceFailure · HTTP 403 · code=FORBIDDEN',
      ),
    );
    expect(messages.join(), isNot(contains('fixture-must-not-appear')));
    expect(await auth.changeRoom('bad', ''), '房间密码错误');
    expect(auth.room.value?.id, 'A');
    expect(await auth.changeRoom('empty', ''), contains('未返回房间号'));
    expect(
      await auth.changeRoom('invalid', '', invite: true),
      contains('邀请口令'),
    );
    expect(auth.room.value?.id, 'A');
    expect(await auth.changeRoom('invite', '', invite: true), isNull);
    expect(auth.room.value?.id, 'B');
    expect(
      (await httpRequest(() => auth.streamFor(auth.room.value!)))['url'],
      'https://media.invalid/file-3',
    );
    expect(streamCalls.last, ('/api/source-v2/resolve', 'cloud-file', 'B'));
    expect(await auth.changeRoom('新房间', '', create: true), contains('建房码'));
    expect(
      await auth.changeRoom(
        '新房间',
        '',
        create: true,
        creationCode: 'fixture',
        customRoomId: 'a',
      ),
      contains('房号'),
    );
    expect(auth.room.value?.id, 'B');
    expect(
      await auth.changeRoom(
        '新房间',
        '',
        create: true,
        creationCode: ' fixture ',
        customRoomId: 'ab12',
        couple: true,
      ),
      isNull,
    );
    expect(auth.room.value?.id, 'C');
    expect(auth.ownedRoomId, 'C');
    var updated = Completer<void>();
    void onUpdate() {
      if (!updated.isCompleted) updated.complete();
    }

    auth.room.addListener(onUpdate);
    final socket = await peer.future;
    socket.add(
      '42["users-list",{"roomId":"C","generation":4,"payload":[{"username":"Alex"}]}]',
    );
    await updated.future.timeout(const Duration(seconds: 3));
    expect(auth.room.value?.members.single['username'], 'Alex');
    updated = Completer<void>();
    socket.add(
      '42["users",{"roomId":"C","generation":4,"payload":{"members":[{"username":"Alex","online":true,"activity":"source","avatarFrameId":"frame:starlight_ring","chatBubbleId":"bubble:cloud_soft"}],"offlineMembers":[{"username":"Bob","role":"admin","avatarFrameId":"frame:golden_film"}]}}]',
    );
    await updated.future.timeout(const Duration(seconds: 3));
    expect(auth.room.value!.members.single['activity'], 'source');
    expect(auth.room.value!.offlineMembers.single['username'], 'Bob');
    updated = Completer<void>();
    socket.add(
      '42["users-list",{"roomId":"C","generation":4,"payload":[{"username":"Alex"},{"username":"Charlie"}]}]',
    );
    await updated.future.timeout(const Duration(seconds: 3));
    auth.room.removeListener(onUpdate);
    expect(auth.room.value!.members.first['activity'], 'source');
    expect(auth.room.value!.members.last['username'], 'Charlie');
    expect(
      auth.room.value!.members.first['avatarFrameId'],
      'frame:starlight_ring',
    );
    expect(auth.room.value!.members.first['chatBubbleId'], 'bubble:cloud_soft');
    expect(auth.room.value!.members.last['avatarFrameId'], isNull);
    expect(auth.room.value!.offlineMembers.single['username'], 'Bob');
    expect(
      auth.room.value!.offlineMembers.single['avatarFrameId'],
      'frame:golden_film',
    );
    updated = Completer<void>();
    auth.danmaku.addListener(onUpdate);
    socket.add(
      '42["chat-message",{"roomId":"C","generation":4,"payload":{"roomId":"C","username":"Alex","text":"Hi","avatarFrameId":"frame:sakura_petal","chatBubbleId":"bubble:cloud_soft"}}]',
    );
    await updated.future.timeout(const Duration(seconds: 3));
    auth.danmaku.removeListener(onUpdate);
    final message = auth.danmaku.value.single;
    expect(message['avatarFrameId'], 'frame:sakura_petal');
    expect(message['chatBubbleId'], 'bubble:cloud_soft');
    expect(message['destination'], 'chat');
    await socket.close();
    await disconnected.future.timeout(const Duration(seconds: 3));
    expect(auth.signedIn.value, isTrue);
    expect(auth.recovering.value, isTrue);
    expect(auth.room.value?.id, 'C');
    expect(await auth.changeRoom('a', ''), contains('恢复连接'));
    await restored.future.timeout(const Duration(seconds: 10));
    expect(auth.signedIn.value, isTrue);
    expect(auth.room.value?.title, '已恢复');
    expect(resumes, 2);
    await latest.close();
    await expired.future.timeout(const Duration(seconds: 5));
    expect(auth.recovering.value, isFalse);
    expect(auth.sessionToken, isNull);
    expect(auth.ownsRoom, isFalse);
    expect(auth.room.value, isNull);
    expect(auth.signedIn.value, isFalse);
    await auth.login(
      serverUrl: 'https://fixture.example.test',
      username: 'test',
      password: '',
    );
    await latest.close();
    await noRoomRestored.future.timeout(const Duration(seconds: 5));
    expect(auth.ownedRoomId, 'OLD');
    expect(auth.signedIn.value, isTrue);
    expect(auth.room.value, isNull);
    closing = latest;
    await latest.close();
    await auth.logout();
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    expect(resumes, 4);
    expect(auth.signedIn.value, isFalse);
    expect(auth.recovering.value, isFalse);
  });
}
