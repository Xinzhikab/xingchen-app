import 'dart:async';

import 'video_log.dart';
import 'auth_service.dart' show NetworkLogLevel;

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:video_player/video_player.dart';

bool useDriveEngine(Object? mode, {Object? provider, bool live = false}) =>
    !live &&
    (mode == 'provider-direct' ||
        (mode == 'authorized-direct' && provider == 'openlist'));
const driveConfig = PlayerConfiguration(
  bufferSize: 64 * 1024 * 1024,
  protocolWhitelist: ['https', 'tls', 'tcp', 'crypto', 'data'],
);

DrivePlayer createDrivePlayer(Uri uri) {
  MediaKit.ensureInitialized();
  return DrivePlayer(uri);
}

// Adapt mpv's state to the existing room timeline without changing global video_player settings.
class DrivePlayer extends VideoPlayerController {
  DrivePlayer(super.uri) : super.networkUrl();
  final Player player = Player(configuration: driveConfig);
  late final output = VideoController(
    player,
    configuration: const VideoControllerConfiguration(
      androidAttachSurfaceAfterVideoParameters: false,
    ),
  );
  Duration? startPosition;
  final ready = Completer<void>();
  final subscriptions = <StreamSubscription<dynamic>>[];
  bool closed = false, failed = false;

  @override
  Future<void> initialize() async {
    final streams = player.stream;
    for (final stream in <Stream<dynamic>>[
      streams.duration,
      streams.width,
      streams.height,
      streams.playing,
      streams.position,
      streams.buffer,
      streams.buffering,
      streams.completed,
      streams.rate,
    ]) {
      subscriptions.add(stream.listen((_) => publish()));
    }
    subscriptions.add(
      streams.error.listen((error) {
        if (closed) return;
        if (failed) return;
        failed = true;
        final detail = VideoLog.issue(error);
        VideoLog.instance.add('MPV · $detail', level: NetworkLogLevel.error);
        if (!ready.isCompleted) {
          ready.complete();
        } else {
          value = value.copyWith(errorDescription: 'Source error');
        }
      }),
    );
    await attachOutput();
    if (closed) return;
    // media_kit defaults MPV network-timeout to 5 seconds. Cloud-drive
    // segments can legitimately pause longer while the demuxer refills.
    final native = player.platform as NativePlayer;
    Future<void> option(String name, String value) async {
      try {
        await native.setProperty(name, value);
      } catch (_) {
        // Older bundled libmpv builds may not expose newer cache options.
      }
    }

    await Future.wait([
      option('network-timeout', '30'),
      // Do not let a slow Range response turn into repeated decoder stalls.
      // MPV pauses to refill instead of repeatedly starting with a tiny cache.
      option('cache-pause', 'yes'),
      option('cache-pause-initial', 'yes'),
      option('cache-pause-wait', '2'),
      option('demuxer-readahead-secs', '30'),
    ]);
    await player.open(Media(dataSource, start: startPosition), play: false);
    await ready.future;
    if (failed) throw StateError('Source error');
  }

  Future<void> attachOutput() async {
    await output.platform.future;
    if (closed) return;
    final elapsed = Stopwatch()..start();
    unawaited(
      output.waitUntilFirstFrameRendered
          .then((_) {
            if (!closed && !failed) {
              VideoLog.instance.add(
                'MPV 输出尺寸就绪 · ${elapsed.elapsedMilliseconds} ms',
                level: NetworkLogLevel.success,
              );
            }
          })
          .catchError((Object _) {
            /* Optional rendering telemetry. */
          }),
    );
  }

  void publish() {
    if (closed) return;
    final s = player.state;
    final size = Size((s.width ?? 0).toDouble(), (s.height ?? 0).toDouble());
    if (!ready.isCompleted && !size.isEmpty && s.duration > Duration.zero) {
      ready.complete();
    }
    if (!ready.isCompleted) return;
    value = VideoPlayerValue(
      duration: s.duration,
      position: s.position,
      isInitialized: true,
      size: size,
      isPlaying: s.playing,
      isBuffering: s.buffering,
      isCompleted: s.completed,
      playbackSpeed: s.rate,
      buffered: [DurationRange(Duration.zero, s.buffer)],
    );
  }

  Widget view() => Video(
    key: ValueKey(output),
    controller: output,
    controls: NoVideoControls,
    // RoomVideo owns playback synchronization. Do not let the platform video
    // widget silently pause the MPV instance while a dialog or route is in the
    // background.
    pauseUponEnteringBackgroundMode: false,
  );
  @override
  Future<void> setVolume(double volume) =>
      player.setVolume(volume.clamp(0, 1) * 100);
  @override
  Future<void> play() => player.play();
  @override
  Future<void> pause() => player.pause();
  @override
  Future<void> setPlaybackSpeed(double speed) => player.setRate(speed);
  @override
  Future<void> seekTo(Duration position) => player.seek(position);
  @override
  Future<void> dispose() async {
    if (closed) return;
    closed = true;
    if (!ready.isCompleted) ready.complete();
    for (final sub in subscriptions) {
      await sub.cancel();
    }
    await player.dispose();
    await super.dispose();
  }
}
