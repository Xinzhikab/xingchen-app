import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show Listenable, ValueNotifier;
import 'package:flutter/widgets.dart' show Widget;
import 'package:flutter_volume_controller/flutter_volume_controller.dart';
import 'package:media_kit/media_kit.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:xingchen/kazumi/services/player/external_playback_launcher.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_debug_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_models.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_seek_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_aspect_ratio.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_panel_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_super_resolution.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_syncplay_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_screenshot_controller.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/services/shaders/shader_asset_service.dart';
import 'package:xingchen/kazumi/pages/download/download_controller.dart';
import 'package:xingchen/kazumi/services/player/audio_controller.dart';
import 'package:xingchen/kazumi/utils/async_serial_queue.dart';
import 'package:xingchen/kazumi/utils/async_session.dart';
import 'package:xingchen/kazumi/utils/device.dart';

import 'package:xingchen/watch_album.dart';
import 'package:xingchen/kazumi/pages/player/subtitle/subtitle_models.dart';

export 'package:xingchen/kazumi/pages/player/controller/player_models.dart';

class PlayerController implements Disposable {
  PlayerController(
    this.shaderAssetService,
    DownloadController downloadController,
    this.audioController,
  ) {
    danmaku = PlayerDanmakuController(
      isLocalPlayback: () => isLocalPlayback,
      downloadController: downloadController,
    );
  }

  Future<void> Function(String, double?, double?)? roomCommand;
  void Function()? onRoomSeekEnded;
  Widget? roomFavorite;
  Future<void> Function(String, {required bool chat})? roomSend;
  void Function(String reason)? onMedia3Failure;
  void Function(String reason)? onMpvError;
  void Function()? onMedia3Sync;
  void Function(bool paused)? onMedia3Progress;
  void Function()? onHistoryBoundary;
  Future<WatchAlbumPhoto?> Function()? recordRoomFrame;
  bool get recordsToWatchAlbum =>
      playback.usingMedia3 || (Platform.isIOS && recordRoomFrame != null);
  bool Function()? isWatchAlbumAccountCurrent;
  Listenable? watchAlbumAccountChanges;
  String? watchAlbumAccount;
  final ShaderAssetService shaderAssetService;
  final AudioController audioController;
  final AsyncSessionOwner _initializations = AsyncSessionOwner();
  final _releaseQueue = AsyncSerialQueue();
  Future<void>? _shutdownFuture;
  final PlayerPanelController panel = PlayerPanelController();
  final PlayerScreenshotController screenshots = PlayerScreenshotController();
  final PlayerDebugController debug = PlayerDebugController();

  late final PlayerDanmakuController danmaku;
  late final PlayerPlaybackController playback = PlayerPlaybackController(
    shaderAssetService: shaderAssetService,
    debug: debug,
    videoUrl: () => videoUrl,
    isLocalPlayback: () => isLocalPlayback,
  );
  List<PlayerSubtitleTrack> get subtitleTracks => playback.subtitleTracks;
  String? get activeSubtitleTrackId => playback.activeSubtitleTrackId;
  List<SubtitleCue> get externalSubtitleCues => playback.externalSubtitleCues;
  String? get externalSubtitleName => playback.externalSubtitleName;
  int get subtitleDelayMs => playback.subtitleDelayMs;
  SubtitleStyleSettings get subtitleStyle => playback.subtitleStyle;
  ValueNotifier<List<PlayerAudioTrack>> get audioTracks => playback.audioTracks;
  AudioLoudnessPreset get audioLoudnessPreset => playback.audioLoudnessPreset;
  Future<void> selectAudioTrack(PlayerAudioTrack track) =>
      playback.selectAudioTrack(track);
  Future<void> setAudioLoudness(AudioLoudnessPreset preset) =>
      playback.setAudioLoudness(preset);

