import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xingchen/app_update.dart';
import 'package:xingchen/app_update_dialog.dart';
import 'package:xingchen/ui/liquid_glass/surfaces.dart';

const _tag = 'client-release-20261229-v1.1.21';
const _name = 'xingchen-v1.1.21-arm64-v8a.apk';
const _official =
    'https://github.com/Xinzhikab/xingchen-app/releases/download/$_tag/$_name';
const _hash =
    'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
const _otherHash =
    'e03816f00fea6f7efc0e99d9af02a485b2226fd76a6d06f0d42334d98588af13';

Map<String, dynamic> _manifest({
  String version = '1.1.21',
  int build = 137,
  String sha256 = _hash,
  List<String> mirrors = const [],
  List<String> notes = const ['改进播放体验'],
  String? url,
}) => {
  'version': version,
  'buildNumber': build,
  'tag': 'client-release-20261229-v$version',
  'apkName': 'xingchen-v$version-arm64-v8a.apk',
  'apkSize': 3,
  'sha256': sha256,
  'downloadUrl':
      url ??
      'https://github.com/Xinzhikab/xingchen-app/releases/download/'
          'client-release-20261229-v$version/xingchen-v$version-arm64-v8a.apk',
  'mirrors': mirrors,
  'notes': notes,
};

Map<String, dynamic> _gitHub({
  String? digest = 'sha256:$_hash',
  String body = '星辰客户端 1.1.21+137\n\n## 更新内容\n- 改进播放体验',
  bool prerelease = false,
  bool draft = false,
  String url = _official,
}) => {
  'tag_name': _tag,
  'body': body,
  'draft': draft,
  'prerelease': prerelease,
  'assets': [
    {'name': 'xingchen-v1.1.21-release.apk', 'size': 5},
    {
      'name': _name,
      'size': 3,
      'digest': digest,
      'state': 'uploaded',
      'browser_download_url': url,
    },
  ],
};

Future<PackageInfo> _package() async => PackageInfo(
  appName: '星辰',
  packageName: 'top.syncwe.xingchen',
  version: '1.1.20',
  buildNumber: '136',
);

UpdateHttpResponse _text(String value, {int? length}) => UpdateHttpResponse(
  length ?? utf8.encode(value).length,
  Stream.value(utf8.encode(value)),
);

UpdateHttpResponse _metadata(Map<String, dynamic> value) =>
    _text(jsonEncode(value));

UpdateHttpResponse _redirect(String location, [int status = 302]) =>
    UpdateHttpResponse(
      0,
      const Stream.empty(),
      status: status,
      location: location,
    );

class _Transport {
  _Transport(this.handler);

  final FutureOr<UpdateHttpResponse> Function(Uri uri) handler;
  final seen = <Uri>[];
  int closes = 0;

  UpdateHttp make() => _Http(this);
}

class _Http implements UpdateHttp {
  _Http(this.transport);

  final _Transport transport;

  @override
  Future<UpdateHttpResponse> get(Uri uri) async {
    transport.seen.add(uri);
    return transport.handler(uri);
  }

  @override
  void close() => transport.closes++;
}

class _Platform extends UpdatePlatform {
  _Platform(this.dir);

  final Directory dir;
  final hashed = <String>[];
  final calls = <String>[];
  bool permitted = false;
  Completer<bool>? permissionGate;
  Completer<void>? installGate;

  @override
  Future<String> cacheDir() async => dir.path;

  @override
  Future<String> sha256(String path) async {
    hashed.add(path);
    return await File(path).readAsString() == 'abc' ? _hash : _otherHash;
  }

  @override
  Future<bool> canInstall() async {
    calls.add('permission');
    return permissionGate == null ? permitted : permissionGate!.future;
  }

  @override
  Future<void> install(String path, UpdateRelease release) async {
    expectSync(path, '${dir.path}/$_name');
    expectSync(release.sha256, _hash);
    expectSync(release.version.build, 137);
    calls.add('install');
    if (installGate != null) await installGate!.future;
  }

  @override
  Future<void> openInstallPermission() async => calls.add('settings');

  @override
  Future<void> cancelInstall() async => calls.add('cancelInstall');

