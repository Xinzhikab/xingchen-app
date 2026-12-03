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

    test('parseReleasesAtomXml parses entries and synthesizes APK download URL', () {
      const atom = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <updated>2026-12-03T07:47:03Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/Xinzhikab/xingchen-app/releases/tag/v3.8.12"/>
    <title>星辰 v3.8.12</title>
    <content type="html">&lt;h2&gt;星辰 v3.8.12&lt;/h2&gt;
&lt;ul&gt;&lt;li&gt;新增远程触控与打字&lt;/li&gt;&lt;/ul&gt;
&lt;p&gt;下载下方 &lt;strong&gt;XingChen-v3.8.12-arm64.apk&lt;/strong&gt;&lt;/p&gt;</content>
  </entry>
</feed>''';

      final list = UpdateService.parseReleasesAtomXml(atom);
      expect(list.length, 1);
      final r = list.first;
      expect(r.tagName, 'v3.8.12');
      expect(r.version, '3.8.12');
      expect(r.name, '星辰 v3.8.12');
      expect(r.apkName, 'XingChen-v3.8.12-arm64.apk');
      expect(
        r.apkUrl,
        'https://github.com/Xinzhikab/xingchen-app/releases/download/v3.8.12/XingChen-v3.8.12-arm64.apk',
      );
      expect(r.body, contains('新增远程触控与打字'));
    });

    test('formatSummaryNotes cleans Markdown headers and strips Full Changelog', () {
      const md = '''
## 星辰 v3.8.13
### ✨ 本次更新
- **应用内自动更新**：启动静默检测 + 红点提醒
- `releases.atom` 零限流兜底
**Full Changelog**: https://github.com/Xinzhikab/xingchen-app/compare/v3.8.12...v3.8.13
''';
      final summary = UpdateService.formatSummaryNotes(md);
      expect(summary, isNot(contains('Full Changelog')));
      expect(summary, isNot(contains('## 星辰')));
      expect(summary, contains('• 应用内自动更新：启动静默检测 + 红点提醒'));
      expect(summary, contains('• releases.atom 零限流兜底'));
    });
  });
}