  late final PlayerSyncPlayController syncplay = PlayerSyncPlayController(
    bangumiId: () => bangumiId,
    currentEpisode: () => currentEpisode,
    currentRoad: () => currentRoad,
    playing: () => playback.playing,
    currentPosition: () => playback.previewingSeek
        ? playback.playerPosition
        : playback.currentPosition,
    playerPosition: () => playback.playerPosition,
    duration: () => playback.duration,
    pause: pause,
    play: play,
    seek: seek,
  );
  late final PlayerSeekController seeking = PlayerSeekController(
    playback: playback,
    danmaku: danmaku,
    pause: pause,
    play: play,
    onSeekCompleted: _onSeekCompleted,
    onInteractiveSeekEnded: () => onRoomSeekEnded?.call(),
  );
  late final ExternalPlaybackLauncher externalPlayback =
      ExternalPlaybackLauncher(
        videoUrl: () => videoUrl,
        referer: () => referer,
      );

  late int bangumiId;
  late int currentEpisode;
  late int currentDanmakuEpisodeNumber;
  late int currentRoad;
  late String referer;
  String? coverUrl;
  String videoUrl = '';
  String _bangumiName = '';
  String _episodeTitle = '';
  bool isLocalPlayback = false;
  Timer? hideVolumeUITimer;
  Timer? _volumeGestureSyncTimer;
  double? _pendingGestureVolume;

  bool muted = false;
  double _preMuteVolume = 100;
  StreamSubscription<double>? _volumeSubscription;

  bool get isClosed => _initializations.isClosed;

  Future<void> toggleMute() async {
    if (!muted && playback.volume > 0) {
      _preMuteVolume = playback.volume;
      muted = true;
      _persistMuteState();
      await setVolume(0);
    } else {
      muted = false;
      _persistMuteState();
      await setVolume(_preMuteVolume > 0 ? _preMuteVolume : 100);
    }
  }

  void _persistMuteState() {
    if (!isDesktop()) {
      return;
    }
    unawaited(GStorage.putSetting<bool>(SettingsKeys.playerMuted, muted));
  }

  /// 在音量被主动调高（手势 / 按键 / 滚轮）时退出静音状态。
  void _clearMuteIfNeeded(double value) {
    if (muted && value > 0) {
      muted = false;
      _persistMuteState();
    }
  }

  void setVolumeDuringGesture(double value) {
    _pendingGestureVolume = value.clamp(0.0, 100.0);
    playback.updateVolume(_pendingGestureVolume!);
    _volumeGestureSyncTimer?.cancel();
    _volumeGestureSyncTimer = Timer(const Duration(milliseconds: 80), () {
      final vol = _pendingGestureVolume;
      if (vol == null) {
        return;
      }
      unawaited(playback.syncVolumeToDevice(vol));
    });
  }

  Future<void> finishVolumeGesture() async {
    _volumeGestureSyncTimer?.cancel();
    _volumeGestureSyncTimer = null;
    final vol = _pendingGestureVolume;
    _pendingGestureVolume = null;
    if (vol != null) {
      playback.volume = vol;
    }
    playback.invalidatePreciseVolume();
    await playback.syncVolumeToDevice(vol);
    final resolved = vol ?? playback.volume;
    _clearMuteIfNeeded(resolved);
    _persistDesktopVolume(resolved);
  }

  void _persistDesktopVolume(double value) {
    if (!isDesktop()) {
      return;
    }
    if (muted) {
      return;
    }
    final clamped = value.clamp(0.0, 100.0);
    final stored = GStorage.getSetting(SettingsKeys.defaultVolume);
    if (stored.round() == clamped.round()) {
      return;
    }
    unawaited(GStorage.putSetting<double>(SettingsKeys.defaultVolume, clamped));
  }

  /// Describes [videoUrl], not the episode the page may still be resolving.
  String get mediaTitle {
    final episode = _episodeTitle.isNotEmpty
        ? _episodeTitle
        : '第 $currentEpisode 集';
    return _bangumiName.isEmpty ? episode : '$_bangumiName · $episode';
  }

