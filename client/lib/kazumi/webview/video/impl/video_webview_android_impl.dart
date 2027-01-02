import 'dart:async';
import 'dart:ui';

import '../webview_diagnostics.dart';

import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/network/proxy_utils.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/webview/video/video_webview_controller.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:flutter_inappwebview_android/flutter_inappwebview_android.dart'
    as android_webview;
import 'package:xingchen/kazumi/utils/media.dart';
import 'package:xingchen/kazumi/utils/http_headers.dart';

class VideoWebviewAndroidImpl
    extends VideoWebviewController<PlatformInAppWebViewController> {
  PlatformHeadlessInAppWebView? headlessWebView;
  bool hasInjectedScripts = false;
  bool shouldInjectIframeRedirect = false;

  Future<void>? _initializing;
  Completer<void>? _created;
  bool _disposed = false;

  @override
  Future<void> init() async {
    if (_disposed) throw StateError('WebView 已释放');
    if (webviewController != null) return;
    final pending = _initializing;
    if (pending != null) return pending;
    final work = _initialize();
    _initializing = work;
    try {
      await work;
    } finally {
      if (identical(_initializing, work)) _initializing = null;
    }
  }

  Future<void> _initialize() async {
    final created = Completer<void>();
    _created = created;
    try {
      await _setupProxy();
      if (_disposed) throw StateError('WebView 已释放');
      headlessWebView ??= PlatformHeadlessInAppWebView(
        PlatformHeadlessInAppWebViewCreationParams(
          initialSize: const Size(360, 640),
          initialSettings: InAppWebViewSettings(
            userAgent: getRandomUA(),
            mediaPlaybackRequiresUserGesture: false,
            useShouldInterceptRequest: true,
            cacheEnabled: false,
            blockNetworkImage: true,
            loadsImagesAutomatically: false,
            upgradeKnownHostsToHTTPS: false,
            safeBrowsingEnabled: false,
            mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
            geolocationEnabled: false,
          ),
          onWebViewCreated: (controller) {
            if (_disposed || !identical(_created, created)) return;
            print('[WebView] Created');
            webviewController = controller;
            if (!created.isCompleted) created.complete();
            initEventController.add(true);
          },
          shouldInterceptRequest: (controller, request) async {
            if (_disposed || isVideoSourceLoaded) return null;
            final url = request.url.toString();
            if (isWebViewMediaRequest(url, request.headers)) {
              _log('Native intercepted host=${webViewHost(url)}');
              isIframeLoaded = true;
              isVideoSourceLoaded = true;
              videoLoadingEventController.add(false);
              unawaited(unloadPage().catchError((Object _) {}));
              notifyVideoSourceResolved(url);
            }
            return null;
          },
          onLoadStart: (controller, url) async {
            if (_disposed) return;
            _log('started loading host=${webViewHost(url)}');
          },
          onLoadStop: (controller, url) {
            if (_disposed) return;
            _log('loading completed host=${webViewHost(url)}');
          },
          onReceivedError: (controller, request, error) {
            if (_disposed) return;
            _log(
              'WebView error host=${webViewHost(request.url)} code=${error.type.toNativeValue()}',
            );
          },
          onReceivedHttpError: (controller, request, response) {
            if (_disposed) return;
            _log(
              'HTTP error host=${webViewHost(request.url)} code=${response.statusCode}',
            );
          },
        ),
      );
      await headlessWebView?.run();
      await created.future.timeout(const Duration(seconds: 10));
      if (_disposed || webviewController == null) {
        throw StateError('WebView 尚未就绪');
      }
    } catch (_) {
      if (identical(_created, created)) _created = null;
      final failed = headlessWebView;
      headlessWebView = null;
      webviewController = null;
      try {
        await failed?.dispose();
      } catch (_) {
        /* Preserve init failure. */
      }
      rethrow;
    } finally {
      if (identical(_created, created)) _created = null;
    }
  }

  @override
  Future<void> loadUrl(
    String url,
    bool useLegacyParser, {
    int offset = 0,
  }) async {
    final controller = webviewController;
    if (_disposed || controller == null) throw StateError('WebView 尚未就绪');
    await unloadPage();
    if (_disposed || !identical(controller, webviewController)) {
      throw StateError('WebView 尚未就绪');
    }
    if (!hasInjectedScripts) {
      addJavaScriptHandlers(useLegacyParser);
      await addUserScripts(useLegacyParser);
      if (_disposed || !identical(controller, webviewController)) {
        throw StateError('WebView 尚未就绪');
      }
      hasInjectedScripts = true;
    }
    count = 0;
    this.offset = offset;
    isIframeLoaded = false;
    isVideoSourceLoaded = false;
    shouldInjectIframeRedirect = true;
    videoLoadingEventController.add(true);

    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
  }

  void addJavaScriptHandlers(bool useLegacyParser) {
    _log('Adding LogBridge handler');
    webviewController?.addJavaScriptHandler(
      handlerName: 'LogBridge',
      callback: (args) {
        if (_disposed) return;
        String message = args[0].toString();
        if (message.contains('about:blank')) {
          return;
        }
        _log(message);
      },
    );

    if (useLegacyParser) {
      _log('Adding JSBridgeDebug handler');
      webviewController?.addJavaScriptHandler(
        handlerName: 'JSBridgeDebug',
        callback: (args) {
          if (_disposed) return;
          String message = args[0].toString();
          _log('Callback received: $message');
          _log(
            'If there is audio but no video, please report it to the rule developer.',
          );
          if ((message.contains('http') || message.startsWith('//')) &&
              !message.contains('googleads') &&
              !message.contains('googlesyndication.com') &&
              !message.contains('prestrain.html') &&
              !message.contains('prestrain%2Ehtml') &&
              !message.contains('adtrafficquality')) {
            _log('Parsing video source $message');
            String encodedUrl = Uri.encodeFull(message);
            if (decodeVideoSource(encodedUrl) != encodedUrl) {
              isIframeLoaded = true;
              isVideoSourceLoaded = true;
              videoLoadingEventController.add(false);
              _log('Loading video source ${decodeVideoSource(encodedUrl)}');
              unloadPage();
              final videoUrl = decodeVideoSource(encodedUrl);
              notifyVideoSourceResolved(videoUrl);
            }
          }
        },
      );
    } else {
      _log('Adding VideoBridgeDebug handler');
      webviewController?.addJavaScriptHandler(
        handlerName: 'VideoBridgeDebug',
        callback: (args) {
          if (_disposed) return;
          String message = args[0].toString();
          _log('Callback received: $message');
          if (message.contains('http') && !isVideoSourceLoaded) {
            _log('Loading video source: $message');
            isIframeLoaded = true;
            isVideoSourceLoaded = true;
            videoLoadingEventController.add(false);
            unloadPage();
            notifySniffedSource(
              message,
              method: args.elementAtOrNull(1),
              body: args.elementAtOrNull(2),
            );
          }
        },
      );
    }
  }

  Future<void> addUserScripts(bool useLegacyParser) async {
    final List<UserScript> scripts = [];

    if (useLegacyParser) {
      _log('Adding JSBridgeDebug UserScript');
      const String jsBridgeDebugScript = """
        window.flutter_inappwebview.callHandler('LogBridge', 'JSBridgeDebug script loaded: ' + window.location.href);
        function processIframeElement(iframe) {
          window.flutter_inappwebview.callHandler('LogBridge', 'Processing iframe element');
          let src = iframe.getAttribute('src');
          if (src) {
            window.flutter_inappwebview.callHandler('JSBridgeDebug', src);
          }
        }

        const _observer = new MutationObserver((mutations) => {
          window.flutter_inappwebview.callHandler('LogBridge', 'Scanning for iframes...');
          mutations.forEach(mutation => {
            if (mutation.type === 'attributes' && mutation.target.nodeName === 'IFRAME') {
              processIframeElement(mutation.target);
            } else {
              mutation.addedNodes.forEach(node => {
                if (node.nodeName === 'IFRAME') processIframeElement(node);
                if (node.querySelectorAll) {
                  node.querySelectorAll('iframe').forEach(processIframeElement);
                }
              });
            }
          });  
        });

        _observer.observe(document.documentElement, {
          childList: true,
          subtree: true,
          attributes: true,
          attributeFilter: ['src']
        });
      """;
      scripts.add(
        UserScript(
          source: jsBridgeDebugScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    } else {
      _log('Adding VideoBridgeDebug UserScripts');
      const String blobParserScript = """
        window.flutter_inappwebview.callHandler('LogBridge', 'BlobParser script loaded: ' + window.location.href);
        const _fetchMethods = new WeakMap();
        const _fetch = window.fetch;
        if (_fetch) {
            window.fetch = function (input, init) {
                const method = String((init && init.method) || (input && input.method) || 'GET').toUpperCase();
                return _fetch.apply(window, arguments).then((response) => {
                    _fetchMethods.set(response, method);
                    return response;
                });
            };
        }

        const _r_text = window.Response.prototype.text;
        window.Response.prototype.text = function () {
            return new Promise((resolve, reject) => {
                _r_text.call(this).then((text) => {
                    resolve(text);
                    if (text.trim().startsWith("#EXTM3U")) {
                        window.flutter_inappwebview.callHandler('LogBridge', 'M3U8 source found: ' + this.url);
                        window.flutter_inappwebview.callHandler('VideoBridgeDebug', this.url, _fetchMethods.get(this) || 'GET', text);
                    }
                }).catch(reject);
            });
        }

        const _open = window.XMLHttpRequest.prototype.open;
        window.XMLHttpRequest.prototype.open = function (...args) {
            this.addEventListener("load", () => {
                try {
                    let content = this.responseText;
                    if (content.trim().startsWith("#EXTM3U")) {
                        window.flutter_inappwebview.callHandler('LogBridge', 'M3U8 source found: ' + args[1]);
                        window.flutter_inappwebview.callHandler('VideoBridgeDebug', args[1], args[0], content);
                    };
                } catch {}
            });
            return _open.apply(this, args);
        };
      """;

      const String videoTagParserScript = """
        window.flutter_inappwebview.callHandler('LogBridge', 'VideoTagParser script loaded: ' + window.location.href);
        const _observer = new MutationObserver((mutations) => {
          window.flutter_inappwebview.callHandler('LogBridge', 'Scanning for video elements...');
          for (const mutation of mutations) {
            if (mutation.type === "attributes" && mutation.target.nodeName === "VIDEO") {
              if (processVideoElement(mutation.target)) return;
              continue;
            }
            for (const node of mutation.addedNodes) {
              if (node.nodeName === "VIDEO") {
                if (processVideoElement(node)) return;
              }
              if (node.querySelectorAll) {
                for (const video of node.querySelectorAll("video")) {
                  if (processVideoElement(video)) return;
                }
              }
            }
          }
        });
        function processVideoElement(video) {
          window.flutter_inappwebview.callHandler('LogBridge', 'Scanning video element for source URL');
          let src = video.getAttribute('src');
          if (src && src.includes('http') && !src.startsWith('blob:') && !src.includes('googleads')) {
            src = video.src;
            _observer.disconnect();
            window.flutter_inappwebview.callHandler('LogBridge', 'VIDEO source found: ' + src);
            window.flutter_inappwebview.callHandler('VideoBridgeDebug', src);
            return true;
          }
          const sources = video.getElementsByTagName('source');
          for (let source of sources) {
            src = source.getAttribute('src');
            if (src && src.includes('http') && !src.startsWith('blob:') && !src.includes('googleads')) {
              src = source.src;
              _observer.disconnect();
              window.flutter_inappwebview.callHandler('LogBridge', 'VIDEO source found (source tag): ' + src);
              window.flutter_inappwebview.callHandler('VideoBridgeDebug', src);
              return true;
            }
          }
        }

        function setupVideoProcessing() {
          for (const video of document.querySelectorAll("video")) {
            if (processVideoElement(video)) return;
          }
          _observer.observe(document.body, {
            childList: true,
            subtree: true,
            attributes: true,
            attributeFilter: ['src']
          });
        }
        if (document.readyState === 'loading') {
          document.addEventListener('DOMContentLoaded', setupVideoProcessing);
        } else {
          setupVideoProcessing();
        }
    """;
      scripts.add(
        UserScript(
          source: blobParserScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
      scripts.add(
        UserScript(
          source: videoTagParserScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        ),
      );
    }

    await webviewController?.addUserScripts(userScripts: scripts);
  }

  @override
  Future<void> unloadPage() async {
    await webviewController?.loadUrl(
      urlRequest: URLRequest(url: WebUri("about:blank")),
    );
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final created = _created;
    if (created != null && !created.isCompleted) created.complete();
    final view = headlessWebView;
    headlessWebView = null;
    webviewController = null;
    try {
      await view?.dispose();
    } finally {
      disposeEventControllers();
    }
  }

  void _log(String message) {
    final safe = safeWebViewStage(message);
    if (!_disposed && safe != null) logEventController.add(safe);
  }

  Future<void> _setupProxy() async {
    final bool proxyEnable = GStorage.getSetting(SettingsKeys.proxyEnable);
    if (!proxyEnable) {
      return;
    }

    final String proxyUrl = GStorage.getSetting(SettingsKeys.proxyUrl);
    final formattedProxy = ProxyUtils.getFormattedProxyUrl(proxyUrl);
    if (formattedProxy == null) {
      return;
    }

    try {
      final proxyAvailable =
          await android_webview.AndroidWebViewFeature.instance()
              .isFeatureSupported(WebViewFeature.PROXY_OVERRIDE);
      if (!proxyAvailable) {
        KazumiLogger().w('WebView: 当前 Android 版本不支持代理');
        return;
      }

      final proxyController = android_webview.AndroidProxyController.instance();
      await proxyController.clearProxyOverride();
      await proxyController.setProxyOverride(
        settings: ProxySettings(proxyRules: [ProxyRule(url: formattedProxy)]),
      );
      KazumiLogger().i('WebView: 代理设置成功');
    } catch (e) {
      KazumiLogger().e('WebView: 设置代理失败 (${e.runtimeType})');
    }
  }
}
