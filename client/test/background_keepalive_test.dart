import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/background_keepalive.dart';
import 'package:xingchen/room.dart';

const _channel = MethodChannel('xingchen/background_keepalive');
const _vault = MethodChannel('test/keepalive_vault');

class _Socket extends io.Socket {
  _Socket(String url, Map<String, dynamic> options, this.generation)
    : super(io.io(url, options).io, '/', options);

  final int generation;
  bool disposed = false;
  bool holdResume = false;
  Function? pendingResume;
  Function? pendingProbe;
  int probes = 0;
  final presence = <bool>[];
  final activities = <String>[];

  @override
  io.Socket connect() {
    connected = true;
    emitReserved('connect');
    return this;
  }

  void disconnectFromServer() {
    connected = false;
    emitReserved('disconnect', 'transport close');
  }

  Map<String, dynamic> get roomSnapshot => {
    'success': true,
    'token': 'fixture',
    'roomState': {'id': 'TESTROOM'},
    'generation': generation,
  };

  @override
  void emitWithAck(
    String event,
    dynamic data, {
    Function? ack,
    bool binary = false,
  }) {
    switch (event) {
      case 'user-login':
        ack!(roomSnapshot);
      case 'session-resume':
        if (holdResume) {
          pendingResume = ack;
        } else {
          ack!(roomSnapshot);
        }
      case 'feedback':
        expect(data['op'], 'list');
        probes++;
        pendingProbe = ack;
      case 'member_activity':
        activities.add(data['activity'] as String);
      case 'client-foreground':
        presence.add(data['foreground'] as bool);
      case 'user-logout':
        ack!({'success': true});
      default:
        fail('Unexpected event: $event');
    }
  }

  @override
  void dispose() {
    disposed = true;
    connected = false;
    clearListeners();
  }
}

Future<void> _network(bool usable) => _event('networkChanged', usable);

