import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

typedef ChromiumVideoStateCallback = void Function(Map<String, dynamic> state);

/// Android Chromium video surface used for external room links.
class ChromiumVideoPlayer extends StatefulWidget {
  const ChromiumVideoPlayer({
    super.key,
    required this.url,
    required this.offset,
    required this.initialRate,
    required this.autoPlay,
    required this.onState,
    this.generation = 0,
    this.pageUrl,
    this.onReady,
    this.onRenderProcessGone,
  });

  final String url;
  final int offset;
  final double initialRate;
  final bool autoPlay;
  final int generation;
  final String? pageUrl;
  final ChromiumVideoStateCallback onState;
  final VoidCallback? onReady;
  final ValueChanged<RenderProcessGoneDetail>? onRenderProcessGone;

  @override
  State<ChromiumVideoPlayer> createState() => ChromiumVideoPlayerState();
}

class ChromiumVideoPlayerState extends State<ChromiumVideoPlayer> {
  static const retryDelaysMs = <int>[500, 1500, 3500];

  static Uri resolvePageOrigin(String? pageUrl) {
    final candidate = Uri.tryParse(pageUrl ?? '');
    if (candidate != null &&
        candidate.scheme == 'https' &&
        candidate.host.isNotEmpty) {
      return Uri(
        scheme: candidate.scheme,
        host: candidate.host,
        port: candidate.hasPort ? candidate.port : null,
      );
    }
    return Uri.parse('https://xingchen.invalid/');
  }

  InAppWebViewController? _controller;
  bool _loaded = false;
  String? _videoResourceKey;

  Uri get _pageOrigin => resolvePageOrigin(widget.pageUrl);

