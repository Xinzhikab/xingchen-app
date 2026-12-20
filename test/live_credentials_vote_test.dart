import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/screens/live.dart';
import 'package:sw_app/session.dart';

import 'session_local_chat_test.dart' show TestSocket;

void main() {
  final session = AppSession.I;
  late TestSocket socket;
  const info = LiveRoomInfo(
    platform: LivePlatform.bilibili,
    roomId: '123',
    anchorName: 'Synthetic anchor',
    title: 'Synthetic live',
    living: true,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    LiveService.I.favorites = [];
    await LiveService.I.ensureLoaded();
    socket = TestSocket()
      ..envelope = true
      ..sourceV2 = true;
    session.baseUrl = 'http://synthetic.invalid';
    session.bindSocketForTesting(socket);
    await session.login(username: 'synthetic', password: 'synthetic');
    session.playback = {'selectionVersion': 0};
  });

  tearDown(() {
    socket.dispose();
    LiveService.I.favorites = [];
  });

  Future<void> showLive(WidgetTester tester, {bool candidate = true}) async {
    Widget app() => MaterialApp(
      home: LiveScreen(
        inRoom: true,
        candidateIds: candidate
            ? {'bilibili:123': 'server-candidate'}
            : const {},
      ),
    );
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    LiveService.I.favorites = [info];
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
  }

  testWidgets('authorized live entry uses the shared room resource page', (
    tester,
  ) async {
    await showLive(tester);
    await tester.tap(find.text('房间授权直播'));
    await tester.pumpAndSettle();
    expect(find.text('刷新房间直播'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('new server without a candidate refuses legacy playback', (
    tester,
  ) async {
    await showLive(tester, candidate: false);
    socket.sent.clear();
    await tester.tap(find.text('Synthetic anchor'));
    await tester.pumpAndSettle();
    expect(socket.sent, isEmpty);
    expect(find.textContaining('直播候选尚未由服务器注册'), findsOneWidget);
  });

  testWidgets('new server sends only a selection vote and drops a late ACK', (
    tester,
  ) async {
    await showLive(tester);
    socket.sent.clear();
    socket.hold = true;
    await tester.tap(find.text('Synthetic anchor'));
    await tester.pump();
    expect(socket.sent.map((event) => event.$1), ['selection-vote-start']);
    final payload = socket.sent.single.$2 as Map;
    expect(payload['candidateId'], 'server-candidate');
    expect(payload['selectionVersion'], 0);
    expect(payload.containsKey('url'), isFalse);
    expect(payload.containsKey('quarkPath'), isFalse);
    final ack = socket.pending.removeLast();
    session.roomState = {
      'id': 'B',
      'capabilities': {'sourceV2': true},
    };
    ack({'success': true});
    await tester.pumpAndSettle();
    expect(find.byType(LiveScreen), findsOneWidget);
    expect(find.textContaining('已发起换片投票'), findsNothing);
    expect(find.textContaining('切换失败'), findsNothing);
  });

  testWidgets(
    'sharing UI has no legacy credential entries or automatic clipboard read',
    (tester) async {
      var clipboardReads = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.getData') clipboardReads++;
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await showLive(tester);
      expect(clipboardReads, 0);
      await tester.tap(find.byTooltip('关注与屏蔽词分享'));
      await tester.pumpAndSettle();
      expect(find.text('分享关注与屏蔽词'), findsOneWidget);
      expect(find.textContaining('扫码'), findsNothing);
      expect(find.textContaining('Cookie'), findsNothing);
      await tester.tap(find.text('导入关注与屏蔽词'));
      await tester.pumpAndSettle();
      expect(clipboardReads, 0);
      expect(find.text('导入伴侣分享口令'), findsOneWidget);
    },
  );

  test(
    'async scope rejects changed account, token, room and resolver generation',
    () {
      session.roomState = {'id': 'A'};
      session.me = {'username': 'one'};
      final scope = LiveRoomRequestScope(session);
      expect(scope.isCurrent(session), isTrue);
      session.roomState = {'id': 'B'};
      expect(scope.isCurrent(session), isFalse);
      session.roomState = {'id': 'A'};
      session.me = {'username': 'two'};
      expect(scope.isCurrent(session), isFalse);
      session.me = {'username': 'one'};
      session.sessionToken = 'different';
      expect(scope.isCurrent(session), isFalse);
    },
  );
}
