import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../kazumi/bean/widget/loading_indicator.dart';
import '../kazumi/modules/search/plugin_search_module.dart';
import '../kazumi/plugins/plugins.dart';
import '../kazumi/services/plugin/plugin_cookie_manager.dart';
import 'network_source_url.dart';
import 'network_source_widgets.dart';

class NetworkVerifyResult {
  const NetworkVerifyResult({required this.verified, this.harvestedResponse});

  final bool verified;
  final PluginSearchResponse? harvestedResponse;
}

/// Builds the visible verification page URL without making a request.
Uri buildVerifySearchUri(Plugin plugin, String keyword) =>
    _verifySearchUri(plugin, keyword);

Uri _verifySearchUri(Plugin plugin, String keyword) {
  final base = publicNetworkSourceUri(plugin.baseUrl);
  if (plugin.searchMode == 'api' || plugin.searchURL.trim().isEmpty) {
    return base;
  }
  final search = plugin.searchURL.replaceAll(
    '@keyword',
    Uri.encodeComponent(keyword),
  );
  // Validate before buildFullUrl normalizes away URL credentials.
  final target = publicNetworkSourceUri(base.resolve(search).toString());
  return publicNetworkSourceUri(plugin.buildFullUrl(target.toString()));
}

/// Adapter for the visible WebView, replaceable without a platform view in tests.
/// Readers are called only after the user presses the completion button.
class NetworkVerifyHooks {
  NetworkVerifyHooks._({
    required this.onLoadingChanged,
    required this.allowNavigation,
  });

  Future<String?> Function()? readUrl;
  Future<String> Function()? readDocumentCookie;
  Future<String> Function()? readUserAgent;
  Future<String> Function()? readHtml;
  Future<List<Cookie>> Function(Uri url)? readCookies;
  Future<void> Function()? reload;
  final ValueChanged<bool> onLoadingChanged;
  final bool Function(String url) allowNavigation;
}

class NetworkSourceVerifyPage extends StatefulWidget {
  const NetworkSourceVerifyPage({
    super.key,
    required this.plugin,
    required this.keyword,
    this.webViewBuilder,
    this.cookieSaver,
  });

  final Plugin plugin;
  final String keyword;
  final Widget Function(BuildContext, Uri, NetworkVerifyHooks)? webViewBuilder;
  final Future<void> Function(
    String pluginName,
    String pageUrl,
    String cookieString, {
    String? userAgent,
  })?
  cookieSaver;

  static Uri buildVerifySearchUri(Plugin plugin, String keyword) =>
      _verifySearchUri(plugin, keyword);

  @override
  State<NetworkSourceVerifyPage> createState() =>
      _NetworkSourceVerifyPageState();
}

class _NetworkSourceVerifyPageState extends State<NetworkSourceVerifyPage> {
  Uri? _initialUri;
  String? _error;
  bool _loading = true;
  bool _busy = false;
  int _navigation = 0;
  late final _hooks = NetworkVerifyHooks._(
    onLoadingChanged: _loadingChanged,
    allowNavigation: _allowNavigation,
  );

  bool get _current => mounted && ModalRoute.of(context)?.isCurrent != false;

  @override
  void initState() {
    super.initState();
    try {
      _initialUri = buildVerifySearchUri(widget.plugin, widget.keyword);
    } on FormatException {
      _error = '该规则未提供有效的公网验证地址';
      _loading = false;
    }
  }

  bool _allowNavigation(String url) {
    try {
      publicNetworkSourceUri(url);
      return true;
    } on FormatException {
      return false;
    }
  }

  void _loadingChanged(bool loading) {
    if (!mounted) return;
    if (loading) _navigation++;
    setState(() => _loading = loading);
  }

  Future<void> _refresh() async {
    if (_busy || !_current || _hooks.reload == null) return;
    try {
      await _hooks.reload!();
    } catch (_) {
      if (mounted && _current) networkSourceMessage(context, '网页刷新失败，请稍后重试');
    }
  }

