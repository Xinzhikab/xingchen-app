import 'dart:async';

import 'package:xingchen/network_sources/network_favorite_store.dart';

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/network_sources/network_source_store.dart';
import 'package:xingchen/network_sources/network_playback_session.dart';
import 'package:xingchen/party_source.dart';

import 'ui_test_support.dart' show uiRule;

class _Socket extends io.Socket {
  _Socket(String url, Map<String, dynamic> options)
    : super(io.io(url, options).io, '/', options);
  @override
  io.Socket connect() {
    connected = true;
    emitReserved('connect');
    return this;
  }

  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    ack?.call({
      'success': true,
      if (event == 'user-login') ...{
        'username': data['username'] ?? 'fixture-user',
        'token': 'fixture-session',
        'generation': 7,
        'roomId': 'R',
        'roomState': {
          'id': 'R',
          'ownerUsername': 'fixture-user',
          'capabilities': {'drivePairing': true},
        },
      },
    });
  }

  @override
  void emit(String event, [dynamic data]) {}
  @override
  void dispose() {
    connected = false;
    clearListeners();
  }
}

class _Headers extends Fake implements HttpHeaders {
  final values = <String, String>{};
  @override
  set contentType(ContentType? type) {}
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name.toLowerCase()] = value.toString();
  }
}

class _Request extends Fake implements HttpClientRequest {
  @override
  final _Headers headers = _Headers();
  final body = StringBuffer();
  @override
  set followRedirects(bool value) {}
  @override
  void write(Object? object) {
    body.write(object);
  }

