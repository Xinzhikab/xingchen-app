import 'package:xingchen/kazumi/pages/player/controller/player_danmaku_controller.dart';
import 'package:xingchen/kazumi/pages/player/controller/player_playback_controller.dart';
import 'package:xingchen/kazumi/services/logging/logger.dart';
import 'package:xingchen/kazumi/utils/async_serial_queue.dart';

class _InteractiveSeekSession {
  _InteractiveSeekSession({
    required this.pauseCompleted,
    required this.target,
    required this.wasPlaying,
    required this.player,
  });

  final Future<void> pauseCompleted;
  final bool wasPlaying;
  final Object? player;
  Duration target;
  Future<bool>? completion;
}

class PlayerSeekController {
  PlayerSeekController({
    this.onInteractiveSeekEnded,
    required PlayerPlaybackController playback,
    required PlayerDanmakuController danmaku,
    required Future<void> Function({bool enableSync}) pause,
    required Future<void> Function({bool enableSync}) play,
    required Future<void> Function(bool enableSync, Duration target)
    onSeekCompleted,
  }) : _playback = playback,
       _danmaku = danmaku,
       _pause = pause,
       _play = play,
       _onSeekCompleted = onSeekCompleted;

  final void Function()? onInteractiveSeekEnded;
  final PlayerPlaybackController _playback;
  final PlayerDanmakuController _danmaku;
  final Future<void> Function({bool enableSync}) _pause;
  final Future<void> Function({bool enableSync}) _play;
  final Future<void> Function(bool enableSync, Duration target)
  _onSeekCompleted;

  final AsyncSerialQueue _seekQueue = AsyncSerialQueue();
  _InteractiveSeekSession? _interactiveSession;

  bool get hasActiveInteractiveSeek => _interactiveSession != null;

  Future<bool> seekTo(Duration target, {bool enableSync = true}) =>
      _enqueueSeek(() => target, enableSync: enableSync);

  Future<void> seekBy(Duration offset, {bool enableSync = true}) =>
      _enqueueSeek(
        () => _playback.playerPosition + offset,
        enableSync: enableSync,
      );

  Future<bool> _enqueueSeek(
    Duration Function() target, {
    required bool enableSync,
    _InteractiveSeekSession? gesture,
  }) {
    final player = _playback.mediaPlayer;
    final identity = _playback.playbackIdentity;
    final epoch = _playback.media3?.suspensionEpoch;
    if (identity == null || !_playback.canSeek) {
      return Future.value(false);
    }

    return _seekQueue.run(() async {
      if (!identical(identity, _playback.playbackIdentity) ||
          epoch != _playback.media3?.suspensionEpoch ||
          !_playback.canSeek ||
          (gesture != null && !_isCurrent(gesture))) {
        return false;
      }
      // Resolve relative steps only after earlier seeks have been accepted.
      final normalizedTarget = _normalize(target());
      try {
        if (player != null) {
          await player.seek(normalizedTarget);
        } else if (!await _playback.seekMedia3(normalizedTarget)) {
          return false;
        }
      } catch (_) {
        return false;
      }
      if (!identical(identity, _playback.playbackIdentity)) {
        return false;
      }
      if (player != null && !_playback.previewingSeek) {
        _playback.currentPosition = normalizedTarget;
      }
      if (_danmaku.roomCanvasReady) _danmaku.canvasController.clear();
      try {
        await _onSeekCompleted(enableSync, normalizedTarget);
      } catch (e) {
        // Callers often drop this future; it must not complete with an error.
        KazumiLogger().w(
          'PlayerSeekController: seek completion failed',
          error: e,
        );
      }
      return true;
    });
  }

  void beginInteractiveSeek() {
    if (!_playback.canSeek) return;
    _playback.previewingSeek = true;
    final initialPosition = _playback.currentPosition;
    final previousSession = _interactiveSession;
    // Keep the original playing state across overlapping gestures.
    final wasPlaying = previousSession != null && _isCurrent(previousSession)
        ? previousSession.wasPlaying
        : _playback.media3?.wantsPlay ?? _playback.playerPlaying;
    final player = _playback.playbackIdentity;
    _interactiveSession = _InteractiveSeekSession(
      pauseCompleted: _pause(enableSync: false),
      target: initialPosition,
      wasPlaying: wasPlaying,
      player: player,
    );
  }

  bool updateInteractiveSeek(Duration target) {
    final session = _interactiveSession;
    if (session == null || !_isCurrent(session) || session.completion != null) {
      return false;
    }
    session.target = _normalize(target);
    _playback.currentPosition = session.target;
    return true;
  }

  Future<bool> finishInteractiveSeek({bool cancelled = false}) {
    final session = _interactiveSession;
    if (session == null) {
      return Future<bool>.value(false);
    }
    return session.completion ??= _finishInteractiveSeek(
      session,
      cancelled: cancelled,
    );
  }

  void invalidateInteractiveSeek() {
    final session = _interactiveSession;
    if (session != null && _isCurrent(session) && _playback.previewingSeek) {
      _playback.currentPosition = _playback.playerPosition;
    }
    _playback.previewingSeek = false;
    _interactiveSession = null;
  }

  Future<bool> _finishInteractiveSeek(
    _InteractiveSeekSession session, {
    required bool cancelled,
  }) async {
    try {
      if (!_isCurrent(session)) {
        return false;
      }
      if (cancelled) {
        // Only the preview moved; cancellation needs no native seek.
        _playback.currentPosition = _playback.playerPosition;
      }
      await session.pauseCompleted;
      if (!_isCurrent(session)) {
        return false;
      }
      if (!cancelled) {
        await _enqueueSeek(
          () => session.target,
          enableSync: true,
          gesture: session,
        );
        if (!_isCurrent(session)) {
          return false;
        }
      }
      if ((!cancelled && !_playback.usingMedia3) || session.wasPlaying) {
        await _play(enableSync: false);
      }
      return _isCurrent(session);
    } finally {
      if (identical(_interactiveSession, session)) {
        // Pause/play can deliver a fresher native position while previewing.
        if (_isCurrent(session) && _playback.usingMedia3) {
          _playback.currentPosition = _playback.playerPosition;
        }
        _playback.previewingSeek = false;
        _interactiveSession = null;
        onInteractiveSeekEnded?.call();
      }
    }
  }

  Duration _normalize(Duration target) {
    var milliseconds = target.inMilliseconds;
    if (milliseconds < 0) {
      milliseconds = 0;
    }
    final duration = _playback.duration;
    if (duration > Duration.zero && milliseconds > duration.inMilliseconds) {
      milliseconds = duration.inMilliseconds;
    }
    return Duration(milliseconds: milliseconds);
  }

  bool _isCurrent(_InteractiveSeekSession session) =>
      identical(_interactiveSession, session) &&
      identical(_playback.playbackIdentity, session.player);
}
