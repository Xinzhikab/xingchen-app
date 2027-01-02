// ignore_for_file: library_private_types_in_public_api

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:xingchen/auth_service.dart' show NetworkLogLevel;
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/utils/constants.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/services/network/proxy_utils.dart';
import 'package:xingchen/kazumi/services/network/system_proxy_service.dart';
import 'package:xingchen/kazumi/services/player/playback_cache_policy.dart';
import 'package:xingchen/kazumi/services/player/mpv_audio_fallback.dart';
import 'package:xingchen/kazumi/services/player/player_error_mapper.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';
import 'package:xingchen/kazumi/utils/async_serial_queue.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mobx/mobx.dart';
import 'package:xingchen/kazumi/utils/device.dart';
import 'package:xingchen/kazumi/utils/media.dart';

import '../media3_bridge.dart';
import '../subtitle/subtitle_models.dart';
import '../subtitle/player_subtitle_controller.dart';
import 'player_models.dart';

part 'player_playback_controller.g.dart';

class PlayerPlaybackController = _PlayerPlaybackController
    with _$PlayerPlaybackController;

@visibleForTesting
VideoControllerConfiguration mpvVideoConfiguration({
  required String? androidRenderer,
  required bool forceSoftwareDecode,
  required bool enableHardwareAcceleration,
  required String hardwareDecoder,
  MpvFallbackMode? fallbackMode,
}) {
  final isAndroid = androidRenderer != null;
  if (isAndroid &&
      (fallbackMode == MpvFallbackMode.dolbyVision ||
          fallbackMode == MpvFallbackMode.dolbyVisionProfile5)) {
    return const VideoControllerConfiguration(
      vo: 'gpu',
      enableHardwareAcceleration: true,
      hwdec: 'mediacodec-copy',
      enableAndroidSurfaceProducer: true,
    );
  }
  forceSoftwareDecode |= fallbackMode == MpvFallbackMode.software;
  final automatic = androidRenderer == 'auto';
  final vo = isAndroid && (forceSoftwareDecode || automatic)
      ? 'gpu'
      : androidRenderer;
  if (vo == 'mediacodec_embed') {
    enableHardwareAcceleration = true;
    hardwareDecoder = 'mediacodec';
  } else if (automatic &&
      (hardwareDecoder == 'auto' || hardwareDecoder == 'auto-safe')) {
    hardwareDecoder = 'mediacodec-copy';
  }
  final hardware = enableHardwareAcceleration && !forceSoftwareDecode;
  return VideoControllerConfiguration(
    vo: vo,
    enableHardwareAcceleration: hardware,
    hwdec: hardware ? hardwareDecoder : 'no',
    // SurfaceTexture is Skia-only. Let media_kit size the producer from
    // videoParams and bind its wid before switching from vo=null to gpu.
    enableAndroidSurfaceProducer: isAndroid,
  );
}

@visibleForTesting
const String dvProfile5VideoFilter =
    'format=colormatrix=bt.2020-ncl:colorlevels=full:primaries=bt.709:gamma=srgb:sig-peak=1';

@visibleForTesting
Future<void> openMpvMedia(
  Player player,
  Media media, {
  required bool forceSoftwareDecode,
  required bool play,
  required bool Function() isCurrent,
  bool? isAndroid,
  MpvFallbackMode? fallbackMode,
  String? dvProfile5ShaderPath,
  bool preserveShaders = false,
}) async {
  final dolbyVision =
      (isAndroid ?? Platform.isAndroid) &&
      (fallbackMode == MpvFallbackMode.dolbyVision ||
          fallbackMode == MpvFallbackMode.dolbyVisionProfile5);
  final profile5 =
      (isAndroid ?? Platform.isAndroid) &&
      fallbackMode == MpvFallbackMode.dolbyVisionProfile5;
  final fallback = forceSoftwareDecode || fallbackMode != null;
  if (fallback) {
    // This waits for the video controller to finish configuring libmpv.
    final native = player.platform as NativePlayer;
    if (dolbyVision) {
      await native.setProperty('hwdec', 'mediacodec-copy');
      await native.setProperty('vo', 'gpu');
      if (!profile5) await native.setProperty('tone-mapping', 'bt.2390');
    } else {
      await native.setProperty('hwdec', 'no');
    }
    if (isAndroid ?? Platform.isAndroid) {
      for (final option in {
        'hr-seek': 'no',
        if (!dolbyVision) 'vd-lavc-fast': 'yes',
        'demuxer-lavf-probesize': '1048576',
        'demuxer-lavf-analyzeduration': '1',
      }.entries) {
        if (!isCurrent()) return;
        await native.setProperty(option.key, option.value);
      }
    }
  }
  if (isCurrent()) {
    final native = player.platform as NativePlayer;
    if (profile5 && dvProfile5ShaderPath != null) {
      try {
        await native.command(['change-list', 'vf', 'set', dvProfile5VideoFilter]);
        if (!isCurrent()) return;
        await native.command([
          'change-list',
          'glsl-shaders',
          'set',
          dvProfile5ShaderPath,
        ]);
      } catch (_) {
        // Roll back partial filter/shader state so we never run mismatched
        // input colorspace metadata without the IPT-PQ-C2 shader.
        try {
          await native.command(['change-list', 'vf', 'clr', '']);
        } catch (_) {}
        try {
          await native.command(['change-list', 'glsl-shaders', 'clr', '']);
        } catch (_) {}
        VideoLog.instance.add(
          'DV Profile 5 着色器挂载失败，回退默认渲染',
          level: NetworkLogLevel.warning,
        );
      }
    } else if (!preserveShaders) {
      try {
        await native.command(['change-list', 'vf', 'clr', '']);
      } catch (_) {}
      try {
        await native.command(['change-list', 'glsl-shaders', 'clr', '']);
      } catch (_) {}
    }
  }
  if (isCurrent()) await player.open(media, play: play && !fallback);
}

/// media_kit forwards the same message through two asynchronous streams.
/// Match each error once, even when ad and vd emit identical text in a burst.
@visibleForTesting
void listenMpvErrors({
  required Stream<String> errors,
  required Stream<PlayerLog> logs,
  required MpvAudioFallback? fallback,
  required bool Function() isCurrent,
  required void Function(String, String?) report,
}) {
  if (fallback == null) {
    errors.listen((event) {
      if (isCurrent()) report(event, null);
    });
    return;
  }
  final pending = <({String text, String prefix, bool handled})>[];
  final messages = <String>[];
  void scheduleReport() {
    if (pending.isNotEmpty || messages.isNotEmpty) return;
    // Let both streams drain their microtasks. Don't retain a log-only
    // event as the source of a later, unrelated error.
    Timer.run(() {
      for (final event in messages) {
        if (!isCurrent()) break;
        final index = pending.indexWhere((log) => log.text == event);
        final log = index < 0 ? null : pending.removeAt(index);
        if (log?.handled == true ||
            ((log == null || log.prefix == 'cplayer') &&
                fallback.handleError(event))) {
          continue;
        }
        report(event, log?.prefix);
      }
      pending.clear();
      messages.clear();
    });
  }

  logs.listen((log) {
    if (!isCurrent() ||
        log.level != 'error' ||
        !const {'ad', 'vd', 'cplayer'}.contains(log.prefix)) {
      return;
    }
    scheduleReport();
    pending.add((
      text: log.text,
      prefix: log.prefix,
      handled: log.prefix == 'ad' && fallback.handleLog(log),
    ));
  });
  errors.listen((event) {
    if (!isCurrent()) return;
    scheduleReport();
    messages.add(event);
  });
}