  Future<void> _complete() async {
    if (_busy || !_current) return;
    final readUrl = _hooks.readUrl;
    final readCookie = _hooks.readDocumentCookie;
    final readUa = _hooks.readUserAgent;
    final readHtml = _hooks.readHtml;
    final readCookies = _hooks.readCookies;
    if (readUrl == null ||
        readCookie == null ||
        readUa == null ||
        readHtml == null ||
        readCookies == null) {
      networkSourceMessage(context, '网页尚未就绪，请稍后重试');
      return;
    }
    setState(() => _busy = true);
    final navigation = _navigation;
    try {
      final url = publicNetworkSourceUri(await readUrl() ?? '');
      if (!mounted || !_current) return;
      final data = await Future.wait([readCookie(), readUa(), readHtml()]);
      if (!mounted || !_current) return;
      final nativeCookies = await readCookies(url);
      if (!mounted || !_current) return;
      final finalUrl = publicNetworkSourceUri(await readUrl() ?? '');
      if (!mounted || !_current) return;
      if (navigation != _navigation || finalUrl != url) {
        networkSourceMessage(context, '网页已跳转，请待页面正常打开后重试');
        return;
      }
      final cookies = <String, String>{};
      for (final part in data[0].split(';')) {
        final equals = part.indexOf('=');
        if (equals > 0) {
          cookies[part.substring(0, equals).trim()] = part
              .substring(equals + 1)
              .trim();
        }
      }
      // Native cookies include HttpOnly values unavailable to document.cookie.
      for (final cookie in nativeCookies) {
        cookies[cookie.name] = cookie.value;
      }
      await (widget.cookieSaver ??
          PluginCookieManager.instance.saveFromWebView)(
        widget.plugin.name,
        url.toString(),
        cookies.entries
            .map((entry) => '${entry.key}=${entry.value}')
            .join('; '),
        userAgent: data[1],
      );
      if (!mounted || !_current) return;
      PluginSearchResponse? harvested;
      try {
        harvested = widget.plugin.parseHarvestedSearch(data[2]);
      } catch (_) {
        // Verification can succeed even if the page is not a search result.
      }
      Navigator.pop(
        context,
        NetworkVerifyResult(verified: true, harvestedResponse: harvested),
      );
    } catch (_) {
      if (mounted && _current) {
        networkSourceMessage(context, '读取验证信息失败，请刷新网页后重试');
      }
    } finally {
      if (_current) setState(() => _busy = false);
    }
  }

  Widget _webView(Uri uri) => InAppWebView(
    initialUrlRequest: URLRequest(url: WebUri(uri.toString())),
    initialSettings: InAppWebViewSettings(
      useShouldOverrideUrlLoading: true,
      allowFileAccess: false,
      allowContentAccess: false,
      javaScriptCanOpenWindowsAutomatically: false,
      supportMultipleWindows: false,
      mediaPlaybackRequiresUserGesture: true,
      cacheEnabled: false,
    ),
    onWebViewCreated: (controller) {
      _hooks.readUrl = () async => (await controller.getUrl())?.toString();
      _hooks.readDocumentCookie = () async =>
          (await controller.evaluateJavascript(source: 'document.cookie'))
              ?.toString() ??
          '';
      _hooks.readUserAgent = () async =>
          (await controller.evaluateJavascript(source: 'navigator.userAgent'))
              ?.toString() ??
          '';
      _hooks.readHtml = () async => await controller.getHtml() ?? '';
      _hooks.readCookies = (url) => CookieManager.instance().getCookies(
        url: WebUri(url.toString()),
        webViewController: controller,
      );
      _hooks.reload = controller.reload;
    },
    shouldOverrideUrlLoading: (controller, action) async =>
        _allowNavigation(action.request.url?.toString() ?? '')
        ? NavigationActionPolicy.ALLOW
        : NavigationActionPolicy.CANCEL,
    onLoadStart: (controller, url) async {
      if (!_allowNavigation(url?.toString() ?? '')) {
        await controller.stopLoading();
        if (mounted && _current) {
          _loadingChanged(false);
          networkSourceMessage(context, '已阻止非公网网页跳转');
        }
        return;
      }
      _loadingChanged(true);
    },
    onLoadStop: (_, _) => _loadingChanged(false),
    onReceivedError: (_, request, _) {
      if (request.isForMainFrame == true) _loadingChanged(false);
    },
    onCreateWindow: (_, _) async => false,
  );

  @override
  Widget build(BuildContext context) => NetworkSourceScaffold(
    title: '站点验证 · ${widget.plugin.name}',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: NetworkSourceNotice(
            _error ??
                '请在下方网页中手动完成站点验证，页面正常打开后点击『完成验证并重试』；'
                    '验证 Cookie 仅保存在本机当前会话内存，不会上传服务器。',
            error: _error != null,
          ),
        ),
        SizedBox(
          height: 36,
          child: _loading || _busy
              ? const Center(child: LoadingIndicator(size: 28))
              : null,
        ),
        Expanded(
          child: _initialUri == null
              ? const SizedBox.shrink()
              : widget.webViewBuilder?.call(context, _initialUri!, _hooks) ??
                    _webView(_initialUri!),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              TextButton(
                onPressed: _initialUri == null || _busy ? null : _refresh,
                child: const Text('刷新网页'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  onPressed: _initialUri == null || _busy ? null : _complete,
                  child: const Text('完成验证并重试'),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
