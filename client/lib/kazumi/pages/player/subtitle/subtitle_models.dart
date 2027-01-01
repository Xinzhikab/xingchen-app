enum SubtitleSource { embedded, external }

class PlayerSubtitleTrack {
  const PlayerSubtitleTrack({
    required this.id,
    this.label = '',
    this.language = '',
    this.mimeType = '',
    this.source = SubtitleSource.embedded,
    this.groupIndex,
    this.trackIndex,
    this.mpvTrackId,
    this.selected = false,
    this.supported = true,
  });

  final String id, label, language, mimeType;
  final SubtitleSource source;
  final int? groupIndex, trackIndex;
  final String? mpvTrackId;
  final bool selected, supported;

  String get displayName {
    final lang = language.toLowerCase().replaceAll('_', '-');
    final name = switch (lang) {
      'chs' || 'zh-cn' || 'zh-sg' || 'zh-hans' => '简体中文',
      'cht' || 'zh-tw' || 'zh-hk' || 'zh-hant' => '繁体中文',
      'zh' || 'chi' || 'zho' => '中文',
      'en' || 'eng' => '英语',
      'ja' || 'jpn' => '日语',
      'ko' || 'kor' => '韩语',
      'fr' || 'fra' || 'fre' => '法语',
      'de' || 'deu' || 'ger' => '德语',
      'es' || 'spa' => '西班牙语',
      'ru' || 'rus' => '俄语',
      '' || 'und' => '',
      _ => language,
    };
    final mime = mimeType.toLowerCase();
    final format = switch (mime) {
      _ when mime.contains('pgs') => 'PGS',
      _ when mime.contains('ssa') || mime.contains('ass') => 'ASS',
      _ when mime.contains('subrip') || mime.contains('srt') => 'SRT',
      _ when mime.contains('vtt') => 'VTT',
      _ when mime.contains('dvb') => 'DVB',
      _ => '',
    };
    final parts = <String>[
      if (name.isNotEmpty) name,
      if (label.trim().isNotEmpty && label.trim() != name) label.trim(),
      if (format.isNotEmpty) format,
    ];
    return parts.isEmpty ? '字幕轨道' : parts.join(' · ');
  }

  PlayerSubtitleTrack withSelected(bool value) => PlayerSubtitleTrack(
    id: id,
    label: label,
    language: language,
    mimeType: mimeType,
    source: source,
    groupIndex: groupIndex,
    trackIndex: trackIndex,
    mpvTrackId: mpvTrackId,
    selected: value,
    supported: supported,
  );
}

class SubtitleCue {
  const SubtitleCue({
    required this.startMs,
    required this.endMs,
    required this.text,
  });
  final int startMs, endMs;
  final String text;
}

enum SubtitleBackgroundStyle {
  none(0, '无'),
  translucent(0.45, '半透'),
  opaque(0.78, '深色');

  const SubtitleBackgroundStyle(this.opacity, this.label);
  final double opacity;
  final String label;
}

class SubtitleStyleSettings {
  const SubtitleStyleSettings({
    double fontScale = 1,
    double bottomPaddingFraction = 0.08,
    this.background = SubtitleBackgroundStyle.translucent,
    // Public parameter names remain independent of clamped backing values.
    // ignore: prefer_initializing_formals
  }) : _fontScale = fontScale,
       // ignore: prefer_initializing_formals
       _bottomPaddingFraction = bottomPaddingFraction;

  final double _fontScale, _bottomPaddingFraction;
  final SubtitleBackgroundStyle background;
  double get fontScale => _fontScale.isFinite ? _fontScale.clamp(0.7, 1.6) : 1;
  double get bottomPaddingFraction => _bottomPaddingFraction.isFinite
      ? _bottomPaddingFraction.clamp(0.04, 0.24)
      : 0.08;

  @override
  bool operator ==(Object other) =>
      other is SubtitleStyleSettings &&
      fontScale == other.fontScale &&
      bottomPaddingFraction == other.bottomPaddingFraction &&
      background == other.background;

  @override
  int get hashCode => Object.hash(fontScale, bottomPaddingFraction, background);

  SubtitleStyleSettings copyWith({
    double? fontScale,
    double? bottomPaddingFraction,
    SubtitleBackgroundStyle? background,
  }) => SubtitleStyleSettings(
    fontScale: fontScale ?? this.fontScale,
    bottomPaddingFraction: bottomPaddingFraction ?? this.bottomPaddingFraction,
    background: background ?? this.background,
  );
}