/// Detect output initialization failures without retaining raw log text/URLs.
bool isMpvVideoOutputFailure(String text, {String? prefix, String? level}) {
  if (level != null &&
      level != 'error' &&
      level != 'fatal' &&
      level != 'warn') {
    return false;
  }
  final message = text.toLowerCase();
  final failed = RegExp(r'fail|could not|couldn.t|cannot|can.t|unable|error');
  if (!failed.hasMatch(message)) return false;
  if (prefix?.split('/').first == 'vo') {
    return RegExp(r'init|creat|configur|open|context|surface')
        .hasMatch(message);
  }
  return RegExp(r'video output|video_out|--vo|vo/gpu').hasMatch(message);
}

/// Starts before open() so a slow media probe is visible too.
@visibleForTesting
final class MpvStartupDiagnostics {
  MpvStartupDiagnostics({
    required Stream<PlayerLog> logs,
    required this.state,
    required this.isCurrent,
    this.getProperty,
    this.fallbackMode = MpvFallbackMode.software,
  }) {
    _timer = Timer(const Duration(seconds: 6), () {
      if (!isCurrent()) return;
      final s = state();
      // Ignore media_kit's synthetic auto and no tracks. IDs may be URLs.
      bool real(String id) => id != 'auto' && id != 'no';
      final video = s.tracks.video.where((t) => real(t.id)).length;
      final audio = s.tracks.audio.where((t) => real(t.id)).length;
      VideoLog.instance.add(
        'MPV $_modeLabel等待首帧 · 6s · 播放=${s.playing} · 缓冲=${s.buffering} · '
        '视频轨=$video · 音轨=$audio · 尺寸=${s.width ?? 0}×${s.height ?? 0} · '
        '位置=${s.position.inMilliseconds} ms',
        level: NetworkLogLevel.warning,
      );
    });
    var remaining = 3;
    _logs = logs.listen((log) {
      if (remaining == 0 ||
          !isCurrent() ||
          (log.level != 'warn' && log.level != 'error')) {
        return;
      }
      final source = log.prefix.split('/').first;
      if (source != 'vd' && source != 'vo') return;
      final message = log.text.toLowerCase();
      final issue = switch (message) {
        _ when message.contains('timeout') || message.contains('timed out') =>
          '超时',
        _ when message.contains('surface') => '渲染表面',
        _ when message.contains('opengl') || message.contains('egl') =>
          'OpenGL',
        _ when message.contains('pixel format') => '像素格式',
        _ when message.contains('frame') => '视频帧',
        _ when message.contains('codec') || message.contains('decoder') =>
          '解码器',
        _ => source == 'vd' ? '视频解码' : '视频输出',
      };
      remaining--;
      VideoLog.instance.add(
        'MPV $_modeLabel首帧前 · $source · ${log.level} · $issue',
        level: NetworkLogLevel.warning,
      );
    });
  }

  final PlayerState Function() state;
  final MpvFallbackMode fallbackMode;
  String get _modeLabel => fallbackMode == MpvFallbackMode.dolbyVisionProfile5
      ? '杜比视界 Profile 5 (gpu + IPT-PQ-C2)'
      : fallbackMode == MpvFallbackMode.dolbyVision
      ? '杜比视界 (gpu + bt.2390)'
      : '软解';
  final bool Function() isCurrent;
  final Future<String> Function(String)? getProperty;
  Timer? _afterTracks;
  bool _disposed = false;

  void tracksReady() {
    if (_disposed || !isCurrent()) return;
    _afterTracks ??= Timer(const Duration(seconds: 5), _snapshot);
  }

  Future<void> _snapshot() async {
    if (_disposed || !isCurrent()) return;
    Future<String> read(String key) async {
      try {
        final getter = getProperty;
        if (getter == null) return '?';
        final value = await getter(key)
            .timeout(const Duration(milliseconds: 500));
        if (key == 'vo') {
          return const {
                'gpu',
                'gpu-next',
                'mediacodec_embed',
                'libmpv',
                'null',
                'auto',
                'no',
              }.contains(value)
              ? value
              : '?';
        }
        if (key == 'vid' || key == 'aid') {
          return RegExp(r'^(auto|no|[0-9]{1,7})$').hasMatch(value)
              ? value
              : '?';
        }
        return RegExp(r'^[0-9]{1,6}$').hasMatch(value) ? value : '?';
      } catch (_) {
        return '?';
      }
    }

    final values = await Future.wait(
      ['vid', 'aid', 'vo', 'video-params/w', 'video-params/h'].map(read),
    );
    if (_disposed || !isCurrent()) return;
    final s = state();
    VideoLog.instance.add(
      'MPV $_modeLabel轨道后等待首帧 · 5s · vid=${values[0]} · aid=${values[1]} · vo=${values[2]} · '
      'video-params=${values[3]}×${values[4]} · 播放=${s.playing} · 缓冲=${s.buffering} · '
      '位置=${s.position.inMilliseconds} ms · 已缓冲至=${s.buffer.inMilliseconds} ms',
      level: NetworkLogLevel.warning,
    );
  }

  late final Timer _timer;
  late final StreamSubscription<PlayerLog> _logs;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _afterTracks?.cancel();
    _timer.cancel();
    unawaited(_logs.cancel());
  }
}

final class _OwnedPlayer {
  _OwnedPlayer(this.player);

  final Player player;
  MpvAudioFallback? audioFallback;
  MpvStartupDiagnostics? startup;
  bool videoOutputFailed = false;
  final videoOutputSubscriptions = <StreamSubscription<dynamic>>[];
  MpvProxyBridge? proxy;
  Future<void>? _disposeFuture;

  Future<Media?> prepareMedia(
    PlaybackInitParams params, {
    required int owner,
    required int generation,
    required bool isAndroid,
    required bool Function() isCurrent,
    required bool Function() suspended,
  }) async {
    bool current() => _disposeFuture == null && isCurrent();
    final handle = await MpvProxyBridge.open(
      params: params,
      owner: owner,
      generation: generation,
      isAndroid: isAndroid,
      isCurrent: current,
    );
    if (!current()) {
      await handle?.close();
      return null;
    }
    proxy = handle;
    if (handle != null) {
      VideoLog.instance.add('MPV 并发预取代理已启用 · 4×1MB');
      if (suspended()) await handle.setSuspended(true);
      if (!current()) {
        await handle.close();
        return null;
      }
    }
    return Media(
      handle?.url ?? params.videoUrl,
      httpHeaders: handle == null ? params.httpHeaders : const {},
      start:
          params.isMpvFallback &&
              !params.isLive &&
              (params.startPositionMs ?? 0) > 0
          ? Duration(milliseconds: params.startPositionMs!)
          : null,
    );
  }

