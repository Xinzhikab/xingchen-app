/// Native request matching uses the path, never query values masquerading as
/// media extensions. Static resources and known ad hosts take precedence.
bool isWebViewMediaRequest(String url, Map<String, String>? headers) {
  final uri = Uri.tryParse(url);
  if (uri == null || !const ['http', 'https'].contains(uri.scheme)) {
    return false;
  }
  final host = uri.host.toLowerCase();
  if (host.isEmpty ||
      const [
        'googleads',
        'googlesyndication',
        'adtrafficquality',
        'doubleclick',
      ].any(host.contains)) {
    return false;
  }
  final path = uri.path.toLowerCase();
  if (RegExp(r'\.(js|css|html|json|png|jpg|jpeg|webp|gif|svg|woff|woff2|wasm)$')
      .hasMatch(path)) {
    return false;
  }
  if (RegExp(r'\.(m3u8|mp4|flv)$').hasMatch(path)) return true;
  return headers?.entries.any(
        (entry) =>
            entry.key.toLowerCase() == 'range' &&
            entry.value.toLowerCase().startsWith('bytes='),
      ) ??
      false;
}

String webViewHost(Object? url) {
  final host = Uri.tryParse(url?.toString() ?? '')?.host ?? '';
  return RegExp(r'^[a-zA-Z0-9.:-]{1,100}$').hasMatch(host) ? host : 'unknown';
}

/// Rebuild only known stage messages. Arbitrary JS/console/error text must
/// never enter a diagnostic log, even if it contains no recognizable URL.
String? safeWebViewStage(String message) {
  final stage = const [
    'started loading',
    'loading completed',
    'Native intercepted',
    'HTTP error',
    'WebView error',
    'WebView initializing',
    'WebView ready',
    'Loading video source',
    'Parsing video source',
    'M3U8 source found',
  ].where(message.startsWith).firstOrNull;
  if (stage == null) return null;
  final url = RegExp(r'https?://[^\s]+').firstMatch(message)?.group(0);
  final host = url != null
      ? webViewHost(url)
      : RegExp(r'\bhost=([a-zA-Z0-9.:-]{1,100})(?:\s|$)')
            .firstMatch(message)
            ?.group(1);
  final code = RegExp(r'\bcode=(-?\d{1,6})(?:\s|$)')
      .firstMatch(message)
      ?.group(1);
  return '$stage${host == null ? '' : ' host=$host'}${code == null ? '' : ' code=$code'}';
}
