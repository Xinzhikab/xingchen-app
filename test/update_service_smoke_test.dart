import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/smoke_config.dart';
import 'package:sw_app/update_service.dart';

class _NoNetwork extends HttpOverrides {
  int attempts = 0;

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('Network forbidden in smoke regression');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('smoke build disables forced/manual updates and installer/browser exits', () async {
    if (!kSmokeBuild) {
      expect(UpdateService.I.autoCheckEnabled, isTrue);
      return;
    }
    final network = _NoNetwork();
    var nativeCalls = 0;
    const channel = MethodChannel('top.syncwe.sw_app/update');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async {
      nativeCalls++;
      throw StateError('Native update action forbidden');
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));
    await HttpOverrides.runWithHttpOverrides(() async {
      final service = UpdateService.I;
      const release = AppReleaseInfo(
        tagName: 'v99.0.0', version: '99.0.0', name: 'synthetic', body: '',
        publishedAt: '', htmlUrl: 'https://example.invalid/release',
        apkUrl: 'https://example.invalid/app.apk',
      );
      expect(service.autoCheckEnabled, isFalse);
      await service.setAutoCheckEnabled(true);
      expect(service.autoCheckEnabled, isFalse);
      expect(await service.checkSilently(force: true), isNull);
      final result = await service.fetchReleases();
      expect(result.releases, isEmpty);
      expect(result.error, '小测包已停用公网更新');
      final download = await service.downloadApk(release, onProgress: (_, _) {
        fail('Unexpected download progress');
      });
      expect(download.path, isNull);
      expect(download.error, '小测包已停用公网更新');
      expect(await service.findDownloadedApk(release), isNull);
      await service.clearDownloadedApk(release);
      expect((await service.installApk('synthetic.apk')).ok, isFalse);
      expect(await service.openUrl(release.htmlUrl), isFalse);
      expect(network.attempts, 0);
      expect(nativeCalls, 0);
    }, network);
  });
}
