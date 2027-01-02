import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../kazumi/bean/widget/loading_indicator.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_widgets.dart';
import 'douyin_auth.dart';
import 'douyin_models.dart';
import 'douyin_parser.dart';
import 'douyin_web_cookies.dart';

/// A user-operated login. No CAPTCHA scripts, remote cookie export or room
/// messages. The temporary webview is destroyed when its account retires.
class DouyinWebLoginPage extends StatefulWidget {
  const DouyinWebLoginPage({super.key, required this.auth});
  final DouyinAuth auth;
  @override
  State<DouyinWebLoginPage> createState() => _DouyinWebLoginPageState();
}

class _DouyinWebLoginPageState extends State<DouyinWebLoginPage> {
  late final int _generation;
  InAppWebViewController? _web;
  bool _busy = false, _prepared = false, _closing = false;
  String? _error;
  bool get _current =>
      mounted &&
      !_closing &&
      widget.auth.available &&
      _generation == widget.auth.accountGeneration;
  @override
  void initState() {
    super.initState();
    _generation = widget.auth.accountGeneration;
    widget.auth.addListener(_changed);
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      await DouyinWebCookies.clear();
      if (_current) setState(() => _prepared = true);
    } catch (_) {
      if (_current) setState(() => _error = '无法准备安全登录环境，请返回并使用粘贴 Cookie');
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
    widget.auth.removeListener(_changed);
    unawaited(DouyinWebCookies.clearOnExit(_web));
    _web = null;
    super.dispose();
  }

  Future<void> _save() async {
    if (!_current || _web == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final values = <String, String>{};
      for (final host in ['live.douyin.com', 'www.douyin.com']) {
        final cookies = await CookieManager.instance().getCookies(
          url: WebUri('https://$host/'),
          webViewController: _web,
        );
        if (!mounted || !_current) return;
        for (final cookie in cookies) {
          if (DouyinAuth.cookieNames.contains(cookie.name) &&
              cookie.value.isNotEmpty &&
              !RegExp(r'[^\x21-\x7e]|[;"\\]').hasMatch(cookie.value)) {
            values[cookie.name] = cookie.value;
          }
        }
      }
      await widget.auth.saveCookie(
        values.entries.map((e) => '${e.key}=${e.value}').join('; '),
      );
      if (mounted && _current) Navigator.pop(context, true);
    } catch (error) {
      if (_current) {
        setState(() {
          _error = error is DouyinException
              ? error.message
              : '未能读取登录 Cookie，请使用粘贴 Cookie 方式';
        });
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ThemePackBackground(
    slot: ThemeAssetSlot.otherBg,
    child: Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        title: const Text('网页登录抖音'),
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
                  const Text('请自行扫码或输入验证码；遇到验证请亲自完成。'),
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _busy ? null : _save,
                    child: const Text('完成并保存本机 Cookie'),
                  ),
                  if (_error != null)
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  if (_busy)
                    const SizedBox(height: 32, child: LoadingIndicator()),
                ],
              ),
            ),
            Expanded(
              child: !_prepared
                  ? (_error != null
                        ? const SizedBox.shrink()
                        : const Center(child: LoadingIndicator()))
                  : InAppWebView(
                      initialUrlRequest: URLRequest(
                        url: WebUri('https://www.douyin.com/'),
                      ),
                      initialSettings: InAppWebViewSettings(
                        cacheEnabled: false,
                        sharedCookiesEnabled: false,
                        thirdPartyCookiesEnabled: false,
                        useShouldOverrideUrlLoading: true,
                        javaScriptCanOpenWindowsAutomatically: false,
                      ),
                      onWebViewCreated: (controller) => _web = controller,
                      shouldOverrideUrlLoading: (_, action) async {
                        final uri = Uri.tryParse(
                          action.request.url?.toString() ?? '',
                        );
                        return _current && uri != null && isDouyinHttpsHost(uri)
                            ? NavigationActionPolicy.ALLOW
                            : NavigationActionPolicy.CANCEL;
                      },
                      onReceivedError: (_, request, error) {
                        if (_current && request.isForMainFrame == true) {
                          setState(() => _error = '网页加载失败，请重试或使用粘贴 Cookie 方式');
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
