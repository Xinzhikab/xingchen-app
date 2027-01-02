import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matcher/expect.dart' as matcher;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:xingchen/artwork_log.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/bilibili/bili_models.dart' show BiliException;
import 'package:xingchen/douyin/douyin_favorite_store.dart';
import 'package:xingchen/remote_diagnostics.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/profile_store.dart';
import 'package:xingchen/room.dart';
import 'package:xingchen/settings_page.dart';
import 'package:xingchen/watch_album.dart';
import 'package:xingchen/watch_history.dart';

class _MemoryVault extends MethodChannel {
  _MemoryVault() : super('test/session');
  String? saved;
  Completer<void>? reading;
  Completer<void>? writing;
  bool failClear = false;
  final calls = <String>[];

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    calls.add(method);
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
        if (failClear) throw PlatformException(code: 'CLEAR_FAILED');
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
    this.withRoom = false,
    this.loginRejected = false,
    this.resumeRejected = false,
  }) : super(io.io(url, options).io, '/', options);
  final String? error;
  final bool signIn;
  final String? resumeUser;
  final bool withRoom, loginRejected, resumeRejected;

  Map<String, Object> get testRoom => withRoom
      ? {
          'roomId': 'WATCH',
          'generation': 2,
          'room': {'ownerUsername': 'alice'},
        }
      : {'roomId': 'LOBBY'};

  @override
  io.Socket connect() {
    if (error == 'fixture-timeout') return this;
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
    if (loginRejected && event == 'user-login') {
      ack!({'success': false, 'code': 'INVALID_CREDENTIALS'});
      return;
    }
    if (resumeRejected && event == 'session-resume') {
      ack!({'success': false, 'code': 'SESSION_EXPIRED'});
      return;
    }
    if (signIn && event == 'user-login') {
      ack!({
        'success': true,
        'username': data['username'],
        'token': 'fixture',
        if (withRoom) ...testRoom,
      });
      return;
    }
    matcher.expect(event, anyOf('session-resume', 'user-logout'));
    matcher.expect(data, isNot(contains('password')));
    ack!({
      'success': true,
      if (event == 'session-resume' && resumeUser != null) ...{
        'username': resumeUser,
        ...testRoom,
      },
    });
  }

  final activities = <dynamic>[];
  @override
  void emit(String event, [dynamic data]) {
    if (event == 'member_activity') {
      activities.add(data);
      return;
    }
    matcher.expect(event, 'client-foreground');
  }

  @override
  void dispose() {
    connected = false;
    clearListeners();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final name in ['xingchen/bili', 'xingchen/douyin']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (_) async => null,
      );
    }
    addTearDown(() {
      for (final name in ['xingchen/bili', 'xingchen/douyin']) {
        messenger.setMockMethodCallHandler(MethodChannel(name), null);
      }
    });
  });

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

  testWidgets('页面动态相同状态去重，断线时只保存最新状态并在恢复后补发', (t) async {
    final sockets = <_TestSocket>[];
    final auth = AuthService.forTest(
      _MemoryVault(),
      socketFactory: (url, options) {
        final socket = _TestSocket(
          url,
          options,
          null,
          signIn: true,
          resumeUser: 'alice',
          withRoom: true,
        );
        sockets.add(socket);
        return socket;
      },
    );
    await auth.login(
      serverUrl: officialPrimaryServer,
      username: 'alice',
      password: 'fixture',
      roomId: 'WATCH',
    );
    sockets.first.emitReserved('users', {
      'members': [
        {'username': 'alice', 'activity': 'home', 'online': true},
      ],
      'offlineMembers': [
        {'username': 'bob'},
      ],
    });
    expect(auth.room.value!.members.single['activity'], 'home');
    expect(auth.room.value!.offlineMembers.single['username'], 'bob');
    auth.reportMemberActivity(MemberActivity.mine);
    auth.reportMemberActivity(MemberActivity.mine);
    auth.reportMemberActivity(MemberActivity.settings);
    expect(sockets.first.activities, [
      {'activity': 'mine'},
      {'activity': 'settings'},
    ]);
    sockets.first
      ..connected = false
      ..emitReserved('disconnect');
    await t.pump();
    auth.reportMemberActivity(MemberActivity.mine);
    auth.reportMemberActivity(MemberActivity.settings);
    await auth.retryNow();
    expect(sockets, hasLength(2));
    expect(sockets.last.activities, [
      {'activity': 'settings'},
    ]);
    auth.reportMemberActivity(MemberActivity.settings);
    expect(sockets.last.activities, hasLength(1));
    await auth.logout();
  });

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

  testWidgets('抖音账号随星辰会话绑定、断线与退登隔离', (tester) async {
    const channel = MethodChannel('xingchen/douyin');
    final messenger = tester.binding.defaultBinaryMessenger;
    final calls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final auth = AuthService.forTest(
      _MemoryVault(),
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    Future<void> signIn(String user) async {
      final result = await auth.login(
        serverUrl: 'https://douyin.example.test',
        username: user,
        password: 'fixture',
      );
      expect(result.success, isTrue);
      await auth.douyinAuth.ready;
      await DouyinFavoriteStore.instance.load(auth.accountScope);
      expect(auth.douyinAuth.available, isTrue);
    }

    await signIn('alice');
    final aliceGeneration = auth.douyinAuth.accountGeneration;
    await signIn('bob');
    expect(auth.douyinAuth.accountGeneration, greaterThan(aliceGeneration));
    expect(
      auth.douyinAuth.apiHeaders(Uri.parse('https://live.douyin.com/')),
      {},
    );
    auth.douyinAuth.detach();
    expect(auth.douyinAuth.available, isFalse);
    await auth.logout();
    expect(auth.douyinAuth.available, isFalse);
    expect(calls, contains('clear'));
    await DouyinFavoriteStore.instance.load(null);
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
    const primary = 'https://watch.xin0703.xyz';
    const alternate = 'https://watch.xzkb0703.xyz';
    const legacy = 'https://xc-smoke.xzkb0703.xyz';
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
          return _TestSocket(
            url,
            options,
            errors.removeAt(0),
            resumeUser: 'alice',
          );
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
    for (final server in [alternate, legacy, 'https://third.example.test']) {
      testWidgets('保存的登录与会话入口迁移 $server', (_) async {
        final expected = server == alternate || server == legacy
            ? primary
            : server;
        SharedPreferences.setMockInitialValues({
          'syncwatch_server_url': server,
          'syncwatch_username': 'alice',
        });
        prepare([null], server: server);
        final saved = await auth.loadSavedLogin();
        expect(saved.server, expected);
        expect(saved.username, 'alice');
        await auth.restore();
        expect(attempts, [expected]);
        expect(auth.adminPage!.origin, expected);
        expect(jsonDecode(vault.saved!)['server'], expected);
        await auth.logout();
      });
    }

    testWidgets('主入口恢复连接超时后切换香港', (tester) async {
      prepare(['fixture-timeout', null]);
      await SharedPreferences.getInstance();
      final pending = auth.restore();
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await pending;
      expect(attempts, [primary, alternate]);
      expect(
        auth.adminPage?.origin,
        alternate,
        reason: NetworkLogController.instance.entries
            .map((e) => e.message)
            .join(' / '),
      );
      expect(
        NetworkLogController.instance.entries.map((e) => e.message),
        contains('切换至备用入口 watch.xzkb0703.xyz'),
      );
      await auth.logout();
    });

    testWidgets('第三方域名连接失败后只重试同一个入口', (tester) async {
      const server = 'https://example.invalid';
      prepare([dns, dns], server: server);
      await auth.restore();
      await tester.pump(const Duration(seconds: 1));
      expect(auth.recovering.value, isTrue);
      await auth.logout();
      auth.retryNow();
      await tester.pump(const Duration(seconds: 31));
      expect(attempts, [server, server]);
      expect(vault.saved, isNull);
    });

    for (final error in [dns, 'Connection refused', 'fixture-timeout']) {
      testWidgets('主动登录遇到建连故障一次降级 $error', (tester) async {
        final urls = <String>[];
        final auth = AuthService.forTest(
          _MemoryVault(),
          socketFactory: (url, options) {
            urls.add(url);
            return _TestSocket(
              url,
              options,
              url == primary ? error : null,
              signIn: true,
            );
          },
        );
        await SharedPreferences.getInstance();
        final pending = auth.login(
          serverUrl: primary,
          username: 'alice',
          password: 'fixture',
        );
        if (error == 'fixture-timeout') {
          await tester.pump();
          await tester.pump(const Duration(seconds: 15));
        }
        expect((await pending).success, isTrue);
        expect(urls, [primary, alternate]);
        expect(auth.adminPage?.origin, alternate);
        expect(
          NetworkLogController.instance.entries.map((e) => e.message),
          contains('切换至备用入口 watch.xzkb0703.xyz'),
        );
        await auth.logout();
      });
    }

    testWidgets('账号拒绝、过期会话和账号注册不进行官方切换', (_) async {
      final urls = <String>[];
      final vault = _MemoryVault()
        ..saved = jsonEncode({'server': primary, 'token': 'fixture'});
      final auth = AuthService.forTest(
        vault,
        socketFactory: (url, options) {
          urls.add(url);
          return _TestSocket(
            url,
            options,
            urls.length >= 3 ? dns : null,
            loginRejected: true,
            resumeRejected: true,
          );
        },
      );
      await auth.restore();
      expect(urls, [primary]);
      expect(auth.signedIn.value, isFalse);
      expect(
        (await auth.login(
          serverUrl: primary,
          username: 'alice',
          password: 'fixture',
        )).success,
        isFalse,
      );
      expect(urls, [primary, primary]);
      await auth.requestRegistrationCode(
        serverUrl: primary,
        username: 'alice',
        email: 'alice@example.invalid',
      );
      const custom = 'https://custom.example.test';
      await auth.login(
        serverUrl: custom,
        username: 'alice',
        password: 'fixture',
      );
      expect(urls, [primary, primary, primary, custom]);
      await auth.logout();
    });

    testWidgets('主备共享既有数据，迁移旧别名记录并保持第三方隔离', (tester) async {
      final canonicalAccount = jsonEncode([alternate, 'alice']);
      final legacyAccount = jsonEncode([legacy, 'alice']);
      final oldCache = jsonEncode([legacy, 'alice', 'WATCH', 'alice']);
      final cache = jsonEncode([alternate, 'alice', 'WATCH', 'alice']);
      const file = {'id': 'episode', 'work': 3, 'episode': 2};
      final history = WatchHistoryStore();
      await history.save(
        legacyAccount,
        WatchHistoryEntry(
          media: WatchMedia.forFile(
            cacheScope: oldCache,
            roomId: 'WATCH',
            file: file,
          )!,
          positionMs: 10000,
          durationMs: 60000,
          watchedAtMs: 15,
          completed: false,
        ),
      );
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'profile.local.v1.$legacyAccount',
        jsonEncode({'displayName': '旧资料'}),
      );
      await prefs.setStringList('library.local.$cache', ['known']);
      await prefs.setStringList('library.local.$oldCache', ['legacy']);
      await prefs.setBool('play.resume.$legacyAccount', false);
      final album = WatchAlbumStore();
      final photo = WatchAlbumPhoto.capture(
        path: '/watch_album/00000000-0000-0000-0000-000000000001.jpg',
        width: 100,
        height: 100,
        title: '片段',
        roomId: 'WATCH',
        positionMs: 100,
      );
      await album.add(legacyAccount, photo);
      const channel = MethodChannel('xingchen/bili');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'read') {
          return jsonEncode({
            'scope': legacyAccount,
            'nickname': '本机账号',
            'values': {'SESSDATA': 'fixture'},
          });
        }
        return null;
      });
      for (final server in [
        primary,
        alternate,
        'https://custom.example.test',
      ]) {
        final auth = AuthService.forTest(
          _MemoryVault(),
          socketFactory: (url, options) =>
              _TestSocket(url, options, null, signIn: true, withRoom: true),
        );
        final result = await auth.login(
          serverUrl: server,
          username: 'alice',
          password: 'fixture',
          roomId: 'WATCH',
        );
        expect(result.success, isTrue);
        final custom = server != primary && server != alternate;
        final account = auth.accountScope!;
        final membership = auth.room.value!;
        final cacheScope = auth.cacheScope(membership)!;
        await auth.biliAuth.ready;
        expect(auth.adminPage?.origin, server);
        expect(
          account,
          custom ? jsonEncode([server, 'alice']) : canonicalAccount,
        );
        expect(
          cacheScope,
          custom ? jsonEncode([server, 'alice', 'WATCH', 'alice']) : cache,
        );
        expect(biliScope(jsonEncode([server, 'alice'])), account);
        expect(auth.biliAuth.isLoggedIn, !custom);
        expect(
          await history.resumeSeconds(account, cacheScope, file),
          custom ? null : 10.0,
        );
        expect(await album.count(account), custom ? 0 : 1);
        expect(await PlaybackPreferences(account).read(), custom);
        final profile = LocalProfileRepository(auth: auth);
        expect(
          (await profile.load(account))?.displayName,
          custom ? null : '旧资料',
        );
        expect(
          await profile.loadFavoriteCount(account, membership),
          custom ? 0 : 2,
        );
        await auth.logout();
      }
      expect(prefs.containsKey('profile.local.v1.$legacyAccount'), isTrue);
      expect(biliScope(jsonEncode([legacy, 'alice'])), canonicalAccount);
    });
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

  test('退出清理失败后重启，先重试且绝不读取旧凭据', () async {
    const marker = 'syncwatch_pending_session_clear';
    final prefs = await SharedPreferences.getInstance();
    final vault = _MemoryVault();
    final auth = AuthService.forTest(
      vault,
      socketFactory: (url, options) =>
          _TestSocket(url, options, null, signIn: true),
    );
    final login = await auth.login(
      serverUrl: 'https://example.invalid',
      username: 'alice',
      password: 'fixture',
      remember: true,
    );
    expect(login.success, isTrue);
    expect(vault.saved, isNotNull);
    expect(prefs.containsKey(marker), isFalse);
    vault.failClear = true;
    await auth.logout();
    expect(auth.signedIn.value, isFalse);
    expect(vault.saved, isNotNull);
    await prefs.reload();
    expect(prefs.getBool(marker), isTrue);

    AuthService restart() => AuthService.forTest(
      vault,
      socketFactory: (_, _) => fail('Old session must never connect'),
    );
    vault.calls.clear();
    final blocked = restart();
    await blocked.restore();
    expect(vault.calls, ['clear']);
    expect(blocked.signedIn.value, isFalse);
    expect(blocked.recovering.value, isFalse);
    expect(blocked.sessionToken, isNull);
    expect(prefs.getBool(marker), isTrue);

    vault.failClear = false;
    vault.calls.clear();
    final cleared = restart();
    await cleared.restore();
    expect(vault.calls, ['clear']);
    expect(vault.saved, isNull);
    await prefs.reload();
    expect(prefs.containsKey(marker), isFalse);
    expect(cleared.signedIn.value, isFalse);
    expect(cleared.recovering.value, isFalse);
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
