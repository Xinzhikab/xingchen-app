import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/kazumi/services/video_source/webview_video_source_service.dart';
import 'package:xingchen/kazumi/webview/video/video_webview_controller.dart';

class MemoryWebview extends VideoWebviewController<Object> {
  MemoryWebview({this.failInit = false, this.failNavigation = false});
  final bool failInit;
  final bool failNavigation;
  var disposed = false;
  var unloads = 0;
  @override
  Future<void> init() async {
    logEventController.add(
      'HTTP error: https://user:private-pass@init.example/private-path?token=private-token code=403',
    );
    if (failInit) throw StateError('synthetic init');
  }

  @override
  Future<void> loadUrl(
    String url,
    bool useLegacyParser, {
    int offset = 0,
  }) async {
    if (failNavigation) throw StateError('synthetic navigation');
    // Resolve before loadUrl returns, as a cached native page may do.
    notifyVideoSourceResolved('https://media.example/synthetic.m3u8');
  }

  @override
  Future<void> unloadPage() async => unloads++;
  @override
  Future<void> dispose() async {
    disposed = true;
    disposeEventControllers();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('初始化日志在 init 前订阅并脱敏，失败后移除订阅', () async {
    final webview = MemoryWebview(failInit: true);
    final service = WebViewVideoSourceService(webviewFactory: () => webview);
    final logs = <String>[];
    final sub = service.onLog.listen(logs.add);
    await expectLater(
      service.resolve('https://rules.example/play', useLegacyParser: false),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
    expect(logs, contains('HTTP error host=init.example code=403'));
    expect(logs.join(), isNot(contains('private-')));
    expect(webview.logEventController.hasListener, isFalse);
    await sub.cancel();
    await service.dispose();
  });
  test('冷启动即时解析不会因晚订阅丢失首个视频事件', () async {
    final webview = MemoryWebview();
    final service = WebViewVideoSourceService(webviewFactory: () => webview);
    final source = await service.resolve(
      'https://rules.example/play',
      useLegacyParser: false,
    );
    expect(source.url, 'https://media.example/synthetic.m3u8');
    expect(webview.unloads, 1);
    await service.dispose();
    expect(webview.disposed, isTrue);
  });
  test('初始化失败释放残留 WebView，后续可重新解析', () async {
    final failed = MemoryWebview(failInit: true);
    final good = MemoryWebview();
    var calls = 0;
    final service = WebViewVideoSourceService(
      webviewFactory: () => calls++ == 0 ? failed : good,
    );
    await expectLater(
      service.resolve('https://rules.example/play', useLegacyParser: false),
      throwsStateError,
    );
    expect(failed.disposed, isTrue);
    expect(
      (await service.resolve(
        'https://rules.example/play',
        useLegacyParser: false,
      )).type,
      VideoSourceType.online,
    );
    await service.dispose();
    expect(good.disposed, isTrue);
  });
  test('导航失败仍完成页面卸载与资源释放', () async {
    final webview = MemoryWebview(failNavigation: true);
    final service = WebViewVideoSourceService(webviewFactory: () => webview);
    await expectLater(
      service.resolve('https://rules.example/play', useLegacyParser: false),
      throwsStateError,
    );
    await service.dispose();
    expect(webview.unloads, 1);
    expect(webview.disposed, isTrue);
  });
}
