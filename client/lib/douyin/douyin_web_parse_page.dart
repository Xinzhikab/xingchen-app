import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../auth_service.dart' show NetworkLogController;
import '../kazumi/bean/widget/loading_indicator.dart';
import '../network_sources/network_source_url.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_widgets.dart';
import 'douyin_auth.dart';
import 'douyin_models.dart';
import 'douyin_parser.dart';
import 'douyin_service.dart';
import 'douyin_web_cookies.dart';

/// Opened only by a deliberate tap. Observes normal browser media requests;
/// validation/CAPTCHA remains entirely user-operated. No JS bridge accepts
/// arbitrary URLs from webpage code, and no vault cookie enters the browser.
class DouyinWebParsePage extends StatefulWidget {
  const DouyinWebParsePage({super.key, required this.awemeId, this.auth});
  final String awemeId;
  final DouyinAuth? auth;
  @override
  State<DouyinWebParsePage> createState() => _DouyinWebParsePageState();
}

class _DouyinWebParsePageState extends State<DouyinWebParsePage> {
  late final int? _generation;
  InAppWebViewController? _web;
  Timer? _timer;
  bool _prepared = false,
      _done = false,
      _reading = false,
      _closing = false,
      _prepareFailed = false;
  String _status = '正在准备网页…';
  bool get _current =>
      mounted &&
      !_closing &&
      !_done &&
      _generation == widget.auth?.accountGeneration;
  @override
  void initState() {
    super.initState();
    _generation = widget.auth?.accountGeneration;
    widget.auth?.addListener(_changed);
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      if (!isDouyinVideoId(widget.awemeId)) throw const FormatException();
      await DouyinWebCookies.clear();
      if (_current) {
        setState(() {
          _prepared = true;
          _status = '请在网页中播放视频；如遇验证，请亲自操作';
        });
      }
    } catch (_) {
      if (_current) {
        setState(() {
          _prepareFailed = true;
          _status = '安全浏览器暂不可用，请返回重试';
        });
      }
    }
  }

  void _changed() {
    if (!_current && !_closing && mounted) {
      _closing = true;
      final route = ModalRoute.of(context);
      final navigator = Navigator.of(context);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && route?.isActive == true) navigator.removeRoute(route!);
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
  }

  @override
  void dispose() {
    widget.auth?.removeListener(_changed);
    _timer?.cancel();
    final web = _web;
    _web = null;
    unawaited(DouyinWebCookies.clearOnExit(web));
    super.dispose();
  }

  void _accept(DouyinVideoDetail detail) {
    if (!_current ||
        detail.awemeId != widget.awemeId ||
        detail.sources.isEmpty) {
      return;
    }
    _done = true;
    _timer?.cancel();
    Navigator.pop(context, detail);
  }

  void _observe(String raw) {
    if (!_current) return;
    try {
      final uri = publicNetworkSourceUri(raw);
      final host = uri.host;
      if (uri.queryParameters.keys.any(
        (key) => DouyinAuth.cookieNames.any(
          (name) => name.toLowerCase() == key.toLowerCase(),
        ),
      )) {
        return;
      }
      // Only official public media CDNs, never blob/data URLs or API traffic.
      if (uri.scheme != 'https' ||
          uri.port != 443 ||
          !const [
            'douyinvod.com',
            'douyincdn.com',
            'bytecdn.cn',
            'byteimg.com',
          ].any((domain) => host == domain || host.endsWith('.$domain')) ||
          !RegExp(r'\.mp4(?:$|/)|/video/|/play/').hasMatch(uri.path)) {
        return;
      }
      _accept(
        DouyinVideoDetail(
          awemeId: widget.awemeId,
          title: '抖音作品',
          author: '',
          cover: '',
          durationSec: 0,
          sources: [DouyinPlaySource(label: '网页检测', url: uri.toString())],
        ),
      );
    } catch (_) {
      /* Ignore non-media resource requests. */
    }
  }

  Future<void> _read() async {
    if (!_current || _web == null || _reading) return;
    _reading = true;
    try {
      final raw = await _web!.evaluateJavascript(
        source: '''(function() {
        const scripts = Array.from(document.scripts).filter(s =>
          s.id === 'RENDER_DATA' || s.id === '_ROUTER_DATA' || s.textContent.includes('_ROUTER_DATA'));
        return scripts.map(s => s.outerHTML).join('');
      })()''',
      );
      if (!_current) return;
      if (raw is String) {
        final detail = DouyinService.parseSharePage(raw, widget.awemeId);
        if (detail != null) _accept(detail);
      }
      if (!_current) return;
      final media = await _web!.evaluateJavascript(
        source: '''(function() {
        const video = document.querySelector('video');
        return video ? (video.currentSrc || video.src || '') : '';
      })()''',
      );
      if (media is String) _observe(media);
      if (_current) setState(() => _status = '尚未检测到直链，请先播放视频或亲自完成网页验证');
    } catch (_) {
      if (_current) {
        NetworkLogController.instance.addFailure(
          '抖音网页解析 · 读取',
          const FormatException(),
        );
        setState(() => _status = '网页暂不可读取，请完成验证后重试');
      }
    } finally {
      _reading = false;
    }
  }

  @override
  Widget build(BuildContext context) => ThemePackBackground(
    slot: ThemeAssetSlot.otherBg,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('网页内解析'),
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  Text(_status),
                  TextButton(
                    onPressed: _prepared ? _read : null,
                    child: const Text('检测播放地址'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: !_prepared
                  ? (_prepareFailed
                        ? const SizedBox.shrink()
                        : const Center(child: LoadingIndicator()))
                  : InAppWebView(
                      initialUrlRequest: URLRequest(
                        url: WebUri(
                          'https://www.douyin.com/video/${widget.awemeId}',
                        ),
                      ),
                      initialSettings: InAppWebViewSettings(
                        cacheEnabled: false,
                        sharedCookiesEnabled: false,
                        thirdPartyCookiesEnabled: false,
                        useShouldOverrideUrlLoading: true,

                        mediaPlaybackRequiresUserGesture: true,
                      ),
                      onWebViewCreated: (controller) => _web = controller,
                      shouldOverrideUrlLoading: (_, action) async {
                        final uri = Uri.tryParse(
                          action.request.url?.toString() ?? '',
                        );
                        // Keep the browser on this work, so recommendations cannot be
                        // mistaken for the selected video's stream.
                        return _current &&
                                uri != null &&
                                isDouyinHttpsHost(uri) &&
                                (uri.path == '/' ||
                                    uri.path == '/video/${widget.awemeId}' ||
                                    uri.path == '/video/${widget.awemeId}/')
                            ? NavigationActionPolicy.ALLOW
                            : NavigationActionPolicy.CANCEL;
                      },
                      onLoadStop: (_, _) {
                        _read();
                        _timer?.cancel();
                        _timer = Timer.periodic(
                          const Duration(seconds: 3),
                          (_) => _read(),
                        );
                      },
                      onReceivedError: (_, request, error) {
                        if (_current && request.isForMainFrame == true) {
                          setState(() => _status = '网页加载失败，请返回重试');
                        }
                      },
                    ),
            ),
          ],
        ),
      ),
    ),
  );
}
