import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';

enum MpvFallbackMode { software, dolbyVision, dolbyVisionProfile5 }

/// A sanitized audio track shared by Media3 and MPV.
class PlayerAudioTrack {
  const PlayerAudioTrack({
    required this.groupIndex,
    required this.trackIndex,
    required this.label,
    required this.language,
    required this.mimeType,
    this.channels,
    this.sampleRate,
    this.selected = false,
    this.supported = true,
    this.mpvTrackId,
  });

  final int groupIndex;
  final int trackIndex;
  final String label;
  final String language;
  final String mimeType;
  final int? channels;
  final int? sampleRate;
  final bool selected;
  final bool supported;
  final String? mpvTrackId;

  String get displayLabel {
    final parts = <String>[if (label.trim().isNotEmpty) label.trim()];
    if (language.trim().isNotEmpty && !parts.contains(language.trim())) {
      parts.add(language.trim());
    }
    if (channels case final int value when value > 0) parts.add('${value}ch');
    if (mimeType.trim().isNotEmpty) parts.add(mimeType.trim());
    return parts.isEmpty ? '音轨 ${trackIndex + 1}' : parts.join(' · ');
  }
}

enum AudioLoudnessPreset { off, light, standard, cinema }

extension AudioLoudnessPresetData on AudioLoudnessPreset {
  int get gainMb => switch (this) {
    AudioLoudnessPreset.off => 0,
    AudioLoudnessPreset.light => 500,
    AudioLoudnessPreset.standard => 1000,
    AudioLoudnessPreset.cinema => 1500,
  };

  String get label => switch (this) {
    AudioLoudnessPreset.off => '关闭',
    AudioLoudnessPreset.light => '轻度',
    AudioLoudnessPreset.standard => '标准',
    AudioLoudnessPreset.cinema => '影院人声',
  };
}

/// Keep the speed filter first and append only lavfi filters compiled into
/// Android libmpv (`equalizer`), without replacing scaletempo2.
String mpvAudioFilterChain(AudioLoudnessPreset preset) => switch (preset) {
  AudioLoudnessPreset.off => 'scaletempo2=max-speed=8',
  AudioLoudnessPreset.light =>
    'scaletempo2=max-speed=8,lavfi=[equalizer=f=65:width_type=h:width=90:g=-2,equalizer=f=1800:width_type=h:width=1200:g=2]',
  AudioLoudnessPreset.standard =>
    'scaletempo2=max-speed=8,lavfi=[equalizer=f=70:width_type=h:width=100:g=-3,equalizer=f=2200:width_type=h:width=1400:g=4]',
  AudioLoudnessPreset.cinema =>
    'scaletempo2=max-speed=8,lavfi=[equalizer=f=70:width_type=h:width=110:g=-4,equalizer=f=2400:width_type=h:width=1600:g=6]',
};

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