  Future<void> dispose() {
    return _disposeFuture ??= _dispose();
  }

  Future<void> _dispose() async {
    startup?.dispose();
    for (final subscription in videoOutputSubscriptions) {
      await subscription.cancel();
    }
    videoOutputSubscriptions.clear();
    audioFallback?.dispose();
    final release = proxy?.close();
    try {
      await player.dispose();
    } catch (_) {
      KazumiLogger().e(
        'PlayerPlaybackController: failed to dispose media player',
      );
      try {
        await player.stop();
      } catch (_) {}
    } finally {
      await release;
    }
  }
}

abstract class _PlayerPlaybackController with Store {
  _PlayerPlaybackController({
    required this.shaderAssetService,
    required this.debug,
    required this.videoUrl,
    required this.isLocalPlayback,
  });

  final ShaderAssetService shaderAssetService;
  final PlayerDebugController debug;
  final String Function() videoUrl;
  final bool Function() isLocalPlayback;
  late final PlaybackCachePolicy cachePolicy = PlaybackCachePolicy(
    isLocalPlayback: isLocalPlayback,
    currentPlayer: () => mediaPlayer,
  );

  late final PlayerSubtitleController subtitles = PlayerSubtitleController(
    supportsNativeDelay: () => !usingMedia3 && mediaPlayer != null,
    selectNative: (track) async {
      final native = media3;
      if (native != null) {
        await native.selectSubtitleTrack(
          enabled: track != null,
          groupIndex: track?.groupIndex,
          trackIndex: track?.trackIndex,
        );
      } else {
        final player = mediaPlayer;
        if (player == null) return;
        final id = track?.mpvTrackId;
        final selected = id == null
            ? SubtitleTrack.no()
            : player.state.tracks.subtitle.where((e) => e.id == id).firstOrNull;
        if (selected != null) await player.setSubtitleTrack(selected);
      }
    },
    applyNativeStyle: (style, delay) async {
      final native = media3;
      if (native != null) {
        await native.setSubtitleStyle(style);
      } else {
        final player = mediaPlayer;
        final platform = player?.platform;
        if (platform is! NativePlayer) return;
        // MPV positive sub-delay displays later; the overlay uses position+offset.
        for (final entry in {
          'sub-delay': '${-delay / 1000}',
          'sub-scale': '${style.fontScale}',
          'sub-pos': '${(1 - style.bottomPaddingFraction) * 100}',
        }.entries) {
          if (!identical(player, mediaPlayer) || usingMedia3) return;
          await platform.setProperty(entry.key, entry.value);
        }
      }
    },
  );
  List<PlayerSubtitleTrack> get subtitleTracks => subtitles.subtitleTracks;
  String? get activeSubtitleTrackId => subtitles.activeSubtitleTrackId;
  List<SubtitleCue> get externalSubtitleCues => subtitles.externalSubtitleCues;
  String? get externalSubtitleName => subtitles.externalSubtitleName;
  int get subtitleDelayMs => subtitles.subtitleDelayMs;
  SubtitleStyleSettings get subtitleStyle => subtitles.subtitleStyle;

  final ValueNotifier<List<PlayerAudioTrack>> audioTracks =
      ValueNotifier<List<PlayerAudioTrack>>(const []);
  AudioLoudnessPreset _audioLoudnessPreset = AudioLoudnessPreset.off;
  AudioLoudnessPreset get audioLoudnessPreset => _audioLoudnessPreset;

  void _updateMpvAudioTracks(Player player) {
    if (!identical(player, mediaPlayer) || usingMedia3) return;
    final selected = player.state.track.audio.id;
    final tracks = <PlayerAudioTrack>[];
    for (var index = 0; index < player.state.tracks.audio.length; index++) {
      final track = player.state.tracks.audio[index];
      if (track.id == 'auto' || track.id == 'no') continue;
      tracks.add(
        PlayerAudioTrack(
          groupIndex: 0,
          trackIndex: index,
          label: track.title ?? '',
          language: track.language ?? '',
          mimeType: track.codec ?? '',
          selected: track.id == selected,
          supported: true,
          mpvTrackId: track.id,
        ),
      );
    }
    audioTracks.value = List.unmodifiable(tracks);
  }

  Future<void> selectAudioTrack(PlayerAudioTrack track) async {
    final native = media3;
    if (native != null) {
      await native.selectAudioTrack(
        groupIndex: track.groupIndex,
        trackIndex: track.trackIndex,
      );
      return;
    }
    final player = mediaPlayer;
    if (player == null || track.mpvTrackId == null) return;
    final selected = player.state.tracks.audio
        .where((item) => item.id == track.mpvTrackId)
        .firstOrNull;
    if (selected != null) await player.setAudioTrack(selected);
    _updateMpvAudioTracks(player);
  }

  Future<void> setAudioLoudness(AudioLoudnessPreset preset) async {
    _audioLoudnessPreset = preset;
    unawaited(
      GStorage.putSetting<int>(
        SettingsKeys.audioLoudnessPreset,
        preset.index,
      ).catchError((Object _) {}),
    );
    final native = media3;
    if (native != null) {
      await native.setLoudnessGain(preset.gainMb);
      return;
    }
    final player = mediaPlayer;
    final platform = player?.platform;
    if (platform is NativePlayer) {
      try {
        await platform.setProperty('af', mpvAudioFilterChain(preset));
        if (!identical(player, mediaPlayer) || usingMedia3) return;
        await platform.setProperty(
          'volume-max',
          preset == AudioLoudnessPreset.off ? '100' : '150',
        );
      } catch (_) {
        VideoLog.instance.add(
          'MPV 音频滤镜设置失败，继续使用默认音频链',
          level: NetworkLogLevel.warning,
        );
        // A disposed MPV instance must not break the playback page.
      }
    }
  }

  _OwnedPlayer? _ownedPlayer;
  Player? get mediaPlayer => _ownedPlayer?.player;
  VideoController? videoController;
  // Latched before open(), including errors emitted before room init returns.
  bool get mpvVideoOutputFailed => _ownedPlayer?.videoOutputFailed ?? false;
  final _ownerId = Media3Bridge.newOwner();
  int _generation = 0;
  final _media3 = Observable<Media3Bridge?>(null);
  Media3Bridge? get media3 => _media3.value;
  set media3(Media3Bridge? value) => runInAction(() => _media3.value = value);
  Object? get playbackIdentity => media3 ?? mediaPlayer;
  bool get usingMedia3 => media3 != null;
  bool get media3FirstFrame => media3?.firstFrame ?? false;
  // Session-owned. Survives resetForInit and engine replacement.
  bool backgroundPaused = false;
  final _mpvFrameReady = Observable(false);
  bool get showBuffering =>
      isBuffering &&
      (usingMedia3 || !_mpvFrameReady.value) &&
      (debug.playerWidth <= 0 || debug.playerHeight <= 0);

