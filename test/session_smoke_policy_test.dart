import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/main.dart' show RootGate;
import 'package:sw_app/screens/home.dart';
import 'package:sw_app/screens/login.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/session.dart';
import 'package:sw_app/smoke_config.dart';

import 'session_local_chat_test.dart' show TestSocket;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<AppSession> coldStart() async {
    final session = AppSession.forTesting();
    await session.loadPrefs();
    return session;
  }

  Future<AppSession> signIn({bool remember = true}) async {
    SharedPreferences.setMockInitialValues({});
    final session = await coldStart();
    await session.rememberServer(kSmokeServerUrl);
    await session.setRememberAccount(remember);
    session.bindSocketForTesting(TestSocket());
    await session.login(username: 'alice', password: 'synthetic');
    await session.currentHistoryReady;
    return session;
  }

  test('持续保护默认关闭，仅小测可选，跟随房间、总开关和退出登录', () async {
    const channel = MethodChannel('top.syncwe.sw_app/device');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <Object?>[];
    var prompts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setRoomProtection') calls.add(call.arguments);
      if (call.method == 'requestRoomNotifications') prompts++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final session = await signIn();
    expect(session.persistentRoomConnection, isFalse);
    expect(calls, [true]);
    session.setPersistentRoomConnection(true);
    await session.switchRoom('B');
    expect(session.persistentRoomConnection, kSmokeBuild);
    expect(calls, [true, if (kSmokeBuild) 'persistent']);
    expect(prompts, kSmokeBuild ? 1 : 0);
    await session.logout();
    expect(calls.last, false);
    final count = calls.length;
    final next = await coldStart();
    expect(next.persistentRoomConnection, kSmokeBuild);
    expect(calls, hasLength(count));
    await next.rememberServer(kSmokeServerUrl);
    next.bindSocketForTesting(TestSocket());
    await next.login(username: 'alice', password: 'synthetic');
    expect(calls.last, kSmokeBuild ? 'persistent' : true);
    expect(prompts, kSmokeBuild ? 1 : 0);
    next.setPersistentRoomConnection(false);
    expect(calls.last, true);
    next.setPersistentRoomConnection(true);
    next.setBackgroundConnectionProtection(false);
    expect(next.persistentRoomConnection, isFalse);
    expect(calls.last, false);
    next.setPersistentRoomConnection(true);
    expect(next.persistentRoomConnection, isFalse);
    next.setBackgroundConnectionProtection(true);
    expect(calls.last, true);
    expect((await coldStart()).persistentRoomConnection, isFalse);
    await next.logout();
  });

  test('已登录会话在恢复时失效会撤销持续保护', () async {
    if (!kSmokeBuild) return;
    const channel = MethodChannel('top.syncwe.sw_app/device');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'setRoomProtection') calls.add(call.arguments);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final session = await signIn();
    session.setPersistentRoomConnection(true);
    final socket = session.socket! as TestSocket;
    socket.hold = true;
    final check = session.ensureConnected();
    socket.pending.removeAt(0)({'success': false});
    await Future<void>.delayed(Duration.zero);
    expect(socket.sent.last.$1, 'session-resume');
    socket.pending.single({'success': false, 'code': 'SESSION_EXPIRED'});
    await check;
    expect(calls, [true, 'persistent', false]);
    expect(session.sessionExpired, isTrue);
    expect(session.roomGeneration, isNull);
    final count = socket.sent.length;
    await session.maintainConnection();
    expect(socket.sent, hasLength(count));
  });

  test('后台仅在持续保护时检查，保持后台状态，健康会话不补登', () async {
    final session = await signIn();
    final socket = session.socket! as TestSocket;
    session.reportForeground(false);
    socket.sent.clear();
    await session.maintainConnection();
    expect(socket.sent, isEmpty);
    session.setPersistentRoomConnection(true);
    socket.hold = true;
    final first = session.maintainConnection();
    final second = session.maintainConnection();
    if (kSmokeBuild) {
      expect(socket.pending, hasLength(1));
      socket.pending.removeAt(0)({'success': true});
    }
    await Future.wait([first, second]);
    expect(session.isForeground, isFalse);
    expect(socket.sent.where((e) => e.$1 == 'account-action'), hasLength(kSmokeBuild ? 1 : 0));
    expect(socket.sent.where((e) => e.$1.endsWith('login') || e.$1 == 'session-resume'), isEmpty);
    await session.logout();
  });

  test(
    'remote smoke remembers the trusted endpoint after process death',
    () async {
      if (!kRemoteSmoke) return;
      final prior = await signIn();
      prior.socket?.dispose();
      final next = await coldStart();
      expect(next.baseUrl, kSmokeServerUrl);
      expect(next.savedPassword, isEmpty);
      expect(next.sessionToken, isNull);
      expect(next.recents, isEmpty);
      expect(next.me, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('login_pass'), isFalse);
      expect(prefs.containsKey('session_token'), isFalse);
      final socket = TestSocket();
      next.bindSocketForTesting(socket);
      expect(await next.resumeRememberedSession(), isTrue);
      await next.currentHistoryReady;
      expect(next.me['username'], 'alice');
      expect(next.roomState['id'], 'A');
      expect(next.lastRoomId, 'A');
      expect(next.localChatHistory, isTrue);
      expect(socket.sent.where((e) => e.$1 == 'user-login'), isEmpty);
      final payload = socket.sent
          .singleWhere((e) => e.$1 == 'session-resume')
          .$2;
      expect(payload['token'], 'synthetic-session');
      expect(payload.containsKey('password'), isFalse);
      await next.logout();
      expect((await coldStart()).hasRememberedSession, isFalse);
    },
  );

  test(
    'remote smoke never reuses unscoped credentials or an opted-out login',
    () async {
      if (!kRemoteSmoke) return;
      SharedPreferences.setMockInitialValues({
        'server_url': kSmokeServerUrl,
        'baseUrl': kSmokeServerUrl,
        'login_user': 'legacy',
        'login_pass': 'legacy',
        'session_token': 'legacy',
      });
      final old = await coldStart();
      expect(old.hasRememberedSession, isFalse);
      expect(old.savedPassword, isEmpty);
      await signIn(remember: false);
      expect((await coldStart()).hasRememberedSession, isFalse);
      final session = await signIn();
      await session.setRememberAccount(false);
      await session.setRememberAccount(true);
      expect((await coldStart()).hasRememberedSession, isFalse);
    },
  );

  test(
    'remote smoke retries interruptions but discards expired sessions',
    () async {
      if (!kRemoteSmoke) return;
      await signIn();
      final next = await coldStart();
      final socket = TestSocket()..hold = true;
      next.bindSocketForTesting(socket);
      for (final expired in [false, true]) {
        final result = next.resumeRememberedSession();
        socket.pending.removeAt(0)({
          'success': false,
          if (expired) 'error': '登录已失效' else 'code': 'MAINTENANCE',
        });
        expect(await result, isFalse);
        expect(next.me, isEmpty);
        expect((await coldStart()).hasRememberedSession, !expired);
      }
      expect(socket.sent.map((e) => e.$1), [
        'session-resume',
        'session-resume',
      ]);
    },
  );

  test(
    'no foreign restore and no stale room after logout during resume',
    () async {
      if (!kRemoteSmoke) return;
      await signIn();
      final next = await coldStart();
      final socket = TestSocket()..hold = true;
      next.bindSocketForTesting(socket);
      next.baseUrl = 'https://synthetic.invalid';
      expect(await next.resumeRememberedSession(), isFalse);
      expect(socket.sent, isEmpty);
      next.baseUrl = kSmokeServerUrl;
      final result = next.resumeRememberedSession();
      await next.logout();
      socket.pending.single({
        'success': true,
        'user': {'username': 'alice'},
        'room': {'id': 'A'},
        'generation': 1,
        'chatHistoryMode': 'local',
        'token': 'synthetic-session',
      });
      expect(await result, isFalse);
      expect(next.roomState, isEmpty);
      expect(next.me, isEmpty);
      expect((await coldStart()).hasRememberedSession, isFalse);
    },
  );

  testWidgets('remote cold boot opens home directly after server validation', (
    tester,
  ) async {
    if (!kRemoteSmoke) return;
    final session = AppSession.I;
    await tester.runAsync(() async {
      await signIn();
      await session.loadPrefs();
    });
    final socket = TestSocket()..hold = true;
    session.bindSocketForTesting(socket);
    await tester.pumpWidget(const MaterialApp(home: RootGate()));
    await tester.pump();
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.byType(HomeScreen), findsNothing);
    socket.hold = false;
    socket.pending.single({
      'success': true,
      'user': {'username': 'alice'},
      'room': {'id': 'B', 'type': 'ordinary', 'name': '新房间'},
      'generation': 2,
      'chatHistoryMode': 'local',
      'token': 'synthetic-session',
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(LoginScreen), findsNothing);
    expect(session.roomState['id'], 'B');
    expect(socket.sent.where((e) => e.$1 == 'room-switch'), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 3));
    await tester.runAsync(session.logout);
  });

  test('local smoke never reconnects automatically', () async {
    if (!kSmokeBuild || kRemoteSmoke) return;
    await signIn();
    expect((await coldStart()).hasServer, isFalse);
  });
  test(
    'smoke cold start stays disconnected and rejects restored foreign servers',
    () async {
      if (!kSmokeBuild) return;
      SharedPreferences.setMockInitialValues({
        'baseUrl': 'https://synthetic.invalid',
        'server_url': 'https://synthetic.invalid',
        'login_user': 'synthetic',
        'login_pass': 'synthetic',
        'session_token': 'synthetic',
        'quark_base': 'https://synthetic.invalid',
        'quark_token': 'synthetic',
        'recents': ['https://synthetic.invalid'],
      });
      final session = AppSession.forTesting();
      await session.loadPrefs();
      expect(session.hasServer, isFalse);
      expect(session.singleServerOnly, isTrue);
      expect(session.recents, isEmpty);
      expect(session.sessionToken, isNull);
      expect(session.savedPassword, isEmpty);
      expect(session.quarkToken, isNull);
      expect(await session.connectServer('https://synthetic.invalid'), isFalse);
      expect(
        await session.connectTrustedServer('https://synthetic.invalid'),
        isFalse,
      );
      // The isolated preference store is preserved for review, no production store deletion.
      expect(
        (await SharedPreferences.getInstance()).getString('login_user'),
        'synthetic',
      );
    },
  );
}
