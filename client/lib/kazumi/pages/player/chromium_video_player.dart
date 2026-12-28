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
  InAppWebViewController? _controller;
  bool _loaded = false;

  String get _html {
    final encodedUrl = jsonEncode(widget.url);
    final offset = widget.offset.clamp(0, 2592000);
    final rate = widget.initialRate.clamp(0.25, 4.0);
    final autoplay = widget.autoPlay ? 'true' : 'false';
    return '''<!doctype html>
<html><head><meta name="viewport" content="width=device-width,initial-scale=1,maximum-scale=1,user-scalable=no">
<style>html,body{margin:0;padding:0;background:#000;width:100%;height:100%;overflow:hidden}video{display:block;width:100%;height:100%;background:#000;object-fit:contain}</style>
</head><body><video id="video" playsinline webkit-playsinline preload="auto" autoplay="$autoplay"></video>
<script>
(function(){
  const video=document.getElementById('video');
  const url=$encodedUrl;
  const startOffset=$offset;
  const initialRate=$rate;
  let started=false;
  function send(type){
    const buffered=video.buffered.length ? video.buffered.end(video.buffered.length-1) : 0;
    const state={type:type,currentTime:Number(video.currentTime||0),duration:Number(video.duration||0),buffered:Number(buffered||0),paused:!!video.paused,ended:!!video.ended,readyState:video.readyState,videoWidth:video.videoWidth||0,videoHeight:video.videoHeight||0};
    try{window.flutter_inappwebview.callHandler('state',state);}catch(e){}
  }
  ['loadedmetadata','durationchange','canplay','playing','pause','waiting','stalled','timeupdate','ended','error','progress'].forEach(function(name){video.addEventListener(name,function(){send(name);});});
  video.addEventListener('loadedmetadata',function(){
    video.playbackRate=initialRate;
    if(startOffset>0 && Number.isFinite(video.duration) && startOffset<video.duration) video.currentTime=startOffset;
    send('ready');
    if($autoplay) video.play().catch(function(){});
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
      initialData: InAppWebViewInitialData(
        data: _html,
        baseUrl: WebUri('https://player.xingchen.invalid/'),
      ),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        domStorageEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        allowsPictureInPictureMediaPlayback: true,
        useHybridComposition: true,
        hardwareAcceleration: true,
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
            widget.onState(state);
            if (state['type'] == 'ready' ||
                state['type'] == 'loadedmetadata' ||
                state['type'] == 'canplay') {
              widget.onReady?.call();
            }
            return null;
          },
        );
      },
      onLoadStop: (controller, url) {
        if (mounted) setState(() => _loaded = true);
      },
      onReceivedError: (controller, request, error) {
        widget.onState(<String, dynamic>{
          'type': 'error',
          'description': error.description,
        });
      },
    );
  }
}
