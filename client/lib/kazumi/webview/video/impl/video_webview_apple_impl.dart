import 'dart:async';
import 'dart:collection';

import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/webview/video/video_webview_controller.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart';
import 'package:xingchen/kazumi/utils/http_headers.dart';
import 'package:xingchen/kazumi/utils/media.dart';

class VideoWebviewAppleImpl
    extends VideoWebviewController<PlatformInAppWebViewController> {
  PlatformHeadlessInAppWebView? headlessWebView;
  bool hasInjectedScripts = false;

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
      headlessWebView ??= PlatformHeadlessInAppWebView(
        PlatformHeadlessInAppWebViewCreationParams(
          initialUserScripts: UnmodifiableListView<UserScript>([
            UserScript(
              source: '''
            function removeLazyLoading() {
              document.querySelectorAll('iframe[loading="lazy"]').forEach(iframe => {
                console.log('Removing lazy loading from:', iframe.src);
                iframe.removeAttribute('loading');
              });
            }
            if (document.readyState === 'loading') {
              document.addEventListener('DOMContentLoaded', removeLazyLoading);
            } else {
              removeLazyLoading();
            }
          ''',
              injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
            ),
          ]),
          initialSettings: InAppWebViewSettings(
            userAgent: getRandomUA(),
            mediaPlaybackRequiresUserGesture: true,
            useOnLoadResource: false,
            cacheEnabled: false,
            isInspectable: false,
            contentBlockers: [
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?devtools-detector\.js",
                  resourceType: [ContentBlockerTriggerResourceType.SCRIPT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: '.*',
                  resourceType: [ContentBlockerTriggerResourceType.IMAGE],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?googleads",
                  resourceType: [ContentBlockerTriggerResourceType.DOCUMENT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?googlesyndication\.com",
                  resourceType: [ContentBlockerTriggerResourceType.DOCUMENT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?prestrain\.html",
                  resourceType: [ContentBlockerTriggerResourceType.DOCUMENT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?prestrain%2Ehtml",
                  resourceType: [ContentBlockerTriggerResourceType.DOCUMENT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
              ContentBlocker(
                trigger: ContentBlockerTrigger(
                  urlFilter: r"^https?://.+?adtrafficquality",
                  resourceType: [ContentBlockerTriggerResourceType.DOCUMENT],
                ),
                action: ContentBlockerAction(
                  type: ContentBlockerActionType.BLOCK,
                ),
              ),
            ],
          ),
          onWebViewCreated: (controller) {
            if (_disposed || !identical(_created, created)) return;
            KazumiLogger().i('WebView: created');
            webviewController = controller;
            if (!created.isCompleted) created.complete();
            initEventController.add(true);
          },
          onLoadStart: (controller, url) {
            if (_disposed) return;
            logEventController.add('started loading: $url');
          },
          onLoadStop: (controller, url) {
            if (_disposed) return;
            logEventController.add('loading completed: $url');
          },
          onReceivedError: (controller, request, error) {
            if (_disposed) return;
            KazumiLogger().e(
              'WebView: error: ${error.toString()} - Request: ${request.url}',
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
    videoLoadingEventController.add(true);

    await controller.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
  }

  void addJavaScriptHandlers(bool useLegacyParser) {
    logEventController.add('Adding LogBridge handler');
    webviewController?.addJavaScriptHandler(
      handlerName: 'LogBridge',
      callback: (args) {
        if (_disposed) return;
        String message = args[0].toString();
        if (message.contains('about:blank')) {
          return;
        }
        logEventController.add(message);
      },
    );

    if (useLegacyParser) {
      logEventController.add('Adding JSBridgeDebug handler');
      webviewController?.addJavaScriptHandler(
        handlerName: 'JSBridgeDebug',
        callback: (args) {
          if (_disposed) return;
          String message = args[0].toString();
          logEventController.add('Callback received: $message');
          logEventController.add(
            'If there is audio but no video, please report it to the rule developer.',
          );
          if ((message.contains('http') || message.startsWith('//')) &&
              !message.contains('googleads') &&
              !message.contains('googlesyndication.com') &&
              !message.contains('prestrain.html') &&
              !message.contains('prestrain%2Ehtml') &&
              !message.contains('adtrafficquality')) {
            logEventController.add('Parsing video source $message');
            String encodedUrl = Uri.encodeFull(message);
            if (decodeVideoSource(encodedUrl) != encodedUrl) {
              isIframeLoaded = true;
              isVideoSourceLoaded = true;
              videoLoadingEventController.add(false);
              logEventController.add(
                'Loading video source ${decodeVideoSource(encodedUrl)}',
              );
              unloadPage();
              final videoUrl = decodeVideoSource(encodedUrl);
              notifyVideoSourceResolved(videoUrl);
            }
          }
        },
      );
    } else {
      logEventController.add('Adding VideoBridgeDebug handler');
      webviewController?.addJavaScriptHandler(
        handlerName: 'VideoBridgeDebug',
        callback: (args) {
          if (_disposed) return;
          String message = args[0].toString();
          logEventController.add('Callback received: $message');
          if (message.contains('http') && !isVideoSourceLoaded) {
            logEventController.add('Loading video source: $message');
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
      logEventController.add('Adding JSBridgeDebug UserScript');
      const String jsBridgeDebugScript = """
        window.flutter_inappwebview.callHandler('LogBridge', 'JSBridgeDebug script loaded: ' + window.location.href);
        var iframes = document.getElementsByTagName('iframe');
        window.flutter_inappwebview.callHandler('LogBridge', 'The number of iframe tags is ' + iframes.length);
        for (var i = 0; i < iframes.length; i++) {
            var iframe = iframes[i];
            var src = iframe.getAttribute('src');
            if (src) {
              window.flutter_inappwebview.callHandler('JSBridgeDebug', src);
            }
        }
      """;
      scripts.add(
        UserScript(
          source: jsBridgeDebugScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
          forMainFrameOnly: false,
        ),
      );
    } else {
      logEventController.add('Adding VideoBridgeDebug UserScripts');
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
        function processVideoElement(video) {
          window.flutter_inappwebview.callHandler('LogBridge', 'Scanning video element for source URL');
          let src = video.getAttribute('src');
          if (src && src.includes('http') && !src.startsWith('blob:') && !src.includes('googleads')) {
            src = video.src;
            window.flutter_inappwebview.callHandler('LogBridge', 'VIDEO source found: ' + src);
            window.flutter_inappwebview.callHandler('VideoBridgeDebug', src);
            return;
          }
          const sources = video.getElementsByTagName('source');
          for (let source of sources) {
            src = source.getAttribute('src');
            if (src && src.includes('http') && !src.startsWith('blob:') && !src.includes('googleads')) {
              src = source.src;
              window.flutter_inappwebview.callHandler('LogBridge', 'VIDEO source found (source tag): ' + src);
              window.flutter_inappwebview.callHandler('VideoBridgeDebug', src);
              return;
            }
          }
        }

        document.querySelectorAll('video').forEach(processVideoElement);

        const _observer = new MutationObserver((mutations) => {
          window.flutter_inappwebview.callHandler('LogBridge', 'Scanning for video elements...');
          mutations.forEach(mutation => {
            if (mutation.type === 'attributes' && mutation.target.nodeName === 'VIDEO') {
              processVideoElement(mutation.target);
            }
            mutation.addedNodes.forEach(node => {
              if (node.nodeName === 'VIDEO') processVideoElement(node);
              if (node.querySelectorAll) {
                node.querySelectorAll('video').forEach(processVideoElement);
              }
            });
          });  
        });

        _observer.observe(document.body, {
          childList: true,
          subtree: true,
          attributes: true,
          attributeFilter: ['src']
        });
    """;
      scripts.add(
        UserScript(
          source: blobParserScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      );
      scripts.add(
        UserScript(
          source: videoTagParserScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
          forMainFrameOnly: false,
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
}
