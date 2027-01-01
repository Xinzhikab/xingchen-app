import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mobx/mobx.dart';
import 'package:xingchen/video_log.dart';

import 'subtitle_models.dart';
import 'subtitle_parser.dart';
import 'subtitle_preferences.dart';

// Only byte lists, strings and numeric cue fields cross the isolate boundary.
List<List<Object>> _parseSubtitleBytes(List<Object> input) =>
    SubtitleParser.parseBytes(
      input[0] as List<int>,
      extension: input[1] as String,
    ).map((cue) => <Object>[cue.startMs, cue.endMs, cue.text]).toList();

/// Session-local subtitle selection. Every asynchronous import captures [epoch].
class PlayerSubtitleController {
  PlayerSubtitleController({
    required this.selectNative,
    required this.applyNativeStyle,
    required this.supportsNativeDelay,
    this.preferences = const SubtitlePreferences(),
  });

  final Future<void> Function(PlayerSubtitleTrack?) selectNative;
  final Future<void> Function(SubtitleStyleSettings, int) applyNativeStyle;
  final bool Function() supportsNativeDelay;
  final SubtitlePreferences preferences;
  final _tracks = Observable<List<PlayerSubtitleTrack>>(const []);
  final _active = Observable<String?>(null);
  final _cues = Observable<List<SubtitleCue>>(const []);
  final _name = Observable<String?>(null);
  final _delay = Observable(0);
  final _style = Observable(const SubtitleStyleSettings());
  final _locals = <String, List<SubtitleCue>>{};
  int _epoch = 0, _nextExternal = 0, _selection = 0, _styleRevision = 0;
  Future<void> _preferenceWrites = Future.value();
  Future<void>? _initialization;

  int get epoch => _epoch;
  List<PlayerSubtitleTrack> get subtitleTracks => _tracks.value;
  String? get activeSubtitleTrackId => _active.value;
  List<SubtitleCue> get externalSubtitleCues => _cues.value;
  String? get externalSubtitleName => _name.value;
  int get subtitleDelayMs => _delay.value;
  SubtitleStyleSettings get subtitleStyle => _style.value;
  bool get externalActive => _locals.containsKey(activeSubtitleTrackId);
  bool get canAdjustDelay => externalActive || supportsNativeDelay();

  Future<void> initialize() => _initialization ??= _loadStyle();
  Future<void> _loadStyle() async {
    final revision = _styleRevision;
    final style = await preferences.load();
    if (revision != _styleRevision || style == subtitleStyle) return;
    runInAction(() => _style.value = style);
    await _applyStyle();
  }

  void reset() => runInAction(() {
    final hadSubtitles = subtitleTracks.isNotEmpty || subtitleDelayMs != 0;
    _epoch++;
    _selection++;
    _tracks.value = const [];
    _active.value = null;
    _cues.value = const [];
    _name.value = null;
    _delay.value = 0;
    _locals.clear();
    if (hadSubtitles) VideoLog.instance.add('字幕 · 已清理当前视频字幕');
  });

  /// Track discovery must not re-enable native subtitles over a local overlay.
  void updateNativeTracks(
    List<PlayerSubtitleTrack> tracks, {
    bool disabled = false,
  }) {
    final before = subtitleTracks
        .where((e) => !_locals.containsKey(e.id))
        .length;
    final external = externalActive;
    runInAction(() {
      final locals = subtitleTracks
          .where((e) => _locals.containsKey(e.id))
          .toList();
      final selected = tracks
          .where((e) => e.selected && e.supported)
          .firstOrNull;
      if (!external) _active.value = disabled ? null : selected?.id;
      _tracks.value = List.unmodifiable([
        ...tracks.map(
          (e) => e.withSelected(!external && e.id == _active.value),
        ),
        ...locals.map((e) => e.withSelected(e.id == _active.value)),
      ]);
    });
    if (before != tracks.length) {
      VideoLog.instance.add('字幕 · 检测到 ${tracks.length} 条内封轨');
    }
    if (external && !disabled && tracks.any((e) => e.selected)) {
      unawaited(_disableNativeSafely());
    }
  }