  @override
  Future<void> openBrowser(Uri url) async => calls.add('browser:$url');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late _Platform platform;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('xingchen-update-test-');
    platform = _Platform(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  AppUpdate service(_Transport network) =>
      AppUpdate(packageInfo: _package, platform: platform, http: network.make);

  test('正式语义版本按数值比较，且构建号必须升高', () {
    final installed = UpdateVersion.parse('1.1.20', 136)!;
    expect(UpdateVersion.parse('1.1.21', 137)!.canUpdate(installed), isTrue);
    expect(UpdateVersion.parse('1.1.20', 137)!.canUpdate(installed), isTrue);
    expect(UpdateVersion.parse('1.1.20', 136)!.canUpdate(installed), isFalse);
    expect(UpdateVersion.parse('1.1.21', 136)!.canUpdate(installed), isFalse);
    expect(UpdateVersion.parse('1.1.9', 139)!.canUpdate(installed), isFalse);
    final rc = UpdateVersion.parse('1.1.20-rc.2', 135, allowPrerelease: true)!;
    expect(installed.canUpdate(rc), isTrue);
    expect(installed.compareTo(rc), greaterThan(0));
    for (final bad in ['1.01.20', '1.1', '1.1.20-rc.1', 'v1.1.20', '1.1.20 ']) {
      expect(UpdateVersion.parse(bad, 137), isNull);
    }
    expect(UpdateVersion.parse('1.1.20', 0), isNull);
  });

  test('清单必须包含官方资产，仅接受白名单镜像', () {
    for (final bad in [
      _manifest(sha256: '0' * 63),
      _manifest(sha256: 'Z' * 64),
      _manifest(url: 'http://example.test/app.apk'),
      _manifest(url: 'https://oss.xzkb0703.xyz/release.apk'),
      _manifest(url: '$_official?override=1'),
      _manifest(url: _official.replaceFirst('github.com', 'other.github.com')),
      _manifest(url: _official.replaceFirst('github.com', 'github.com:8443')),
      _manifest(url: _official.replaceFirst('Xinzhikab', 'OtherOwner')),
      _manifest(version: '1.1.21-rc.1'),
      _manifest()..['prerelease'] = true,
      _manifest()..['apkName'] = '../../$_name',
      _manifest()..['apkSize'] = 0,
      _manifest()..['buildNumber'] = 137.1,
    ]) {
      expect(UpdateRelease.fromManifest(bad), isNull);
    }
    final apk = UpdateRelease.fromManifest(
      _manifest(
        mirrors: [
          'http://unsafe.test/file',
          'https://user@unsafe.test/file',
          'https://unsafe.test/file#part',
          'https://other.example.test/file',
          'https://xzkb0703.xyz.evil.test/file',
          'https://evil-xzkb0703.xyz/file',
          'https://github.com.evil.test/file',
          'https://r2.xzkb0703.xyz:8443/file',
          'https://r2.xzkb0703.xyz/file',
          'https://objects.githubusercontent.com/file',
          _official,
        ],
        sha256: _hash.toUpperCase(),
      ),
    )!;
    expect(apk.sha256, _hash);
    expect(apk.downloadCandidates.map((uri) => uri.host), [
      'r2.xzkb0703.xyz',
      'objects.githubusercontent.com',
      'ghfast.top',
      'gh-proxy.com',
      'github.com',
    ]);
  });

  test('GitHub Latest 校验正式资产、摘要和正文中的真实构建号', () {
    final release = UpdateRelease.fromGitHub(_gitHub())!;
    expect(release.tag, _tag);
    expect(release.version.build, 137);
    expect(release.sha256, _hash);
    expect(release.apkSize, 3);
    expect(release.downloadUrl.toString(), _official);
    expect(release.notes, ['更新内容', '改进播放体验']);
    expect(
      UpdateRelease.fromGitHub(_gitHub(body: 'Build-Number: 137'))
          ?.version
          .build,
      137,
    );
    for (final bad in [
      _gitHub(prerelease: true),
      _gitHub(draft: true),
      _gitHub(digest: null),
      _gitHub(digest: _hash),
      _gitHub(digest: 'sha256:00'),
      _gitHub(body: '缺少构建号'),
      _gitHub(body: '星辰客户端 1.1.21+137\nBuild-Number: 138'),
      _gitHub(
        url: 'https://github.com/Another/repo/releases/download/$_tag/$_name',
      ),
    ]) {
      expect(UpdateRelease.fromGitHub(bad), isNull);
    }
  });

  test('元信息检查单飞，旧或损坏 CDN 回退到 GitHub Latest', () async {
    final network = _Transport((url) {
      if (url.host == 'cdn.jsdelivr.net') {
        return _metadata(_manifest(version: '1.1.20', build: 136));
      }
      if (url.host == 'fastly.jsdelivr.net') return _text('{ broken');
      return _metadata(_gitHub());
    });
    final update = service(network);
    final check = update.check();
    expect(identical(check, update.check()), isTrue);
    expect((await check).release?.tag, _tag);
    expect(network.seen, AppUpdate.metadataSources);
    expect(network.closes, AppUpdate.metadataSources.length);
    expect(update.available.value?.tag, _tag);
  });

  test('双线自建清单可直接采用，相同构建号优先使用主线', () async {
    final network = _Transport(
      (uri) => switch (uri.host) {
        'watch.xin0703.xyz' => _metadata(
          _manifest(version: '1.1.34', build: 150, notes: ['主线']),
        ),
        'watch.xzkb0703.xyz' => _metadata(
          _manifest(version: '1.1.34', build: 150, notes: ['备线']),
        ),
        _ => throw const SocketException('offline'),
      },
    );
    final result = await service(network).check();
    expect(network.seen, AppUpdate.metadataSources);
    expect(network.seen.take(2).map((uri) => uri.toString()), [
      'https://watch.xin0703.xyz/api/app-update/latest',
      'https://watch.xzkb0703.xyz/api/app-update/latest',
    ]);
    expect(result.release?.version.build, 150);
    expect(result.release?.notes, ['主线']);
  });

  test('自建来源不可访问时，对比两个 CDN 和 GitHub 的构建号', () async {
    final network = _Transport(
      (uri) => switch (uri.host) {
        'cdn.jsdelivr.net' => _metadata(
          _manifest(version: '1.1.32', build: 148),
        ),
        'fastly.jsdelivr.net' => _metadata(
          _manifest(version: '1.1.31', build: 147),
        ),
        'api.github.com' => _metadata(_gitHub(body: 'Build-Number: 150')),
        _ => throw const SocketException('offline'),
      },
    );
    expect((await service(network).check()).release?.version.build, 150);
    expect(network.seen, AppUpdate.metadataSources);
  });

  test('并发查询，先返回的较新缓存胜过迟到的旧缓存', () async {
    final stale = Completer<UpdateHttpResponse>();
    final queried = Completer<void>();
    final network = _Transport(
      (uri) => switch (uri.host) {
        'cdn.jsdelivr.net' => stale.future,
        'fastly.jsdelivr.net' => _metadata(
          _manifest(version: '1.1.32', build: 148),
        ),
        'api.github.com' => (() {
          queried.complete();
          return _metadata(_gitHub(digest: null));
        })(),
        _ => throw const SocketException('offline'),
      },
    );
    final update = service(network);
    final check = update.check();
    await queried.future;
    stale.complete(_metadata(_manifest(version: '1.1.31', build: 147)));
    expect((await check).release?.version.build, 148);
    expect(update.available.value?.version.build, 148);
  });

  test('所有来源的数据无效时检查失败', () async {
    final bad = _Transport((_) => _metadata(_gitHub(digest: null)));
    await expectLater(service(bad).check(), throwsA(isA<HttpException>()));
  });

  test('旧版本或未提升构建号的记录均不会触发更新', () async {
    final network = _Transport((uri) {
      if (uri.host == 'cdn.jsdelivr.net') {
        return _metadata(_manifest(version: '1.1.19', build: 139));
      }
      if (uri.host == 'fastly.jsdelivr.net') {
        return _metadata(_manifest(build: 136));
      }
      return _metadata(_gitHub(body: 'Build-Number: 133'));
    });
    final update = service(network);
    expect((await update.check()).release, isNull);
    expect(network.seen, AppUpdate.metadataSources);
    expect(update.available.value, isNull);
  });

  test('安装桥接同时传递校验摘要、版本和构建号', () async {
    const channel = MethodChannel('xingchen/update');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final release = UpdateRelease.fromManifest(_manifest())!;
    final path = '${dir.path}/$_name';
    await const UpdatePlatform().install(path, release);
    expect(calls.single.method, 'installApk');
    expect(calls.single.arguments, {
      'path': path,
      'sha256': _hash,
      'version': '1.1.21',
      'buildNumber': 137,
    });
  });

  test('可暂不提示某版本，手动检查独立于自动偏好', () async {
    final network = _Transport((_) => _metadata(_manifest()));
    final update = service(network);
    expect(await update.preferences.autoCheck(), isTrue);
    expect((await update.checkAutomatically())?.release?.tag, _tag);
    expect(await update.preferences.skip(_tag), isTrue);
    expect(await UpdatePreferences().skippedTag(), _tag);
    expect(await update.checkAutomatically(), isNull);
    expect(await update.preferences.setAutoCheck(false), isTrue);
    final requestCount = network.seen.length;
    expect(await update.checkAutomatically(), isNull);
    expect(network.seen.length, requestCount);
    expect((await update.check()).release?.tag, _tag);
  });

  test('镜像失败和篡改走下一条线路，校验后的本地包直接复用', () async {
    final release = UpdateRelease.fromManifest(
      _manifest(
        mirrors: [
          'https://r2.xzkb0703.xyz/broken',
          'https://oss.xzkb0703.xyz/tampered',
        ],
      ),
    )!;
    final network = _Transport((uri) {
      switch (uri.host) {
        case 'r2.xzkb0703.xyz':
          throw const SocketException('offline');
        case 'oss.xzkb0703.xyz':
          return _text('BAD');
        case 'ghfast.top':
          return _text('toolong');
        case 'gh-proxy.com':
          return _text('abcd', length: -1);
        default:
          return _text('abc');
      }
    });
    final update = service(network);
    final progress = <UpdateDownloadProgress>[];
    final apk = await update.download(release, onProgress: progress.add).result;
    expect(await apk.readAsString(), 'abc');
    expect(apk.path, '${dir.path}/$_name');
    expect(dir.listSync().map((f) => f.path), [apk.path]);
    expect(network.seen.map((uri) => uri.host), [
      'r2.xzkb0703.xyz',
      'oss.xzkb0703.xyz',
      'ghfast.top',
      'gh-proxy.com',
      'github.com',
    ]);
    expect(platform.hashed, List.filled(2, '${apk.path}.part'));
    expect(progress.where((p) => p.verifying).map((p) => p.line), [2, 5]);
    final reused = await update.download(release).result;
    expect(reused.path, apk.path);
    expect(platform.hashed.last, apk.path);
    expect(network.seen.length, 5);
  });

  test('坏缓存和错误摘要不会留下可安装文件', () async {
    final cached = File('${dir.path}/$_name')..writeAsStringSync('BAD');
    final release = UpdateRelease.fromManifest(_manifest())!;
    final update = service(_Transport((_) => _text('BAD')));
    await expectLater(
      update.download(release).result,
      throwsA(isA<HttpException>()),
    );
    expect(cached.existsSync(), isFalse);
    expect(dir.listSync(), isEmpty);
  });

  test('下载逐跳拦截未知主机、协议降级和跳转到其他内置镜像', () async {
    final release = UpdateRelease.fromManifest(
      _manifest(
        mirrors: [
          'https://untrusted.example.test/bait',
          'https://r2.xzkb0703.xyz/first',
        ],
      ),
    )!;
    final network = _Transport((uri) {
      return switch (uri.host) {
        'r2.xzkb0703.xyz' when uri.path == '/first' => _redirect('/second'),
        'r2.xzkb0703.xyz' => _redirect('https://r2.xzkb0703.xyz.evil.test/apk'),
        'ghfast.top' => _redirect('http://github.com/apk'),
        'gh-proxy.com' => _redirect('https://ghfast.top/apk'),
        'github.com' => _redirect(
          'https://release-assets.githubusercontent.com/apk?key=temporary',
        ),
        'release-assets.githubusercontent.com' => _text('abc'),
        _ => fail('Unexpected request: $uri'),
      };
    });
    final file = await service(network).download(release).result;
    expect(await file.readAsString(), 'abc');
    expect(network.seen.map((uri) => uri.host), [
      'r2.xzkb0703.xyz',
      'r2.xzkb0703.xyz',
      'ghfast.top',
      'gh-proxy.com',
      'github.com',
      'release-assets.githubusercontent.com',
    ]);
  });

  test('只允许五跳，且支持五种重定向状态', () async {
    final release = UpdateRelease.fromManifest(
      _manifest(
        mirrors: ['https://r2.xzkb0703.xyz/0', 'https://oss.xzkb0703.xyz/0'],
      ),
    )!;
    final network = _Transport((uri) {
      expect(uri.host, anyOf('r2.xzkb0703.xyz', 'oss.xzkb0703.xyz'));
      final hop = int.parse(uri.path.substring(1));
      if (hop < 5) {
        return _redirect('/${hop + 1}', [301, 302, 303, 307, 308][hop]);
      }
      if (uri.host == 'r2.xzkb0703.xyz') return _redirect('/6');
      return _text('abc');
    });
    expect(
      await (await service(network).download(release).result).readAsString(),
      'abc',
    );
    expect(network.seen.map((uri) => uri.path), [
      for (var line = 0; line < 2; line++)
        for (var hop = 0; hop <= 5; hop++) '/$hop',
    ]);
  });

  test('GitHub 重定向只接受两个官方资产子域名', () async {
    final release = UpdateRelease.fromManifest(_manifest())!;
    final network = _Transport(
      (uri) => switch (uri.host) {
        'ghfast.top' => _redirect('https://raw.githubusercontent.com/path'),
        'gh-proxy.com' => _redirect(
          'https://user-images.githubusercontent.com/path',
        ),
        'github.com' => _redirect('https://objects.githubusercontent.com/path'),
        'objects.githubusercontent.com' => _redirect(
          'https://release-assets.githubusercontent.com/path',
        ),
        'release-assets.githubusercontent.com' => _text('abc'),
        _ => fail('Unexpected request: $uri'),
      },
    );
    final file = await service(network).download(release).result;
    expect(await file.readAsString(), 'abc');
    expect(network.seen.map((uri) => uri.host), [
      'ghfast.top',
      'gh-proxy.com',
      'github.com',
      'objects.githubusercontent.com',
      'release-assets.githubusercontent.com',
    ]);
  });

  test('更新清单仅允许同主机跳转，自建主线不能成为 APK 镜像', () async {
    final source = AppUpdate.metadataSources.first;
    final network = _Transport((uri) {
      if (uri == source) return _redirect('/manifest.json');
      if (uri == source.resolve('/manifest.json')) {
        return _metadata(_manifest());
      }
      if (uri.host == 'cdn.jsdelivr.net') {
        return _redirect('https://r2.xzkb0703.xyz/manifest.json');
      }
      if (uri.host == 'watch.xzkb0703.xyz') {
        return _redirect('https://watch.xin0703.xyz/untrusted.json');
      }
      throw const SocketException('offline');
    });
    expect((await service(network).check()).release?.tag, _tag);
    expect(network.seen, [
      ...AppUpdate.metadataSources,
      source.resolve('/manifest.json'),
    ]);
    final release = UpdateRelease.fromManifest(
      _manifest(mirrors: ['https://watch.xin0703.xyz/file.apk']),
    )!;
    expect(
      release.downloadCandidates.map((uri) => uri.host),
      isNot(contains('watch.xin0703.xyz')),
    );
  });

  test('下载取消立即关闭连接，清理 .part 且不会切换镜像', () async {
    final release = UpdateRelease.fromManifest(_manifest())!;
    final listened = Completer<void>();
    final chunks = StreamController<List<int>>(
      onListen: () => listened.complete(),
    );
    final network = _Transport((_) => UpdateHttpResponse(-1, chunks.stream));
    final update = service(network);
    final job = update.download(release);
    final cancelled = expectLater(job.result, throwsA(isA<UpdateCancelled>()));
    await listened.future;
    expect(dir.listSync().single.path, endsWith('.part'));
    expect(() => update.download(release), throwsStateError);
    job.cancel();
    expect(network.closes, 1);
    await cancelled;
    expect(dir.listSync(), isEmpty);
    expect(network.seen.length, 1);
    expect(platform.hashed, isEmpty);
    await chunks.close();
  });

  for (final brightness in Brightness.values) {
    testWidgets('$brightness 高对比矮横屏可滚动到弹窗操作', (tester) async {
      tester.view.physicalSize = const Size(620, 228);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final release = UpdateRelease.fromManifest(
        _manifest(notes: List.generate(15, (i) => '第 $i 项更新说明')),
      )!;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              highContrast: true,
              textScaler: const TextScaler.linear(1.35),
            ),
            child: child!,
          ),
          home: AppUpdateDialog(
            service: service(_Transport((_) => _text('abc'))),
            result: UpdateCheck(UpdateVersion.parse('1.1.20', 136)!, release),
          ),
        ),
      );
      expect(tester.widget<GlassSurface>(find.byType(GlassSurface)).radius, 28);
      expect(find.text('v1.1.20 (+136) → v1.1.21 (+137)'), findsOneWidget);
      await tester.ensureVisible(find.text('稍后再说'));
      await tester.pumpAndSettle();
      expect(find.text('稍后再说').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('已校验的包开启权限后可直接安装，无需重下', (tester) async {
    final release = UpdateRelease.fromManifest(_manifest())!;
    final network = _Transport((_) => _text('abc'));
    final update = service(network);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppUpdateDialog(
                context,
                service: update,
                result: UpdateCheck(
                  UpdateVersion.parse('1.1.20', 136)!,
                  release,
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('下载更新'));
      // File I/O runs outside the widget test's fake async clock.
      for (var i = 0; i < 100 && !platform.calls.contains('permission'); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('去开启安装权限'), findsOneWidget);
    expect(platform.calls, ['permission']);
    await tester.tap(find.text('去开启安装权限'));
    await tester.pumpAndSettle();
    expect(platform.calls.last, 'settings');
    platform.permitted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('安装权限已开启，可以继续安装。'), findsOneWidget);
    await tester.tap(find.text('立即安装'));
    await tester.pumpAndSettle();
    expect(platform.calls.last, 'install');
    expect(network.seen, hasLength(1));
    expect(find.text('请在系统安装器中确认更新。'), findsOneWidget);
    await tester.tap(find.text('稍后再说'));
    await tester.pumpAndSettle();
  });

  testWidgets('重复下载、取消、重试及安装回调各自只执行一次', (tester) async {
    final release = UpdateRelease.fromManifest(_manifest())!;
    late StreamController<List<int>> chunks;
    var listening = false;
    final installerGate = platform.installGate = Completer<void>();
    var attempts = 0;
    final network = _Transport((_) {
      if (++attempts == 1) return UpdateHttpResponse(-1, chunks.stream);
      if (attempts <= 4) throw const SocketException('offline');
      return _text('abc');
    });
    await tester.pumpWidget(
      MaterialApp(
        home: AppUpdateDialog(
          service: service(network),
          result: UpdateCheck(UpdateVersion.parse('1.1.20', 136)!, release),
        ),
      ),
    );
    final start =
        tester
                .widget<FilledButton>(find.widgetWithText(FilledButton, '下载更新'))
                .onPressed!
            as Future<void> Function();
    late Future<void> firstDownload;
    await tester.runAsync(() async {
      chunks = StreamController<List<int>>(onListen: () => listening = true);
      firstDownload = start();
      await start();
      await _until(() => listening);
    });
    await tester.pump();
    expect(attempts, 1);
    final cancel = tester
        .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, '取消下载'))
        .onPressed!;
    await tester.runAsync(() async {
      cancel();
      cancel();
      await start();
      await firstDownload;
      expect(dir.listSync(), isEmpty);
      unawaited(chunks.close());
    });
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(network.closes, 1);
    expect(find.text('下载已取消。'), findsOneWidget);

    await tester.runAsync(() async {
      // Closing the final HTTP client precedes asynchronous .part cleanup.
      // Wait for the dialog to finish the operation before checking its UI.
      final failedDownload = start();
      await start();
      await failedDownload;
      expect(network.closes, 4);
    });
    await tester.pumpAndSettle();
    expect(find.text('重试下载'), findsOneWidget);
    final retry = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '重试下载'))
        .onPressed!;
    await tester.runAsync(() async {
      final permissionGate = platform.permissionGate = Completer<bool>();
      retry();
      retry();
      await _until(() => platform.calls.contains('permission'));
      permissionGate.complete(false);
    });
    await tester.pumpAndSettle();
    expect(attempts, 5);
    expect(platform.calls, ['permission']);

    await tester.tap(find.text('去开启安装权限'));
    await tester.pumpAndSettle();
    platform.permitted = true;
    platform.permissionGate = null;
    await tester.pump();
    final install = tester
        .widget<FilledButton>(find.widgetWithText(FilledButton, '立即安装'))
        .onPressed!;
    install();
    install();
    await tester.pump();
    expect(platform.calls.where((call) => call == 'install'), hasLength(1));
    install();
    expect(platform.calls.where((call) => call == 'install'), hasLength(1));
    installerGate.complete();
    await tester.pumpAndSettle();
    expect(find.text('请在系统安装器中确认更新。'), findsOneWidget);
    install();
    await tester.pump();
    expect(platform.calls.where((call) => call == 'install'), hasLength(1));
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '立即安装'))
          .onPressed,
      isNull,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '立即安装'))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('切入放映室后，迟到的安装权限结果不能拉起安装器', (tester) async {
    final owner = Object();
    addTearDown(() => setAppUpdatePlaybackActive(owner, false));
    final release = UpdateRelease.fromManifest(_manifest())!;
    final update = service(_Transport((_) => _text('abc')));
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: Text('首页'))),
    );
    final dialog = showAppUpdateDialog(
      tester.element(find.text('首页')),
      service: update,
      result: UpdateCheck(UpdateVersion.parse('1.1.20', 136)!, release),
    );
    await tester.pumpAndSettle();
    late Completer<bool> permission;
    await tester.runAsync(() async {
      permission = platform.permissionGate = Completer<bool>();
      await tester.tap(find.text('下载更新'));
      await _until(() => platform.calls.contains('permission'));
    });
    setAppUpdatePlaybackActive(owner, true);
    await tester.pumpAndSettle();
    await dialog;
    await tester.runAsync(() async {
      permission.complete(true);
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(find.byType(AppUpdateDialog, skipOffstage: false), findsNothing);
    expect(platform.calls, ['permission']);
  });

  for (final enterRoom in [true, false]) {
    testWidgets('${enterRoom ? '进房' : '关闭弹窗'}立即取消正在校验的原生安装', (tester) async {
      final owner = Object();
      addTearDown(() => setAppUpdatePlaybackActive(owner, false));
      const channel = MethodChannel('xingchen/update');
      final messenger = tester.binding.defaultBinaryMessenger;
      final nativeCalls = <String>[];
      late Completer<void> finishVerification;
      var cancelled = false;
      var launches = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        nativeCalls.add(call.method);
        switch (call.method) {
          case 'getUpdateCacheDir':
            return dir.path;
          case 'sha256File':
            return _hash;
          case 'canRequestPackageInstalls':
            return true;
          case 'installApk':
            await finishVerification.future;
            if (cancelled) throw PlatformException(code: 'INSTALL_CANCELLED');
            launches++;
          case 'cancelInstall':
            cancelled = true;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final release = UpdateRelease.fromManifest(_manifest())!;
      final update = AppUpdate(http: _Transport((_) => _text('abc')).make);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: Text('首页'))),
      );
      final navigator = Navigator.of(tester.element(find.text('首页')));
      final dialog = showAppUpdateDialog(
        tester.element(find.text('首页')),
        service: update,
        result: UpdateCheck(UpdateVersion.parse('1.1.20', 136)!, release),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        finishVerification = Completer<void>();
        await tester.tap(find.text('下载更新'));
        await _until(() => nativeCalls.contains('installApk'));
      });
      if (enterRoom) {
        setAppUpdatePlaybackActive(owner, true);
      } else {
        navigator.pop();
      }
      // The cancellation is sent when the route closes, before waiting for disposal.
      expect(
        nativeCalls.where((method) => method == 'cancelInstall'),
        hasLength(1),
      );
      await tester.pumpAndSettle();
      await dialog;
      await tester.runAsync(() async {
        finishVerification.complete();
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(launches, 0);
      expect(
        nativeCalls.where((method) => method == 'cancelInstall'),
        hasLength(1),
      );
      expect(find.byType(AppUpdateDialog, skipOffstage: false), findsNothing);
    });
  }
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 100 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue);
}