  Future<bool> init(PlaybackInitParams params) async {
    if (_initializations.isClosed) {
      return false;
    }
    final initialization = _initializations.begin();

    videoUrl = params.videoUrl;
    _bangumiName = params.bangumiName ?? '';
    _episodeTitle = params.episodeTitle.trim();
    isLocalPlayback = params.isLocalPlayback;
    bangumiId = params.bangumiId;
    currentEpisode = params.episode;
    currentDanmakuEpisodeNumber = params.danmakuEpisodeNumber;
    currentRoad = params.currentRoad;
    referer = params.referer;

    KazumiLogger().i(
      'PlayerController: ${params.isLocalPlayback ? "local" : "online"} playback, source resolved',
    );

    playback.resetForInit();
    debug.playerLogLevel = GStorage.getSetting(SettingsKeys.playerLogLevel);
    playback.playerSpeed = GStorage.getSetting(SettingsKeys.defaultPlaySpeed);
    panel.aspectRatioMode = PlayerAspectRatio.fromStorageValue(
      GStorage.getSetting(SettingsKeys.defaultAspectRatioType),
    );

    playback.buttonSkipTime = GStorage.getSetting(SettingsKeys.buttonSkipTime);
    playback.arrowKeySkipTime = GStorage.getSetting(
      SettingsKeys.arrowKeySkipTime,
    );
    try {
      await _releasePlaybackResources();
    } catch (_) {}
    if (!_isInitializationCurrent(initialization)) {
      return false;
    }

    final useMedia3 = params.useMedia3 && Platform.isAndroid;
    Player? player;
    try {
      if (useMedia3) {
        playback.configureMedia3(
          params,
          onFailure: (reason) {
            if (_isInitializationCurrent(initialization)) {
              onMedia3Failure?.call(reason);
            }
          },
          onSync: () {
            if (_isInitializationCurrent(initialization)) onMedia3Sync?.call();
          },
          onProgress: (paused) {
            if (_isInitializationCurrent(initialization)) {
              onMedia3Progress?.call(paused);
            }
          },
          onPlaying: (playing) {
            if (!_isInitializationCurrent(initialization)) return;
            danmaku.syncCanvas(playing && !playback.isBuffering);
          },
        );
        if (!_isInitializationCurrent(initialization)) return false;
      } else {
        player = await playback.createVideoController(
          params,
          canInstall: () => initialization.isActive,
          onError: (reason) {
            if (_isInitializationCurrent(initialization)) {
              onMpvError?.call(reason);
            }
          },
        );
      }
    } catch (e) {
      if (initialization.isStale || isClosed) {
        return false;
      }
      playback.loading = false;
      KazumiLogger().e(
        'PlayerController: failed to initialize video',
        error: useMedia3 ? null : e.runtimeType,
      );
      return false;
    }
    if (!useMedia3 &&
        (player == null || !_ownsInitialization(initialization, player))) {
      return false;
    }

    if (isDesktop()) {
      final freshStart = playback.volume == -1;
      if (freshStart) {
        muted = GStorage.getSetting(SettingsKeys.playerMuted);
        final remembered = GStorage.getSetting(SettingsKeys.defaultVolume);
        _preMuteVolume = remembered > 0 ? remembered : 100;
        playback.volume = muted ? 0 : remembered;
      }
      await setVolume(playback.volume);
      if (!_isInitializationCurrent(initialization, player: player)) {
        return false;
      }
    } else {
      final currentVolume = await FlutterVolumeController.getVolume();
      if (!_isInitializationCurrent(initialization, player: player)) {
        return false;
      }
      playback.volume = (currentVolume ?? 0.0) * 100;

      _volumeSession = _volumeOwner = initialization;
      await FlutterVolumeController.updateShowSystemUI(false);
      if (!_isInitializationCurrent(initialization, player: player)) {
        await _restoreSystemVolumeUi(initialization);
        return false;
      }

      _volumeSubscription = FlutterVolumeController.addListener(
        (volume) {
          if (!_isInitializationCurrent(initialization, player: player)) {
            return;
          }
          if (panel.volumeSeeking) {
            return;
          }
          playback.applyExternalVolume(volume * 100);
          if (!Platform.isAndroid && !panel.volumeSeeking) {
            panel.showVolume = true;
            hideVolumeUITimer?.cancel();
            hideVolumeUITimer = Timer(const Duration(seconds: 1), () {
              panel.showVolume = false;
              hideVolumeUITimer = null;
            });
          }
        },
        category: AudioSessionCategory.playback,
        emitOnStart: false,
      );
      if (!_isInitializationCurrent(initialization, player: player)) {
        return false;
      }
    }
    await setPlaybackSpeed(playback.playerSpeed);
    if (!_isInitializationCurrent(initialization, player: player)) {
      return false;
    }
    KazumiLogger().i('PlayerController: video initialized');
    if (!_isInitializationCurrent(initialization, player: player)) return false;
    // A room's native output must not mount until roomOpen has returned.
    if (!useMedia3) playback.loading = false;

    if (!_isInitializationCurrent(initialization, player: player)) return false;
    coverUrl = params.coverUrl;

    if (syncplay.syncplayController?.isConnected ?? false) {
      if (syncplay.syncplayController!.currentFileName !=
          "$bangumiId[$currentEpisode]") {
        await setSyncPlayPlayingBangumi(
          forceSyncPlaying: true,
          forceSyncPosition: 0.0,
        );
        if (!_isInitializationCurrent(initialization, player: player)) {
          return false;
        }
      }
    }
    return true;
  }