  Future<void> _disableNativeSafely() async {
    try {
      await selectNative(null);
    } catch (_) {
      VideoLog.instance.add('字幕 · 关闭内封轨失败');
    }
  }

  Future<void> selectTrack(String? id) async {
    final track = subtitleTracks.where((e) => e.id == id).firstOrNull;
    if (id != null && (track == null || !track.supported)) return;
    final revision = ++_selection, session = epoch;
    final previous = activeSubtitleTrackId;
    final local = _locals.containsKey(id);
    if (!local) _activate(id);
    try {
      await selectNative(id != null && !_locals.containsKey(id) ? track : null);
      if (revision != _selection || session != epoch) return;
      if (local) _activate(id);
      await _applyStyle();
      VideoLog.instance.add(
        id == null
            ? '字幕 · 已关闭'
            : externalActive
            ? '字幕 · 切换本地字幕'
            : '字幕 · 切换内封轨',
      );
    } catch (_) {
      if (revision == _selection && session == epoch) _activate(previous);
      VideoLog.instance.add('字幕 · 切换失败');
      throw const SubtitleException('字幕切换失败，请重试');
    }
  }

  void _activate(String? id) => runInAction(() {
    _active.value = id;
    _cues.value = _locals[id] ?? const [];
    _name.value = _locals.containsKey(id)
        ? subtitleTracks.where((e) => e.id == id).firstOrNull?.label
        : null;
    _tracks.value = List.unmodifiable(
      subtitleTracks.map((e) => e.withSelected(e.id == id)),
    );
  });

  Future<bool> importBytes(
    List<int> bytes, {
    required String name,
    required int expectedEpoch,
  }) async {
    if (epoch != expectedEpoch) return false;
    final parsed = await compute(_parseSubtitleBytes, <Object>[
      bytes,
      SubtitleParser.extensionOf(name),
    ], debugLabel: 'subtitle.parse');
    if (epoch != expectedEpoch) return false;
    final cues = List<SubtitleCue>.unmodifiable(
      parsed.map(
        (cue) => SubtitleCue(
          startMs: cue[0] as int,
          endMs: cue[1] as int,
          text: cue[2] as String,
        ),
      ),
    );
    // Strip directory components from picker-supplied names. Never log this name.
    final safeName = name.split(RegExp(r'[/\\]')).last;
    final id = 'external:${++_nextExternal}';
    _locals[id] = cues;
    runInAction(
      () => _tracks.value = List.unmodifiable([
        ...subtitleTracks,
        PlayerSubtitleTrack(
          id: id,
          label: safeName,
          source: SubtitleSource.external,
          mimeType: SubtitleParser.extensionOf(name),
        ),
      ]),
    );
    await selectTrack(id);
    if (epoch != expectedEpoch) return false;
    VideoLog.instance.add('字幕 · 已加载本地字幕（${cues.length} 条）');
    return true;
  }

  Future<void> adjustDelay(int deltaMs) async {
    if (!canAdjustDelay) return;
    runInAction(
      () => _delay.value = (subtitleDelayMs + deltaMs).clamp(-10000, 10000),
    );
    await _applyStyle();
  }

  Future<void> setStyle(SubtitleStyleSettings style) async {
    _styleRevision++;
    runInAction(() => _style.value = style);
    // Serialize disk writes so a slow slider write cannot overwrite its successor.
    _preferenceWrites = _preferenceWrites.then((_) => preferences.save(style));
    await _applyStyle();
    await _preferenceWrites;
  }

  Future<void> syncNativeStyle() => _applyStyle();

  Future<void> _applyStyle() async {
    try {
      await applyNativeStyle(subtitleStyle, subtitleDelayMs);
    } catch (_) {
      VideoLog.instance.add('字幕 · 原生样式同步失败');
    }
  }
}