  String get _html {
    final encodedUrl = jsonEncode(widget.url);
    final offset = widget.offset.clamp(0, 2592000);
    final rate = widget.initialRate.clamp(0.25, 4.0);
    return '''<!doctype html>
<html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>html,body{margin:0;padding:0;background:#000;width:100%;height:100%;overflow:hidden}video{display:block;width:100%;height:100%;background:#000;object-fit:contain}</style>
</head><body><video id="video" playsinline webkit-playsinline preload="auto"></video>
<script>
(function(){
  const video=document.getElementById('video');
  const url=$encodedUrl;
  const startOffset=$offset;
  const initialRate=$rate;
  const retryDelays=[500,1500,3500];
  let retryCount=0;
  let retryTimer=null;
  let stableTimer=null;
  let sourceGeneration=0;
  let pendingRestore=null;
  let retrySnapshot=null;
  let shouldPlay=${widget.autoPlay};
  let playbackIntent=${widget.autoPlay};
  let restoring=false;
  let internalPause=false;
  let cancelled=false;
  let terminalError=false;
  let activeUrl=url;
  let nativeErrorCode='';
  function safeMessage(value){return String(value||'').replace(/https?:\\/\\/\\S+/g,'<url>').replace(/\\?.*/,'').slice(0,180);}
  function resourceKey(value){try{const parsed=new URL(value,document.baseURI);return parsed.host+parsed.pathname;}catch(e){return '';}}
  function snapshot(){return {currentTime:Number(video.currentTime||0),volume:Number(video.volume||0),muted:!!video.muted,playbackRate:Number(video.playbackRate||1),intentToPlay:playbackIntent};}
  function setPlaybackIntent(value){shouldPlay=!!value;playbackIntent=shouldPlay;if(retrySnapshot) retrySnapshot.intentToPlay=shouldPlay;}
  function send(type, extra){
    const buffered=video.buffered.length ? video.buffered.end(video.buffered.length-1) : 0;
    const mediaError=video.error;
    const currentSrc=video.currentSrc||video.src||'';
    const state={type:type,currentTime:Number(video.currentTime||0),duration:Number(video.duration||0),buffered:Number(buffered||0),paused:!!video.paused,ended:!!video.ended,readyState:video.readyState,networkState:video.networkState,errorCode:mediaError?.code||0,errorMessage:safeMessage(mediaError?.message),videoWidth:video.videoWidth||0,videoHeight:video.videoHeight||0,videoResourceKey:resourceKey(currentSrc),canPlayType:video.canPlayType('video/mp4')||'',volume:Number(video.volume||0),muted:!!video.muted,playbackRate:Number(video.playbackRate||1)};
    if(extra) Object.assign(state,extra);
    try{window.flutter_inappwebview.callHandler('state',state);}catch(e){}
  }
  function clearStableTimer(){if(stableTimer){clearTimeout(stableTimer);stableTimer=null;}}
  function clearRetryTimer(){sourceGeneration++;if(retryTimer){clearTimeout(retryTimer);retryTimer=null;}pendingRestore=null;}
  function cancelMediaSession(){
    cancelled=true;
    activeUrl='';
    clearRetryTimer();
    clearStableTimer();
    pendingRestore=null;
    retrySnapshot=null;
    retryCount=0;
    terminalError=true;
    nativeErrorCode='';
    restoring=true;
    setPlaybackIntent(false);
    internalPause=true;
    video.pause();
    internalPause=false;
    video.removeAttribute('src');
    video.load();
    restoring=false;
  }
  function loadNewSource(nextUrl){
    cancelled=false;
    terminalError=false;
    activeUrl=nextUrl;
    retryCount=0;
    retrySnapshot=null;
    pendingRestore=null;
    nativeErrorCode='';
    shouldPlay=${widget.autoPlay};
    playbackIntent=shouldPlay;
    video.src=activeUrl;
    video.load();
  }
  function isRetryable(error){
    if(cancelled || terminalError || !activeUrl) return false;
    const code=video.error?.code||0;
    const jsText=[error?.message,video.error?.message].filter(Boolean).join(' ').toUpperCase();
    if(jsText.includes('NET::ERR_FAILED')) return false;
    const knownJsNetwork=/NET::ERR_(CONNECTION_ABORTED|CONNECTION_CLOSED|CONNECTION_RESET|TIMED_OUT|NETWORK_CHANGED|INTERNET_DISCONNECTED)/.test(jsText);
    if(jsText) return knownJsNetwork;
    const nativeText=String(nativeErrorCode||'').toUpperCase();
    if(nativeText.includes('NET::ERR_FAILED')) return false;
    const knownNativeNetwork=/NET::ERR_(CONNECTION_ABORTED|CONNECTION_CLOSED|CONNECTION_RESET|TIMED_OUT|NETWORK_CHANGED|INTERNET_DISCONNECTED)/.test(nativeText);
    return nativeErrorCode ? knownNativeNetwork : (code===2 || knownNativeNetwork);
  }
  function scheduleRetry(){
    if(cancelled || terminalError || !activeUrl) return;
    clearStableTimer();
    if(retryTimer) return;
    if(retryCount>=retryDelays.length){send('error',{retryExhausted:true,nativeErrorCode:'net::ERR_FAILED'});return;}
    if(!retrySnapshot) retrySnapshot=snapshot();
    const saved=retrySnapshot;
    const delay=retryDelays[retryCount++];
    const generation=++sourceGeneration;
    send('networkRetry',{retryCount:retryCount,retryDelayMs:delay,diagnostic:{canPlayType:video.canPlayType('video/mp4')||'',errorCode:video.error?.code||0,networkState:video.networkState,readyState:video.readyState}});
    retryTimer=setTimeout(function(){
      retryTimer=null;
      if(cancelled || !activeUrl || generation!==sourceGeneration) return;
      restoring=true;
      nativeErrorCode='';
      internalPause=true;
      video.pause();
      internalPause=false;
      video.removeAttribute('src');
      video.load();
      video.src=activeUrl;
      video.load();
      pendingRestore=saved;
    },delay);
  }
  window.__xingchenCancelMedia=cancelMediaSession;
  window.__xingchenSetNativeErrorCode=function(code){nativeErrorCode=String(code||'');};
  window.__xingchenHandleNativeError=function(code,retry){
    if(cancelled || terminalError || !activeUrl) return;
    clearStableTimer();
    nativeErrorCode=String(code||'');
    if(retry) scheduleRetry(); else {clearRetryTimer();retrySnapshot=null;retryCount=0;}
  };
  window.__xingchenRetryMedia=function(){scheduleRetry();};
  window.__xingchenPlay=function(){if(cancelled || !activeUrl) return;setPlaybackIntent(true);video.play().catch(function(error){send('playError',{playError:String(error?.name||'unknown')});});};
  window.__xingchenPause=function(){if(cancelled || !activeUrl) return;setPlaybackIntent(false);video.pause();};
  ['loadstart','loadedmetadata','loadeddata','durationchange','canplay','playing','play','pause','waiting','stalled','timeupdate','ended','progress','abort','emptied'].forEach(function(name){video.addEventListener(name,function(){if(cancelled || !activeUrl) return;if(name==='play') setPlaybackIntent(true);if(name==='pause'&&!internalPause) setPlaybackIntent(false);if(name==='pause'||name==='abort'||name==='emptied'||name==='waiting'||name==='stalled') clearStableTimer();if(name==='playing'){nativeErrorCode='';clearStableTimer();stableTimer=setTimeout(function(){if(!cancelled&&!video.paused&&!video.error){retryCount=0;retrySnapshot=null;stableTimer=null;}},3000);} send(name);});});
  video.addEventListener('error',function(){
    if(cancelled || !activeUrl) return;
    clearStableTimer();
    restoring=false;
    const diagnostic={canPlayType:video.canPlayType('video/mp4')||'',errorCode:video.error?.code||0,networkState:video.networkState,readyState:video.readyState};
    const code=video.error?.code||0;
    if(code===3 || code===4){terminalError=true;clearRetryTimer();retrySnapshot=null;retryCount=0;send('error',diagnostic);return;}
    if(isRetryable(video.error) && retryCount<retryDelays.length){scheduleRetry();return;}
    terminalError=true;
    clearRetryTimer();
    retrySnapshot=null;
    retryCount=0;
    send('error',diagnostic);
  });
  video.addEventListener('loadedmetadata',function(){
    if(cancelled || !activeUrl) return;
    const restore=pendingRestore;
    pendingRestore=null;
    video.playbackRate=restore ? restore.playbackRate : initialRate;
    const resumeOffset=restore ? restore.currentTime : startOffset;
    if(resumeOffset>0 && Number.isFinite(video.duration) && resumeOffset<video.duration) video.currentTime=resumeOffset;
    if(restore){video.volume=restore.volume;video.muted=restore.muted;}
    restoring=false;
    send('ready');
    if(restore ? restore.intentToPlay : ${widget.autoPlay}) video.play().catch(function(error){send('playError',{playError:String(error?.name||'unknown')});});
  });
  loadNewSource(url);
})();
</script></body></html>''';
  }

