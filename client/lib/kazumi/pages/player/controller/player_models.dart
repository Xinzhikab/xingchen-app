import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';

enum MpvFallbackMode { software, dolbyVision }

class PlaybackInitParams {
  final String videoUrl;
  final String? audioUrl;
  final bool external;
  final int offset;
  final bool isLocalPlayback;
  final VideoSourceFormat videoSourceFormat;
  final int bangumiId;
  final String pluginName;
  final int episode;
  final int danmakuEpisodeNumber;
  final String pageUrl;

  /// Parsed title number online, downloaded episode number offline.
  final int? sortNumber;
  final Map<String, String> httpHeaders;
  final bool adBlockerEnabled;
  final String episodeTitle;
  final String referer;
  final int currentRoad;
  final String? coverUrl;
  final String? bangumiName;
  final bool useMedia3;
  final bool forceSoftwareDecode;
  final MpvFallbackMode? mpvFallbackMode;
  bool get isMpvFallback => forceSoftwareDecode || mpvFallbackMode != null;
  final int? startPositionMs;
  final bool autoPlay;
  final bool isLive;
  final double? roomSpeed;
  final String? playbackRouteReason;

  const PlaybackInitParams({
    required this.videoUrl,
    this.audioUrl,
    this.external = false,
    required this.offset,
    required this.isLocalPlayback,
    required this.bangumiId,
    required this.pluginName,
    required this.episode,
    required this.danmakuEpisodeNumber,
    required this.httpHeaders,
    required this.adBlockerEnabled,
    required this.episodeTitle,
    required this.referer,
    required this.currentRoad,
    this.videoSourceFormat = VideoSourceFormat.auto,
    this.pageUrl = '',
    this.sortNumber,
    this.coverUrl,
    this.bangumiName,
    this.useMedia3 = false,
    this.forceSoftwareDecode = false,
    this.mpvFallbackMode,
    this.startPositionMs,
    this.autoPlay = true,
    this.isLive = false,
    this.roomSpeed,
    this.playbackRouteReason,
  });

  PlaybackInitParams copyWith({
    bool? useMedia3,
    bool? forceSoftwareDecode,
    MpvFallbackMode? mpvFallbackMode,
    bool? autoPlay,
    int? offset,
    int? startPositionMs,
    String? playbackRouteReason,
  }) => PlaybackInitParams(
    videoUrl: videoUrl,
    audioUrl: audioUrl,
    external: external,
    offset: offset ?? this.offset,
    isLocalPlayback: isLocalPlayback,
    videoSourceFormat: videoSourceFormat,
    bangumiId: bangumiId,
    pluginName: pluginName,
    episode: episode,
    danmakuEpisodeNumber: danmakuEpisodeNumber,
    pageUrl: pageUrl,
    sortNumber: sortNumber,
    httpHeaders: httpHeaders,
    adBlockerEnabled: adBlockerEnabled,
    episodeTitle: episodeTitle,
    referer: referer,
    currentRoad: currentRoad,
    coverUrl: coverUrl,
    bangumiName: bangumiName,
    useMedia3: useMedia3 ?? this.useMedia3,
    forceSoftwareDecode: forceSoftwareDecode ?? this.forceSoftwareDecode,
    mpvFallbackMode: mpvFallbackMode ?? this.mpvFallbackMode,
    startPositionMs: startPositionMs ?? this.startPositionMs,
    isLive: isLive,
    roomSpeed: roomSpeed,
    autoPlay: autoPlay ?? this.autoPlay,
    playbackRouteReason: playbackRouteReason ?? this.playbackRouteReason,
  );
}

class SyncPlayChatMessage {
  final String username;
  final String message;
  final bool fromRemote;
  final DateTime time;

  SyncPlayChatMessage({
    required this.username,
    required this.message,
    this.fromRemote = true,
    DateTime? time,
  }) : time = time ?? DateTime.now();
}