  @override
  Future<HttpClientResponse> close() async => _Response();
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode('{"success":true,"groups":[]}')).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client extends Fake implements HttpClient {
  final calls = <(Uri, _Request)>[];
  @override
  set connectionTimeout(Duration? timeout) {}
  @override
  Future<HttpClientRequest> postUrl(Uri uri) async {
    final request = _Request();
    calls.add((uri, request));
    return request;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late _Socket socket;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('test/network-contract'),
      (_) async => null,
    );
    for (final name in ['xingchen/bili', 'xingchen/douyin']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    auth = AuthService.forTest(
      const MethodChannel('test/network-contract'),
      socketFactory: (url, options) => socket = _Socket(url, options),
    );
    final result = await auth.login(
      serverUrl: 'https://room.example',
      username: 'fixture-user',
      password: 'synthetic',
      roomId: 'R',
    );
    expect(result.success, isTrue);
  });
  tearDown(() async {
    await auth.logout();
  });

  test('真实登录绑定网络收藏，登出同步清空并禁止旧账号写入', () async {
    final store = NetworkFavoriteStore.instance;
    await store.ready;
    expect(store.available, isTrue);
    expect(store.isBoundTo(auth.accountScope), isTrue);
    final scope = auth.accountScope!;
    final entry = NetworkFavoriteEntry(
      groupId: 'g',
      groupName: '合成',
      ruleId: 'r',
      ruleName: '合成源',
      title: '合成片目',
      detailUrl: '/detail',
      savedAtMs: 1,
    );
    expect(await store.toggle(entry), isTrue);
    await auth.logout();
    expect(store.available, isFalse);
    expect(store.entries, isEmpty);
    expect(await store.toggle(entry), isFalse);
    await store.load(scope);
    expect(store.entries.single.title, '合成片目');
    await store.load(null);
  });

  void recordContext() {
    final room = auth.room.value!;
    NetworkPlaybackRegistry.instance.record(
      NetworkPlaybackSession(
        scope: auth.cacheScope(room)!,
        roomId: room.id,
        roomGeneration: room.data['generation'],
        descriptor: PartySource.network(
          url: 'https://media.example/1.mp4',
          title: '合成影片',
        ).descriptor,
        plugin: uiRule('合成源'),
        title: '合成影片',
        detailUrl: 'https://rules.example/detail',
        roads: const [],
        roadIndex: 0,
        episodeIndex: 0,
      ),
    );
  }

  for (final change in ['room', 'generation', 'logout', 'account']) {
    test('$change 清空本机网络选集上下文，同代次播放更新保留', () async {
      final room = auth.room.value!;
      recordContext();
      NetworkPlaybackSession? lookup() =>
          NetworkPlaybackRegistry.instance.lookup(
            scope: auth.cacheScope(room),
            roomId: room.id,
            roomGeneration: room.data['generation'],
            descriptor: PartySource.network(
              url: 'https://media.example/1.mp4',
              title: '合成影片',
            ).descriptor,
          );
      final saved = lookup();
      expect(saved, isNotNull);
      auth.room.value = Room.parse({
        ...room.data,
        'playback': {...room.playback, 'position': 7},
      });
      expect(lookup(), same(saved));
      switch (change) {
        case 'room':
          auth.room.value = Room.parse({...room.data, 'id': 'OTHER'});
        case 'generation':
          auth.room.value = Room.parse({...room.data, 'generation': 8});
        case 'logout':
          await auth.logout();
        case 'account':
          await auth.login(
            serverUrl: 'https://room.example',
            username: 'other-user',
            password: 'synthetic',
            roomId: 'R',
          );
          expect(auth.username, 'other-user');
      }
      // Query with the old exact key: a lookup miss caused only by a new key
      // would not prove that the retained snapshot was actually erased.
      expect(
        NetworkPlaybackRegistry.instance.lookup(
          scope: saved!.scope,
          roomId: saved.roomId,
          roomGeneration: saved.roomGeneration,
          descriptor: saved.descriptor,
        ),
        isNull,
      );
    });
  }

  test('network-groups 请求复用鉴权并自动附带 roomId 和 generation', () async {
    final client = _Client();
    final room = auth.room.value!;
    final result = await HttpOverrides.runZoned(
      () => auth.networkGroupsRequest(room, {'op': 'list'}),
      createHttpClient: (_) => client,
    );
    expect(result['groups'], isEmpty);
    final (uri, request) = client.calls.single;
    expect(uri.path, '/api/source-v2/network-groups');
    expect(jsonDecode(request.body.toString()), {
      'op': 'list',
      'roomId': 'R',
      'generation': 7,
    });
    expect(request.headers.values.containsKey('authorization'), isTrue);
    await HttpOverrides.runZoned(
      () => auth.networkGroupsRequest(room, {
        'op': 'createGroup',
        'name': '共享组',
      }, write: true),
      createHttpClient: (_) => client,
    );
    expect(client.calls.length, 2);
  });

  test('成员可读不可写，重连与旧房间请求均拒绝且不发送 HTTP', () async {
    final client = _Client();
    final old = auth.room.value!;
    auth.room.value = Room.parse({...old.data, 'ownerUsername': 'other'});
    await expectLater(
      HttpOverrides.runZoned(
        () => auth.networkGroupsRequest(auth.room.value!, {
          'op': 'createGroup',
          'name': 'X',
        }, write: true),
        createHttpClient: (_) => client,
      ),
      throwsA(isA<SourceFailure>().having((e) => e.code, 'code', 'FORBIDDEN')),
    );
    expect(client.calls, isEmpty);
    await HttpOverrides.runZoned(
      () => auth.networkGroupsRequest(auth.room.value!, {'op': 'list'}),
      createHttpClient: (_) => client,
    );
    expect(client.calls, hasLength(1));
    auth.recovering.value = true;
    await expectLater(
      HttpOverrides.runZoned(
        () => auth.networkGroupsRequest(auth.room.value!, {'op': 'list'}),
        createHttpClient: (_) => client,
      ),
      throwsA(isA<SourceFailure>()),
    );
    auth.recovering.value = false;
    final stale = Room.parse({'id': 'OTHER', 'generation': 7})!;
    await expectLater(
      auth.networkGroupsRequest(stale, {'op': 'list'}),
      throwsA(
        isA<SourceFailure>().having((e) => e.code, 'code', 'NOT_CONNECTED'),
      ),
    );
    expect(client.calls, hasLength(1));
  });

  test('只接收当前房间与代次的 network-groups-updated 事件', () {
    auth.room.value = Room.parse({...auth.room.value!.data, 'generation': 42});
    final before = auth.networkGroupsRevision.value;
    socket.emitReserved('network-groups-updated', {
      'roomId': 'OTHER',
      'roomGeneration': 42,
    });
    socket.emitReserved('network-groups-updated', {
      'roomId': 'R',
      'roomGeneration': 41,
    });
    socket.emitReserved('network-groups-updated', {'roomId': 'R'});
    socket.emitReserved('network-groups-updated', {
      'roomId': 'R',
      'generation': 7,
    });
    socket.emitReserved('network-groups-updated', {
      'roomId': 'R',
      'roomGeneration': '42',
    });
    expect(auth.networkGroupsRevision.value, before);
    socket.emitReserved('network-groups-updated', {
      'roomId': 'R',
      'roomGeneration': 42,
    });
    expect(auth.networkGroupsRevision.value, before + 1);
    auth.recovering.value = true;
    socket.emitReserved('network-groups-updated', {
      'roomId': 'R',
      'roomGeneration': 42,
    });
    expect(auth.networkGroupsRevision.value, before + 1);
    auth.recovering.value = false;
  });
  test('同账号恢复回包没有房间快照时保留房间绑定，登出清除', () async {
    final active = auth.room.value!;
    final store = NetworkSourceController.instance;
    await store.bindRoom(
      cacheScope: auth.cacheScope(active),
      roomId: active.id,
      roomGeneration: active.data['generation'],
      request: (_, {write = false}) async => {'groups': []},
      canManage: () => true,
    );
    expect(store.isRoomBound, isTrue);
    socket.emitReserved('disconnect', 'synthetic');
    await Future<void>.delayed(Duration.zero);
    expect(auth.recovering.value, isTrue);
    await auth.retryNow();
    expect(auth.recovering.value, isFalse);
    expect(auth.room.value, same(active));
    expect(
      store.isBoundTo(
        auth.cacheScope(active),
        active.id,
        active.data['generation'],
      ),
      isTrue,
    );
    await auth.logout();
    expect(store.isRoomBound, isFalse);
    expect(store.accountScope, isNull);
  });
}
