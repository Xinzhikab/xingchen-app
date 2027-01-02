import 'dart:async';
import 'dart:ui' show AppLifecycleState;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/app_update.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/background_keepalive.dart';
import 'package:xingchen/kazumi/room_interface.dart';
import 'package:xingchen/kazumi/services/platform/platform_environment_service.dart';
import 'package:xingchen/room_notifications.dart';
import 'package:xingchen/sensitive_clipboard.dart';
import 'package:xingchen/watch_album.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = binding.defaultBinaryMessenger;
  const keepAlive = MethodChannel('xingchen/background_keepalive');
  const session = MethodChannel('xingchen/session');
  const bili = MethodChannel('xingchen/bili');
  const douyin = MethodChannel('xingchen/douyin');
  const album = WatchAlbumPlatform.channel;
  const frame = '/old/watch_album/12345678-1234-1234-1234-123456789abc.jpg';
  final calls = <MethodCall>[];

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    SharedPreferences.setMockInitialValues({});
    calls.clear();
    for (final channel in [keepAlive, SystemChannels.platform, album]) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
    }
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    for (final channel in [
      keepAlive,
      SystemChannels.platform,
      session,
      bili,
      douyin,
      album,
    ]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test('iOS room sources bypass Media3 and APK updates', () async {
    for (final path in [
      'drive/movie.mkv',
      'bili/video.m4s',
      'live/index.m3u8',
    ]) {
      expect(
        RoomInterface.shouldUseMedia3(
          Uri.https('example.org', path),
          isAndroid: false,
        ),
        isFalse,
      );
    }
    expect(AppUpdate.supported, isFalse);
    expect(await PlatformEnvironmentService.getAndroidSdkVersion(), 0);
  });

  test(
    'room lifecycle works without Android service, notifications or battery UI',
    () async {
      final service = BackgroundKeepAlive(null, observeLifecycle: true);
      final alerts = RoomNotificationCenter(
        auth: AuthService.forTest(session),
        keepAlive: service,
      );
      addTearDown(alerts.dispose);
      final foreground = <bool>[];
      service.observe(onForeground: foreground.add, onNetwork: (_) {});
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      foreground.clear();
      service.didChangeAppLifecycleState(AppLifecycleState.paused);
      service.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(foreground, [false, true]);
      expect(service.supported, isFalse);
      expect(alerts.supported, isFalse);
      expect(await service.start(), isNull);
      expect(await service.openBatteryOptimizationSettings(), isFalse);
      await alerts.requestPermission();
      await service.stop();
      expect(calls, isEmpty);
    },
  );

  test('iOS invitations use the local-only channel once', () async {
    await copySensitiveText('sample');
    expect(calls.single.method, 'copySensitiveText');
    expect(calls.single.arguments, {'text': 'sample'});
  });

  test('missing or failed iOS clipboard never falls back to Handoff', () async {
    messenger.setMockMethodCallHandler(keepAlive, null);
    await expectLater(
      copySensitiveText('sample'),
      throwsA(isA<PlatformException>()),
    );
    messenger.setMockMethodCallHandler(keepAlive, (_) async => false);
    await expectLater(
      copySensitiveText('sample'),
      throwsA(isA<PlatformException>()),
    );
    expect(calls, isEmpty);
  });

  test(
    'session, Bili and Douyin restore and logout use independent null-argument slots',
    () async {
      final methods = <String, List<String>>{};
      for (final channel in [session, bili, douyin]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          (methods[channel.name] ??= []).add(call.method);
          return null;
        });
      }
      final auth = AuthService.forTest(session);
      await auth.restore();
      await auth.biliAuth.bind('one');
      await auth.douyinAuth.bind('one');
      await auth.logout();
      expect(methods, {
        'xingchen/session': ['read', 'clear'],
        'xingchen/bili': ['read', 'clear'],
        'xingchen/douyin': ['read', 'clear'],
      });
      expect(calls.every((call) => call.arguments == null), isTrue);
    },
  );

  test(
    'iOS export requests add access before the single Photos write',
    () async {
      await WatchAlbumPlatform.saveToGallery(
        frame,
        'sample.jpg',
        WatchAlbumExport(() => true, null),
      );
      await WatchAlbumPlatform.deleteFrame(frame);
      expect(calls.map((c) => c.method), [
        'authorizeExport',
        'saveToGallery',
        'deleteFrame',
      ]);
      expect(calls[1].arguments, {'path': frame, 'displayName': 'sample.jpg'});
      expect(calls.last.arguments, {'path': frame});
    },
  );

  test(
    'revoking export while the Photos prompt is visible prevents writing',
    () async {
      final grant = Completer<bool>();
      messenger.setMockMethodCallHandler(album, (call) async {
        calls.add(call);
        return grant.future;
      });
      final export = WatchAlbumExport(() => true, null);
      final save = WatchAlbumPlatform.saveToGallery(
        frame,
        'sample.jpg',
        export,
      );
      export.cancel();
      grant.complete(true);
      await expectLater(save, throwsStateError);
      expect(calls.single.method, 'authorizeExport');
    },
  );

  test('iOS sandbox relocation preserves only validated frame names', () {
    final record = WatchAlbumPhoto.capture(
      path: frame,
      width: 4,
      height: 3,
      title: 'test',
      roomId: 'room',
      positionMs: 0,
    ).toJson();
    WatchAlbumPhoto? read() =>
        WatchAlbumPhoto.decode(record, directory: '/new/watch_album');
    expect(read()?.path, frame.replaceFirst('/old/', '/new/'));
    record['path'] = '/old/..$frame';
    expect(read(), isNull);
  });
}
