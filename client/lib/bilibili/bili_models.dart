class BiliException implements Exception {
  const BiliException(this.message, {this.code});
  final String message;
  final int? code;
  @override
  String toString() => message;
}

bool isBiliHttpsAuthority(Uri uri) =>
    uri.scheme == 'https' && uri.port == 443 && uri.userInfo.isEmpty;

bool allowsBiliVideoApiCookie(Uri uri) =>
    isBiliHttpsAuthority(uri) &&
    uri.host == 'api.bilibili.com' &&
    const {
      '/x/player/wbi/playurl',
      '/x/web-interface/view',
      '/x/web-interface/wbi/search/type',
      '/x/web-interface/nav',
    }.contains(uri.path);

bool isBiliBvid(String value) => RegExp(r'^BV[a-zA-Z0-9]{10}$').hasMatch(value);

/// Keep only the public, unsigned Bilibili thumbnail path.
String biliCover(String raw) {
  final uri = Uri.tryParse(raw.startsWith('//') ? 'https:$raw' : raw);
  if (uri == null ||
      !['https', 'http'].contains(uri.scheme) ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      !RegExp(r'^(?:[a-z0-9-]+\.)+hdslb\.com$').hasMatch(uri.host) ||
      !RegExp(
        r'^/[\w./-]+\.(?:jpg|webp|jpeg|png|avif)$',
        caseSensitive: false,
      ).hasMatch(uri.path)) {
    return '';
  }
  return 'https://${uri.host}${uri.path}';
}

class BiliSearchResult {
  const BiliSearchResult({
    required this.bvid,
    required this.title,
    required this.cover,
    required this.author,
    required this.playCount,
    required this.duration,
  });
  final String bvid;
  final String title;
  final String cover;
  final String author;
  final int playCount;
  final int duration;
}

class BiliPage {
  const BiliPage({
    required this.cid,
    required this.page,
    required this.part,
    required this.duration,
  });
  final int cid;
  final int page;
  final String part;
  final int duration;
}

class BiliEpisode {
  const BiliEpisode({
    required this.bvid,
    required this.cid,
    required this.page,
    required this.title,
    required this.duration,
    required this.cover,
  });

  final String bvid, title, cover;
  final int cid, page, duration;

  bool matches(String bvid, int cid) => this.bvid == bvid && this.cid == cid;

  BiliWatchPayload get payload => BiliWatchPayload(
    bvid: bvid,
    cid: cid,
    page: page,
    title: title,
    cover: cover,
  );
}

class BiliEpisodeSection {
  const BiliEpisodeSection({required this.title, required this.episodes});
  final String title;
  final List<BiliEpisode> episodes;
}

class BiliVideoDetail {
  const BiliVideoDetail({
    required this.bvid,
    required this.title,
    required this.description,
    required this.author,
    required this.cover,
    required this.pages,
    this.seasonSections = const [],
    this.playCount,
  });
  final String bvid;
  final String title;
  final String description;
  final String author;
  final String cover;
  final List<BiliPage> pages;
  final List<BiliEpisodeSection> seasonSections;
  final int? playCount;

  List<BiliEpisode> get seasonEpisodes => [
    for (final section in seasonSections) ...section.episodes,
  ];

  bool get usesSeason =>
      seasonSections.length > 1 ||
      (pages.length == 1 && seasonSections.isNotEmpty);

  List<BiliEpisode> get episodes => [
    for (final section in episodeSections) ...section.episodes,
  ];

  List<BiliEpisodeSection> get episodeSections {
    final parts = [
      for (final p in pages)
        BiliEpisode(
          bvid: bvid,
          cid: p.cid,
          page: p.page,
          title: pages.length > 1
              ? 'P${p.page}${p.part.isEmpty ? '' : ' · ${p.part}'}'
              : title,
          duration: p.duration,
          cover: cover,
        ),
    ];
    if (!usesSeason) {
      return [BiliEpisodeSection(title: 'B 站视频', episodes: parts)];
    }
    // The current video or some of its parts may be absent from the collection.
    final missing = parts
        .where(
          (part) => !seasonSections.any(
            (section) => section.episodes.any((e) => e.matches(bvid, part.cid)),
          ),
        )
        .toList();
    if (missing.isEmpty) return seasonSections;
    final containingVideo = seasonSections.indexWhere(
      (section) => section.episodes.any((e) => e.bvid == bvid),
    );
    final target = containingVideo < 0 ? 0 : containingVideo;
    return [
      for (var i = 0; i < seasonSections.length; i++)
        if (i == target)
          BiliEpisodeSection(
            title: seasonSections[i].title,
            episodes: [...missing, ...seasonSections[i].episodes],
          )
        else
          seasonSections[i],
    ];
  }
}

const biliUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

/// Device-local. Never serialize or pass URLs to the room.
class BiliPlaySource {
  BiliPlaySource({
    required String bvid,
    required this.quality,
    required this.label,
    required this.codec,
    required this.videoUrl,
    this.audioUrl,
  }) : headers = Map.unmodifiable({
         'Referer': 'https://www.bilibili.com/video/$bvid',
         'User-Agent': biliUserAgent,
       });
  final int quality;
  final String label;
  final String codec;
  final String videoUrl;
  final String? audioUrl;
  final Map<String, String> headers;
  bool get isDash => audioUrl != null;
}

/// The only room wire format. Treat incoming metadata as untrusted too.
class BiliWatchPayload {
  BiliWatchPayload({
    required this.bvid,
    required this.cid,
    required this.page,
    required String title,
    required String cover,
  }) : cover = biliCover(cover),
       title = _publicTitle(title, bvid) {
    if (!isBiliBvid(bvid) || cid <= 0 || page <= 0) {
      throw const BiliException('视频信息无效');
    }
  }

  static String _publicTitle(String title, String fallback) {
    if (title.trim().isEmpty ||
        title.length > 256 ||
        RegExp(
          r'//|cookie\s*[:=]|(?:sessdata|bili_jct|dedeuserid|w_rid|access_key|token)\s*=',
          caseSensitive: false,
        ).hasMatch(title)) {
      return fallback;
    }
    return title.trim();
  }

  factory BiliWatchPayload.fromJson(Map<String, dynamic> json) {
    if (json case {
      'platform': 'bilibili',
      'bvid': String bv,
      'cid': int cid,
      'page': int page,
      'title': String title,
      'cover': String cover,
    }) {
      return BiliWatchPayload(
        bvid: bv,
        cid: cid,
        page: page,
        title: title,
        cover: cover,
      );
    }
    throw const BiliException('视频信息无效');
  }

  final String bvid;
  final int cid;
  final int page;
  final String title;
  final String cover;

  Map<String, Object> toJson() => {
    'platform': 'bilibili',
    'bvid': bvid,
    'cid': cid,
    'page': page,
    'title': title,
    'cover': cover,
  };
}

class BiliSelectionResult {
  const BiliSelectionResult({required this.payload, required this.source});
  final BiliWatchPayload payload;
  final BiliPlaySource source;
}