  void markMpvFrameReady() => runInAction(() {
    _ownedPlayer?.startup?.dispose();
    _ownedPlayer?.startup = null;
    _mpvFrameReady.value = true;
    syncPlaybackState();
  });
  bool get canSeek {
    final session = media3;
    if (session == null) return mediaPlayer != null;
    return session.prepared &&
        session.active &&
        session.seekable &&
        !session.isLive &&
        !session.suspended;
  }

  bool previewingSeek = false;
  // The HUD observes this even when the preview target stays still.
  final _media3Position = Observable(Duration.zero);

  void _setMedia3Position(Duration position) {
    runInAction(() {
      _media3Position.value = position;
      if (!previewingSeek) currentPosition = position;
    });
  }

  void configureMedia3(
    PlaybackInitParams params, {
    required void Function(String) onFailure,
    required void Function() onSync,
    required void Function(bool) onPlaying,
    void Function(bool paused)? onProgress,
    String? audioUrl,
    bool? isLive,
    Map<String, String>? headers,
    bool? external,
  }) => runInAction(() {
    subtitles.reset();
    audioTracks.value = const [];
    final storedLoudness = GStorage.getSetting<int>(
      SettingsKeys.audioLoudnessPreset,
    );
    _audioLoudnessPreset =
        AudioLoudnessPreset.values.elementAtOrNull(storedLoudness) ??
        AudioLoudnessPreset.off;
    unawaited(subtitles.initialize());
    unawaited(detachMedia3());
    unawaited(debug.cancel());
    debug.playerWidth = debug.playerHeight = 0;
    debug.playerLog.clear();
    duration = buffer = Duration.zero;
    playing = completed = false;
    isBuffering = true;
    startOffset = params.offset;
    autoPlay = params.autoPlay;
    playerSpeed = params.roomSpeed ?? playerSpeed;
    final elapsed = Stopwatch()..start();
    late final Media3Bridge session;
    session = Media3Bridge(
      ownerId: _ownerId,
      generation: ++_generation,
      params: params,
      audioUrl: audioUrl ?? params.audioUrl,
      isLive: isLive,
      headers: headers,
      external: external ?? params.external,
      speed: playerSpeed,
      subtitleStyle: subtitleStyle,
      initialLoudnessGainMb: _audioLoudnessPreset.gainMb,
      onFailure: (reason) {
        if (!identical(session, media3)) return;
        playing = isBuffering = false;
        onFailure(reason);
      },
      onEvent: (event) {
        if (!identical(session, media3)) return;
        final type = event['type'];
        if (type == 'subtitleTracks') {
          final raw = event['tracks'];
          final tracks = <PlayerSubtitleTrack>[];
          if (raw is List) {
            for (final item in raw) {
              if (item is! Map ||
                  item['id'] is! String ||
                  item['groupIndex'] is! int ||
                  item['trackIndex'] is! int) {
                continue;
              }
              tracks.add(
                PlayerSubtitleTrack(
                  id: item['id'] as String,
                  label: item['label'] is String ? item['label'] as String : '',
                  language: item['language'] is String
                      ? item['language'] as String
                      : '',
                  mimeType: item['mimeType'] is String
                      ? item['mimeType'] as String
                      : '',
                  groupIndex: item['groupIndex'] as int,
                  trackIndex: item['trackIndex'] as int,
                  selected: item['selected'] == true,
                  supported: item['supported'] == true,
                ),
              );
            }
          }
          subtitles.updateNativeTracks(
            tracks,
            disabled: event['disabled'] == true,
          );
          return;
        }
        if (type == 'audioTracks') {
          audioTracks.value = List.unmodifiable(session.audioTracks.value);
          return;
        }
        if (type == 'decoder') {
          final kind = event['kind'] == 'video' ? '视频' : '音频';
          VideoLog.instance.add(
            'Media3 $kind解码器 · ${VideoLog.decoderName(event['decoder'])} · '
            '${VideoLog.decoderMode(event['decoderMode'])}',
          );
          return;
        }
        final previousPlaying = playing;
        final oldSize = (debug.playerWidth, debug.playerHeight);
        final width = event['width'], height = event['height'];
        if (width is int &&
            height is int &&
            width > 0 &&
            height > 0 &&
            oldSize != (width, height)) {
          debug.playerWidth = width;
          debug.playerHeight = height;
          VideoLog.instance.add('Media3 视频尺寸 · $width×$height');
        }
        if (event['playing'] is bool) playing = event['playing'] == true;
        if (event['buffering'] is bool) {
          isBuffering = event['buffering'] == true;
        }
        if (event['completed'] is bool) completed = event['completed'] == true;
        if (event['durationMs'] case final int ms) {
          duration = Duration(milliseconds: ms);
        }
        if (event['bufferedMs'] case final int ms) {
          buffer = Duration(milliseconds: ms);
        }
        if (event['positionMs'] case final int ms) {
          final position = Duration(milliseconds: ms);
          _setMedia3Position(position);
          _positions.add(position);
          onProgress?.call(!session.wantsPlay);
        }
        if (previousPlaying != playing) onPlaying(playing);
        if (type == 'firstFrame') {
          VideoLog.instance.add(
            'Media3 首帧就绪 · ${elapsed.elapsedMilliseconds} ms',
          );
        }
        if (session.blocked || completed || !session.wantsPlay) {
          unawaited(restoreMedia3BaseSpeed());
        }
        if (session.ready && (type == 'ready' || type == 'snapshot')) onSync();
      },
    );
    media3 = session;
    if (backgroundPaused) unawaited(session.setSuspended(true));
    if (session.isLive) startOffset = 0;
    final startMs = params.startPositionMs ?? params.offset * 1000;
    _setMedia3Position(
      session.isLive || startMs < 0
          ? Duration.zero
          : Duration(milliseconds: startMs),
    );
  });

  Future<bool> seekMedia3(Duration target) async {
    final session = media3;
    if (session == null ||
        !session.active ||
        !session.seekable ||
        session.suspended) {
      return false;
    }
    final serial = session.seekSerial;
    final accepted = await session.seek(target);
    if (!accepted || !identical(session, media3) || !session.active) {
      return false;
    }
    // A paused player may not send another tick. Prefer a post-seek snapshot
    // if it already arrived over the event channel before the method reply.
    if (session.positionSeekSerial <= serial) _setMedia3Position(target);
    return true;
  }

  Future<void> detachMedia3() => runInAction(() {
    final session = media3;
    final restore = restoreMedia3BaseSpeed();
    media3 = null;
    audioTracks.value = const [];
    if (session == null) return restore;
    previewingSeek = false;
    debug.playerWidth = debug.playerHeight = 0;
    duration = buffer = Duration.zero;
    _setMedia3Position(Duration.zero);
    // Both channel calls are sent in order. Disposal cannot wait for ACK.
    return Future.wait([restore, session.dispose()]);
  });

  final _heldSpeed = Observable<({Object token, double speed})?>(null);
  double? get heldPlaybackSpeed => _heldSpeed.value?.speed;

