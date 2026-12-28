import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

typedef ChromiumVideoStateCallback = void Function(Map<String, dynamic> state);

/// A visible Android Chromium video surface.
///
/// SyncWatch uses the same browser media path. Keeping the HTML small and
/// controlling a single <video> element avoids MPV's Surface/MediaCodec
/// negotiation on devices where 4K HEVC is otherwise rendered black.
class ChromiumVideoPlayer extends StatefulWidget {
  const ChromiumVideoPlayer({
    super.key,
    required this.url,
    required this.offset,
    required this.initialRate,
    required this.autoPlay,
    required this.onState,
    this.onReady,
  });

  final String url;
  final int offset;
  final double initialRate;
  final bool autoPlay;
  final ChromiumVideoStateCallback onState;
  final VoidCallback? onReady;

  @override
  State<ChromiumVideoPlayer> createState() => ChromiumVideoPlayerState();
}

class ChromiumVideoPlayerState extends State<ChromiumVideoPlayer> {
  static const _pageHost = 'player.xingchen.invalid';
  InAppWebViewController? _controller;
  bool _loaded = false;
  String? _videoResourceKey;

  String get _html {
    final encodedUrl = jsonEncode(widget.url);
    final offset = widget.offset.clamp(0, 2592000);
    final rate = widget.initialRate.clamp(0.25, 4.0);
    final autoplay = widget.autoPlay ? ' autoplay' : '';
    return '''<!doctype html>
<html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no"><meta name="referrer" content="no-referrer">
<style>html,body{margin:0;padding:0;background:#000;width:100%;height:100%;overflow:hidden}video{display:block;width:100%;height:100%;background:#000;object-fit:contain}</style>
</head><body><video id="video" playsinline webkit-playsinline referrerpolicy="no-referrer" preload="auto"$autoplay></video>
<script>
(function(){
  const video=document.getElementById('video');
  const url=$encodedUrl;
  const startOffset=$offset;
  const initialRate=$rate;
  function safeMessage(value){return String(value||'').replace(/https?:\\/\\/\\S+/g,'<url>').replace(/\\?.*/,'').slice(0,180);}
  function send(type){
    const buffered=video.buffered.length ? video.buffered.end(video.buffered.length-1) : 0;
    const mediaError=video.error;
    const currentSrc=video.currentSrc||video.src||'';
    const videoResourceKey=resourceKey(currentSrc);
    const state={type:type,currentTime:Number(video.currentTime||0),duration:Number(video.duration||0),buffered:Number(buffered||0),paused:!!video.paused,ended:!!video.ended,readyState:video.readyState,networkState:video.networkState,errorCode:mediaError?.code||0,errorMessage:safeMessage(mediaError?.message),videoWidth:video.videoWidth||0,videoHeight:video.videoHeight||0,videoResourceKey:videoResourceKey};
    try{window.flutter_inappwebview.callHandler('state',state);}catch(e){}
  }
  function resourceKey(value){try{const parsed=new URL(value,document.baseURI);return parsed.host+parsed.pathname;}catch(e){return '';}}
  ['loadstart','loadedmetadata','loadeddata','durationchange','canplay','playing','pause','waiting','stalled','timeupdate','ended','error','progress','abort','emptied'].forEach(function(name){video.addEventListener(name,function(){send(name);});});
  video.addEventListener('loadedmetadata',function(){
    video.playbackRate=initialRate;
    if(startOffset>0 && Number.isFinite(video.duration) && startOffset<video.duration) video.currentTime=startOffset;
    send('ready');
    if(${widget.autoPlay}) video.play().catch(function(error){
      try{window.flutter_inappwebview.callHandler('state',{type:'playError',playError:String(error?.name||'unknown')});}catch(e){}
    });
  });
  video.src=url;
  video.load();
})();
</script></body></html>''';
  }

  Future<void> _evaluate(String script) async {
    final controller = _controller;
    if (controller == null || !_loaded) return;
    try {
      await controller.evaluateJavascript(source: script);
    } catch (_) {}
  }

  Future<void> play() =>
      _evaluate("document.getElementById('video').play().catch(function(){});");

  Future<void> pause() =>
      _evaluate("document.getElementById('video').pause();");

  Future<void> seek(Duration position) => _evaluate(
    "document.getElementById('video').currentTime=${position.inMilliseconds / 1000};",
  );

  Future<void> setRate(double rate) => _evaluate(
    "document.getElementById('video').playbackRate=${rate.clamp(0.25, 4.0)};",
  );

  Future<void> setVolume(double volume) => _evaluate(
    "document.getElementById('video').volume=${(volume / 100).clamp(0.0, 1.0)};",
  );

