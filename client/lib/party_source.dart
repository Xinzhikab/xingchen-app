import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'network_sources/network_source_url.dart';
import 'bilibili/bili_models.dart';
import 'live/live_http.dart';
import 'live/live_models.dart';

/// Public identifiers survive a room snapshot, unlike transient playback URLs.
/// Network streams share only a validated URL and optional public referer.
/// Never serialize account cookies or arbitrary HTTP headers.
class PartySource {
  PartySource.video(BiliWatchPayload payload)
    : video = payload,
      title = payload.title,
      platform = null,
      roomId = null,
      networkUrl = null,
      networkReferer = null;

  PartySource.live(LivePlatform site, String id, String name)
    : networkUrl = null,
      networkReferer = null,
      platform = site,
      roomId = numericId(id),
      video = null,
      title =
          name.trim().isEmpty ||
              name.length > 256 ||
              RegExp(
                r'//|cookie|sessdata|bili_jct|dedeuserid|token=|[\x00-\x1f]',
                caseSensitive: false,
              ).hasMatch(name)
          ? '${site.label}直播'
          : name.trim();

  factory PartySource.network({
    required String url,
    required String title,
    String? referer,
  }) {
    if (url.length > 2048) throw const FormatException('播放地址不能超过 2048 字符');
    final uri = publicNetworkSourceUri(url);
    final cleanedTitle = title.trim();
    if (RegExp(
      r'cookie|token|sessdata|bili_jct|authorization|bearer|https?://|[\x00-\x1f\x7f]',
      caseSensitive: false,
    ).hasMatch(cleanedTitle)) {
      throw const FormatException('影片标题不能包含链接或账号凭据');
    }
    String? safeReferer;
    if (referer != null && referer.trim().isNotEmpty && referer.length <= 512) {
      try {
        final ref = publicNetworkSourceUri(referer.trim());
        safeReferer = Uri(
          scheme: ref.scheme,
          host: ref.host,
          port: ref.hasPort ? ref.port : null,
          path: ref.path,
        ).toString();
      } on FormatException {
        // An optional invalid header must never enter the room descriptor.
      }
    }
    return PartySource._network(
      uri.removeFragment().toString(),
      cleanedTitle.isEmpty
          ? '网络影片'
          : String.fromCharCodes(cleanedTitle.runes.take(256)),
      safeReferer,
    );
  }

  PartySource._network(this.networkUrl, this.title, this.networkReferer)
    : video = null,
      platform = null,
      roomId = null;

  final String? networkUrl;
  final String? networkReferer;
  bool get isNetwork => networkUrl != null;

  final BiliWatchPayload? video;
  final LivePlatform? platform;
  final String? roomId;
  final String title;
  bool get isLive => platform != null;

  String get _path {
    final v = video;
    return v == null
        ? '${platform!.name}/$roomId'
        : [v.bvid, v.cid, v.page].join('/');
  }

  String get descriptor => isNetwork
      ? 'net://${sha256.convert(utf8.encode(networkUrl!)).toString().substring(0, 16)}'
      : (isLive ? 'live://' : 'bili://') + _path;
  Map<String, dynamic> get fields => {
    'quarkPath': descriptor,
    'url': isNetwork
        ? networkUrl!
        : (isLive ? 'https://live.syncwe/' : 'https://bili.syncwe/') + _path,
    'referer': ?networkReferer,
    'name': title,
    'isLive': isLive,
  };

  static PartySource? parse(Map playback) {
    final id = playback['fileId'];
    if (id is! String || !id.startsWith('remote:')) return null;
    final remote = playback['remote'];
    final name = remote is Map && remote['name'] is String
        ? remote['name'] as String
        : '';
    final path = remote is Map ? remote['quarkPath'] : null;
    final raw = path is String && path.isNotEmpty ? path : id.substring(7);
    if (raw.startsWith('net://') || id.startsWith('remote:net://')) {
      if (remote is! Map ||
          remote['url'] is! String ||
          !RegExp(r'^net://[0-9a-f]{16}$').hasMatch(raw) ||
          id != 'remote:$raw' ||
          remote['isLive'] == true) {
        return null;
      }
      try {
        final source = PartySource.network(
          url: remote['url'] as String,
          title: name,
          referer: remote['referer'] is String
              ? remote['referer'] as String
              : null,
        );
        return source.descriptor == raw ? source : null;
      } on FormatException {
        return null;
      }
    }
    final live = RegExp(r'^live://(bilibili|douyu|huya|douyin)/([0-9]{1,20})$')
        .firstMatch(raw);
    if (live != null) {
      return PartySource.live(
        LivePlatform.values.byName(live[1]!),
        live[2]!,
        name,
      );
    }
    final vod = RegExp(
      r'^bili://(BV[a-zA-Z0-9]{10})/([1-9]\d{0,17})/([1-9]\d{0,7})$',
    ).firstMatch(raw);
    if (vod == null) return null;
    return PartySource.video(
      BiliWatchPayload(
        bvid: vod[1]!,
        cid: int.parse(vod[2]!),
        page: int.parse(vod[3]!),
        title: name,
        cover: '',
      ),
    );
  }
}
