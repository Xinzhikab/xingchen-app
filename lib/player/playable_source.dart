import '../source_v2.dart';

/// One ephemeral input to the native player. Room state contains the logical
/// selection only. Never serialize or log this object, its URL or its headers.
final class PlayableSource {
  PlayableSource(
    this.url, {
    Map<String, String> headers = const {},
    this.live = false,
    String? format,
  }) : headers = Map.unmodifiable(headers),
       hls = format?.toLowerCase() == 'hls' || _playlist(url),
       expiresAt = null,
       refreshAt = null,
       isRelay = false;

  PlayableSource._(
    Uri uri,
    this.live, {
    this.expiresAt,
    this.refreshAt,
    this.isRelay = false,
  }) : url = uri.toString(),
       headers = const {},
       hls = _playlist(uri.toString());

  factory PlayableSource.authorized(
    SourcePlaybackAuthorization grant, {
    required bool live,
  }) => switch (grant) {
    SourceDirectAuthorization(:final url, :final expiresAt, :final refreshAt) =>
      PlayableSource._(url, live, expiresAt: expiresAt, refreshAt: refreshAt),
    SourcePublicAuthorization(:final url) => PlayableSource._(url, live),
    SourceRoomFileAuthorization(:final url, :final expiresAt) =>
      PlayableSource._(url, live, expiresAt: expiresAt),
    SourceAppAuthorization() => throw const FormatException('App content'),
  };

  final String url;
  final Map<String, String> headers;
  final bool live, hls, isRelay;
  final DateTime? expiresAt, refreshAt;

  static bool _playlist(String raw) =>
      Uri.tryParse(raw)?.path.toLowerCase().endsWith('.m3u8') == true;

  bool get local =>
      url.startsWith('file://') ||
      url.startsWith('/') ||
      RegExp(r'^[a-zA-Z]:[\\/]').hasMatch(url);
  bool get canUseRanges => !live && !hls && !isRelay && refreshAt != null;
  bool get hlsVod => hls && !live && !local;
  bool canOpen(DateTime now) => expiresAt?.isAfter(now) ?? true;

  PlayableSource relay(Uri endpoint) {
    if (!canUseRanges ||
        endpoint.scheme != 'http' ||
        endpoint.host != '127.0.0.1' ||
        !endpoint.hasPort ||
        endpoint.userInfo.isNotEmpty ||
        endpoint.hasQuery ||
        endpoint.hasFragment) {
      throw const FormatException('Invalid relay');
    }
    return PlayableSource._(
      endpoint,
      false,
      refreshAt: refreshAt,
      isRelay: true,
    );
  }

  // Let the HLS demuxer own playlists, variant choice and segment requests.
  // Reset every option on reuse, including when changing from VOD to live.
  Map<String, String> cacheOptions({bool lowMemory = false}) {
    final vod = hlsVod;
    final seconds = live ? '3' : (vod && !lowMemory ? '45' : '20');
    return {
      'demuxer-readahead-secs': seconds,
      'cache-secs': seconds,
      'cache-pause-initial': vod ? 'yes' : 'no',
      'cache-pause-wait': vod ? '2' : (isRelay ? '3' : '1'),
      'demuxer-max-bytes': ((lowMemory ? 32 : 64) * 1024 * 1024).toString(),
    };
  }
}