  /// A release belongs to this press and this player only.
  Future<void> Function()? beginSpeedHold(double speed) {
    final owner = playbackIdentity;
    if (owner == null || loading || _heldSpeed.value != null) return null;
    if (owner is Media3Bridge &&
        (owner.blocked || !owner.wantsPlay || owner.isLive)) {
      return null;
    }
    final token = Object();
    runInAction(() => _heldSpeed.value = (token: token, speed: speed));
    unawaited(_setEffectiveSpeed(speed));
    return () {
      if (!identical(_heldSpeed.value?.token, token) ||
          !identical(playbackIdentity, owner)) {
        return Future.value();
      }
      return restoreBaseSpeed();
    };
  }

  Future<void> _setEffectiveSpeed(double speed) async {
    final session = media3;
    if (session != null) {
      if ((session.speed - speed).abs() >= 0.001) await session.setSpeed(speed);
      return;
    }
    try {
      await mediaPlayer?.setRate(speed);
    } catch (e) {
      KazumiLogger().e(
        'PlayerController: failed to set playback speed',
        error: e,
      );
    }
  }

  Future<void> setMedia3RoomSpeed(double baseSpeed, double effectiveSpeed) {
    if (media3 == null) return Future.value();
    playerSpeed = baseSpeed;
    return _setEffectiveSpeed(heldPlaybackSpeed ?? effectiveSpeed);
  }

  Future<void> restoreBaseSpeed() {
    runInAction(() => _heldSpeed.value = null);
    return _setEffectiveSpeed(playerSpeed);
  }