Future<void> _event(String method, Object data) async {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  await messenger.handlePlatformMessage(
    _channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, data)),
    (_) {},
  );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late AuthService auth;
  late BackgroundKeepAlive bridge;
  late Map<String, Object?> snapshot;
  late String exitReason;
  Completer<Object?>? pendingSnapshot;
  const loginCalls = ['watchNetwork', 'getStatus', 'lastExitReason', 'start'];
  late List<_Socket> sockets;
  late List<bool> predecessorDisposed;
  late List<String> nativeCalls;
  late DateTime now;
  late bool holdNextResume;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    sockets = [];
    predecessorDisposed = [];
    nativeCalls = [];
    snapshot = {
      'running': false,
      'promoted': false,
      'userPaused': false,
      'notificationsEnabled': false,
      'ignoringBatteryOptimizations': false,
    };
    exitReason = 'REASON_LOW_MEMORY';
    pendingSnapshot = null;
    bridge = BackgroundKeepAlive(_channel);
    holdNextResume = false;
    now = DateTime.utc(2026, 12, 29);
    NetworkLogController.instance.clear();
    final messenger = binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_vault, (_) async => null);
    for (final name in ['xingchen/bili', 'xingchen/douyin']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (_) async => null);
    }
    messenger.setMockMethodCallHandler(_channel, (call) async {
      nativeCalls.add(call.method);
      switch (call.method) {
        case 'lastExitReason':
          return exitReason;
        case 'getStatus':
          return pendingSnapshot?.future ?? snapshot;
        case 'pause':
          snapshot.addAll({
            'running': false,
            'promoted': false,
            'userPaused': true,
          });
        case 'resume':
          snapshot.addAll({
            'running': true,
            'promoted': true,
            'userPaused': false,
          });
      }
      return call.method != 'isIgnoringBatteryOptimizations';
    });
    auth = AuthService.forTest(
      _vault,
      keepAlive: bridge,
      now: () => now,
      socketFactory: (url, options) {
        final socket = _Socket(url, options, sockets.length + 1)
          ..holdResume = holdNextResume;
        holdNextResume = false;
        if (sockets.isNotEmpty) predecessorDisposed.add(sockets.last.disposed);
        sockets.add(socket);
        return socket;
      },
    );
  });

  tearDown(() async {
    await auth.logout();
    expect(predecessorDisposed, everyElement(isTrue));
  });

  Future<void> login(WidgetTester tester) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final result = await auth.login(
      serverUrl: 'https://keepalive.invalid',
      username: 'test',
      password: 'fixture',
      roomId: 'TESTROOM',
    );
    expect(result.success, isTrue);
    await tester.pump();
    expect(nativeCalls, loginCalls);
    await _network(true);
  }

  testWidgets('连接保持时每次回前台只补发最新页面动态一次', (tester) async {
    await login(tester);
    auth.reportMemberActivity(MemberActivity.mine);
    auth.reportMemberActivity(MemberActivity.settings);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    auth.reportMemberActivity(MemberActivity.settings);
    expect(sockets.single.activities, ['mine', 'settings', 'settings']);
  });

  testWidgets('前台与网络并发唤醒仅恢复一次，取消既有退避', (tester) async {
    await login(tester);
    final original = sockets.single;
    holdNextResume = true;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(original.presence.last, isFalse);
    original.disconnectFromServer();
    await tester.pump();
    expect(auth.recovering.value, isTrue);

    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _network(true);
    await auth.retryNow();
    await tester.pump(const Duration(seconds: 1));
    expect(sockets, hasLength(2));
    expect(auth.recovering.value, isTrue);
    sockets.last.pendingResume!(sockets.last.roomSnapshot);
    await tester.pump();
    expect(auth.recovering.value, isFalse);
    expect(auth.room.value?.id, 'TESTROOM');
    expect(auth.room.value?.data['generation'], 2);
    expect(sockets.last.presence.last, isTrue);
    await auth.logout();
  });

  testWidgets('半开连接合并探活，2.5 秒超时后重建并恢复房间', (tester) async {
    await login(tester);
    final original = sockets.single;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 1));
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _network(true);
    expect(original.probes, 1);
    await tester.pump(const Duration(milliseconds: 2499));
    expect(sockets, hasLength(1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(sockets, hasLength(2));
    expect(auth.room.value?.data['generation'], 2);
    expect(auth.recovering.value, isFalse);
    original.pendingProbe!({'success': true});
    expect(sockets.last.probes, 0);
    await auth.logout();
  });

  testWidgets('实际心跳刷新前台探活门槛，切网仍验证双向回包', (tester) async {
    await login(tester);
    final original = sockets.single;
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    now = now.add(const Duration(minutes: 1));
    original.io.emitReserved('ping');
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(original.probes, 0);
    await _network(true);
    expect(original.probes, 1);
    original.pendingProbe!({'success': false});
    await tester.pump(const Duration(seconds: 3));
    expect(sockets, hasLength(1));
    expect(original.presence.last, isTrue);
    await auth.logout();
  });

  testWidgets('断网期间不拨号，后台恢复网络立即重连', (tester) async {
    await login(tester);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await _network(false);
    await tester.pump(const Duration(seconds: 31));
    expect(sockets, hasLength(1));
    expect(sockets.single.disposed, isTrue);
    await _network(true);
    await tester.pump();
    expect(sockets, hasLength(2));
    expect(sockets.last.presence.last, isFalse);
    await auth.logout();
  });

  testWidgets('登出停止保活并撤销在途探活和晚到回调', (tester) async {
    await login(tester);
    final socket = sockets.single;
    await _network(true);
    expect(socket.probes, 1);
    await auth.logout();
    await auth.logout();
    expect(nativeCalls, [...loginCalls, 'stop']);
    socket.pendingProbe!({'success': true});
    await _network(true);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 1));
    expect(sockets, hasLength(1));
    expect(socket.disposed, isTrue);
    expect(auth.signedIn.value, isFalse);
    expect(auth.recovering.value, isFalse);
    expect(auth.room.value, isNull);
  });

  testWidgets('登出取消退避和进行中的恢复请求', (tester) async {
    await login(tester);
    sockets.single.disconnectFromServer();
    await tester.pump();
    expect(auth.recovering.value, isTrue);
    holdNextResume = true;
    await _network(true);
    await tester.pump();
    final reconnect = sockets.last;
    expect(reconnect.pendingResume, isNotNull);
    await auth.logout();
    reconnect.pendingResume!(reconnect.roomSnapshot);
    await tester.pump(const Duration(minutes: 1));
    expect(sockets, hasLength(2));
    expect(reconnect.disposed, isTrue);
    expect(auth.room.value, isNull);
    expect(nativeCalls.last, 'stop');
  });

  testWidgets('退避期间登出，旧定时器无法重新拨号', (tester) async {
    await login(tester);
    sockets.single.disconnectFromServer();
    await tester.pump();
    expect(auth.recovering.value, isTrue);
    await auth.logout();
    await tester.pump(const Duration(seconds: 31));
    expect(nativeCalls, [...loginCalls, 'stop']);
    expect(sockets, hasLength(1));
    expect(auth.recovering.value, isFalse);
  });

  testWidgets('只在提升成功后标记为运行，并按状态变化记录诊断', (tester) async {
    await login(tester);
    expect(bridge.status.value.active, isFalse);
    snapshot['running'] = true;
    await _event('stateChanged', snapshot);
    expect(bridge.status.value.serviceRunning, isTrue);
    expect(bridge.status.value.active, isFalse);
    snapshot['promoted'] = true;
    await _event('stateChanged', snapshot);
    await bridge.refresh();
    expect(bridge.status.value.active, isTrue);
    snapshot.addAll({
      'running': false,
      'promoted': false,
      'lastFailure': 'backgroundStartRestricted',
    });
    await _event('stateChanged', snapshot);
    expect(bridge.status.value.lastFailure, 'backgroundStartRestricted');
    final messages = NetworkLogController.instance.entries.map(
      (entry) => entry.message,
    );
    for (final marker in [
      'REASON_LOW_MEMORY',
      '已提升',
      'backgroundStartRestricted',
      '电池优化豁免未开启',
    ]) {
      expect(
        messages.where((message) => message.contains(marker)),
        hasLength(1),
      );
    }
    await auth.logout();
  });

  testWidgets('通知停止保留会话，晚到查询、回调和收起通知栏都不能拉起，回前台恢复', (tester) async {
    await login(tester);
    pendingSnapshot = Completer<Object?>();
    final stale = bridge.refresh();
    snapshot['userPaused'] = true;
    await _event('stateChanged', snapshot);
    pendingSnapshot!.complete({
      ...snapshot,
      'running': true,
      'promoted': true,
      'userPaused': false,
    });
    pendingSnapshot = null;
    await stale;
    expect(bridge.status.value.userPaused, isTrue);
    expect(auth.signedIn.value, isTrue);
    expect(auth.room.value?.id, 'TESTROOM');
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await bridge.start();
    sockets.single.disconnectFromServer();
    await tester.pump();
    await _network(true);
    await tester.pump();
    expect(sockets, hasLength(2));
    expect(nativeCalls.where((m) => m == 'start'), hasLength(1));
    expect(nativeCalls, isNot(contains('resume')));
    expect(nativeCalls, isNot(contains('stop')));
    expect(bridge.status.value.userPaused, isTrue);
    expect(
      NetworkLogController.instance.entries.any(
        (e) => e.message.contains('手动暂停'),
      ),
      isTrue,
    );
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    snapshot.addAll({
      'notificationsEnabled': true,
      'ignoringBatteryOptimizations': true,
    });
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(bridge.status.value.active, isTrue);
    expect(bridge.status.value.notificationsEnabled, isTrue);
    expect(bridge.status.value.ignoringBatteryOptimizations, isTrue);
    expect(nativeCalls.where((m) => m == 'resume'), hasLength(1));
    expect(nativeCalls.where((m) => m == 'lastExitReason'), hasLength(1));
    await auth.logout();
  });

  testWidgets('登出丢弃在途状态快照及后续原生事件', (tester) async {
    await login(tester);
    pendingSnapshot = Completer<Object?>();
    final request = bridge.refresh();
    await auth.logout();
    snapshot.addAll({'running': true, 'promoted': true});
    pendingSnapshot!.complete(snapshot);
    await request;
    await _event('stateChanged', snapshot);
    expect(bridge.status.value.active, isFalse);
    expect(bridge.status.value.notificationsEnabled, isNull);
    expect(await bridge.setEnabled(true), isFalse);
    expect(nativeCalls.last, 'stop');
  });

  testWidgets('非白名单退出原因与异常细节不会进入状态或日志', (tester) async {
    exitReason = 'REASON_CRASH private details';
    snapshot['lastFailure'] = 'securityException private details';
    await login(tester);
    expect(bridge.status.value.lastFailure, isNull);
    expect(
      NetworkLogController.instance.entries.any(
        (e) => e.message.contains('private'),
      ),
      isFalse,
    );
    await auth.logout();
  });

  testWidgets('电池优化查询与设置入口只按调用执行', (_) async {
    final bridge = BackgroundKeepAlive(_channel);
    expect(await bridge.isIgnoringBatteryOptimizations(), isFalse);
    expect(await bridge.openBatteryOptimizationSettings(), isTrue);
    expect(await bridge.openAppSettings(), isTrue);
    expect(nativeCalls, [
      'isIgnoringBatteryOptimizations',
      'openBatteryOptimizationSettings',
      'openAppSettings',
    ]);
  });
}
