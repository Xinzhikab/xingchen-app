import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:xingchen/kazumi/webview/video/impl/video_webview_android_impl.dart';
import 'package:xingchen/kazumi/webview/video/impl/video_webview_apple_impl.dart';
import 'package:xingchen/kazumi/webview/video/impl/video_webview_impl.dart';
import 'package:xingchen/kazumi/webview/video/video_webview_controller.dart';

class _Controller extends Fake implements PlatformInAppWebViewController {
  final loaded = <String>[];
  final handlers = <String>[];
  final callbacks = <String, JavaScriptHandlerCallback>{};
  @override
  Future<void> loadUrl({
    required URLRequest urlRequest,
    Uri? iosAllowingReadAccessTo,
    WebUri? allowingReadAccessTo,
  }) async {
    loaded.add(urlRequest.url.toString());
  }

  @override
  void addJavaScriptHandler({
    required String handlerName,
    required JavaScriptHandlerCallback callback,
  }) {
    handlers.add(handlerName);
    callbacks[handlerName] = callback;
  }

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) async => null;

  @override
  Future<void> addUserScripts({required List<UserScript> userScripts}) async {}
}

class _Headless extends PlatformHeadlessInAppWebView {
  _Headless(super.params) : super.implementation();
  int runs = 0, disposals = 0;
  @override
  Future<void> run() async {
    runs++;
  }

  @override
  Future<void> dispose() async {
    disposals++;
  }
}