  bool _ownsInitialization(AsyncSession initialization, Player? player) {
    return player != null &&
        initialization.isActive &&
        playback.isCurrentPlayer(player);
  }

  bool _isInitializationCurrent(AsyncSession initialization, {Player? player}) {
    if (isClosed || !initialization.isActive) return false;
    return player == null || playback.isCurrentPlayer(player);
  }

  Future<void> setShader(SuperResolutionMode mode, {Player? player}) async {
    await playback.setShader(mode, player: player);
  }

  Future<void> setPlaybackSpeed(double playerSpeed) async {
    await playback.setPlaybackSpeed(playerSpeed);
    try {
      updateDanmakuSpeed();
    } catch (_) {}
  }

  void updateDanmakuSpeed() {
    danmaku.updateDanmakuSpeed(playback.playerSpeed);
  }

  Future<void> setVolume(double value) async {
    await playback.setVolume(value);
    _clearMuteIfNeeded(value);
    _persistDesktopVolume(value);
  }

  void syncPlaybackState() {
    playback.syncPlaybackState();
  }

  Future<void> playOrPause() async {
    await playback.playOrPause(pause: pause, play: play);
  }

  Future<void> seek(Duration duration, {bool enableSync = true}) {
    // Ignore drag events while the native player is being replaced.
    if (playback.loading || !playback.canSeek) {
      return Future.value();
    }
    return enableSync && roomCommand != null
        ? roomCommand!('seek', duration.inMilliseconds / 1000, null)
        : seeking.seekTo(duration, enableSync: enableSync);
  }

  Future<void> seekBy(Duration offset, {bool enableSync = true}) =>
      seeking.seekBy(offset, enableSync: enableSync);

