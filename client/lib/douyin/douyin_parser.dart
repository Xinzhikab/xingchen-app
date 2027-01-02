import 'douyin_models.dart';

enum DouyinInputKind { videoId, shortLink, liveLink, keyword }

class DouyinInput {
  const DouyinInput(this.kind, this.value);
  final DouyinInputKind kind;
  final String value;
  String? get awemeId => kind == DouyinInputKind.videoId ? value : null;
}

bool isDouyinVideoId(String value) => RegExp(r'^\d{15,22}$').hasMatch(value);

bool isDouyinHttpsHost(Uri uri) =>
    uri.scheme == 'https' &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    const [
      'douyin.com',
      'iesdouyin.com',
    ].any((domain) => uri.host == domain || uri.host.endsWith('.$domain'));

bool isDouyinLiveLink(Uri uri) =>
    uri.scheme == 'https' &&
    uri.port == 443 &&
    uri.userInfo.isEmpty &&
    const ['live.douyin.com', 'webcast.amemv.com'].contains(uri.host);

/// Deliberately narrower than the redirect whitelist. Never send a cookie to
/// CDN hosts, short links, unexpected API routes, or alternate TLS ports.
bool allowsDouyinCookie(Uri uri) {
  if (!isDouyinHttpsHost(uri)) return false;
  return switch (uri.host) {
    'live.douyin.com' => const {
      '/',
      '/webcast/web/partition/detail/room/v2/',
      '/webcast/room/web/enter/',
    }.contains(uri.path),
    'www.douyin.com' =>
      const {
            '/aweme/v1/web/live/search/',
            '/aweme/v1/web/aweme/detail/',
            '/aweme/v1/web/general/search/single/',
            '/aweme/v1/web/search/item/',
          }.contains(uri.path) ||
          RegExp(r'^/video/\d{15,22}/?$').hasMatch(uri.path),
    'www.iesdouyin.com' => RegExp(
      r'^/share/video/\d{15,22}/?$',
    ).hasMatch(uri.path),
    _ => false,
  };
}

DouyinInput parseDouyinInput(String raw) {
  final text = raw.trim();
  if (text.isEmpty || text.length > 16384) {
    throw const DouyinException('请输入抖音链接、分享口令或关键词');
  }
  if (isDouyinVideoId(text)) return DouyinInput(DouyinInputKind.videoId, text);
  final match = RegExp(
    r'''https?://[^\s<>"'，。！？、）】]+''',
    caseSensitive: false,
  ).firstMatch(text);
  if (match == null) {
    if (text.contains('://') ||
        RegExp(r'^(?:www\.|v\.|live\.)').hasMatch(text)) {
      throw const DouyinException('请使用完整的 HTTPS 抖音链接');
    }
    return DouyinInput(DouyinInputKind.keyword, text);
  }
  final url = match.group(0)!.replaceFirst(RegExp(r'[)\]}.,;!？；：]+$'), '');
  final uri = Uri.tryParse(url);
  if (uri != null && isDouyinLiveLink(uri)) {
    return DouyinInput(DouyinInputKind.liveLink, url);
  }
  if (uri == null || !isDouyinHttpsHost(uri)) {
    throw const DouyinException('仅支持安全的 HTTPS 抖音链接');
  }
  if (uri.host == 'v.douyin.com' && uri.pathSegments.any((p) => p.isNotEmpty)) {
    return DouyinInput(DouyinInputKind.shortLink, uri.toString());
  }
  String? id;
  if (const ['www.douyin.com', 'douyin.com'].contains(uri.host)) {
    id =
        RegExp(r'^/video/(\d{15,22})/?$').firstMatch(uri.path)?.group(1) ??
        uri.queryParameters['modal_id'] ??
        uri.queryParameters['aweme_id'];
  }
  if (const [
    'm.douyin.com',
    'www.iesdouyin.com',
    'iesdouyin.com',
  ].contains(uri.host)) {
    id = RegExp(r'^/share/video/(\d{15,22})/?$').firstMatch(uri.path)?.group(1);
  }
  if (id != null && isDouyinVideoId(id)) {
    return DouyinInput(DouyinInputKind.videoId, id);
  }
  throw const DouyinException('未找到抖音作品编号，请复制视频分享链接');
}
