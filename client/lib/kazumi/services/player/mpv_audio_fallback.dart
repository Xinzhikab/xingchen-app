import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:media_kit/media_kit.dart';
import 'package:xingchen/video_log.dart';

/// One instance per Android MPV open. Audio metadata can arrive after the
/// decoder error, and setAudioTrack itself emits another track event.
class MpvAudioFallback {
  MpvAudioFallback(
    this.player, {
    required this.isCurrent,
    required this.onUnavailable,
  });

  final Player player;
  final bool Function() isCurrent;
  final void Function() onUnavailable;
  static final _unsupported = RegExp(
    r'\b(true[-_ ]?hd|mlpa?)\b',
    caseSensitive: false,
  );
  static final _decoderFailure = RegExp(
    r'^(?:failed to (?:initialize|open) (?:an? )?audio decoder|audio decod(?:er|ing) failed|failed to decode audio)[.!]?$',
    caseSensitive: false,
  );
  static const _preferred = {
    'ac3',
    'eac3',
    'aac',
    'opus',
    'flac',
    'dts',
    'dca',
    'mp3',
    'vorbis',
  };

  static bool _secondary(String name) =>
      name == 'alac' || name == 'mp2' || name.startsWith('pcm');

  static String _codec(String? value) {
    final name = (value ?? '')
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^audio/(x-)?'), '')
        .replaceAll(RegExp('[-_ ]'), '');
    return switch (name) {
      'mlpa' => 'mlp',
      'ec3' || 'eac3joc' => 'eac3',
      'mp4alatm' => 'aac',
      'vnd.dts' || 'vnd.dts.hd' || 'dtshd' => 'dts',
      'mpeg' => 'mp3',
      _ => name,
    };
  }

  List<(String, String)> _generation = [];
  String? _errorCodec;
  bool _attempted = false;
  bool _reported = false;
  Timer? _pending;

  void dispose() {
    _pending?.cancel();
    _generation = [];
  }

  /// Other failures stay on the normal error path, including failures of
  /// the replacement decoder.
  bool handleError(String message) {
    if (!isCurrent()) return false;
    final match = _unsupported.firstMatch(message);
    if (match != null && message.toLowerCase().contains('audio decoder')) {
      update(errorCodec: _codec(match.group(0)));
      return true;
    }
    // Some builds omit the codec in this error. Don't treat an explicit
    // failure of another codec (e.g. AC3) as a TrueHD failure.
    if (!_decoderFailure.hasMatch(message.trim()) ||
        player.state.track.audio.id != 'auto' ||
        _attempted ||
        _reported) {
      return false;
    }
    update(errorCodec: 'audio');
    return true;
  }

  void update({String? errorCodec, AudioTrack? activeTrack}) {
    if (!isCurrent()) return;
    final state = player.state;
    final selected = state.track.audio;
    final tracks = state.tracks.audio
        .where((t) => !t.uri && t.id != 'auto' && t.id != 'no')
        .toList();
    final signature = [for (final t in tracks) (t.id, _codec(t.codec))];
    if (!listEquals(signature, _generation)) {
      // Carry an early error into the first real list, never into a new file.
      if (_generation.isNotEmpty) _errorCodec = null;
      _generation = signature;
      _attempted = false;
      _reported = false;
      _pending?.cancel();
      _pending = null;
    }
    if (_attempted || _reported) return;
    // MPV can prefer a later track by language or default disposition.
    final current = selected.id == 'auto' ? activeTrack : selected;
    final codec = _codec(
      current?.codec ??
          tracks.where((t) => t.id == current?.id).firstOrNull?.codec,
    );
    if (selected.uri ||
        selected.id == 'no' ||
        _preferred.contains(codec) ||
        _secondary(codec)) {
      _pending?.cancel();
      _pending = null;
      _errorCodec = null;
      return;
    }
    _errorCodec ??= errorCodec;
    final source = _errorCodec ?? codec;
    if (source != 'truehd' && source != 'mlp' && source != 'audio') return;
    final generation = _generation;
    void report() {
      if (!isCurrent() || !identical(generation, _generation) || _reported) {
        return;
      }
      _reported = true;
      onUnavailable();
    }

    AudioTrack? fallback;
    for (final t in tracks) {
      final name = _codec(t.codec);
      if (_preferred.contains(name)) {
        fallback = t;
        break;
      }
      if (_secondary(name)) fallback ??= t;
    }
    if (fallback == null) {
      // Allow a split track-list update before reporting a missing backup.
      _pending ??= Timer(const Duration(seconds: 2), report);
      return;
    }
    _pending?.cancel();
    _attempted = true;
    final target = fallback;
    unawaited(() async {
      try {
        await player.setAudioTrack(target).timeout(const Duration(seconds: 5));
      } catch (_) {
        report();
        return;
      }
      if (!isCurrent() || !identical(generation, _generation)) return;
      final name = _codec(target.codec);
      VideoLog.instance.add(
        'MPV 音轨不支持 $source · 自动切换至 ${name.startsWith("pcm") ? "pcm" : name}',
      );
    }());
  }
}
