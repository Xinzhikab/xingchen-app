import 'package:xingchen/video_log.dart';
import 'package:xingchen/auth_service.dart' show NetworkLogLevel;
// ignore_for_file: library_private_types_in_public_api

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog_helper.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/utils/constants.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/services/network/proxy_utils.dart';
import 'package:xingchen/kazumi/services/network/system_proxy_service.dart';
import 'package:xingchen/kazumi/services/player/playback_cache_policy.dart';
import 'package:xingchen/kazumi/services/player/player_error_mapper.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_format.dart';
import 'package:xingchen/kazumi/utils/async_serial_queue.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:mobx/mobx.dart';
import 'package:xingchen/kazumi/utils/device.dart';
import 'package:xingchen/kazumi/utils/media.dart';
import 'package:xingchen/kazumi/pages/player/chromium_video_player.dart';

part 'player_playback_controller.g.dart';

class PlayerPlaybackController = _PlayerPlaybackController
    with _$PlayerPlaybackController;

final class _OwnedPlayer {
  _OwnedPlayer(this.player);

  final Player player;
  Future<void>? _disposeFuture;

  Future<void> dispose() {
    return _disposeFuture ??= _dispose();
  }

  Future<void> _dispose() async {
    try {
      await player.dispose();
    } catch (error, stackTrace) {
      KazumiLogger().e(
        'PlayerPlaybackController: failed to dispose media player',
        error: error,
        stackTrace: stackTrace,
      );
      try {
        await player.stop();
      } catch (_) {}
    }
  }
}

