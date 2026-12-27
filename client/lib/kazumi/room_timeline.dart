import 'package:media_kit/media_kit.dart';

import 'room_interface.dart';

/// Keeps clock corrections out of native buffering and invalidates old seeks.
class RoomTimeline {
  RoomTimeline(this.link);
  final RoomInterface link;
  int _generation = 0;
  void invalidate() => _generation++;

  Future<void> apply(Player media, Future<void> Function(double) rate) async {
    final ticket = ++_generation;
    if (link.service.recovering.value) return;
    final room = link.current(), playback = room.playback;
    bool active() =>
        ticket == _generation &&
        !link.service.recovering.value &&
        identical(room, link.service.room.value);
    if (playback['isLive'] != true && room.currentFile?['isLive'] != true) {
      // MPV can be ready while the Android surface is still being attached.
      // Do not issue a seek against a player with no native video target.
      final stateBeforeSeek = media.state;
      final canSeek =
          (stateBeforeSeek.width ?? 0) > 0 && (stateBeforeSeek.height ?? 0) > 0;
      final milliseconds =
          (((playback['currentTime'] as num?) ?? 0) * 1000).round() +
          link.delayMs;
      final target = Duration(
        milliseconds: milliseconds < 0 ? 0 : milliseconds,
      );
      final state = media.state;
      if (canSeek &&
          (!room.isPlaying || !state.buffering) &&
          (state.position - target).inMilliseconds.abs() >
              (room.isPlaying ? 1200 : 150)) {
        await media.seek(target);
      }
      if (!active()) return;
      final speed = (playback['playbackRate'] as num?)?.toDouble() ?? 1;
      if (media.state.rate != speed) await rate(speed);
    }
    if (active() && room.isPlaying != media.state.playing) {
      await (room.isPlaying ? media.play() : media.pause());
    }
  }
}

/// One automatic reopen per stall. Growing buffers get a bounded grace period.
class RoomProgress {
  int stalled = 0, unchanged = 0;
  bool retried = false;
  Duration? position, buffer;
  bool sample(PlayerState state, {required bool playing}) {
    if (!playing ||
        state.completed ||
        (position != null && state.position != position)) {
      stalled = unchanged = 0;
      if (position != null && state.position > position!) retried = false;
    } else {
      stalled++;
      unchanged = buffer != null && state.buffer > buffer! ? 0 : unchanged + 1;
    }
    position = state.position;
    buffer = state.buffer;
    if (retried || (unchanged < 24 && stalled < 90)) return false;
    retried = true;
    stalled = unchanged = 0;
    return true;
  }
}