  Future<void> restoreMedia3BaseSpeed() =>
      media3 == null ? Future.value() : restoreBaseSpeed();

  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);

  // Positions of whichever player is current.
  Stream<Duration> get positionStream => _positions.stream;

  final AsyncSerialQueue _prefetchWrites = AsyncSerialQueue();
  bool _prefetchSuspendWanted = false;

  bool androidEnableOpenSLES = true;
  bool autoPlay = true;
  bool playerDebugMode = false;
  int buttonSkipTime = 80;
  int arrowKeySkipTime = 10;

  /// 历史记录传入的 offset
  int startOffset = 0;

  /// 当前超分辨率模式
  @observable
  SuperResolutionMode superResolutionMode = SuperResolutionMode.off;

  @observable
  double volume = -1;

  /// 手势调节时的精确音量，避免 UI 节流导致累计误差
  double preciseVolume = -1;

  @observable
  bool loading = true;
  @observable
  bool playing = false;
  @observable
  bool isBuffering = true;
  @observable
  bool completed = false;
  @observable
  Duration currentPosition = Duration.zero;
  @observable
  Duration buffer = Duration.zero;
  @observable
  Duration duration = Duration.zero;
  @observable
  double playerSpeed = 1.0;

  bool isCurrentPlayer(Player player) {
    return !usingMedia3 && identical(mediaPlayer, player);
  }

  Future<void> _cancelDebugInfo() async {
    try {
      await debug.cancel();
    } catch (_) {}
  }

  @action
  void resetForInit() {
    subtitles.reset();
    media3?.firstFrame = false;
    _mpvFrameReady.value = false;
    debug.playerWidth = debug.playerHeight = 0;
    playing = false;
    loading = true;
    isBuffering = true;
    previewingSeek = false;
    _setMedia3Position(Duration.zero);
    buffer = Duration.zero;
    duration = Duration.zero;
    completed = false;
    startOffset = 0;
  }

  /// 本次会话是否从距结尾 [nearEndWatchedThreshold] 以内的位置起播。
  /// 这样的"播放完成"并非真正看完，应从头重播而非切下一集
  bool get resumedNearEnd {
    if (startOffset <= 0 || duration <= Duration.zero) {
      return false;
    }
    return Duration(seconds: startOffset) >= duration - nearEndWatchedThreshold;
  }

  /// 从头重播当前视频。[startOffset] 在重播落地后才归零，
  /// 避免自动连播在此期间抢先触发
  Future<void> restartFromBeginning() async {
    final player = mediaPlayer;
    if (player == null) {
      if (usingMedia3) {
        final session = media3!;
        if (!await seekMedia3(Duration.zero) || !identical(session, media3)) {
          return;
        }
        await session.play();
        if (!identical(session, media3)) return;
        startOffset = 0;
      }
      return;
    }
    try {
      await player.seek(Duration.zero);
      if (!isCurrentPlayer(player)) {
        return;
      }
      await player.play();
      startOffset = 0;
    } catch (e) {
      KazumiLogger().w(
        'PlayerController: failed to restart from beginning',
        error: e,
      );
    }
  }

  bool get playerPlaying {
    if (usingMedia3) return playing;
    try {
      return mediaPlayer?.state.playing ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerBuffering {
    if (usingMedia3) return isBuffering;
    try {
      return mediaPlayer?.state.buffering ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerCompleted {
    if (usingMedia3) return completed;
    try {
      return mediaPlayer?.state.completed ?? false;
    } catch (_) {
      return false;
    }
  }

  double get playerVolume {
    if (usingMedia3) return volume;
    try {
      return mediaPlayer?.state.volume ?? volume;
    } catch (_) {
      return volume;
    }
  }

  Duration get playerPosition {
    if (usingMedia3) return _media3Position.value;
    try {
      return mediaPlayer?.state.position ?? currentPosition;
    } catch (_) {
      return currentPosition;
    }
  }

  Duration get playerBuffer {
    if (usingMedia3) return buffer;
    try {
      return mediaPlayer?.state.buffer ?? buffer;
    } catch (_) {
      return buffer;
    }
  }

  Duration get playerDuration {
    if (usingMedia3) return duration;
    try {
      return mediaPlayer?.state.duration ?? duration;
    } catch (_) {
      return duration;
    }
  }

  /// Android blocks network access for backgrounded apps; a prefetching
  /// demuxer then burns through ffmpeg's reconnect/segment retries and marks
  /// the stream EOF, leaving playback permanently stuck once foregrounded.
  /// Suspending zeroes the readahead window so no new requests are issued
  /// while buffered data stays available. Writes are serialized and apply the
  /// latest requested state, so rapid lifecycle flips cannot reorder.
  Future<void> setPrefetchSuspended(bool suspended) async {
    final proxy = _ownedPlayer?.proxy;
    if (!Platform.isAndroid && proxy == null) return;
    _prefetchSuspendWanted = suspended;
    // Do not queue a resume behind an MPV command waiting for the loopback reader.
    final forwarding = proxy?.setSuspended(suspended);
    await _prefetchWrites.run(() async {
      final wanted = _prefetchSuspendWanted;
      final player = mediaPlayer;
      if (player == null) {
        return;
      }
      try {
        final pp = player.platform as NativePlayer;
        await pp.setProperty('cache-secs', wanted ? '0' : '36000');
        if (!isCurrentPlayer(player)) {
          return;
        }
        await pp.setProperty('demuxer-readahead-secs', wanted ? '0' : '1');
      } catch (e) {
        KazumiLogger().w(
          'PlayerController: failed to ${wanted ? 'suspend' : 'resume'} demuxer prefetch',
          error: e,
        );
      }
    });
    await forwarding;
  }

  Future<void> startIfCurrent(Player player, bool Function() canInstall) async {
    if (autoPlay &&
        !backgroundPaused &&
        canInstall() &&
        isCurrentPlayer(player)) {
      await player.play();
    }
  }

  @visibleForTesting
  _OwnedPlayer installMpvPlayer(Player player) =>
      _ownedPlayer = _OwnedPlayer(player);

  Future<Player?> createVideoController(
    PlaybackInitParams params, {
    required bool Function() canInstall,
    void Function(String reason)? onError,
  }) async {
    if (!canInstall()) return null;
    subtitles.reset();
    unawaited(subtitles.initialize());
    final offset = params.offset;
    final forceSoftwareDecode = params.forceSoftwareDecode;
    final fallback = params.isMpvFallback;
    final videoSourceFormat = params.videoSourceFormat;
    startOffset = offset;
    final storedLoudness = GStorage.getSetting<int>(
      SettingsKeys.audioLoudnessPreset,
    );
    _audioLoudnessPreset =
        AudioLoudnessPreset.values.elementAtOrNull(storedLoudness) ??
        AudioLoudnessPreset.off;
    superResolutionMode = SuperResolutionMode.fromStorageValue(
      GStorage.getSetting(SettingsKeys.defaultSuperResolutionMode),
    );
    final androidRenderer = Platform.isAndroid
        ? GStorage.getSetting(SettingsKeys.androidVideoRenderer)
        : null;
    final videoConfig = mpvVideoConfiguration(
      androidRenderer: androidRenderer,
      forceSoftwareDecode: forceSoftwareDecode,
      fallbackMode: params.mpvFallbackMode,
      enableHardwareAcceleration: GStorage.getSetting(SettingsKeys.hAenable),
      hardwareDecoder: GStorage.getSetting(SettingsKeys.hardwareDecoder),
    );
    androidEnableOpenSLES = GStorage.getSetting(
      SettingsKeys.androidEnableOpenSLES,
    );
    autoPlay = !fallback && GStorage.getSetting(SettingsKeys.autoPlay);
    playerDebugMode = GStorage.getSetting(SettingsKeys.playerDebugMode);

    if (!canInstall()) {
      return null;
    }
    final candidate = installMpvPlayer(
      Player(
        configuration: PlayerConfiguration(
          bufferSize: cachePolicy.bufferSize,
          osc: false,
          logLevel: MPVLogLevel.values[debug.playerLogLevel],
          adBlocker: params.adBlockerEnabled,
        ),
      ),
    );
    final player = candidate.player;
    bool current() => canInstall() && isCurrentPlayer(player);
    var installed = false;
    try {
      if (!current()) return null;
      // Attach before VideoController construction/open so an early VO failure
      // cannot be lost while the room is still waiting for init().
      candidate.videoOutputSubscriptions.addAll([
        player.stream.log.listen((event) {
          if (current() &&
              isMpvVideoOutputFailure(
                event.text,
                prefix: event.prefix,
                level: event.level,
              )) {
            candidate.videoOutputFailed = true;
          }
        }),
        player.stream.error.listen((event) {
          if (current() && isMpvVideoOutputFailure(event)) {
            candidate.videoOutputFailed = true;
          }
        }),
      ]);
      player.stream.playing.listen((value) {
        if (current()) playing = value;
      });
      player.stream.buffering.listen((value) {
        if (current()) isBuffering = value;
      });
      player.stream.position.listen((position) {
        if (current()) {
          if (!previewingSeek) {
            runInAction(() => currentPosition = position);
          }
          _positions.add(position);
        }
      });
      cachePolicy.startWatching();

      debug.playerLog.clear();
      await debug.setup(
        player,
        isCurrentPlayer: isCurrentPlayer,
        playerDebugMode: playerDebugMode,
      );
      if (!current()) return null;

      var pp = player.platform as NativePlayer;
      // media-kit 默认启用硬盘作为双重缓存，这可以维持大缓存的前提下减轻内存压力
      // media-kit 内部硬盘缓存目录按照 Linux 配置，这导致该功能在其他平台上被损坏
      // 该设置可以在所有平台上正确启用双重缓存
      await pp.setProperty("demuxer-cache-dir", await getPlayerTempPath());
      if (!current()) return null;
      await pp.setProperty(
        "gpu-shader-cache-dir",
        await getPlayerShaderCachePath(),
      );
      if (!current()) return null;
      await cachePolicy.apply();
      if (!current()) return null;
      try {
        await pp.setProperty("af", "scaletempo2=max-speed=8");
      } catch (_) {
        VideoLog.instance.add(
          'MPV 默认音频滤镜设置失败，继续播放',
          level: NetworkLogLevel.warning,
        );
      }
      if (!current()) return null;
      if (Platform.isAndroid) {
        // Keep the byte budget controlled by PlaybackCachePolicy. Rebuffer
        // on underrun, without requiring a full cache before the first frame.
        for (final option in const {
          'vd-lavc-threads': '0',
          'network-timeout': '30',
          'cache-pause': 'yes',
          'cache-pause-initial': 'no',
          'cache-pause-wait': '1',
          'demuxer-readahead-secs': '1',
        }.entries) {
          if (!current()) return null;
          await pp.setProperty(option.key, option.value);
        }
        await pp.setProperty("volume-max", "100");
        if (!current()) return null;
        if (androidEnableOpenSLES) {
          await pp.setProperty("ao", "opensles");
        } else {
          await pp.setProperty("ao", "audiotrack");
        }
        if (!current()) return null;
      }

      final media = await candidate.prepareMedia(
        params,
        owner: _ownerId,
        generation: ++_generation,
        isAndroid: Platform.isAndroid,
        isCurrent: current,
        suspended: () => _prefetchSuspendWanted || backgroundPaused,
      );
      if (media == null || !current()) return null;
      // Never forward a private loopback path through an MPV HTTP proxy.
      if (candidate.proxy == null) {
        final bool proxyEnable = GStorage.getSetting(SettingsKeys.proxyEnable);
        if (proxyEnable) {
          final String proxyUrl = GStorage.getSetting(SettingsKeys.proxyUrl);
          final formattedProxy = ProxyUtils.getFormattedProxyUrl(proxyUrl);
          if (formattedProxy != null) {
            await pp.setProperty("http-proxy", formattedProxy);
            if (!current()) return null;
            KazumiLogger().i('Player: HTTP 代理设置成功');
          }
        } else if (SystemProxyService.isActive) {
          final proxy = SystemProxyService.proxyFor('https');
          if (proxy != null) {
            await pp.setProperty(
              "http-proxy",
              'http://${proxy.$1}:${proxy.$2}',
            );
            if (!current()) return null;
            KazumiLogger().i('Player: 跟随系统代理');
          }
        }
      }
      await player.setAudioTrack(AudioTrack.auto());
      if (!current()) return null;

      if (androidRenderer == 'mediacodec_embed') {
        superResolutionMode = SuperResolutionMode.off;
      }
      videoController = VideoController(player, configuration: videoConfig);
      player.setPlaylistMode(PlaylistMode.none);
      if (!current()) return null;

      final showPlayerError = GStorage.getSetting(SettingsKeys.showPlayerError);
      final opening = Stopwatch();
      void updateSubtitles() {
        if (!current()) return;
        final selected = player.state.track.subtitle.id;
        subtitles.updateNativeTracks([
          for (final track in player.state.tracks.subtitle)
            if (track.id != 'auto' && track.id != 'no')
              PlayerSubtitleTrack(
                id: 'mpv:${track.id}',
                label: track.title ?? '',
                language: track.language ?? '',
                mimeType: track.codec ?? '',
                mpvTrackId: track.id,
                source: track.uri || track.data
                    ? SubtitleSource.external
                    : SubtitleSource.embedded,
                selected: track.id == selected,
              ),
        ], disabled: selected == 'no');
      }

      player.stream.tracks.listen((_) => updateSubtitles());
      player.stream.track.listen((_) => updateSubtitles());
      player.stream.tracks.listen((_) => _updateMpvAudioTracks(player));
      player.stream.track.listen((_) => _updateMpvAudioTracks(player));
      _updateMpvAudioTracks(player);
      unawaited(subtitles.syncNativeStyle());
      var loggedTracks = false;
      if (Platform.isAndroid && params.audioUrl == null) {
        final fallback = candidate.audioFallback = MpvAudioFallback(
          player,
          isCurrent: current,
          getProperty: pp.getProperty,
          onUnavailable: () {
            const message = 'MPV 音轨不支持，未能切换至可解码音轨';
            VideoLog.instance.add(message, level: NetworkLogLevel.warning);
            KazumiDialog.showToast(message: message, showActionButton: true);
          },
        );
        player.stream.track.listen((_) => unawaited(fallback.refreshAudio()));
      }
      if (Platform.isAndroid) {
        player.stream.tracks.listen((tracks) {
          if (!current()) return;
          if (!loggedTracks &&
              [
                ...tracks.video,
                ...tracks.audio,
              ].any((t) => t.id != 'auto' && t.id != 'no')) {
            loggedTracks = true;
            candidate.startup?.tracksReady();
            VideoLog.instance.add(
              'MPV 轨道就绪 · 打开后 ${opening.elapsedMilliseconds} ms',
            );
          }
          unawaited(candidate.audioFallback?.refreshAudio());
        });
      }
      await setAudioLoudness(_audioLoudnessPreset);
      listenMpvErrors(
        errors: player.stream.error,
        logs: player.stream.log,
        fallback: candidate.audioFallback,
        isCurrent: current,
        report: (event, prefix) {
          onError?.call(event);
          final issue = VideoLog.issue(event);
          final source = prefix == null ? '' : '($prefix)';
          // media_kit also forwards vd errors through the log stream.
          if (prefix != 'vd' || candidate.startup == null) {
            VideoLog.instance.add('MPV 播放错误$source · $issue');
          }
          final actionableMessage = PlayerErrorMapper.toActionableMessage(
            event,
            isBuffering: playerBuffering,
          );
          if (actionableMessage != null || showPlayerError) {
            KazumiDialog.showToast(
              message: actionableMessage ?? issue,
              showActionButton: true,
            );
          }
          KazumiLogger().e('PlayerController: $issue');
        },
      );

      final profile5Fallback =
          params.mpvFallbackMode == MpvFallbackMode.dolbyVisionProfile5;
      if (superResolutionMode != SuperResolutionMode.off && !profile5Fallback) {
        await setShader(superResolutionMode, player: player);
        if (!current()) return null;
      }

      if (videoSourceFormat == VideoSourceFormat.hls) {
        await pp.setProperty('demuxer-lavf-format', 'hls');
        if (!current()) return null;
      }

      // A refresh invalidates the session before queued disposal detaches MPV.
      if (!current()) return null;
      VideoLog.instance.add(
        'MPV 打开媒体 · 渲染器 ${videoConfig.vo ?? "默认"} · hwdec=${videoConfig.hwdec} '
        '· surfaceProducer=${videoConfig.enableAndroidSurfaceProducer}',
      );
      opening.start();
      if (Platform.isAndroid && fallback) {
        candidate.startup = MpvStartupDiagnostics(
          logs: player.stream.log,
          state: () => player.state,
          isCurrent: current,
          getProperty: pp.getProperty,
          fallbackMode: params.mpvFallbackMode ?? MpvFallbackMode.software,
        );
      }
      // Both fallback modes use MPV's on-load start position. For direct MPV,
      // let MPV and the Android video output finish their first parameter
      // negotiation before applying a resume seek. Passing a large start
      // offset into open() can issue seek while the Surface is still being
      // attached, which is the race seen in the vivo logs.
      final deferStartOffset = Platform.isAndroid && !fallback && offset > 0;
      final Future<bool>? videoParamsReadyFuture = deferStartOffset
          ? player.stream.videoParams
                .firstWhere(
                  (params) => (params.w ?? 0) > 0 && (params.h ?? 0) > 0,
                )
                .then((_) => true, onError: (Object _) => false)
          : null;
      String? profile5ShaderPath;
      if (profile5Fallback) {
        final ready = await shaderAssetService.ensureShadersReady(
          requiredShader: 'dv_p5_ipt_pq_c2.glsl',
        );
        if (!current()) return null;
        if (ready) {
          profile5ShaderPath =
              '${shaderAssetService.shadersDirectory.path}/dv_p5_ipt_pq_c2.glsl';
        } else {
          VideoLog.instance.add(
            'DV Profile 5 着色器不可用，继续使用未挂载着色器播放',
            level: NetworkLogLevel.warning,
          );
        }
      }
      await openMpvMedia(
        player,
        media,
        forceSoftwareDecode: forceSoftwareDecode,
        fallbackMode: params.mpvFallbackMode,
        dvProfile5ShaderPath: profile5ShaderPath,
        preserveShaders:
            superResolutionMode != SuperResolutionMode.off && !profile5Fallback,
        isCurrent: current,
        // An Android open can outlive the room selection, even at offset 0.
        play: !Platform.isAndroid && !backgroundPaused && autoPlay,
      );
      if (deferStartOffset && current()) {
        final pp = player.platform as NativePlayer;
        await pp.waitForPlayerInitialization.timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
        await pp.waitForVideoControllerInitializationIfAttached.timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
        if (!current()) return null;
        // The controller future only means that the texture exists. MPV can
        // still be negotiating the actual video output at that point. Wait
        // for non-zero dimensions before seeking so the command is not sent
        // while MediaCodec has no native window yet.
        final videoParamsReady = await videoParamsReadyFuture!.timeout(
          const Duration(seconds: 8),
          onTimeout: () => false,
        );
        if (!videoParamsReady) {
          KazumiLogger().w(
            'PlayerController: video parameters were not ready for resume seek',
          );
        }
        if (videoParamsReady && current()) {
          try {
            await player.seek(Duration(seconds: offset));
          } catch (error) {
            KazumiLogger().w(
              'PlayerController: resume seek failed, continuing from start',
              error: error,
            );
          }
        }
      }
      if (Platform.isAndroid) {
        await startIfCurrent(player, canInstall);
      }
      if (!current()) return null;

      syncPlaybackState();
      if (cachePolicy.networkAutomatic) {
        KazumiDialog.showToast(message: '移动数据下已自动开启低内存模式，可在播放设置中改为始终关闭');
      }

      if (!current()) return null;
      installed = true;
      return player;
    } finally {
      // A refresh can invalidate canInstall before the release queue detaches this player.
      if (!installed) {
        if (identical(_ownedPlayer, candidate)) {
          cachePolicy.stopWatching();
          _ownedPlayer = null;
          videoController = null;
        }
        await candidate.dispose();
      }
    }
  }

  Future<void> setShader(SuperResolutionMode mode, {Player? player}) async {
    final currentPlayer = player ?? mediaPlayer;
    if (currentPlayer == null) return;
    try {
      var pp = currentPlayer.platform as NativePlayer;
      await pp.waitForPlayerInitialization;
      await pp.waitForVideoControllerInitializationIfAttached;
      if (!identical(mediaPlayer, currentPlayer)) {
        return;
      }
      if (mode == SuperResolutionMode.off) {
        try {
          await pp.command(['change-list', 'vf', 'clr', '']);
        } catch (_) {}
        if (!identical(mediaPlayer, currentPlayer)) {
          return;
        }
        await pp.command(['change-list', 'glsl-shaders', 'clr', '']);
        superResolutionMode = mode;
        return;
      }
      final useCompute =
          SuperResolutionShader.fromStorageValue(
            GStorage.getSetting(SettingsKeys.superResolutionShader),
          ) ==
          SuperResolutionShader.compute;
      List<String> selectShaders(
        List<String> fragment,
        List<String> compute,
        List<String> computeMobile,
      ) {
        if (!useCompute) return fragment;
        return Platform.isAndroid ? computeMobile : compute;
      }

      final shaders = switch (mode) {
        SuperResolutionMode.off => null,
        SuperResolutionMode.sharpen => selectShaders(
          mpvAnime4KShadersSharpen,
          mpvAnime4KShadersSharpenCompute,
          mpvAnime4KShadersSharpenComputeMobile,
        ),
        SuperResolutionMode.efficiency => selectShaders(
          mpvAnime4KShadersLite,
          mpvAnime4KShadersLiteCompute,
          mpvAnime4KShadersLiteComputeMobile,
        ),
        SuperResolutionMode.quality => selectShaders(
          mpvAnime4KShaders,
          mpvAnime4KShadersCompute,
          mpvAnime4KShadersComputeMobile,
        ),
      };
      if (shaders != null) {
        final ready = await shaderAssetService.ensureShadersReady();
        if (!ready) {
          VideoLog.instance.add(
            'Anime4K 着色器不可用，已跳过超分挂载',
            level: NetworkLogLevel.warning,
          );
          return;
        }
        if (!identical(mediaPlayer, currentPlayer)) {
          return;
        }
        try {
          await pp.command(['change-list', 'vf', 'clr', '']);
        } catch (_) {}
        if (!identical(mediaPlayer, currentPlayer)) {
          return;
        }
        await pp.command([
          'change-list',
          'glsl-shaders',
          'set',
          buildShadersAbsolutePath(
            shaderAssetService.shadersDirectory.path,
            shaders,
          ),
        ]);
      }
      superResolutionMode = mode;
    } catch (e) {
      KazumiLogger().w('PlayerController: failed to set shader', error: e);
    }
  }

  Future<void> setPlaybackSpeed(double playerSpeed) {
    this.playerSpeed = playerSpeed;
    return _setEffectiveSpeed(heldPlaybackSpeed ?? playerSpeed);
  }

  Future<void> setVolume(double value) async {
    updateVolume(value);
    // Mobile gestures control system volume. Keep native gain at unity.
    await syncVolumeToDevice(preciseVolume >= 0 ? preciseVolume : volume);
  }

  @action
  void updateVolume(double value) {
    value = value.clamp(0.0, 100.0);
    preciseVolume = value;
    if (volume.toInt() == value.toInt()) {
      return;
    }
    volume = value;
  }

  /// 外部来源（硬件键、系统面板等）变更音量时同步，并清除手势缓存
  @action
  void applyExternalVolume(double value) {
    value = value.clamp(0.0, 100.0);
    preciseVolume = -1;
    volume = value;
  }

  void invalidatePreciseVolume() {
    preciseVolume = -1;
  }

  Future<void> syncVolumeToDevice([double? value]) async {
    final vol = (value ?? volume).clamp(0.0, 100.0);
    try {
      if (isDesktop()) {
        await mediaPlayer!.setVolume(vol);
      } else {
        await FlutterVolumeController.setVolume(vol / 100);
      }
    } catch (_) {}
  }

  @action
  void syncPlaybackState() {
    if (usingMedia3) return;
    final player = mediaPlayer;
    if (player == null) return;

    final PlayerState state;
    try {
      state = player.state;
    } catch (_) {
      return;
    }
    final width =
        state.width ?? state.videoParams.dw ?? state.videoParams.w ?? 0;
    final height =
        state.height ?? state.videoParams.dh ?? state.videoParams.h ?? 0;
    if (width > 0 && height > 0) {
      debug.playerWidth = width;
      debug.playerHeight = height;
    }
    if (playing != state.playing) {
      playing = state.playing;
    }
    if (isBuffering != state.buffering) {
      isBuffering = state.buffering;
    }
    if (currentPosition != state.position) {
      currentPosition = state.position;
    }
    if (buffer != state.buffer) {
      buffer = state.buffer;
    }
    if (duration != state.duration) {
      duration = state.duration;
    }
    if (completed != state.completed) {
      completed = state.completed;
    }
  }

  Future<void> playOrPause({
    required Future<void> Function() pause,
    required Future<void> Function() play,
  }) async {
    final native = media3;
    if (native == null
        ? playerPlaying
        : native.wantsPlay && !native.interrupted && !completed) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> stop() async {
    subtitles.reset();
    cachePolicy.stopWatching();
    _prefetchSuspendWanted = backgroundPaused;
    final ownedPlayer = _ownedPlayer;
    _ownedPlayer = null;
    videoController = null;
    final release = detachMedia3();
    runInAction(() => _heldSpeed.value = null);
    playing = false;
    loading = true;
    // media_kit stops playback as part of disposal before releasing native
    // resources. Debug subscriptions can be cancelled concurrently.
    await Future.wait([
      release,
      if (ownedPlayer != null) ownedPlayer.dispose(),
      _cancelDebugInfo(),
    ]);
  }

  Future<Uint8List?> screenshotPng() async {
    final player = mediaPlayer;
    if (player == null) {
      return null;
    }
    // Encode the captured frame natively; PlayerState dimensions may be stale.
    return player.safeScreenshot(format: 'image/png');
  }
}