typedef WebVideoFailureCallback = FutureOr<void> Function(String reason);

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

  _OwnedPlayer? _ownedPlayer;
  Player? get mediaPlayer => _ownedPlayer?.player;
  VideoController? videoController;
  GlobalKey<ChromiumVideoPlayerState>? webVideoKey;
  String? webVideoUrl;
  String? webVideoPageUrl;
  int webVideoOffset = 0;
  int webVideoGeneration = 0;
  Completer<void>? _webVideoReady;
  bool webVideoReady = false;
  WebVideoFailureCallback? onWebVideoFailure;
  bool _webVideoFailureReported = false;

  bool get webVideoEnabled => webVideoUrl != null;

  Future<void> configureWebView({
    required String url,
    required int offset,
    String? pageUrl,
    WebVideoFailureCallback? onFailure,
  }) async {
    _cancelWebVideoDom();
    autoPlay = GStorage.getSetting(SettingsKeys.autoPlay);
    startOffset = offset;
    webVideoGeneration++;
    webVideoUrl = url;
    webVideoPageUrl = pageUrl;
    webVideoOffset = offset;
    webVideoKey = GlobalKey<ChromiumVideoPlayerState>();
    _webVideoReady = Completer<void>();
    webVideoReady = false;
    _webVideoFailureReported = false;
    onWebVideoFailure = onFailure;
    loading = true;
    isBuffering = true;
  }

  Future<void> waitForWebVideoReady() async {
    final ready = _webVideoReady;
    if (ready == null) return;
    await ready.future.timeout(const Duration(seconds: 20));
  }

  void onWebVideoReady(int generation) {
    if (generation != webVideoGeneration || !webVideoEnabled) return;
    webVideoReady = true;
    loading = false;
    isBuffering = false;
    final ready = _webVideoReady;
    if (ready != null && !ready.isCompleted) ready.complete();
  }

  void onWebVideoState(Map<String, dynamic> state, {required int generation}) {
    if (generation != webVideoGeneration) return;
    if (!webVideoEnabled) return;
    final type = state['type']?.toString() ?? '';
    final current = (state['currentTime'] as num?)?.toDouble() ?? 0;
    final total = (state['duration'] as num?)?.toDouble() ?? 0;
    final buffered = (state['buffered'] as num?)?.toDouble() ?? 0;
    final width = (state['videoWidth'] as num?)?.toInt() ?? 0;
    final height = (state['videoHeight'] as num?)?.toInt() ?? 0;
    if (width > 0) debug.playerWidth = width;
    if (height > 0) debug.playerHeight = height;
    currentPosition = Duration(milliseconds: (current * 1000).round());
    duration = Duration(milliseconds: (total * 1000).round());
    buffer = Duration(milliseconds: (buffered * 1000).round());
    if (type == 'ended') {
      playing = false;
      completed = true;
      isBuffering = false;
    } else if (type == 'waiting' || type == 'stalled') {
      isBuffering = true;
    } else if (type == 'playing' || type == 'canplay' || type == 'timeupdate') {
      playing = state['paused'] != true;
      isBuffering = false;
      completed = false;
    } else if (type == 'pause') {
      playing = false;
      isBuffering = false;
    } else if (type == 'error') {
      playing = false;
      isBuffering = false;
      final code = (state['errorCode'] as num?)?.toInt() ?? 0;
      final message = state['errorMessage']?.toString().trim();
      final netCode = state['nativeErrorCode']?.toString().trim();
      final nativeType = state['nativeErrorType']?.toString().trim();
      final detail = _webErrorDetail(
        jsCode: code,
        netCode: netCode,
        nativeType: nativeType,
        networkState: state['networkState'],
        readyState: state['readyState'],
        canPlayType: state['canPlayType'],
      );
      final messageSuffix = message?.isNotEmpty == true && message != detail
          ? ' · $message'
          : '';
      VideoLog.instance.add(
        'WebView 媒体错误 · $detail$messageSuffix',
        level: NetworkLogLevel.error,
      );
      reportWebVideoFailure(generation: generation, reason: detail);
      final ready = _webVideoReady;
      if (ready != null && !ready.isCompleted) {
        ready.completeError(StateError('WebView media error $detail'));
      }
    } else if (type == 'networkRetry') {
      final retryCount = (state['retryCount'] as num?)?.toInt() ?? 0;
      final retryDelay = (state['retryDelayMs'] as num?)?.toInt() ?? 0;
      VideoLog.instance.add(
        'WebView 网络抖动，${retryDelay}ms 后重试（第 $retryCount 次）',
        level: NetworkLogLevel.warning,
      );
    } else if (type == 'networkError') {
      final code = state['nativeErrorCode']?.toString().trim();
      final detail = _webErrorDetail(
        jsCode: (state['errorCode'] as num?)?.toInt() ?? 2,
        netCode: code,
        nativeType: state['nativeErrorType'],
        networkState: state['networkState'],
        readyState: state['readyState'],
        canPlayType: state['canPlayType'],
      );
      VideoLog.instance.add(
        'WebView 网络错误 · $detail',
        level: NetworkLogLevel.warning,
      );
    } else if (type == 'renderProcessGone') {
      playing = false;
      isBuffering = false;
      final crashed = state['didCrash'] == true;
      final detail = crashed ? '渲染进程崩溃' : '渲染进程被系统回收';
      VideoLog.instance.add('WebView $detail', level: NetworkLogLevel.error);
      reportWebVideoFailure(generation: generation, reason: detail);
      final ready = _webVideoReady;
      if (ready != null && !ready.isCompleted)
        ready.completeError(StateError(detail));
    } else if (type == 'httpError') {
      playing = false;
      isBuffering = false;
      final status = (state['statusCode'] as num?)?.toInt() ?? 0;
      VideoLog.instance.add(
        'WebView 片源请求失败 · HTTP $status',
        level: NetworkLogLevel.error,
      );
      reportWebVideoFailure(generation: generation, reason: 'HTTP $status');
      final ready = _webVideoReady;
      if (ready != null && !ready.isCompleted) {
        ready.completeError(StateError('WebView HTTP $status'));
      }
    } else if (type == 'subresourceError' || type == 'subresourceHttpError') {
      final status = (state['statusCode'] as num?)?.toInt();
      final code = state['nativeErrorCode']?.toString().trim();
      final detail = status != null && status > 0
          ? 'HTTP $status'
          : (code?.isNotEmpty == true ? code : '资源错误');
      VideoLog.instance.add(
        'WebView 子资源错误 · $detail',
        level: NetworkLogLevel.warning,
      );
    } else if (type == 'playError') {
      final message = state['playError']?.toString().trim();
      VideoLog.instance.add(
        'WebView 自动播放失败${message?.isNotEmpty == true ? ' · $message' : ''}',
        level: NetworkLogLevel.warning,
      );
    } else if (type == 'consoleError') {
      final message = state['errorMessage']?.toString().trim();
      if (message?.isNotEmpty == true) {
        VideoLog.instance.add(
          'WebView 控制台错误 · $message',
          level: NetworkLogLevel.warning,
        );
      }
    } else if (state['paused'] is bool) {
      playing = state['paused'] != true;
    }
    _positions.add(currentPosition);
  }

  static String _webErrorDetail({
    required int jsCode,
    String? netCode,
    String? nativeType,
    Object? networkState,
    Object? readyState,
    Object? canPlayType,
  }) {
    if (netCode != null && netCode.isNotEmpty) {
      final suffix = [
        if (networkState is num) 'networkState=${networkState.toInt()}',
        if (readyState is num) 'readyState=${readyState.toInt()}',
        if (canPlayType is String) 'canPlayType=$canPlayType',
      ];
      return '$netCode${suffix.isEmpty ? '' : ' (${suffix.join(', ')})'}';
    }
    if (jsCode > 0) {
      final category = switch (jsCode) {
        2 => '媒体网络错误',
        3 => '浏览器解码失败',
        4 => '浏览器不支持当前视频容器或编码',
        _ => '浏览器媒体错误',
      };
      final suffix = [
        'MediaError.code=$jsCode',
        if (networkState is num) 'networkState=${networkState.toInt()}',
        if (readyState is num) 'readyState=${readyState.toInt()}',
        if (canPlayType is String) 'canPlayType=$canPlayType',
      ];
      return '$category（${suffix.join(', ')}）';
    }
    if (nativeType != null && nativeType.isNotEmpty) return nativeType;
    return '媒体错误';
  }

  void reportWebVideoFailure({
    required int generation,
    required String reason,
  }) {
    if (generation != webVideoGeneration ||
        !webVideoEnabled ||
        _webVideoFailureReported) {
      return;
    }
    _webVideoFailureReported = true;
    final callback = onWebVideoFailure;
    if (callback != null) {
      unawaited(Future<void>.microtask(() => callback(reason)));
    }
  }

  bool isCurrentPlayback(Player? player) {
    return webVideoEnabled ? player == null : isCurrentPlayer(player!);
  }

  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast();

  // Positions of whichever player is current.
  Stream<Duration> get positionStream => _positions.stream;

  final AsyncSerialQueue _prefetchWrites = AsyncSerialQueue();
  bool _prefetchSuspendWanted = false;

  bool hAenable = true;
  late String hardwareDecoder;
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
    return identical(mediaPlayer, player);
  }

  Future<Player?> _discardIfNotCurrent(_OwnedPlayer candidate) async {
    if (identical(_ownedPlayer, candidate)) {
      return candidate.player;
    }
    await candidate.dispose();
    return null;
  }

  Future<void> _cancelDebugInfo() async {
    try {
      await debug.cancel();
    } catch (_) {}
  }

  @action
  void resetForInit() {
    playing = false;
    loading = true;
    isBuffering = true;
    currentPosition = Duration.zero;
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
      if (webVideoEnabled) {
        await webVideoKey?.currentState?.seek(Duration.zero);
        await webVideoKey?.currentState?.play();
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
    if (webVideoEnabled) return playing;
    try {
      return mediaPlayer?.state.playing ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerBuffering {
    if (webVideoEnabled) return isBuffering;
    try {
      return mediaPlayer?.state.buffering ?? false;
    } catch (_) {
      return false;
    }
  }

  bool get playerCompleted {
    if (webVideoEnabled) return completed;
    try {
      return mediaPlayer?.state.completed ?? false;
    } catch (_) {
      return false;
    }
  }

  double get playerVolume {
    if (webVideoEnabled) return volume;
    try {
      return mediaPlayer?.state.volume ?? volume;
    } catch (_) {
      return volume;
    }
  }

  Duration get playerPosition {
    if (webVideoEnabled) return currentPosition;
    try {
      return mediaPlayer?.state.position ?? currentPosition;
    } catch (_) {
      return currentPosition;
    }
  }

  Duration get playerBuffer {
    if (webVideoEnabled) return buffer;
    try {
      return mediaPlayer?.state.buffer ?? buffer;
    } catch (_) {
      return buffer;
    }
  }

  Duration get playerDuration {
    if (webVideoEnabled) return duration;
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
  /// while buffered data stays available; restore values are mpv defaults,
  /// which media_kit leaves untouched. Writes are serialized and apply the
  /// latest requested state, so rapid lifecycle flips cannot reorder.
  Future<void> setPrefetchSuspended(bool suspended) async {
    if (!Platform.isAndroid) {
      return;
    }
    _prefetchSuspendWanted = suspended;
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
  }

  Future<void> startIfCurrent(Player player, bool Function() canInstall) async {
    if (autoPlay && canInstall() && isCurrentPlayer(player)) {
      await player.play();
    }
  }

  Future<Player?> createVideoController(
    Map<String, String> httpHeaders,
    bool adBlockerEnabled, {
    required bool Function() canInstall,
    int offset = 0,
    VideoSourceFormat videoSourceFormat = VideoSourceFormat.auto,
  }) async {
    startOffset = offset;
    superResolutionMode = SuperResolutionMode.fromStorageValue(
      GStorage.getSetting(SettingsKeys.defaultSuperResolutionMode),
    );
    hAenable = GStorage.getSetting(SettingsKeys.hAenable);
    androidEnableOpenSLES = GStorage.getSetting(
      SettingsKeys.androidEnableOpenSLES,
    );
    hardwareDecoder = GStorage.getSetting(SettingsKeys.hardwareDecoder);
    autoPlay = GStorage.getSetting(SettingsKeys.autoPlay);
    playerDebugMode = GStorage.getSetting(SettingsKeys.playerDebugMode);

    if (!canInstall()) {
      return null;
    }
    final candidate = _OwnedPlayer(
      Player(
        configuration: PlayerConfiguration(
          bufferSize: cachePolicy.bufferSize,
          osc: false,
          logLevel: MPVLogLevel.values[debug.playerLogLevel],
          adBlocker: adBlockerEnabled,
        ),
      ),
    );
    final player = candidate.player;
    if (!canInstall()) {
      await candidate.dispose();
      return null;
    }
    _ownedPlayer = candidate;
    player.stream.position.listen((position) {
      if (isCurrentPlayer(player)) {
        _positions.add(position);
      }
    });
    cachePolicy.startWatching();

    try {
      debug.playerLog.clear();
      await debug.setup(
        player,
        isCurrentPlayer: isCurrentPlayer,
        playerDebugMode: playerDebugMode,
      );
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      var pp = player.platform as NativePlayer;
      // media-kit 默认启用硬盘作为双重缓存，这可以维持大缓存的前提下减轻内存压力
      // media-kit 内部硬盘缓存目录按照 Linux 配置，这导致该功能在其他平台上被损坏
      // 该设置可以在所有平台上正确启用双重缓存
      await pp.setProperty("demuxer-cache-dir", await getPlayerTempPath());
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      await pp.setProperty(
        "gpu-shader-cache-dir",
        await getPlayerShaderCachePath(),
      );
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      await cachePolicy.apply();
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      await pp.setProperty("af", "scaletempo2=max-speed=8");
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }
      if (Platform.isAndroid) {
        await pp.setProperty("volume-max", "100");
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
        if (androidEnableOpenSLES) {
          await pp.setProperty("ao", "opensles");
        } else {
          await pp.setProperty("ao", "audiotrack");
        }
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      final bool proxyEnable = GStorage.getSetting(SettingsKeys.proxyEnable);
      if (proxyEnable) {
        final String proxyUrl = GStorage.getSetting(SettingsKeys.proxyUrl);
        final formattedProxy = ProxyUtils.getFormattedProxyUrl(proxyUrl);
        if (formattedProxy != null) {
          await pp.setProperty("http-proxy", formattedProxy);
          if (!isCurrentPlayer(player)) {
            return await _discardIfNotCurrent(candidate);
          }
          KazumiLogger().i('Player: HTTP 代理设置成功 $formattedProxy');
        }
      } else if (SystemProxyService.isActive) {
        final proxy = SystemProxyService.proxyFor('https');
        if (proxy != null) {
          await pp.setProperty("http-proxy", 'http://${proxy.$1}:${proxy.$2}');
          if (!isCurrentPlayer(player)) {
            return await _discardIfNotCurrent(candidate);
          }
          KazumiLogger().i('Player: 跟随系统代理 http://${proxy.$1}:${proxy.$2}');
        }
      }

      await player.setAudioTrack(AudioTrack.auto());
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      String? videoRenderer;
      if (Platform.isAndroid) {
        final String androidVideoRenderer = GStorage.getSetting(
          SettingsKeys.androidVideoRenderer,
        );

        if (androidVideoRenderer == 'auto') {
          // Keep the conservative OpenGL path on every Android version. The
          // Vulkan renderer can leave a vivo surface black during fallback.
          videoRenderer = 'gpu';
          // Copy decoded frames through MediaCodec on the automatic path.
          // Manual renderer and decoder choices remain untouched below.
          if (hardwareDecoder == 'auto' || hardwareDecoder == 'auto-safe') {
            hardwareDecoder = 'mediacodec-copy';
          }
        } else {
          videoRenderer = androidVideoRenderer;
        }
      }

      if (videoRenderer == 'mediacodec_embed') {
        hAenable = true;
        hardwareDecoder = 'mediacodec';
        superResolutionMode = SuperResolutionMode.off;
      }

      videoController ??= VideoController(
        player,
        configuration: VideoControllerConfiguration(
          vo: videoRenderer,
          enableHardwareAcceleration: hAenable,
          // Match Kazumi's stable Android defaults. The SurfaceProducer path
          // can leave MediaCodec without a native window during 4K HEVC
          // startup on some vivo devices.
          enableAndroidSurfaceProducer: false,
          hwdec: hAenable ? hardwareDecoder : 'no',
          androidAttachSurfaceAfterVideoParameters: false,
        ),
      );
      player.setPlaylistMode(PlaylistMode.none);
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      bool showPlayerError = GStorage.getSetting(SettingsKeys.showPlayerError);
      player.stream.error.listen((event) {
        if (!isCurrentPlayer(player)) return;
        final issue = VideoLog.issue(event);
        VideoLog.instance.add('MPV 播放错误 · $issue');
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
      });

      if (superResolutionMode != SuperResolutionMode.off) {
        await setShader(superResolutionMode, player: player);
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      if (videoSourceFormat == VideoSourceFormat.hls) {
        await pp.setProperty('demuxer-lavf-format', 'hls');
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
      }

      // A refresh invalidates the session before queued disposal detaches MPV.
      if (!canInstall()) return null;
      VideoLog.instance.add('MPV 打开媒体 · 渲染器 ${videoRenderer ?? "默认"}');
      // Let MPV and the Android video output finish their first parameter
      // negotiation before applying a resume seek. Passing a large start
      // offset into open() can issue seek while the Surface is still being
      // attached, which is the race seen in the vivo logs.
      final deferStartOffset = Platform.isAndroid && offset > 0;
      final Future<bool>? videoParamsReadyFuture = deferStartOffset
          ? player.stream.videoParams
                .firstWhere(
                  (params) => (params.w ?? 0) > 0 && (params.h ?? 0) > 0,
                )
                .then((_) => true, onError: (Object _) => false)
          : null;
      await player.open(
        Media(videoUrl(), httpHeaders: httpHeaders),
        // An Android open can outlive the room selection, even at offset 0.
        play: Platform.isAndroid ? false : autoPlay,
      );
      if (deferStartOffset && canInstall() && isCurrentPlayer(player)) {
        final pp = player.platform as NativePlayer;
        await pp.waitForPlayerInitialization.timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
        await pp.waitForVideoControllerInitializationIfAttached.timeout(
          const Duration(seconds: 8),
          onTimeout: () {},
        );
        if (!isCurrentPlayer(player)) {
          return await _discardIfNotCurrent(candidate);
        }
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
        if (videoParamsReady && canInstall() && isCurrentPlayer(player)) {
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
      if (!isCurrentPlayer(player)) {
        return await _discardIfNotCurrent(candidate);
      }

      if (cachePolicy.networkAutomatic) {
        KazumiDialog.showToast(message: '移动数据下已自动开启低内存模式，可在播放设置中改为始终关闭');
      }

      return player;
    } catch (error, stackTrace) {
      if (identical(_ownedPlayer, candidate)) {
        cachePolicy.stopWatching();
        _ownedPlayer = null;
        videoController = null;
      }
      await candidate.dispose();
      Error.throwWithStackTrace(error, stackTrace);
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
      if (shaders == null) {
        await pp.command(['change-list', 'glsl-shaders', 'clr', '']);
      } else {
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

  Future<void> setPlaybackSpeed(double playerSpeed) async {
    this.playerSpeed = playerSpeed;
    if (webVideoEnabled) {
      await webVideoKey?.currentState?.setRate(playerSpeed);
      return;
    }
    try {
      mediaPlayer!.setRate(playerSpeed);
    } catch (e) {
      KazumiLogger().e(
        'PlayerController: failed to set playback speed',
        error: e,
      );
    }
  }

  Future<void> setVolume(double value) async {
    updateVolume(value);
    if (webVideoEnabled) {
      await webVideoKey?.currentState?.setVolume(value);
    }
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
    if (webVideoEnabled) return;
    final player = mediaPlayer;
    if (player == null) return;

    final PlayerState state;
    try {
      state = player.state;
    } catch (_) {
      return;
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
    if (playerPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  void invalidateWebVideo() {
    if (!webVideoEnabled &&
        _webVideoReady == null &&
        onWebVideoFailure == null) {
      return;
    }
    _cancelWebVideoDom();
    final ready = _webVideoReady;
    if (ready != null && !ready.isCompleted) ready.complete();
    webVideoUrl = null;
    webVideoPageUrl = null;
    webVideoKey = null;
    _webVideoReady = null;
    webVideoReady = false;
    onWebVideoFailure = null;
    _webVideoFailureReported = false;
    webVideoGeneration++;
  }

  void _cancelWebVideoDom() {
    unawaited(webVideoKey?.currentState?.cancelMediaSession());
  }

  Future<void> stop() async {
    cachePolicy.stopWatching();
    final ownedPlayer = _ownedPlayer;
    _ownedPlayer = null;
    videoController = null;
    invalidateWebVideo();
    playing = false;
    loading = true;
    // media_kit stops playback as part of disposal before releasing native
    // resources. Debug subscriptions can be cancelled concurrently.
    await Future.wait([
      ownedPlayer?.dispose() ?? Future<void>.value(),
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
