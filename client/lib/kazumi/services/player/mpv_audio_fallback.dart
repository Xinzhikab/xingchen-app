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
    Future<String> Function(String)? getProperty,
  }) : _getProperty = getProperty;

  final Player player;
  Future<String> Function(String)? _getProperty;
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
  static final _openCodecFailure = RegExp(
    r'^could not open codec[.!]?$',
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
  int _audioRevision = 0;
  AudioTrack? _activeAuto;
  String? _errorCodec;
  bool _attempted = false;
  bool _reported = false;
  Timer? _pending;

  void dispose() {
    _audioRevision++;
    _pending?.cancel();
    _generation = [];
  }

  Future<void> refreshAudio([Future<String> Function(String)? probe]) async {
    if (!isCurrent()) return;
    if (probe != null) _getProperty = probe;
    final read = _getProperty;
    final deadline = _pending?.isActive == false ? _pending : null;
    final revision = ++_audioRevision;
    AudioTrack? active;
    if (player.state.track.audio.id == 'auto' && read != null) {
      try {
        final id = await read('aid').timeout(const Duration(seconds: 2));
        if (!isCurrent() || revision != _audioRevision) return;
        if (id == 'no') {
          active = AudioTrack.no();
        } else {
          active = player.state.tracks.audio
              .where((t) => t.id == id && id != 'auto')
              .firstOrNull;
          if (active?.codec?.isNotEmpty != true) {
            final codec = await read('current-tracks/audio/codec')
                .timeout(const Duration(seconds: 2));
            if (codec.isNotEmpty) {
              active = AudioTrack(id, null, null, codec: codec);
            }
          }
        }
      } catch (_) {
        // No active track may be available while probing.
      }
    }
    if (revision != _audioRevision || !isCurrent()) return;
    if (deadline != null && deadline != _pending) return;
    _update(activeTrack: active, finalCheck: deadline != null);
  }

  // Generic codec errors have identical text for audio and video.
  bool handleLog(PlayerLog log) {
    if (!isCurrent() || log.level != 'error' || log.prefix != 'ad') {
      return false;
    }
    if (!_openCodecFailure.hasMatch(log.text.trim())) {
      return handleError(log.text);
    }
    final selected = player.state.track.audio;
    if (selected.id != 'auto' || selected.uri || _reported) return false;
    final source = _unsupportedTrack(player.state.tracks.audio) ?? _errorCodec;
    if (source == null || _supported(_codec(_activeAuto?.codec))) return false;
    update(errorCodec: source);
    return true;
  }

  static bool _supported(String name) =>
      _preferred.contains(name) || _secondary(name);

  static String? _unsupportedTrack(Iterable<AudioTrack> tracks) {
    for (final track in tracks) {
      if (track.uri) continue;
      final name = _codec(track.codec);
      if (name == 'truehd' || name == 'mlp') return name;
    }
    return null;
  }

  /// Other failures stay on the normal error path, including failures of
  /// the replacement decoder.
  bool handleError(String message) {
    if (!isCurrent()) return false;
    final match = _unsupported.firstMatch(message);
    final text = message.toLowerCase();
    if (match != null &&
        (text.contains('decoder') || text.contains('codec')) &&
        !text.contains('video decoder') &&
        !text.contains('video codec')) {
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

  void update({String? errorCodec, AudioTrack? activeTrack}) =>
      _update(errorCodec: errorCodec, activeTrack: activeTrack);

  void _update({
    String? errorCodec,
    AudioTrack? activeTrack,
    bool finalCheck = false,
  }) {
    if (!isCurrent()) return;
    final state = player.state;
    final selected = state.track.audio;
    final tracks = state.tracks.audio
        .where((t) => !t.uri && t.id != 'auto' && t.id != 'no')
        .toList();
    final signature = [for (final t in tracks) (t.id, _codec(t.codec))];
    if (!listEquals(signature, _generation)) {
      // One instance per open. Preserve the failure while track metadata arrives.
      if (_generation.isNotEmpty && (_pending == null || tracks.isEmpty)) {
        _errorCodec = null;
      }
      _generation = signature;
      _activeAuto = null;
      _attempted = false;
      _reported = false;
      _pending?.cancel();
      _pending = null;
    }
    if (_attempted || _reported) return;
    // MPV can prefer a later track by language or default disposition.
    if (errorCodec == null) _activeAuto = activeTrack;
    final current = selected.id == 'auto' ? _activeAuto : selected;
    final codec = _codec(
      current?.codec ??
          tracks.where((t) => t.id == current?.id).firstOrNull?.codec,
    );
    if (selected.uri || selected.id == 'no' || _supported(codec)) {
      _pending?.cancel();
      _pending = null;
      _errorCodec = null;
      return;
    }
    _errorCodec ??= errorCodec;
    // A native aid=no under automatic selection means MPV dropped the
    // track. A null probe is inconclusive and must never imply track 1.
    final source =
        _errorCodec ??
        (current?.id == 'no' ? _unsupportedTrack(tracks) : codec);
    if (source != 'truehd' && source != 'mlp' && source != 'audio') return;
    final generation = _generation;
    void report() {
      if (!isCurrent() || !identical(generation, _generation) || _reported) {
        return;
      }
      if (player.state.track.audio.id == 'no') return;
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
      if (tracks.isEmpty) return; // Still probing a network source.
      if (finalCheck) {
        _pending = null;
        report();
        return;
      }
      _errorCodec = source;
      _pending ??= Timer(const Duration(seconds: 2), () {
        if (!isCurrent() || !identical(generation, _generation)) return;
        unawaited(refreshAudio());
      });
      return;
    }
    _pending?.cancel();
    _pending = null;
    _attempted = true;
    final target = fallback;
    unawaited(() async {
      try {
        // The native command can queue behind an Android network read.
        await player.setAudioTrack(target).timeout(const Duration(seconds: 30));
        if (!isCurrent() || !identical(generation, _generation)) return;
        final read = _getProperty;
        if (read != null) {
          final actual = await read('aid').timeout(const Duration(seconds: 2));
          if (actual != target.id) {
            report();
            return;
          }
        }
      } catch (_) {
        report();
        return;
      }
      if (!isCurrent() || !identical(generation, _generation)) return;
      if (player.state.track.audio.id == 'no') return;
      final name = _codec(target.codec);
      VideoLog.instance.add(
        'MPV 音轨不支持 $source · 自动切换至 ${name.startsWith("pcm") ? "pcm" : name}',
      );
    }());
  }
}
