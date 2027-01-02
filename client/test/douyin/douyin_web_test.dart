import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xingchen/douyin/douyin_auth.dart';
import 'package:xingchen/douyin/douyin_models.dart';
import 'package:xingchen/douyin/douyin_web_login_page.dart';
import 'package:xingchen/douyin/douyin_web_parse_page.dart';

import 'fixtures.dart';

class _Cookies extends PlatformCookieManager {
  _Cookies()
    : super.implementation(const PlatformCookieManagerCreationParams());
  final values = <String, List<Cookie>>{};
  final reads = <String>[];
  final deleted = <String>[];
  bool refuseDelete = false;
  @override
  Future<List<Cookie>> getCookies({
    required WebUri url,
    PlatformInAppWebViewController? iosBelow11WebViewController,
    PlatformInAppWebViewController? webViewController,
  }) async {
    reads.add(url.host);
    return List.of(values[url.host] ?? []);
  }

  @override
  Future<bool> deleteCookie({
    required WebUri url,
    required String name,
    String path = '/',
    String? domain,
    PlatformInAppWebViewController? iosBelow11WebViewController,
    PlatformInAppWebViewController? webViewController,
  }) async {
    deleted.add(url.host);
    if (!refuseDelete) values[url.host]?.removeWhere((c) => c.name == name);
    return true;
  }
}

class _Controller extends PlatformInAppWebViewController {
  _Controller()
    : super.implementation(
        const PlatformInAppWebViewControllerCreationParams(id: 'synthetic'),
      );
  String html = '';
  @override
  Future<void> stopLoading() async {}
  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => source.contains('document.scripts') ? html : '';
}

class _WebWidget extends PlatformInAppWebViewWidget {
  _WebWidget(super.params, this.controller) : super.implementation();
  final _Controller controller;
  bool started = false;
  @override
  T controllerFromPlatform<T>(PlatformInAppWebViewController controller) =>
      params.controllerFromPlatform!.call(controller) as T;
  @override
  Widget build(BuildContext context) {
    if (!started) {
      started = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) =>
            params.onWebViewCreated?.call(controllerFromPlatform(controller)),
      );
    }
    return const SizedBox.expand(key: ValueKey('offline-webview'));
  }

  @override
  void dispose() {}
}

class _Platform extends InAppWebViewPlatform {
  final cookies = _Cookies();
  final controller = _Controller();
  PlatformInAppWebViewWidgetCreationParams? latest;
  @override
  PlatformCookieManager createPlatformCookieManager(
    PlatformCookieManagerCreationParams params,
  ) => cookies;
  @override
  PlatformInAppWebViewWidget createPlatformInAppWebViewWidget(
    PlatformInAppWebViewWidgetCreationParams params,
  ) {
    latest = params;
    return _WebWidget(params, controller);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final platform = _Platform();
  InAppWebViewPlatform.instance = platform;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const vault = MethodChannel('xingchen/douyin');
  late DouyinAuth auth;
  String? stored;
  setUp(() {
    platform.cookies.values.clear();
    platform.cookies.reads.clear();
    platform.cookies.deleted.clear();
    platform.controller.html = '';
    stored = null;
    messenger.setMockMethodCallHandler(vault, (call) async {
      if (call.method == 'write') stored = call.arguments as String;
      return null;
    });
  });
  tearDown(() {
    auth.dispose();
    messenger.setMockMethodCallHandler(vault, null);
  });
  testWidgets('用户明确完成时合并视频与直播 Cookie，仅保存白名单；退出清理仅限抖音', (t) async {
    auth = DouyinAuth();
    await auth.bind('A');
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => DouyinWebLoginPage(auth: auth),
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('打开'));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline-webview')), findsOneWidget);
    expect(auth.isLoggedIn, isFalse);
    platform.cookies.values['www.douyin.com'] = [
      Cookie(name: 'sessionid', value: 'synthetic'),
      Cookie(name: 'ignored', value: 'drop'),
    ];
    platform.cookies.values['live.douyin.com'] = [
      Cookie(name: 'ttwid', value: 'visitor'),
    ];
    await t.tap(find.text('完成并保存本机 Cookie'));
    await t.pumpAndSettle();
    expect(auth.isLoggedIn, isTrue);
    expect(stored, contains('synthetic'));
    expect(stored, contains('visitor'));
    expect(stored, isNot(contains('ignored')));
    expect(platform.cookies.deleted.toSet(), {
      'www.douyin.com',
      'live.douyin.com',
    });
    expect(platform.latest!.initialSettings!.incognito, isFalse);

    DouyinVideoDetail? result;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await Navigator.push<DouyinVideoDetail>(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        DouyinWebParsePage(awemeId: videoId, auth: auth),
                  ),
                );
              },
              child: const Text('网页内解析'),
            ),
          ),
        ),
      ),
    );
    expect(platform.latest, isNotNull);
    await t.tap(find.text('网页内解析'));
    await t.pumpAndSettle();
    platform.controller.html = routerPage(videoJson());
    await t.tap(find.text('检测播放地址'));
    await t.pumpAndSettle();
    expect(result?.awemeId, videoId);
    expect(result?.sources, isNotEmpty);
    platform.controller.html = '';
    result = null;
    await t.tap(find.text('网页内解析'));
    await t.pumpAndSettle();
    await auth.bind('B');
    await t.pumpAndSettle();
    expect(find.text('检测播放地址'), findsNothing);
    expect(result, isNull);
    expect(t.takeException(), isNull);
    platform.cookies.refuseDelete = true;
    platform.cookies.values['www.douyin.com'] = [
      Cookie(name: 'sessionid', value: 'stale'),
    ];
    await t.tap(find.text('网页内解析'));
    await t.pumpAndSettle();
    expect(find.text('安全浏览器暂不可用，请返回重试'), findsOneWidget);
    expect(find.byKey(const ValueKey('offline-webview')), findsNothing);
    platform.cookies.refuseDelete = false;
  });
}