  @override
  Widget build(BuildContext context) {
    return InAppWebView(
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        allowsPictureInPictureMediaPlayback: true,
        useHybridComposition: true,
        // Avoid an extra hardware FBO on vivo/OriginOS. The Activity remains
        // hardware accelerated, while the WebView video surface is composed
        // directly by the hybrid platform view.
        hardwareAcceleration: false,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_COMPATIBILITY_MODE,
        upgradeKnownHostsToHTTPS: false,
        // Keep Android System WebView's native mobile UA. Random desktop UAs
        // used by API clients can make signed drive endpoints close the media
        // connection before returning metadata. SyncWatch follows this path
        // and only appends an application marker.
        applicationNameForUserAgent: 'XingchenAndroid/1.1.19',
        transparentBackground: false,
        disableVerticalScroll: true,
        disableHorizontalScroll: true,
        supportZoom: false,
        cacheEnabled: false,
        safeBrowsingEnabled: false,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        controller.addJavaScriptHandler(
          handlerName: 'state',
          callback: (args) {
            if (args.isEmpty || args.first is! Map) return null;
            final state = Map<String, dynamic>.from(args.first as Map);
            final resourceKey = state['videoResourceKey'];
            if (resourceKey is String && resourceKey.isNotEmpty) {
              _videoResourceKey = resourceKey;
            }
            widget.onState(state);
            if (state['type'] == 'canplay' || state['type'] == 'playing') {
              widget.onReady?.call();
            }
            return null;
          },
        );
        // Register the bridge before loading the HTML. With initialData the
        // inline script could emit an error or metadata event before the
        // handler existed, leaving Dart stuck at duration 0 forever.
        controller.loadData(
          data: _html,
          baseUrl: WebUri('https://player.xingchen.invalid/'),
        );
      },
      onLoadStop: (controller, url) {
        if (mounted) setState(() => _loaded = true);
      },
      onReceivedError: (controller, request, error) {
        final isVideo = _isCurrentVideoRequest(request.url);
        widget.onState(<String, dynamic>{
          'type': isVideo ? 'error' : 'subresourceError',
          'isForMainFrame': request.isForMainFrame,
          'nativeErrorType': error.type.toString(),
          'nativeErrorCode': _extractNetError(error.description),
          'errorMessage': _sanitizeMessage(error.description),
        });
      },
      onReceivedHttpError: (controller, request, response) {
        final status = response.statusCode ?? 0;
        if (status >= 400) {
          final isVideo = _isCurrentVideoRequest(request.url);
          widget.onState(<String, dynamic>{
            'type': isVideo ? 'httpError' : 'subresourceHttpError',
            'isForMainFrame': request.isForMainFrame,
            'statusCode': status,
          });
        }
      },
      onConsoleMessage: (controller, message) {
        if (message.messageLevel == ConsoleMessageLevel.ERROR) {
          widget.onState(<String, dynamic>{
            'type': 'consoleError',
            'errorMessage': _sanitizeMessage(message.message),
          });
        }
      },
    );
  }

  static String _sanitizeMessage(Object? value) {
    final message =
        value
            ?.toString()
            .replaceAll(RegExp(r'https?://[^\s]+'), '<url>')
            .trim() ??
        '';
    return message.length <= 180 ? message : message.substring(0, 180);
  }

  bool _isCurrentVideoRequest(WebUri requestUrl) {
    return requestBelongsToVideo(
      widget.url,
      requestUrl,
      currentSourceKey: _videoResourceKey,
    );
  }

  static bool matchesVideoRequest(String expectedUrl, WebUri requestUrl) {
    final expected = Uri.tryParse(expectedUrl);
    final actual = Uri.tryParse(requestUrl.toString());
    return expected != null &&
        actual != null &&
        expected.host == actual.host &&
        expected.path == actual.path;
  }

  static bool requestBelongsToVideo(
    String expectedUrl,
    WebUri requestUrl, {
    String? currentSourceKey,
  }) {
    if (matchesVideoRequest(expectedUrl, requestUrl)) return true;
    final actual = Uri.tryParse(requestUrl.toString());
    if (actual == null ||
        (actual.scheme != 'http' && actual.scheme != 'https')) {
      return false;
    }
    final key = _resourceKey(actual);
    if (currentSourceKey != null && key == currentSourceKey) return true;
    // The inline page has no external scripts or media. Requests to its
    // virtual host are page resources, including favicon.ico. A different
    // HTTP(S) host/path is therefore the video request after a redirect.
    return actual.host != _pageHost;
  }

  static String _resourceKey(Uri uri) => '${uri.host}${uri.path}';

  static String? _extractNetError(Object? value) {
    final match = RegExp(r'net::ERR_[A-Z0-9_]+')
        .firstMatch(value?.toString() ?? '');
    return match?.group(0);
  }
}
