import 'package:flutter_test/flutter_test.dart';
import 'package:sw_app/update_service.dart';

void main() {
  group('UpdateService helpers', () {
    test('normalizeVersion strips prefix v and build metadata', () {
      expect(UpdateService.normalizeVersion('v3.7.0'), '3.7.0');
      expect(UpdateService.normalizeVersion('V3.7.0+244'), '3.7.0');
      expect(UpdateService.normalizeVersion('3.7.0-beta.1'), '3.7.0');
    });

    test('compareVersions handles multi-digit segments accurately', () {
      expect(UpdateService.compareVersions('v3.7.0', '3.6.9'), greaterThan(0));
      expect(UpdateService.compareVersions('v3.10.0', '3.9.9'), greaterThan(0));
      expect(UpdateService.compareVersions('3.7.0', 'v3.7.0+244'), 0);
      expect(UpdateService.compareVersions('3.6.9', '3.7.0'), lessThan(0));
    });

    test('parseReleaseJson selects APK asset and preserves release metadata', () {
      final info = UpdateService.parseReleaseJson({
        'tag_name': 'v3.7.0',
        'name': '星辰 v3.7.0',
        'body': '新增更新页与后台听视频',
        'published_at': '2026-12-02T04:00:00Z',
        'html_url': 'https://github.com/Xinzhikab/xingchen-app/releases/tag/v3.7.0',
        'assets': [
          {
            'name': 'checksums.txt',
            'browser_download_url': 'https://github.com/Xinzhikab/xingchen-app/releases/download/v3.7.0/checksums.txt',
            'size': 128,
          },
          {
            'name': 'xingchen-v3.7.0.apk',
            'browser_download_url': 'https://github.com/Xinzhikab/xingchen-app/releases/download/v3.7.0/xingchen-v3.7.0.apk',
            'size': 142000000,
          },
        ],
      });

      expect(info, isNotNull);
      expect(info!.version, '3.7.0');
      expect(info.hasApk, isTrue);
      expect(info.apkName, 'xingchen-v3.7.0.apk');
      expect(info.apkSize, 142000000);
    });

    test('buildDownloadUrls prepends domestic mirrors and keeps direct fallback', () {
      const url = 'https://github.com/Xinzhikab/xingchen-app/releases/download/v3.7.0/app.apk';
      final mirrored = UpdateService.buildDownloadUrls(url, mirror: true);
      expect(mirrored.length, greaterThanOrEqualTo(2));
      expect(mirrored.first, contains(url));
      expect(mirrored.last, url);

      final direct = UpdateService.buildDownloadUrls(url, mirror: false);
      expect(direct, [url]);
    });
  });
}
