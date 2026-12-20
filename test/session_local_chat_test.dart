import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/src/manager.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/local_room_chat.dart';

class TestSocket extends io.Socket {
  TestSocket() : super(Manager(uri: 'http://test.invalid', options: {'autoConnect': false}), '/', {}) {
    connected = true;
  }
  @override
  void dispose() { connected = false; clearListeners(); }
  final sent = <(String, dynamic)>[];
  final pending = <Function>[];
  bool hold = false;
  bool local = true;
  bool envelope = false;
  bool omitEnvelopeOnSwitch = false;
  bool sourceV2 = false;
  int generation = 0;
  @override
  void emitWithAck(String event, dynamic data, {Function? ack, bool binary = false}) {
    sent.add((event, data));
    if (ack == null) return;
    if (hold) { pending.add(ack); return; }
    if (['user-login', 'room-switch', 'room-create', 'session-resume'].contains(event)) {
      ack({'success': true, if (local) 'chatHistoryMode': 'local',
        if (envelope && !(omitEnvelopeOnSwitch && event != 'user-login')) 'roomEventEnvelope': 1,
        if (local) 'generation': ++generation,
        'token': 'synthetic-session',
        'room': {'id': event == 'session-resume' || data['roomId'] == '' ? 'A' : data['roomId'] ?? 'C', 'chat': [],
          'ownerUsername': 'alice', 'capabilities': {'sourceV2': sourceV2}},
        'user': {'username': data['username'] ?? 'alice'}});
    } else { ack({'success': false}); }
  }
  void receive(String event, dynamic payload) => emitEvent([event, payload]);
}

class LoopbackHttpOverrides extends HttpOverrides {}

