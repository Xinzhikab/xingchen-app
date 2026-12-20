import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sw_app/live_service.dart';
import 'package:sw_app/platform_stream.dart';
import 'package:sw_app/player/live_danmaku_client.dart';
import 'package:sw_app/player/live_shield_sheet.dart';

class _Connection implements LiveDanmakuConnection {
  final controller = StreamController<LiveDanmakuMessage>(sync: true);
  bool closed = false;
  Completer<void>? closeGate;

  @override
  Stream<LiveDanmakuMessage> get messages => controller.stream;

  void send(String text) => controller.add(
    LiveDanmakuMessage(
      sender: 'synthetic',
      text: text,
      color: Colors.white,
      receivedAt: DateTime(2026),
    ),
  );

  @override
  Future<void> close() async {
    closed = true;
    await closeGate?.future;
  }
}

LiveRoomInfo _room(String id) => LiveRoomInfo(
  platform: LivePlatform.bilibili,
  roomId: id,
  title: '',
  anchorName: '',
  living: true,
);

PlatformStreamRequest _request(
  int generation, {
  PlatformContentType type = PlatformContentType.bilibiliLive,
}) => PlatformStreamRequest(
  type: type,
  contentId: 'synthetic',
  roomGeneration: generation,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await LiveDanmakuPrefs.I.ensureLoaded();
  });

  test('platform danmaku defaults on and changes persist', () async {
    final prefs = LiveDanmakuPrefs.I;
    expect(prefs.enabled, isTrue);
    expect(prefs.flyOnScreen, isTrue);
    await prefs.setEnabled(false);
    await prefs.setFlyOnScreen(false);
    final stored = await SharedPreferences.getInstance();
    expect(stored.getBool('live_room_danmaku_enabled_v1'), isFalse);
    expect(stored.getBool('live_room_danmaku_fly_v1'), isFalse);
    await prefs.setEnabled(true);
    await prefs.setFlyOnScreen(true);
  });

  test('A B A clears queued messages and disconnect stops delivery', () async {
    final connections = <_Connection>[];
    final messages = <String>[];
    final client = LiveDanmakuClient(
      onMessage: (message) => messages.add(message.text),
      connector: (_) async {
        final connection = _Connection();
        connections.add(connection);
        return connection;
      },
    );
    await client.connect(_room('A'));
    await Future<void>.delayed(Duration.zero);
    connections.last.send('old A');
    await client.connect(_room('B'));
    await Future<void>.delayed(Duration.zero);
    connections.last.send('old B');
    await client.connect(_room('A'));
    await Future<void>.delayed(Duration.zero);
    connections.last.send('new A');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(messages, ['new A']);
    connections.last.send('after exit');
    await client.disconnect();
    await Future<void>.delayed(const Duration(seconds: 1));
    expect(messages, ['new A']);
    expect(connections.every((connection) => connection.closed), isTrue);
  });

  test('late connection cannot replace the current room', () async {
    final late = Completer<LiveDanmakuConnection>();
    final a = _Connection();
    final b = _Connection();
    final client = LiveDanmakuClient(
      onMessage: (_) {},
      connector: (room) => room.roomId == 'A' ? late.future : Future.value(b),
    );
    await client.connect(_room('A'));
    await client.connect(_room('B'));
    await Future<void>.delayed(Duration.zero);
    late.complete(a);
    await Future<void>.delayed(Duration.zero);
    expect(a.closed, isTrue);
    expect(b.closed, isFalse);
    expect(client.activeKey, 'bilibili:B');
    await client.disconnect();
  });

  test(
    'overlapping cleanup cannot close or revive another connection',
    () async {
      final a = _Connection()..closeGate = Completer<void>();
      final c = _Connection();
      final client = LiveDanmakuClient(
        onMessage: (_) {},
        connector: (room) async => room.roomId == 'A' ? a : c,
      );
      await client.connect(_room('A'));
      await Future<void>.delayed(Duration.zero);
      final switching = client.connect(_room('B'));
      await Future<void>.delayed(Duration.zero);
      await client.connect(_room('C'));
      await Future<void>.delayed(Duration.zero);
      a.closeGate!.complete();
      await switching;
      expect(client.activeKey, 'bilibili:C');
      expect(c.closed, isFalse);
      await client.disconnect();
    },
  );

  test('retry is cancelled on room change', () async {
    final a = _Connection();
    final b = _Connection();
    var attempts = 0;
    final client = LiveDanmakuClient(
      onMessage: (_) {},
      connector: (room) async {
        attempts++;
        return room.roomId == 'A' ? a : b;
      },
    );
    await client.connect(_room('A'));
    await Future<void>.delayed(Duration.zero);
    await a.controller.close();
    await client.connect(_room('B'));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(attempts, 2);
    expect(client.activeKey, 'bilibili:B');
    await client.disconnect();
  });

  test('quality overrides and stable low-delay ordering', () {
    const policy = LivePlaybackPolicy(
      quality: LiveQualityPreference.smooth,
      latency: LiveLatencyPreference.lowDelay,
    );
    expect(policy.requestedQuality(LivePlatform.bilibili, ''), '80');
    expect(policy.requestedQuality(LivePlatform.douyin, ''), 'SD1');
    expect(policy.requestedQuality(LivePlatform.bilibili, '400'), '400');
    const streams = [
      LiveStreamCandidate(url: 'hls', headers: {}, format: 'hls'),
      LiveStreamCandidate(url: 'flv1', headers: {}, format: 'flv'),
      LiveStreamCandidate(url: 'flv2', headers: {}, format: 'flv'),
    ];
    expect(policy.orderStreams(streams).map((stream) => stream.url), [
      'flv1',
      'flv2',
      'hls',
    ]);
    expect(streams.first.url, 'hls');
    expect(const LivePlaybackPolicy().orderStreams(streams), streams);
  });

  testWidgets('settings remain scrollable with a keyboard on a small screen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 560);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 180);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showLiveShieldWordsSheet(context),
              child: const Text('settings'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('settings'));
    await tester.pumpAndSettle();
    expect(find.text('接收平台弹幕'), findsOneWidget);
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.text('接收平台弹幕'))).pop();
    await tester.pumpAndSettle();
  });

  test(
    'platform failures hide upstream details and empty ready results fail',
    () async {
      final resolver = PlatformStreamResolver(
        authorize: (_) async => true,
        adapters: {
          PlatformContentType.bilibiliLive: (_) async =>
              throw StateError('private request header'),
          PlatformContentType.douyinLive: (_) async =>
              PlatformStreamResult(PlatformStreamStatus.ready),
        },
      );
      final failed = await resolver.resolve(_request(0));
      expect(failed.status, PlatformStreamStatus.failed);
      expect(failed.error, isNot(contains('private')));
      expect(
        (await resolver.resolve(
          _request(0, type: PlatformContentType.douyinLive),
        )).status,
        PlatformStreamStatus.failed,
      );
    },
  );

  test('missing local authorization never invokes an adapter', () async {
    var called = false;
    final resolver = PlatformStreamResolver(
      authorize: (_) async => false,
      adapters: {
        PlatformContentType.bilibiliLive: (_) async {
          called = true;
          return PlatformStreamResult(PlatformStreamStatus.ready);
        },
      },
    );
    expect(
      (await resolver.resolve(_request(0))).status,
      PlatformStreamStatus.denied,
    );
    expect(called, isFalse);
    expect(
      (await resolver.resolve(
        _request(0, type: PlatformContentType.bilibiliVideo),
      )).status,
      PlatformStreamStatus.unsupported,
    );
  });

  test(
    'late authorization and late resolution are discarded after invalidation',
    () async {
      final authorization = Completer<bool>();
      final result = Completer<PlatformStreamResult>();
      var calls = 0;
      final resolver = PlatformStreamResolver(
        authorize: (_) => authorization.future,
        adapters: {
          PlatformContentType.bilibiliLive: (_) {
            calls++;
            return result.future;
          },
        },
      );
      final old = resolver.resolve(_request(0));
      resolver.invalidateRoom();
      authorization.complete(true);
      expect((await old).status, PlatformStreamStatus.cancelled);
      expect(calls, 0);
      final current = resolver.resolve(_request(1));
      await Future<void>.delayed(Duration.zero);
      resolver.invalidateRoom();
      result.complete(
        PlatformStreamResult(
          PlatformStreamStatus.ready,
          streams: const [
            LiveStreamCandidate(
              url: 'https://synthetic.invalid/live',
              headers: {},
              format: 'hls',
            ),
          ],
        ),
      );
      expect((await current).status, PlatformStreamStatus.cancelled);
      expect((await resolver.resolve(_request(0))).streams, isEmpty);
    },
  );
}