  Future<void> _evaluate(String script) async {
    final controller = _controller;
    if (controller == null || !_loaded) return;
    await _evaluateRaw(controller, script);
  }

  Future<void> _evaluateRaw(
    InAppWebViewController controller,
    String script,
  ) async {
    try {
      await controller.evaluateJavascript(source: script);
    } catch (_) {}
  }

  Future<void> cancelMediaSession() async {
    final controller = _controller;
    if (controller == null) return;
    await _evaluateRaw(
      controller,
      'window.__xingchenCancelMedia&&window.__xingchenCancelMedia();',
    );
    _videoResourceKey = null;
  }

  Future<void> _loadHtml() async {
    final controller = _controller;
    if (controller == null) return;
    _loaded = false;
    await controller.loadData(
      data: _html,
      baseUrl: WebUri(_pageOrigin.toString()),
    );
  }

  @override
  void didUpdateWidget(covariant ChromiumVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url ||
        oldWidget.generation != widget.generation ||
        oldWidget.pageUrl != widget.pageUrl) {
      unawaited(() async {
        await cancelMediaSession();
        await _loadHtml();
      }());
    }
  }

  Future<void> play() =>
      _evaluate('window.__xingchenPlay&&window.__xingchenPlay();');
  Future<void> pause() =>
      _evaluate('window.__xingchenPause&&window.__xingchenPause();');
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
        databaseEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        allowsPictureInPictureMediaPlayback: true,
        useHybridComposition: true,
        hardwareAcceleration: true,
        mixedContentMode: MixedContentMode.MIXED_CONTENT_NEVER_ALLOW,
        upgradeKnownHostsToHTTPS: false,
        applicationNameForUserAgent: 'XingchenAndroid/1.1.20',
        transparentBackground: false,
        disableVerticalScroll: true,
        disableHorizontalScroll: true,
        supportZoom: false,
        cacheEnabled: false,
        safeBrowsingEnabled: true,
        useOnRenderProcessGone: true,
        sharedCookiesEnabled: true,
        thirdPartyCookiesEnabled: true,
      ),
      onWebViewCreated: (controller) {
        _controller = controller;
        controller.addJavaScriptHandler(
          handlerName: 'state',
          callback: (args) {
            if (args.isEmpty || args.first is! Map) return null;
            final state = Map<String, dynamic>.from(args.first as Map);
            final resourceKey = state['videoResourceKey'];
            if (resourceKey is String && resourceKey.isNotEmpty)
              _videoResourceKey = resourceKey;
            widget.onState(state);
            if (state['type'] == 'canplay' || state['type'] == 'playing')
              widget.onReady?.call();
            return null;
          },
        );
        unawaited(_loadHtml());
      },
      onLoadStop: (controller, url) {
        if (mounted) setState(() => _loaded = true);
      },
      onRenderProcessGone: (controller, detail) {
        widget.onState(<String, dynamic>{
          'type': 'renderProcessGone',
          'didCrash': detail.didCrash,
        });
        widget.onRenderProcessGone?.call(detail);
      },
      onReceivedError: (controller, request, error) {
        final isVideo = _isCurrentVideoRequest(request.url);
        final nativeErrorCode = _extractNetError(error.description);
        final retryable = isRetryableNetError(nativeErrorCode);
        if (isVideo) {
          final code = jsonEncode(nativeErrorCode ?? '');
          unawaited(
            _evaluate(
              'window.__xingchenHandleNativeError&&window.__xingchenHandleNativeError($code,$retryable);',
            ),
          );
        }
        widget.onState(<String, dynamic>{
          'type': isVideo && retryable
              ? 'networkError'
              : (isVideo ? 'error' : 'subresourceError'),
          'isForMainFrame': request.isForMainFrame,
          'nativeErrorType': error.type.toString(),
          'nativeErrorCode': nativeErrorCode,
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

  @override
  void dispose() {
    unawaited(cancelMediaSession());
    super.dispose();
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

  bool _isCurrentVideoRequest(WebUri requestUrl) => requestBelongsToVideo(
    widget.url,
    requestUrl,
    currentSourceKey: _videoResourceKey,
    pageHost: _pageOrigin.host,
  );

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
    String? pageHost,
  }) {
    if (matchesVideoRequest(expectedUrl, requestUrl)) return true;
    final actual = Uri.tryParse(requestUrl.toString());
    if (actual == null || (actual.scheme != 'http' && actual.scheme != 'https'))
      return false;
    final key = _resourceKey(actual);
    if (currentSourceKey != null && key == currentSourceKey) return true;
    final originHost = pageHost ?? Uri.tryParse(expectedUrl)?.host;
    return actual.host != originHost;
  }

  static String _resourceKey(Uri uri) => '${uri.host}${uri.path}';
  static String? _extractNetError(Object? value) =>
      RegExp(r'net::ERR_[A-Z0-9_]+')
          .firstMatch(value?.toString() ?? '')
          ?.group(0);

  static bool isRetryableNetError(String? code) {
    if (code == null || code.isEmpty) return false;
    return RegExp(
      r'NET::ERR_(CONNECTION_ABORTED|CONNECTION_CLOSED|CONNECTION_RESET|TIMED_OUT|NETWORK_CHANGED|INTERNET_DISCONNECTED)',
    ).hasMatch(code.toUpperCase());
  }

  static bool isRetryableMediaError({required int code, String? message}) {
    final text = message?.toUpperCase() ?? '';
    if (code == 3 || code == 4 || text.contains('NET::ERR_FAILED')) {
      return false;
    }
    return code == 2 || isRetryableNetError(text);
  }
}