Future<void> flush() async { for (var i = 0; i < 12; i++) { await Future<void>.delayed(Duration.zero); } }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppSession session;
  late TestSocket socket;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    session = AppSession.forTesting()..baseUrl = 'http://one.test';
    socket = TestSocket();
    session.bindSocketForTesting(socket);
  });
  Future<void> login([String account = 'alice']) async {
    await session.login(username: account, password: 'synthetic');
    await session.currentHistoryReady.timeout(const Duration(seconds: 5));
  }
  Map<String, dynamic> message(String id, String room, {int? generation}) =>
      {'id': id, 'text': 'hello', 'from': 'alice', 'roomId': room,
        'generation': ?generation};

  test('foreground restores the existing room session without stored credentials', () async {
    session.rememberAccount = false;
    await login();
    expect(session.savedPassword, isEmpty);
    final before = session.roomGeneration;
    socket.sent.clear();
    await session.ensureConnected();
    expect(socket.sent.where((x) => x.$1 == 'session-resume').length, 1);
    expect(socket.sent.where((x) => x.$1 == 'user-login'), isEmpty);
    expect(session.roomGeneration, isNot(before));
    expect(session.roomState['id'], 'A');
  });

  test('simultaneous foreground checks share one probe and keep a healthy connection', () async {
    await login();
    socket.hold = true;
    final a = session.ensureConnected(), b = session.ensureConnected();
    await flush();
    final count = socket.pending.length;
    for (final reply in socket.pending) { reply({'success': true}); }
    await Future.wait([a, b]);
    expect(count, 1);
    expect(socket.sent.where((x) => x.$1 == 'session-resume'), isEmpty);
  });

  test('a late failed foreground probe cannot undo a room switch', () async {
    await login();
    socket.hold = true;
    final probe = session.ensureConnected();
    await flush();
    socket.hold = false;
    await session.switchRoom('B');
    socket.pending.single({'success': false});
    await probe;
    expect(session.roomState['id'], 'B');
    expect(socket.sent.where((x) => x.$1 == 'session-resume'), isEmpty);
  });

  test('A B A restores own history without replay or cross-room messages', () async {
    await login();
    socket.receive('chat-message', message('a', 'A'));
    socket.receive('danmaku', message('a', 'A'));
    expect(session.chat.length, 1); expect(session.danmaku.length, 1);
    await session.switchRoom('B'); await session.currentHistoryReady;
    expect(session.chat, isEmpty); expect(session.danmaku, isEmpty);
    socket.receive('chat-message', message('late-a', 'A'));
    socket.receive('chat-message', message('b', 'B'));
    expect(session.chat.single['id'], 'b');
    await session.switchRoom('A'); await session.currentHistoryReady;
    expect(session.chat.map((m) => m['id']), ['a']);
    expect(session.danmaku, isEmpty);
    socket.receive('room-state', {'id': 'A', 'chat': []});
    expect(session.chat.length, 1);
    socket.receive('chat-message', message('old-generation', 'A', generation: 1));
    expect(session.chat.length, 1);
    socket.receive('chat-message', message('repeat-text', 'A'));
    expect(session.chat.length, 2);
  });

  test('slow first A read cannot lose messages on rapid A B A', () async {
    const bridge = MethodChannel('top.syncwe.sw_app/device');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final firstRead = Completer<void>();
    final release = Completer<void>();
    messenger.setMockMethodCallHandler(bridge, (call) async {
      if (call.method == 'getChatNoBackupDir' && !firstRead.isCompleted) {
        firstRead.complete();
        await release.future;
      }
      return null;
    });
    addTearDown(() {
      if (!release.isCompleted) release.complete();
      messenger.setMockMethodCallHandler(bridge, null);
    });
    await session.login(username: 'alice', password: 'synthetic');
    await firstRead.future.timeout(const Duration(seconds: 3));
    socket.receive('chat-message', message('a', 'A'));
    await session.switchRoom('B');
    await session.currentHistoryReady.timeout(const Duration(seconds: 3));
    socket.receive('chat-message', message('b', 'B'));
    await session.switchRoom('A');
    socket.receive('chat-message', message('new-a', 'A'));
    // Let the second read overtake the first if restores are not serialized.
    await Future<void>.delayed(Duration.zero);
    expect(session.chat.map((m) => m['id']), ['new-a']);
    release.complete();
    await session.currentHistoryReady.timeout(const Duration(seconds: 3));
    expect(session.chat.map((m) => m['id']), ['a', 'new-a']);
    await session.switchRoom('B'); await session.currentHistoryReady;
    expect(session.chat.map((m) => m['id']), ['b']);
    await session.switchRoom('A'); await session.currentHistoryReady;
    expect(session.chat.map((m) => m['id']), ['a', 'new-a']);
  });

  test('accounts and servers cannot see each others local history', () async {
    await login(); socket.receive('chat-message', message('a', 'A')); await flush();
    await login('bob'); expect(session.chat, isEmpty);
    await login(); expect(session.chat.single['id'], 'a');
    session.baseUrl = 'http://two.test'; await login(); expect(session.chat, isEmpty);
  });

  test('new payload binding preserves switch targets and legacy payload shape', () async {
    await login(); await session.sendChat('hello');
    final bound = socket.sent.lastWhere((m) => m.$1 == 'chat-message').$2 as Map;
    expect(bound['roomId'], 'A'); expect(bound['generation'], 1);
    await session.switchRoom('B');
    final target = socket.sent.lastWhere((m) => m.$1 == 'room-switch').$2 as Map;
    expect(target['roomId'], 'B'); expect(target.containsKey('generation'), isFalse);
    socket = TestSocket()..local = false; session.bindSocketForTesting(socket);
    await login(); expect(session.localChatHistory, isFalse);
    await session.sendChat('hello');
    expect(socket.sent.lastWhere((m) => m.$1 == 'chat-message').$2, {'text': 'hello'});
  });

  test('old socket events and ACK cannot change current membership', () async {
    await login(); final old = socket;
    old.hold = true;
    final switching = session.switchRoom('B');
    socket = TestSocket(); session.bindSocketForTesting(socket); await login();
    old.receive('chat-message', message('stale', 'A'));
    old.pending.single({'success': true, 'room': {'id': 'B'}, 'generation': 9});
    expect((await switching)['success'], isFalse);
    expect(session.roomState['id'], 'A'); expect(session.chat, isEmpty);
  });

  test('array users/queue compatible and playback revision is separate', () async {
    await login();
    socket.receive('users-list', [{'username': 'alice'}]);
    socket.receive('queue-state', ['file']);
    socket.receive('playback-sync', {'roomId': 'A', 'revision': 100, 'currentTime': 3});
    socket.receive('playback-change', {'id': 'change', 'action': 'seek', 'generation': 33});
    expect(session.users.length, 1); expect(session.queue, ['file']);
    expect(session.playback['revision'], 100);
    expect(session.lastUndoablePlaybackChange?['generation'], 33);
  });

  test('negotiated recipient envelopes reject same-socket A B A late packets', () async {
    socket.envelope = true;
    await login();
    expect(session.roomEventEnvelopeEnabled, isTrue);
    expect(session.roomGeneration, 1);
    expect((socket.sent.first.$2 as Map)['clientCapabilities'], {'roomEventEnvelope': 1});
    Map<String, dynamic> envelope(String room, int generation, dynamic payload) =>
        {'roomId': room, 'generation': generation, 'payload': payload};
    socket.receive('users-list', envelope('A', 1, [{'username': 'alice'}]));
    socket.receive('queue-state', envelope('A', 1, ['current']));
    expect(session.users.single['username'], 'alice');
    expect(session.queue, ['current']);
    await session.switchRoom('B');
    await session.switchRoom('A');
    expect(session.roomGeneration, 3);
    socket.receive('users-list', envelope('A', 1, [{'username': 'stale'}]));
    socket.receive('queue-state', envelope('A', 1, ['stale']));
    socket.receive('chat-message', envelope('A', 1, message('stale', 'A')));
    socket.receive('users-list', [{'username': 'untagged'}]);
    expect(session.users, isEmpty); expect(session.queue, isEmpty); expect(session.chat, isEmpty);
    socket.receive('queue-state', envelope('A', 3, ['fresh']));
    expect(session.queue, ['fresh']);
    expect(session.decodeRoomEvent(socket, envelope('B', 3, {})), isNull);
    socket.receive('playback-command', envelope('A', 3, {'revision': 71, 'isPlaying': false}));
    expect(session.playback['revision'], 71);
    expect(session.roomGeneration, 3);
    socket = TestSocket()..local = false;
    session.bindSocketForTesting(socket);
    await login();
    expect(session.roomEventEnvelopeEnabled, isFalse);
    expect(session.roomGeneration, isNull);
    socket.receive('queue-state', ['legacy']);
    expect(session.queue, ['legacy']);
  });

  test('new sessions block legacy upstream probes and credential payloads', () async {
    await login();
    final before = socket.sent.length;
    session.quarkBase = 'http://127.0.0.1:1';
    expect(await session.quarkLogin(username: 'synthetic', password: 'synthetic'), isFalse);
    expect(await session.findMediaPrefix('synthetic'), isEmpty);
    await session.probeQuarkMountRoot();
    expect((await session.openlistConfigSet(baseUrl: 'http://127.0.0.1:1', username: 'synthetic', password: 'synthetic'))['success'], isFalse);
    expect(socket.sent.length, before);
  });

  test('room and registration codes retain separate explicit API payloads', () async {
    socket.envelope = true;
    await login();
    await session.requestRegistrationCode(username: 'synthetic', email: 'synthetic@example.invalid');
    expect(socket.sent.last.$1, 'registration-email-code-request');
    await session.registerAccount(username: 'synthetic', email: 'synthetic@example.invalid',
      password: 'synthetic', emailVerificationCode: '12345678', registrationCode: 'register-only');
    expect(socket.sent.last.$1, 'user-register');
    expect(socket.sent.last.$2['inviteCode'], 'register-only');
    await session.joinRoomByCode('join-only');
    final joining = socket.sent.lastWhere((e) => e.$1 == 'room-switch').$2 as Map;
    expect(joining['inviteCode'], 'join-only');
    expect(joining.containsKey('roomId'), isFalse);
    expect(joining['generation'], 1);
    await session.createRoom(roomName: 'synthetic', inviteCode: 'create-only', roomType: 'couple');
    final creating = socket.sent.lastWhere((e) => e.$1 == 'room-create').$2 as Map;
    expect(creating['inviteCode'], 'create-only'); expect(creating['roomType'], 'couple');
    await session.shareRoom(); expect(socket.sent.last.$1, 'room-share');
  });

  test('modern live flag follows authenticated membership and legacy descriptors survive', () async {
    socket.envelope = true;
    await login();
    session.playback = {'fileId': 'synthetic-uuid', 'isLive': true};
    expect(session.isLivePlayback, isTrue);
    session.playback = {'fileId': 'synthetic-vod', 'isLive': false};
    expect(session.isLivePlayback, isFalse);
    session.playback = {'fileId': '', 'isLive': true};
    expect(session.isLivePlayback, isFalse);
    session.playback = {'fileId': 'synthetic-uuid', 'isLive': true};
    await session.switchRoom('B');
    expect(session.isLivePlayback, isFalse);
    session.playback = {'fileId': 'synthetic-uuid', 'isLive': true};
    socket.connected = false;
    expect(session.isLivePlayback, isFalse);
    socket = TestSocket()..local = false;
    session.bindSocketForTesting(socket);
    await login();
    session.playback = {'fileId': 'live://bilibili/123'};
    expect(session.isLivePlayback, isTrue);
  });

  test('negotiated transitions send source generation without replacing target room', () async {
    socket.envelope = true;
    await login();
    await session.switchRoom('B');
    final switching = socket.sent.lastWhere((entry) => entry.$1 == 'room-switch').$2 as Map;
    expect(switching['roomId'], 'B');
    expect(switching['generation'], 1);
    await session.createRoom(customRoomId: 'SYNTHETIC', roomName: 'synthetic');
    final creating = socket.sent.lastWhere((entry) => entry.$1 == 'room-create').$2 as Map;
    expect(creating['roomId'], 'B');
    expect(creating['generation'], 2);
    expect(creating['customRoomId'], 'SYNTHETIC');
  });

  test('vote/rate payloads are bound and active vote survives retired decisions', () async {
    socket.envelope = true;
    socket.omitEnvelopeOnSwitch = true;
    await login();
    await session.switchRoom('B');
    expect(session.roomEventEnvelopeEnabled, isTrue);
    await session.proposeSelection('candidate', selectionVersion: 2, operationId: 'proposal');
    var sent = socket.sent.last;
    expect(sent.$1, 'selection-vote-start');
    expect(sent.$2['roomId'], 'B'); expect(sent.$2['generation'], 2);
    await session.castSelectionVote('vote', selectionVersion: 2, operationId: 'cast', agree: false);
    expect(socket.sent.last.$2['choice'], 'reject');
    await session.startTemporaryRate(2, operationId: 'start');
    expect(socket.sent.last.$2['action'], 'rate-start');
    await session.restoreTemporaryRate('start', operationId: 'end');
    expect(socket.sent.last.$2['startOperationId'], 'start');
    final id = session.newOperationId();
    expect(id.length, 32); expect(session.newOperationId(), isNot(id));
    void vote(String type, String id) => socket.receive('selection-vote', {
      'roomId': 'B', 'generation': 2, 'payload': {'type': type, 'voteId': id}});
    vote('vote-started', 'new'); vote('vote-decided', 'old');
    expect(session.roomState['activeVote']['voteId'], 'new');
    vote('vote-decided', 'new'); expect(session.roomState['activeVote'], isNull);
    socket.receive('playback-state', {'roomId': 'B', 'generation': 2, 'payload': {'revision': 10}});
    socket.receive('playback-command', {'roomId': 'B', 'generation': 2, 'payload': {'revision': 9}});
    expect(session.playback['revision'], 10);
    final count = socket.sent.length;
    expect((await session.selectFile('candidate'))['success'], isFalse);
    expect((await session.remoteNext())['success'], isFalse);
    expect(socket.sent.length, count);
  });

  test('TMDB access stays with the owner and the membership that opened the form', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      session.baseUrl = 'http://127.0.0.1:${server.port}';
      socket.envelope = true;
      socket.sourceV2 = true;
      await login();
      final key = session.tmdbKeyAccess();
      final started = Completer<void>(), release = Completer<void>();
      var count = 0;
      server.listen((request) async {
        count++;
        expect(request.uri.path, '/api/source-v2/tmdb-key');
        expect(request.uri.query, isEmpty);
        expect(request.headers.value('authorization'), 'Bearer synthetic-session');
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(body, {'roomId':'A','generation':1,'op':'lookup','type':'movie','id':'12'});
        started.complete();
        await release.future;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'success':true,'items':[]}));
        await request.response.close();
      });
      final pending = key({'op':'lookup','type':'movie','id':'12'});
      await started.future.timeout(const Duration(seconds:3));
      await session.switchRoom('B');
      await session.switchRoom('A');
      release.complete();
      expect(await pending, {'success':false,'code':'STALE_REQUEST'});
      expect((await key({'op':'save','key':'synthetic'}))['code'],'STALE_REQUEST');
      session.me = {'username':'manager'};
      expect((await session.sourceV2Post('tmdb-key',body:{'op':'read'}))['code'],'FORBIDDEN');
      expect(count,1);
    }, LoopbackHttpOverrides());
  });

  test('source POST binds bearer, blocks redirects, preserves safe codes and rejects late results', () async {
    await HttpOverrides.runWithHttpOverrides(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    session.baseUrl = 'http://127.0.0.1:${server.port}';
    socket.envelope = true; socket.sourceV2 = true;
    await login();
    final requested = Completer<void>(); final release = Completer<void>();
    var requests = 0;
    server.listen((request) async {
      requests++;
      expect(request.headers.value('authorization'), 'Bearer synthetic-session');
      expect(request.headers.value('cookie'), isNull);
      final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
      expect(body['roomId'], 'A'); expect(body['generation'], 1);
      if (body['resourceId'] == 'unsigned') {
        request.response.statusCode = 400;
      } else if (request.uri.path.endsWith('/resolve')) {
        requested.complete(); await release.future;
      } else if (request.uri.path.endsWith('/probe')) {
        request.response.statusCode = 302;
        request.response.headers.set('location', '/must-not-follow');
      } else {
        request.response.statusCode = 403;
      }
      request.response.headers.contentType = ContentType.json;
      final code = body['resourceId'] == 'unsigned'
          ? 'OPENLIST_SIGNING_NOT_CONFIGURED'
          : request.uri.path.endsWith('/room-drive')
              ? 'QUARK_DEVICE_LIMIT' : 'FORBIDDEN';
      request.response.write(jsonEncode({'success': false, 'code': code, 'error': 'private-url'}));
      await request.response.close();
    });
    expect((await session.sourceV2Post('list'))['code'], 'FORBIDDEN');
    expect((await session.sourceV2Post('probe'))['code'], 'FORBIDDEN');
    expect(await session.sourceV2Post('room-drive', body: {'action': 'confirm'}),
        {'success': false, 'code': 'QUARK_DEVICE_LIMIT'});
    expect(await session.sourceV2Post('resolve', body: {'resourceId': 'unsigned'}),
        {'success': false, 'code': 'OPENLIST_SIGNING_NOT_CONFIGURED'});
    expect(requests, 4);
    final pending = session.sourceV2Post('resolve', body: {'resourceId': 'synthetic'});
    await requested.future;
    await session.switchRoom('B'); release.complete();
    expect((await pending)['code'], 'STALE_REQUEST');
    session.baseUrl = 'http://remote.invalid';
    expect((await session.sourceV2Post('configure'))['code'], 'FORBIDDEN');
    expect(requests, 5);
    }, LoopbackHttpOverrides());
  });

  test('cache bridge missing retains memory; disk names and content exclude secrets', () async {
    final root = await Directory.systemTemp.createTemp('synthetic_chat_');
    addTearDown(() => root.delete(recursive: true));
    final store = LocalRoomChat(() async => root.path);
    final key = LocalRoomChat.identity('http://test.invalid', '../alice', 'A');
    await store.write(key, [{'id': '1', 'text': 'hello', 'token': 'private',
      'imageUrl': 'https://media.invalid/?token=private'}]);
    final file = root.listSync().whereType<File>().single;
    expect(file.path, isNot(contains('alice')));
    expect(await file.readAsString(), isNot(contains('private')));
    expect((await LocalRoomChat(() async => root.path).read(key)).single['text'], 'hello');
    expect(await store.read(LocalRoomChat.identity('http://test.invalid', 'bob', 'A')), isEmpty);
    final memory = LocalRoomChat(() async => null);
    await memory.write(key, [{'text': 'retained'}]);
    expect((await memory.read(key)).single['text'], 'retained');
    expect(LocalRoomChat.safeMessage({'text': 'https://m.invalid/?auth_key=private'}), isEmpty);
  });

  test('late HTTP files cannot return after A B A', () async {
    await login();
    final requested = Completer<void>();
    final release = Completer<void>();
    final d = Dio(BaseOptions(baseUrl: session.baseUrl));
    session.dio = d;
    d.interceptors.add(InterceptorsWrapper(onRequest: (options, handler) async {
      if (!requested.isCompleted) {
        requested.complete();
        await release.future;
        handler.resolve(Response(requestOptions: options, data: [{'id': 'stale'}]));
      } else {
        handler.resolve(Response(requestOptions: options, data: <dynamic>[]));
      }
    }));
    final loading = session.loadFiles();
    await requested.future;
    await session.switchRoom('B'); await session.switchRoom('A');
    release.complete(); await loading;
    expect(session.files, isEmpty);
    d.close(force: true);
  });

  test('latest same socket switch wins even when old ACK arrives last', () async {
    await login(); socket.hold = true;
    final b = session.switchRoom('B');
    final a = session.switchRoom('A');
    socket.pending[1]({'success': true, 'chatHistoryMode': 'local',
      'generation': 3, 'room': {'id': 'A', 'chat': []}});
    await a;
    socket.pending[0]({'success': true, 'chatHistoryMode': 'local',
      'generation': 2, 'room': {'id': 'B', 'chat': []}});
    expect((await b)['success'], isFalse);
    expect(session.roomState['id'], 'A');
    socket.receive('chat-message', message('stale-generation', 'A', generation: 1));
    expect(session.chat, isEmpty);
  });

  test('last room is scoped to account and server, no arbitrary fallback', () async {
    await session.loadPrefs();
    session.baseUrl = 'http://one.test';
    await login();
    await session.switchRoom('B');
    session.onlineRooms = [{'id': 'PRIVATE', 'owner': 'someone'}];
    expect(session.pickFallbackRoom(preferUsername: 'alice'), 'B');
    expect(session.pickFallbackRoom(preferUsername: 'bob'), isEmpty);
    session.baseUrl = 'http://two.test';
    expect(session.pickFallbackRoom(preferUsername: 'alice'), isEmpty);
  });

  test('blank login room stays blank even when local last room is password protected', () async {
    await session.loadPrefs();
    session.baseUrl = 'http://one.test';
    await login();
    await session.switchRoom('PASSWORDROOM');
    await login();
    final sent = socket.sent.lastWhere((e) => e.$1 == 'user-login').$2 as Map;
    expect(sent['roomId'], '');
  });

  test('room-state before switch ACK is ignored and logout clears membership', () async {
    await login(); socket.receive('chat-message', message('a', 'A'));
    socket.hold = true;
    final switched = session.switchRoom('B');
    socket.receive('room-state', {'id': 'B', 'chat': []});
    socket.receive('chat-message', message('late', 'A'));
    expect(session.roomState['id'], 'A');
    socket.pending.single({'success': true, 'chatHistoryMode': 'local',
      'generation': 2, 'room': {'id': 'B', 'chat': []}});
    await switched; await flush();
    expect(session.roomState['id'], 'B'); expect(session.chat, isEmpty);
    session.sessionToken = 'synthetic-token';
    await session.logout();
    expect(session.roomState, isEmpty); expect(session.danmaku, isEmpty);
    expect(session.sessionToken, isNull); expect(session.socket, isNull);
  });

  test('room protection follows the setting, authentication and logout', () async {
    const channel = MethodChannel('top.syncwe.sw_app/device');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <bool>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setRoomProtection') calls.add(call.arguments as bool);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await login();
    expect(calls.last, true);
    session.setBackgroundConnectionProtection(false);
    await session.switchRoom('B');
    expect(calls.last, false);
    session.setBackgroundConnectionProtection(true);
    await flush();
    expect(calls.last, true);
    await session.logout();
    await flush();
    expect(calls.last, false);
    final count = socket.sent.length;
    await session.ensureConnected();
    expect(socket.sent.length, count);
  });

  test('returning to the background while probing does not restart a session', () async {
    await login();
    socket.hold = true;
    final check = session.ensureConnected();
    await flush();
    session.reportForeground(false);
    socket.hold = false;
    socket.pending.single({'success': false});
    await check;
    expect(socket.sent.where((x) => x.$1 == 'session-resume'), isEmpty);
  });

  test('native directory contract is optional and never falls back to preferences', () async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('top.syncwe.sw_app/device'), (call) async { calls.add(call.method); return null; });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(const MethodChannel('top.syncwe.sw_app/device'), null));
    await login(); socket.receive('chat-message', message('a', 'A')); await flush();
    expect(calls, contains('getChatNoBackupDir'));
  });
}
