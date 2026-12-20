import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/player/video_call_overlay.dart';
import 'package:sw_app/voice.dart';
import 'package:sw_app/voice_session_scope.dart';

VoiceSessionIdentity identity({String room = 'A', String account = 'one',
    String server = 'local', int socket = 1, int? generation = 1,
    bool connected = true, String? connectionId = 'socket-one'}) => (
  server: server, account: account, room: room, socketGeneration: socket,
  connected: connected, generation: generation, connectionId: connectionId,
);

void main() {
  test('A B A membership rejects original signal tasks after returning', () {
    final scope = VoiceSessionScope()..update(identity());
    final original = scope.epoch;
    scope.update(identity(room: 'B', generation: 2));
    expect(scope.isCurrent(original, identity(room: 'B', generation: 2)), isFalse);
    scope.update(identity(generation: 3));
    expect(scope.isCurrent(original, identity(generation: 3)), isFalse);
    expect(scope.isCurrent(scope.epoch, identity(generation: 3)), isTrue);
  });

  test('disconnect, account, server and membership changes cancel callbacks', () {
    for (final next in [identity(connected: false), identity(account: 'two'),
      identity(server: 'other-local'), identity(socket: 2), identity(connectionId: 'reconnected'),
      identity(generation: 2), identity(room: '')]) {
      final scope = VoiceSessionScope()..update(identity());
      final captured = scope.epoch;
      // Reject even before the session notifier gets to VoiceService.bind.
      expect(scope.isCurrent(captured, next), isFalse);
      expect(scope.update(next), isTrue);
      expect(scope.isCurrent(captured, next), isFalse);
    }
  });

  test('unrelated session notifications preserve a live connection', () {
    final scope = VoiceSessionScope()..update(identity());
    final captured = scope.epoch;
    expect(scope.update(identity()), isFalse);
    expect(scope.isCurrent(captured, identity()), isTrue);
    scope.invalidate();
    expect(scope.isCurrent(captured, identity()), isFalse);
  });

  test('legacy servers keep generation absent in outbound payloads', () {
    final scope = VoiceSessionScope()..update(identity(generation: null));
    expect(scope.envelope, {'roomId': 'A'});
    scope.update(identity(generation: 7));
    expect(scope.envelope, {'roomId': 'A', 'generation': 7});
  });

  test('late native acquisition releases its resource exactly once', () async {
    for (final kind in ['microphone', 'camera', 'projection', 'peer']) {
      var live = identity();
      final scope = VoiceSessionScope()..update(live);
      final resource = Completer<String>();
      final released = <String>[];
      final result = scope.acquire<String>(live: () => live,
          create: () => resource.future,
          release: (value) async { released.add(value); });
      live = identity(room: 'B', generation: 2);
      scope.update(live);
      resource.complete(kind);
      expect(await result, isNull);
      expect(released, [kind]);
    }
  });

  test('hangup while permission is pending releases the late microphone', () async {
    final live = identity();
    final scope = VoiceSessionScope()..update(live);
    final permission = Completer<Object>();
    var releases = 0;
    final result = scope.acquire<Object>(live: () => live,
        create: () => permission.future,
        release: (_) async { releases++; });
    scope.invalidate();
    permission.complete(Object());
    expect(await result, isNull);
    expect(releases, 1);
  });

  test('current resource is retained and offline acquisition never starts', () async {
    var live = identity();
    final scope = VoiceSessionScope()..update(live);
    var creates = 0;
    Future<String> create() async { creates++; return 'track'; }
    final result = await scope.acquire<String>(live: () => live, create: create,
        release: (_) async { fail('current track released'); });
    expect(result, 'track');
    live = identity(connected: false);
    scope.update(live);
    expect(await scope.acquire<String>(live: () => live, create: create,
        release: (_) async {}), isNull);
    expect(creates, 1);
  });

  testWidgets('unified entry is persistent in couple rooms and in ordinary chat', (tester) async {
    for (final placement in [(true, false, true), (false, false, false),
      (false, true, true)]) {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: VoiceCallEntry(
        isCoupleRoom: placement.$1, inChat: placement.$2,
      ))));
      expect(find.text('音视频'), placement.$3 ? findsOneWidget : findsNothing);
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('Android call uses media routing without taking playback focus', () {
    final config = VoiceService.mixedAudioConfiguration.toMap();
    expect(config['manageAudioFocus'], isFalse);
    expect(config['androidAudioMode'], 'normal');
    expect(config['androidAudioStreamType'], 'music');
    expect(config['androidAudioAttributesUsageType'], 'media');
    expect(config['forceHandleAudioRouting'], isFalse);
  });

  test('camera has a separate budget from each screen sharing mode', () {
    expect(VoiceService.videoLimits(null),
        (edge: 360, fps: 15, bitrate: 480000));
    final profiles = ScreenShareQualityMode.values.map(VoiceService.videoLimits);
    expect(profiles.map((p) => p.edge), [720, 640, 480]);
    expect(profiles.map((p) => p.fps), [18, 24, 30]);
    expect(profiles.map((p) => p.bitrate), [2400000, 1800000, 1400000]);
  });
}
