import 'bili_models.dart';

class BiliVideoId {
  const BiliVideoId._(this.bvid, this.aid, this.page);
  final String? bvid;
  final int? aid;
  final int page;
}

/// [redirect] must return only one Location header, without following it.
class BiliParser {
  const BiliParser(this.redirect);
  final Future<String?> Function(Uri uri) redirect;

  static final _link = RegExp(
    r'''https?://[^\s<>"'【】。，！？、（）]+''',
    caseSensitive: false,
  );
  static final _sharedId = RegExp(
    r'(?:^|[^a-zA-Z0-9])((?:BV[a-zA-Z0-9]{10}|[aA][vV][1-9]\d*)(?:\?p=\d+)?)(?![a-zA-Z0-9])',
  );
  static final _av = RegExp(r'^[aA][vV]([1-9]\d*)$');

  /// Returns null for a keyword. An invalid link must never become a search.
  Future<BiliVideoId?> parse(String input) async {
    final text = input.trim();
    final match = _link.firstMatch(text);
    if (match == null) {
      final id = text.split('?').first;
      if (isBiliBvid(id) || _av.hasMatch(id))
        return _video(id, _page(Uri.tryParse(text)) ?? 1);
      final shared = _sharedId.firstMatch(text)?[1];
      if (shared == null) return null;
      return _video(shared.split('?').first, _page(Uri.tryParse(shared)) ?? 1);
    }
    var uri = Uri.tryParse(match[0]!.replaceFirst(RegExp(r'[.,!;)\]]+$'), ''));
    int? page;
    for (var hop = 0; hop <= 3; hop++) {
      if (uri == null ||
          uri.scheme != 'https' ||
          uri.port != 443 ||
          uri.userInfo.isNotEmpty ||
          !_allowed(uri.host, hop)) {
        throw const BiliException('仅支持 B 站官方 HTTPS 视频链接');
      }
      page ??= _page(uri);
      if (uri.host != 'b23.tv') {
        final parts = uri.pathSegments;
        if (parts.length >= 2 && parts.first == 'video') {
          return _video(parts[1], page ?? 1);
        }
      }
      if (hop == 3) break;
      final next = await redirect(uri);
      if (next == null || next.trim().isEmpty) break;
      try {
        uri = uri.resolve(next);
      } on FormatException {
        throw const BiliException('视频链接无效');
      }
    }
    throw const BiliException('无法解析短链，请粘贴视频页链接或 BV 号');
  }

  static bool _allowed(String host, int hop) =>
      (hop == 0 && host == 'b23.tv') ||
      RegExp(r'^(?:[a-z0-9-]+\.)+bilibili\.com$').hasMatch(host);

  static int? _page(Uri? uri) {
    final value = uri?.queryParameters['p'];
    if (value == null) return null;
    final page = int.tryParse(value);
    if (page == null || page < 1) throw const BiliException('分 P 编号无效');
    return page;
  }

  static BiliVideoId _video(String id, int page) {
    if (isBiliBvid(id)) return BiliVideoId._(id, null, page);
    final aid = int.tryParse(_av.firstMatch(id)?[1] ?? '');
    if (aid == null) throw const BiliException('无法识别视频编号');
    return BiliVideoId._(null, aid, page);
  }
}
