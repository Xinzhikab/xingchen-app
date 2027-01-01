import 'dart:async';

import 'package:xingchen/kazumi/webview/video/webview_diagnostics.dart';

import 'package:xingchen/kazumi/services/platform/webview_feature_service.dart';
import 'package:xingchen/kazumi/webview/video/video_webview_controller.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';

/// WebView 视频源解析服务
///
/// 使用 WebView 解析视频页面，提取视频源 URL。
/// WebView 实例在服务生命周期内复用，切换集数时调用 unloadPage 释放页面资源，
/// 仅在 [dispose] 时才真正销毁 WebView。
class WebViewVideoSourceService implements IVideoSourceService {
  WebViewVideoSourceService({VideoWebviewController Function()? webviewFactory})
    : _webviewFactory =
          webviewFactory ?? VideoWebviewControllerFactory.getController;

  final VideoWebviewController Function() _webviewFactory;
  VideoWebviewController? _webview;
  StreamSubscription? _logSubscription;

  // 单个服务实例持有一个 WebView，因此解析任务按实例串行执行。
  // 下载并行通过多个服务实例实现。
  Future<void>? _resolveTail = Future<void>.value();
  _ResolveRequest? _activeRequest;

  final StreamController<String> _logController =
      StreamController<String>.broadcast();
  Stream<String> get onLog => _logController.stream;

  @override
  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final resolveTail = _resolveTail;
    if (resolveTail == null) {
      throw const VideoSourceCancelledException();
    }

    _activeRequest?.cancel();
    final request = _ResolveRequest();
    _activeRequest = request;

    final resolveFuture = resolveTail.then(
      (_) => _runResolve(
        request,
        episodeUrl,
        useLegacyParser: useLegacyParser,
        offset: offset,
        timeout: timeout,
      ),
    );

    _resolveTail = resolveFuture.then<void>((_) {}, onError: (_) {});
    return resolveFuture;
  }

  Future<VideoSource> _runResolve(
    _ResolveRequest request,
    String episodeUrl, {
    required bool useLegacyParser,
    required int offset,
    required Duration timeout,
  }) async {
    request.throwIfNotCurrent(_activeRequest);

    if (_webview == null) {
      await WebViewFeatureService.initialize();
      request.throwIfNotCurrent(_activeRequest);
      final webview = _webviewFactory();
      _webview = webview;
      _logSubscription = webview.onLog.listen((log) {
        final safe = safeWebViewStage(log);
        if (!_logController.isClosed && safe != null) _logController.add(safe);
      });
      _logController.add('WebView initializing');
      try {
        await webview.init();
        _logController.add('WebView ready');
      } catch (_) {
        _webview = null;
        await _logSubscription?.cancel();
        _logSubscription = null;
        try {
          await webview.dispose();
        } catch (_) {}
        rethrow;
      }
    }

    var didStartLoad = false;
    StreamSubscription<VideoParserEvent>? parserSubscription;
    final parsed = Completer<VideoParserEvent>();
    try {
      request.throwIfNotCurrent(_activeRequest);
      didStartLoad = true;
      // Subscribe before navigation: a cached page can resolve immediately.
      parserSubscription = _webview!.onVideoURLParser.listen(
        (event) {
          if (!parsed.isCompleted) parsed.complete(event);
        },
        onError: (Object error, StackTrace stack) {
          if (!parsed.isCompleted) parsed.completeError(error, stack);
        },
        onDone: () {
          if (!parsed.isCompleted) {
            parsed.completeError(const VideoSourceCancelledException());
          }
        },
      );
      final parserFuture = parsed.future.timeout(
        timeout,
        onTimeout: () {
          request.throwIfNotCurrent(_activeRequest);
          throw VideoSourceTimeoutException(timeout);
        },
      );
      final cancelFuture = request.cancelled.then<VideoParserEvent>((_) {
        throw const VideoSourceCancelledException();
      });
      final eventFuture = Future.any([parserFuture, cancelFuture]);
      // Attach an error handler even if navigation itself throws.
      unawaited(eventFuture.then<void>((_) {}, onError: (_) {}));
      await _webview!.loadUrl(episodeUrl, useLegacyParser, offset: offset);
      request.throwIfNotCurrent(_activeRequest);
      final event = await eventFuture;

      request.throwIfNotCurrent(_activeRequest);

      return VideoSource(
        url: event.url,
        offset: event.offset,
        type: VideoSourceType.online,
        format: event.format,
      );
    } catch (e) {
      if (e is VideoSourceCancelledException) {
        rethrow;
      }
      request.throwIfNotCurrent(_activeRequest);
      rethrow;
    } finally {
      await parserSubscription?.cancel();
      if (!parsed.isCompleted && parserSubscription != null) {
        parsed.completeError(const VideoSourceCancelledException());
      }
      if (didStartLoad) {
        try {
          await _webview?.unloadPage();
        } catch (_) {
          // Cleanup must preserve the original resolution error.
        }
      }
      if (identical(_activeRequest, request)) {
        _activeRequest = null;
      }
    }
  }

  @override
  void cancel() {
    _activeRequest?.cancel();
  }

  @override
  Future<void> dispose() async {
    final resolveTail = _resolveTail;
    _resolveTail = null;
    cancel();
    await resolveTail;
    _activeRequest = null;
    await _logSubscription?.cancel();
    _logSubscription = null;
    if (!_logController.isClosed) {
      await _logController.close();
    }
    await _webview?.dispose();
    _webview = null;
  }
}

class _ResolveRequest {
  final Completer<void> _cancelled = Completer<void>();

  Future<void> get cancelled => _cancelled.future;

  void cancel() {
    if (!_cancelled.isCompleted) {
      _cancelled.complete();
    }
  }

  void throwIfNotCurrent(_ResolveRequest? current) {
    if (_cancelled.isCompleted || !identical(current, this)) {
      throw const VideoSourceCancelledException();
    }
  }
}