  Future<void> _onSeekCompleted(bool enableSync, Duration target) async {
    if (enableSync && roomCommand != null) {
      // A new gesture can already be previewing a different position.
      return roomCommand!('seek', target.inMilliseconds / 1000, null);
    }
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition(
        forceSyncPosition: target.inMilliseconds / 1000,
      );
      if (enableSync) {
        await requestSyncPlaySync(doSeek: true);
      }
    }
  }

  Future<void> pause({bool enableSync = true}) async {
    if (enableSync && roomCommand != null) {
      return roomCommand!('pause', null, null);
    }
    onHistoryBoundary?.call();
    final native = playback.media3;
    if (native != null) {
      final restore = playback.restoreMedia3BaseSpeed();
      await native.pause();
      await restore;
      return;
    }
    final player = playback.mediaPlayer;
    if (player == null) return;
    danmaku.canvasController.pause();
    try {
      await player.pause();
    } catch (_) {
      return;
    }
    if (!playback.isCurrentPlayer(player)) return;
    playback.playing = false;
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition();
      if (enableSync) {
        await requestSyncPlaySync();
      }
    }
  }

  Future<void> play({bool enableSync = true}) async {
    if (playback.backgroundPaused) return;
    if (enableSync && roomCommand != null) {
      return roomCommand!('play', null, null);
    }
    final native = playback.media3;
    if (native != null) {
      await native.play();
      return;
    }
    final player = playback.mediaPlayer;
    if (player == null) return;
    danmaku.canvasController.resume();
    try {
      await player.play();
    } catch (_) {
      return;
    }
    if (!playback.isCurrentPlayer(player)) return;
    playback.playing = true;
    if (syncplay.hasSession) {
      setSyncPlayCurrentPosition();
      if (enableSync) {
        await requestSyncPlaySync();
      }
    }
  }

  @override
  void dispose() {
    beginShutdown();
  }

  /// Starts the idempotent player shutdown without blocking route navigation.
  ///
  /// Native media and audio-session cleanup may finish after the route is
  /// removed. Immediate ownership detachment happens synchronously before this
  /// method returns.
  void beginShutdown() {
    if (_shutdownFuture == null) onHistoryBoundary?.call();
    _initializations.close();
    onMedia3Failure = null;
    onMpvError = null;
    onMedia3Sync = null;
    onMedia3Progress = null;
    if (_shutdownFuture != null) {
      return;
    }
    playback.subtitles.reset();
    screenshots.dispose();
    final shutdown = _shutdownResources();
    _shutdownFuture = shutdown;
    unawaited(
      shutdown.catchError((Object error, StackTrace stackTrace) {
        KazumiLogger().e(
          'PlayerController: failed to dispose asynchronously',
          error: error,
          stackTrace: stackTrace,
        );
      }),
    );
  }

  Future<void> _shutdownResources() async {
    await Future.wait([_releasePlaybackResources(), syncplay.dispose()]);
  }

  static AsyncSession? _volumeOwner;
  AsyncSession? _volumeSession;

  Future<void> _releasePlaybackResources() {
    // Invalidate synchronously. Queued cleanup must not look up a new player's identity.
    seeking.invalidateInteractiveSeek();
    final release = playback.detachMedia3();
    hideVolumeUITimer?.cancel();
    _volumeGestureSyncTimer?.cancel();
    _pendingGestureVolume = null;
    final volumeSession = _volumeSession;
    _volumeSession = null;
    final volumeSubscription = _volumeSubscription;
    _volumeSubscription = null;
    return _releaseQueue.run(() async {
      await Future.wait([
        release,
        if (volumeSubscription != null) volumeSubscription.cancel(),
        if (audioController.hasSession) audioController.deactivate(),
        playback.stop(),
        if (volumeSession != null) _restoreSystemVolumeUi(volumeSession),
      ]);
    });
  }

  Future<void> _restoreSystemVolumeUi(AsyncSession session) async {
    if (!identical(_volumeOwner, session)) return;
    _volumeOwner = null;
    try {
      await FlutterVolumeController.updateShowSystemUI(true);
    } catch (error, stackTrace) {
      KazumiLogger().w(
        'PlayerController: failed to restore the system volume UI',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> stop() async {
    _initializations.cancel();
    onMedia3Failure = null;
    onMpvError = null;
    onMedia3Sync = null;
    onMedia3Progress = null;
    await _releasePlaybackResources();
  }

  Future<Uint8List?> screenshotPng() => playback.screenshotPng();

  void setButtonForwardTime(int time) {
    playback.buttonSkipTime = time;
    GStorage.putSetting(SettingsKeys.buttonSkipTime, time);
  }

  void setArrowKeyForwardTime(int time) {
    playback.arrowKeySkipTime = time;
    GStorage.putSetting(SettingsKeys.arrowKeySkipTime, time);
  }

  Future<void> launchExternalPlayer() async {
    await externalPlayback.launch();
  }

  Future<void> createSyncPlayRoom(
    String room,
    String username,
    Future<void> Function(int episode, {int currentRoad, int offset})
    changeEpisode,
  ) async {
    await syncplay.createRoom(room, username, changeEpisode);
  }

  void setSyncPlayCurrentPosition({
    bool? forceSyncPlaying,
    double? forceSyncPosition,
  }) {
    syncplay.setCurrentPosition(
      forceSyncPlaying: forceSyncPlaying,
      forceSyncPosition: forceSyncPosition,
    );
  }

  Future<void> setSyncPlayPlayingBangumi({
    bool? forceSyncPlaying,
    double? forceSyncPosition,
  }) async {
    await syncplay.setPlayingBangumi(
      forceSyncPlaying: forceSyncPlaying,
      forceSyncPosition: forceSyncPosition,
    );
  }

  Future<void> requestSyncPlaySync({bool? doSeek}) async {
    await syncplay.requestSync(doSeek: doSeek);
  }

  Future<void> sendSyncPlayChatMessage(String message) async {
    await syncplay.sendChatMessage(message);
  }

  Future<void> exitSyncPlayRoom() async {
    await syncplay.exitRoom();
  }
}