class _Platform extends InAppWebViewPlatform {
  final views = <_Headless>[];
  @override
  PlatformHeadlessInAppWebView createPlatformHeadlessInAppWebView(
    PlatformHeadlessInAppWebViewCreationParams params,
  ) {
    final view = _Headless(params);
    views.add(view);
    return view;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  setUp(() {
    platform = _Platform();
    InAppWebViewPlatform.instance = platform;
  });
  final factories = <String, VideoWebviewController Function()>{
    'Android': VideoWebviewAndroidImpl.new,
    'fallback': VideoWebviewImpl.new,
    'Apple': VideoWebviewAppleImpl.new,
  };
  for (final entry in factories.entries) {
    testWidgets('${entry.key} init 等待原生控制器且并发只启动一次', (tester) async {
      final webview = entry.value();
      var ready = false;
      final init = webview.init().then((_) => ready = true);
      final second = webview.init();
      await tester.pump();
      expect(platform.views, hasLength(1));
      expect(ready, isFalse);
      final controller = _Controller();
      platform.views.single.params.onWebViewCreated!(controller);
      await tester.pump();
      await init;
      await second;
      expect(ready, isTrue);
      await webview.loadUrl('https://rules.example/play', false);
      expect(controller.loaded.last, 'https://rules.example/play');
      expect(controller.handlers, contains('VideoBridgeDebug'));
      await webview.dispose();
      expect(platform.views.single.disposals, 1);
    });
    testWidgets('${entry.key} 未就绪 loadUrl 报错不空转', (tester) async {
      final webview = entry.value();
      await expectLater(
        webview.loadUrl('https://rules.example/play', false),
        throwsStateError,
      );
      if (webview is VideoWebviewAndroidImpl)
        expect(webview.hasInjectedScripts, isFalse);
      if (webview is VideoWebviewAppleImpl)
        expect(webview.hasInjectedScripts, isFalse);
      if (webview is VideoWebviewImpl)
        expect(webview.hasRegisteredHandlers, isFalse);
      expect(platform.views, isEmpty);
      await webview.dispose();
    });
    testWidgets('${entry.key} 创建超时会清理并可重试，迟到控制器不回写', (tester) async {
      final webview = entry.value();
      final failed = expectLater(
        webview.init(),
        throwsA(isA<TimeoutException>()),
      );
      await tester.pump();
      final old = platform.views.single;
      await tester.pump(const Duration(seconds: 10));
      await failed;
      expect(old.disposals, 1);
      old.params.onWebViewCreated!(_Controller());
      expect(webview.webviewController, isNull);
      final retry = webview.init();
      await tester.pump();
      final controller = _Controller();
      platform.views.last.params.onWebViewCreated!(controller);
      await retry;
      expect(webview.webviewController, same(controller));
      await webview.dispose();
    });
    testWidgets('${entry.key} 创建途中 dispose 解除等待且屏蔽迟到回调', (tester) async {
      final webview = entry.value();
      final init = expectLater(webview.init(), throwsStateError);
      await tester.pump();
      final view = platform.views.single;
      await webview.dispose();
      await tester.pump();
      await init;
      view.params.onWebViewCreated!(_Controller());
      expect(webview.webviewController, isNull);
      expect(view.disposals, 1);
      expect(tester.takeException(), isNull);
    });
  }
  for (final factory in factories.entries.where((e) => e.key != 'Apple')) {
    for (final extension in ['m3u8', 'mp4', 'flv', 'range']) {
      test('${factory.key} 拦截 $extension 并过滤广告与带查询的静态资源', () async {
        final webview = factory.value();
        final init = webview.init();
        await Future<void>.delayed(Duration.zero);
        final params = platform.views.single.params;
        expect(params.initialSize.width, 360);
        expect(params.initialSize.height, 640);
        expect(params.initialSettings!.useShouldInterceptRequest, isTrue);
        expect(
          params.initialSettings!.mediaPlaybackRequiresUserGesture,
          isFalse,
        );
        final controller = _Controller();
        params.onWebViewCreated!(controller);
        await init;
        await webview.loadUrl('https://rules.example/play', false);
        final hits = <VideoParserEvent>[];
        final sub = webview.onVideoURLParser.listen(hits.add);
        for (final url in [
          'https://googleads.example/ad.m3u8',
          'https://doubleclick.example/ad.mp4',
          for (final ext in [
            'js',
            'css',
            'html',
            'json',
            'png',
            'jpg',
            'jpeg',
            'webp',
            'gif',
            'svg',
            'woff',
            'woff2',
            'wasm',
          ])
            'https://media.example/file.$ext?redirect=movie.m3u8',
        ]) {
          await params.shouldInterceptRequest!(
            controller,
            WebResourceRequest(
              url: WebUri(url),
              headers: {'rAnGe': 'bytes=0-'},
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);
        expect(hits, isEmpty);
        final url =
            'https://media.example/video.${extension == 'range' ? 'bin' : extension}?key=synthetic';
        for (var i = 0; i < 2; i++) {
          await params.shouldInterceptRequest!(
            controller,
            WebResourceRequest(
              url: WebUri(url),
              headers: extension == 'range' ? {'rAnGe': 'bytes=0-'} : null,
            ),
          );
        }
        await Future<void>.delayed(Duration.zero);
        expect(hits.map((hit) => hit.url), [url]);
        await sub.cancel();
        await webview.dispose();
      });
    }
    test('${factory.key} 阶段、HTTP 与原生错误日志只保留 host 和错误码', () async {
      final webview = factory.value();
      final init = webview.init();
      await Future<void>.delayed(Duration.zero);
      final params = platform.views.single.params;
      final controller = _Controller();
      params.onWebViewCreated!(controller);
      await init;
      await webview.loadUrl('https://rules.example/play', false);
      final logs = <String>[];
      final sub = webview.onLog.listen(logs.add);
      final url = WebUri(
        'https://user:private-pass@rules.example/private-path?token=private-token#private-fragment',
      );
      params.onLoadStart!(controller, url);
      params.onReceivedError!(
        controller,
        WebResourceRequest(url: url),
        WebResourceError(
          type: WebResourceErrorType.HOST_LOOKUP,
          description: 'Cookie=private-cookie token=private-token',
        ),
      );
      params.onReceivedHttpError!(
        controller,
        WebResourceRequest(url: url),
        WebResourceResponse(statusCode: 403, reasonPhrase: 'private-cookie'),
      );
      controller.callbacks['LogBridge']!(['M3U8 source found: $url']);
      controller.callbacks['LogBridge']!([
        'private-cookie token=private-token',
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(logs, contains('started loading host=rules.example'));
      expect(logs, contains('HTTP error host=rules.example code=403'));
      expect(
        logs,
        contains(startsWith('WebView error host=rules.example code=')),
      );
      expect(logs, contains('M3U8 source found host=rules.example'));
      expect(logs.join(), isNot(contains('private-')));
      expect(logs.join(), isNot(contains('?')));
      await sub.cancel();
      await webview.dispose();
    });
  }
}
