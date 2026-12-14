import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:prism_ui/theme_data.dart' as prism;

import '../app_theme_color.dart';
import '../session.dart';
import '../subtitle_service.dart';
import '../theme.dart';
import '../widgets.dart';

/// 自适应播放器面板容器：
/// - 横屏时从右侧全高毛玻璃抽屉滑入（宽度充裕，不挤占电影画面高度）
/// - 竖屏时以 MD3 底部抽屉呈现
Future<T?> showAdaptivePlayerPanel<T>(
  BuildContext context, {
  required Widget Function(BuildContext ctx) builder,
  double maxPortraitHeight = 620.0,
}) {
  final size = MediaQuery.sizeOf(context);
  final landscape = size.width > size.height;
  if (!landscape) {
    final sheetShape = P.squircleTop(
      P.rSheet,
      side: BorderSide(
        color: Colors.white.withValues(alpha: 0.10),
        width: 0.67,
      ),
    );
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        final pad = MediaQuery.viewInsetsOf(ctx).bottom;
        final topPad = MediaQuery.paddingOf(ctx).top;
        final maxH = (MediaQuery.sizeOf(ctx).height - pad - topPad - 48)
            .clamp(220.0, maxPortraitHeight);
        return prism.Theme(
          data: buildPrismTheme(dark: true),
          child: Padding(
            padding: EdgeInsets.only(bottom: pad),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: D.card2,
                    shape: sheetShape,
                  ),
                  child: ClipPath(
                    clipper: ShapeBorderClipper(shape: sheetShape),
                    child: SafeArea(top: false, child: builder(ctx)),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  final panelWidth = (size.width * 0.46).clamp(340.0, 460.0);
  final drawerShape = RoundedSuperellipseBorder(
    borderRadius: const BorderRadius.horizontal(
      left: Radius.circular(P.rSheet),
    ),
    side: BorderSide(
      color: Colors.white.withValues(alpha: 0.12),
      width: 0.67,
    ),
  );
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭面板',
    barrierColor: Colors.black54,
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (ctx, _, _) {
      final pad = MediaQuery.viewInsetsOf(ctx).bottom;
      return prism.Theme(
        data: buildPrismTheme(dark: true),
        child: Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: EdgeInsets.only(bottom: pad),
            child: Material(
              color: Colors.transparent,
              child: SizedBox(
                width: panelWidth,
                height: double.infinity,
                child: ClipPath(
                  clipper: ShapeBorderClipper(shape: drawerShape),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: const Color(0xE0121216),
                        shape: drawerShape,
                      ),
                      child: SafeArea(left: false, child: builder(ctx)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(
        parent: anim,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// 统一头部：可选左侧返回键 + 标题 + 右侧操作
Widget buildPlayerPanelHeader({
  required String title,
  String? subtitle,
  VoidCallback? onBack,
  List<Widget> actions = const [],
}) {
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
    child: Row(
      children: [
        if (onBack != null) ...[
          AppGlassButton(
            onTap: onBack,
            icon: Icons.arrow_back_rounded,
            size: 34,
            iconSize: 18,
            preset: AppGlassPreset.tinted,
            tintColor: const Color(0x26FFFFFF),
            foregroundColor: Colors.white,
            tooltip: '返回',
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t(16, w: FontWeight.w800, color: D.text),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t(11, color: D.text3),
                ),
              ],
            ],
          ),
        ),
        ...actions,
      ],
    ),
  );
}

Widget _panelSlider({
  required String label,
  required String valueText,
  required double value,
  required double min,
  required double max,
  required ValueChanged<double> onChanged,
}) {
  final accent = AppThemeColor.primary;
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Text(label, style: t(13, w: FontWeight.w600, color: D.text)),
          const Spacer(),
          Text(
            valueText,
            style: T2.tabular(t(12.5, w: FontWeight.w700, color: accent)),
          ),
        ],
      ),
      Slider(
        value: value.clamp(min, max),
        min: min,
        max: max,
        activeColor: accent,
        inactiveColor: D.line,
        onChanged: onChanged,
      ),
    ],
  );
}

Widget _offsetChip({
  required String label,
  required VoidCallback onTap,
  bool active = false,
}) {
  final accent = AppThemeColor.primary;
  return GestureDetector(
    onTap: onTap,
    behavior: HitTestBehavior.opaque,
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
      decoration: ShapeDecoration(
        color: active ? accent : Colors.white.withValues(alpha: 0.08),
        shape: P.squircle(
          P.rCta,
          side: active
              ? BorderSide.none
              : BorderSide(
                  color: Colors.white.withValues(alpha: 0.14),
                  width: 0.8,
                ),
        ),
      ),
      child: Text(
        label,
        style: T2.tabular(t(12,
            w: FontWeight.w700,
            color: active ? D.onAccent : Colors.white.withValues(alpha: 0.85))),
      ),
    ),
  );
}

// ============================================================================
//  1. 在线搜字幕（独立可复用视图 + 自适应弹窗入口）
// ============================================================================

Future<SubtitleOption?> showOnlineSubtitleSheet(
  BuildContext context, {
  required String initialQuery,
  String fileHint = '',
}) {
  return showAdaptivePlayerPanel<SubtitleOption>(
    context,
    builder: (ctx) => OnlineSubtitleView(
      initialQuery: initialQuery,
      fileHint: fileHint,
      onPicked: (opt) => Navigator.pop(ctx, opt),
      onClose: () => Navigator.pop(ctx),
    ),
  );
}

enum _SubFilter { all, chinese, ass, srt }

class OnlineSubtitleView extends StatefulWidget {
  const OnlineSubtitleView({
    super.key,
    required this.initialQuery,
    this.fileHint = '',
    required this.onPicked,
    this.onBack,
    this.onClose,
  });

  final String initialQuery;
  final String fileHint;
  final ValueChanged<SubtitleOption> onPicked;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  State<OnlineSubtitleView> createState() => _OnlineSubtitleViewState();
}

class _OnlineSubtitleViewState extends State<OnlineSubtitleView> {
  late final TextEditingController _ctrl;
  List<OnlineSubtitleCandidate> _results = const [];
  final Set<String> _cachedIds = {};
  int _searchSeq = 0;
  bool _searching = false;
  String? _downloadingId;
  String _error = '';
  _SubFilter _filter = _SubFilter.all;

  @override
  void initState() {
    super.initState();
    final q = _normalizeQuery(widget.initialQuery);
    _ctrl = TextEditingController(text: q);
    if (q.isNotEmpty) {
      unawaited(_runSearch(q, unfocus: false));
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String _normalizeQuery(String raw) {
    final trimmed = raw.trim();
    if (trimmed == '未选片') return '';
    return trimmed
        .replaceAll(RegExp(r'[·•・]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<void> _runSearch(String query, {bool unfocus = true}) async {
    final q = _normalizeQuery(query);
    if (q.isEmpty) return;
    if (unfocus && mounted) {
      FocusScope.of(context).unfocus();
    }
    final seq = ++_searchSeq;
    setState(() {
      _searching = true;
      _error = '';
    });
    try {
      final list = await SubtitleService.I.searchOnline(
        q,
        fileHint: widget.fileHint,
      );
      final cached = <String>{};
      for (final item in list) {
        if (seq != _searchSeq) return;
        if (await SubtitleService.I.isCached(item)) {
          cached.add(item.id);
        }
      }
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _results = list;
        _cachedIds
          ..clear()
          ..addAll(cached);
        _searching = false;
        if (list.isEmpty) _error = '没搜到匹配字幕，试试改用英文片名或加集数（如 S01E01）重搜';
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _searching = false;
        _error = '搜索失败：$e';
      });
    }
  }

  Future<void> _pickAndDownload(OnlineSubtitleCandidate item) async {
    if (_downloadingId != null) return;
    FocusScope.of(context).unfocus();
    setState(() => _downloadingId = item.id);
    try {
      final opt = await SubtitleService.I.downloadAndCache(item);
      if (!mounted) return;
      widget.onPicked(opt);
    } catch (e) {
      if (!mounted) return;
      setState(() => _downloadingId = null);
      showToast(context, e.toString().replaceFirst('Bad state: ', ''));
    }
  }

  String _fmtDurationMs(int ms) {
    if (ms <= 0) return '';
    final total = (ms / 1000).round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    if (h > 0) return '$h:${m.toString().padLeft(2, '0')}';
    return '$m分钟';
  }

  List<OnlineSubtitleCandidate> get _filtered => switch (_filter) {
        _SubFilter.all => _results,
        _SubFilter.chinese => _results.where((e) => e.isChinese).toList(),
        _SubFilter.ass => _results
            .where((e) =>
                e.ext.toLowerCase() == 'ass' || e.ext.toLowerCase() == 'ssa')
            .toList(),
        _SubFilter.srt =>
          _results.where((e) => e.ext.toLowerCase() == 'srt').toList(),
      };

  @override
  Widget build(BuildContext context) {
    final items = _filtered;
    final accent = AppThemeColor.primary;
    return LayoutBuilder(
      builder: (context, constraints) {
        final tight = constraints.maxHeight < 210;
        final showFilters = _results.isNotEmpty && !tight;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            buildPlayerPanelHeader(
              title: '在线搜字幕',
              subtitle: tight ? null : '迅雷字幕 · 英文可用 OpenSubtitles',
              onBack: widget.onBack,
              actions: [
                if (_results.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: Text('${items.length} 条',
                        style: T2.tabular(t(12, color: D.text3))),
                  ),
                if (widget.onClose != null)
                  AppGlassButton(
                    onTap: widget.onClose,
                    icon: Icons.close_rounded,
                    size: 34,
                    iconSize: 18,
                    preset: AppGlassPreset.tinted,
                    tintColor: const Color(0x24FFFFFF),
                    foregroundColor: Colors.white70,
                    tooltip: '关闭',
                  ),
              ],
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(16, tight ? 0 : 2, 16, tight ? 6 : 10),
              child: Row(
                children: [
                  Expanded(
                    child: ValueListenableBuilder<TextEditingValue>(
                      valueListenable: _ctrl,
                      builder: (_, val, _) => TextField(
                        controller: _ctrl,
                        style: t(13.5, color: D.text),
                        textInputAction: TextInputAction.search,
                        onSubmitted: _runSearch,
                        decoration: InputDecoration(
                          hintText: '输入片名（剧集可带 第1集 或 S01E01）…',
                          hintStyle: t(12.5, color: D.text3),
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: 0.08),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          suffixIcon: val.text.isEmpty
                              ? null
                              : IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 16),
                                  color: Colors.white60,
                                  tooltip: '清空',
                                  onPressed: () {
                                    _ctrl.clear();
                                    setState(() {});
                                  },
                                ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(999),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => _runSearch(_ctrl.text),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: D.onAccent,
                      minimumSize: const Size(64, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      shape: const StadiumBorder(),
                    ),
                    child: _searching
                        ? SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: D.onAccent),
                          )
                        : const Text('搜索'),
                  ),
                ],
              ),
            ),
            if (showFilters)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final entry in const [
                        (_SubFilter.all, '全部'),
                        (_SubFilter.chinese, '中文'),
                        (_SubFilter.ass, 'ASS / SSA 特效'),
                        (_SubFilter.srt, 'SRT 通用'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(entry.$2),
                            selected: _filter == entry.$1,
                            showCheckmark: false,
                            onSelected: (_) => setState(() => _filter = entry.$1),
                            backgroundColor: Colors.white.withValues(alpha: 0.07),
                            selectedColor: accent.withValues(alpha: 0.24),
                            labelStyle: t(11.5,
                                w: FontWeight.w600,
                                color: _filter == entry.$1 ? accent : D.text2),
                            side: BorderSide(
                                color: _filter == entry.$1
                                    ? accent
                                    : Colors.white.withValues(alpha: 0.14)),
                            shape: const StadiumBorder(),
                            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            Expanded(
              child: _searching && _results.isEmpty
                  ? Center(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LoadingDot(color: accent, size: 24),
                            const SizedBox(height: 10),
                            Text('正在检索公开字幕库…', style: t(12, color: D.text3)),
                          ],
                        ),
                      ),
                    )
                  : items.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(20),
                            child: Text(
                              _error.isNotEmpty
                                  ? _error
                                  : '输入电影或剧集名称点击搜索，点选后自动转码缓存并挂载',
                              textAlign: TextAlign.center,
                              style: t(12.5, color: D.text3, height: 1.5),
                            ),
                          ),
                        )
                      : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 16),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (_, i) {
                        final item = items[i];
                        final busy = _downloadingId == item.id;
                        final cached = _cachedIds.contains(item.id);
                        final durText = _fmtDurationMs(item.durationMs);
                        final meta = [
                          item.source,
                          if (item.language.isNotEmpty) item.language,
                          item.ext.toUpperCase(),
                          if (durText.isNotEmpty) durText,
                        ].join(' · ');

                        return AppSquircleCard(
                          radius: P.rBlock,
                          color: Colors.white.withValues(alpha: 0.06),
                          border: BorderSide(
                            color: Colors.white.withValues(alpha: 0.09),
                            width: 0.67,
                          ),
                          onTap: _downloadingId == null
                              ? () => _pickAndDownload(item)
                              : null,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 11),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t(13.5,
                                          w: FontWeight.w700,
                                          color: D.text),
                                    ),
                                    if (item.fileName != item.title) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        item.fileName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: t(11, color: D.text3),
                                      ),
                                    ],
                                    const SizedBox(height: 5),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            meta,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: T2.tabular(t(11,
                                                w: FontWeight.w600,
                                                color: accent)),
                                          ),
                                        ),
                                        if (cached) ...[
                                          const SizedBox(width: 8),
                                          Container(
                                            padding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 6,
                                                    vertical: 1.5),
                                            decoration: ShapeDecoration(
                                              color: accent.withValues(
                                                  alpha: 0.18),
                                              shape: P.squircle(6),
                                            ),
                                            child: Text('已缓存',
                                                style: t(10,
                                                    w: FontWeight.w700,
                                                    color: accent)),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              busy
                                  ? SizedBox(
                                      width: 22,
                                      height: 22,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2.2, color: accent),
                                    )
                                  : Icon(
                                      cached
                                          ? Icons
                                              .play_circle_outline_rounded
                                          : Icons.download_rounded,
                                      size: 22,
                                      color: D.text2,
                                    ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

// ============================================================================
//  2. 字幕样式与偏移设置（可嵌入右侧设置面板或自适应弹窗）
// ============================================================================

Future<void> showSubtitleSettingsSheet(
  BuildContext context, {
  required double initialDelay,
  required ValueChanged<double> onDelayChanged,
}) {
  return showAdaptivePlayerPanel<void>(
    context,
    builder: (ctx) => SubtitleSettingsView(
      initialDelay: initialDelay,
      onDelayChanged: onDelayChanged,
      onClose: () => Navigator.pop(ctx),
    ),
  );
}

class SubtitleSettingsView extends StatefulWidget {
  const SubtitleSettingsView({
    super.key,
    required this.initialDelay,
    required this.onDelayChanged,
    this.onBack,
    this.onClose,
  });

  final double initialDelay;
  final ValueChanged<double> onDelayChanged;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  State<SubtitleSettingsView> createState() => _SubtitleSettingsViewState();
}

class _SubtitleSettingsViewState extends State<SubtitleSettingsView> {
  static const _colors = <(int, String)>[
    (0xFFFFFFFF, '纯白'),
    (0xFFFFE082, '暖黄'),
    (0xFF80DEEA, '天青'),
    (0xFFFF9EBF, '樱粉'),
  ];

  late double _fontSize;
  late double _bottomPadding;
  late int _colorArgb;
  late double _bgOpacity;
  late double _delay;
  int _cachedCount = 0;

  @override
  void initState() {
    super.initState();
    final s = AppSession.I;
    _fontSize = s.subFontSize;
    _bottomPadding = s.subBottomPadding;
    _colorArgb = s.subColorArgb;
    _bgOpacity = s.subBgOpacity;
    _delay = widget.initialDelay;
    unawaited(_loadCacheCount());
  }

  Future<void> _loadCacheCount() async {
    final c = await SubtitleService.I.cachedCount();
    if (mounted) setState(() => _cachedCount = c);
  }

  void _savePrefs() {
    unawaited(AppSession.I.setSubtitlePrefs(
      fontSize: _fontSize,
      bottomPadding: _bottomPadding,
      colorArgb: _colorArgb,
      bgOpacity: _bgOpacity,
    ));
  }

  void _setDelay(double next) {
    final clamped = ((next * 10).round() / 10.0).clamp(-15.0, 15.0);
    setState(() => _delay = clamped);
    widget.onDelayChanged(clamped);
  }

  String _fmtDelay(double d) {
    if (d.abs() < 0.05) return '0.0s';
    return '${d > 0 ? '+' : ''}${d.toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppThemeColor.primary;
    final previewSize = (_fontSize * 0.48).clamp(11.0, 25.0);
    final bgColor = _bgOpacity < 0.04
        ? Colors.transparent
        : Color.fromRGBO(0, 0, 0, _bgOpacity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        buildPlayerPanelHeader(
          title: '字幕样式与设置',
          subtitle: '拖动立即生效并预览',
          onBack: widget.onBack,
          actions: [
            TextButton(
              onPressed: () {
                setState(() {
                  _fontSize = 32.0;
                  _bottomPadding = 24.0;
                  _colorArgb = 0xFFFFFFFF;
                  _bgOpacity = 0.45;
                });
                _savePrefs();
                _setDelay(0.0);
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(44, 34),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: Text('恢复默认',
                  style: t(12, w: FontWeight.w600, color: D.text2)),
            ),
            if (widget.onClose != null)
              IconButton(
                onPressed: widget.onClose,
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
              ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 实时效果预览窗
                Container(
                  width: double.infinity,
                  height: 70,
                  alignment: Alignment.bottomCenter,
                  padding: EdgeInsets.only(
                      bottom: (_bottomPadding * 0.24).clamp(4.0, 22.0)),
                  decoration: ShapeDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFF171320), Color(0xFF0A080E)],
                    ),
                    shape: P.squircle(
                      P.rBlock,
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.10),
                        width: 0.67,
                      ),
                    ),
                  ),
                  child: Text(
                    '星辰同步影院 · Subtitle Preview',
                    style: t(
                      previewSize,
                      w: FontWeight.w600,
                      color: Color(_colorArgb),
                      height: 1.3,
                    ).copyWith(
                      backgroundColor: bgColor,
                      shadows: _bgOpacity < 0.08
                          ? const [
                              Shadow(
                                  blurRadius: 4,
                                  color: Colors.black,
                                  offset: Offset(0, 1)),
                              Shadow(
                                  blurRadius: 8,
                                  color: Colors.black87,
                                  offset: Offset(0, 0)),
                            ]
                          : null,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                _panelSlider(
                  label: '字体大小',
                  valueText: '${_fontSize.round()}px',
                  value: _fontSize,
                  min: 18,
                  max: 52,
                  onChanged: (v) {
                    setState(() => _fontSize = v);
                    _savePrefs();
                  },
                ),
                _panelSlider(
                  label: '底部距离',
                  valueText: '${_bottomPadding.round()}dp',
                  value: _bottomPadding,
                  min: 8,
                  max: 96,
                  onChanged: (v) {
                    setState(() => _bottomPadding = v);
                    _savePrefs();
                  },
                ),
                _panelSlider(
                  label: '底框黑度',
                  valueText: _bgOpacity < 0.04
                      ? '纯描边'
                      : '${(_bgOpacity * 100).round()}%',
                  value: _bgOpacity,
                  min: 0.0,
                  max: 0.85,
                  onChanged: (v) {
                    setState(() => _bgOpacity = v);
                    _savePrefs();
                  },
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Text('字体颜色',
                        style: t(13, w: FontWeight.w600, color: D.text)),
                    const Spacer(),
                    for (final c in _colors)
                      GestureDetector(
                        onTap: () {
                          setState(() => _colorArgb = c.$1);
                          _savePrefs();
                        },
                        child: Container(
                          margin: const EdgeInsets.only(left: 10),
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: Color(c.$1),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _colorArgb == c.$1
                                  ? accent
                                  : Colors.white24,
                              width: _colorArgb == c.$1 ? 2.5 : 1,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Text('时间偏移 (sub-delay)',
                        style: t(13, w: FontWeight.w600, color: D.text)),
                    const Spacer(),
                    Text(
                      _fmtDelay(_delay),
                      style: T2.tabular(t(13,
                          w: FontWeight.w700,
                          color: _delay.abs() >= 0.05 ? accent : D.text3)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _offsetChip(
                        label: '-1s', onTap: () => _setDelay(_delay - 1)),
                    _offsetChip(
                        label: '-0.5s', onTap: () => _setDelay(_delay - 0.5)),
                    _offsetChip(
                        label: '-0.1s', onTap: () => _setDelay(_delay - 0.1)),
                    _offsetChip(
                        label: '归零',
                        active: _delay.abs() < 0.05,
                        onTap: () => _setDelay(0)),
                    _offsetChip(
                        label: '+0.1s', onTap: () => _setDelay(_delay + 0.1)),
                    _offsetChip(
                        label: '+0.5s', onTap: () => _setDelay(_delay + 0.5)),
                    _offsetChip(
                        label: '+1s', onTap: () => _setDelay(_delay + 1)),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '本地已缓存 $_cachedCount 条在线字幕',
                        style: T2.tabular(t(12, color: D.text3)),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _cachedCount == 0
                          ? null
                          : () async {
                              final n = await SubtitleService.I.clearCache();
                              if (!context.mounted) return;
                              setState(() => _cachedCount = 0);
                              showToast(context, '已清理 $n 条缓存字幕');
                            },
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text('清空缓存'),
                      style: TextButton.styleFrom(foregroundColor: D.text2),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ============================================================================
//  3. 弹幕设置（右侧面板子页面复用）
// ============================================================================

class DanmakuSettingsView extends StatefulWidget {
  const DanmakuSettingsView({
    super.key,
    this.onBack,
    this.onClose,
  });

  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  State<DanmakuSettingsView> createState() => _DanmakuSettingsViewState();
}

class _DanmakuSettingsViewState extends State<DanmakuSettingsView> {
  late double _fontSize;
  late double _opacity;
  late double _speed;
  late bool _bottomArea;

  @override
  void initState() {
    super.initState();
    final s = AppSession.I;
    _fontSize = s.danmakuFontSize;
    _opacity = s.danmakuOpacity;
    _speed = s.danmakuSpeed;
    _bottomArea = s.danmakuBottomArea;
  }

  void _save() {
    unawaited(AppSession.I.setDanmakuPrefs(
      fontSize: _fontSize,
      opacity: _opacity,
      speed: _speed,
      bottomArea: _bottomArea,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        buildPlayerPanelHeader(
          title: '弹幕设置',
          subtitle: '实时保存 · 下条弹幕生效',
          onBack: widget.onBack,
          actions: [
            if (widget.onClose != null)
              AppGlassButton(
                onTap: widget.onClose,
                icon: Icons.close_rounded,
                size: 34,
                iconSize: 18,
                preset: AppGlassPreset.tinted,
                tintColor: const Color(0x24FFFFFF),
                foregroundColor: Colors.white70,
                tooltip: '关闭',
              ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _panelSlider(
                  label: '字号',
                  valueText: '${_fontSize.round()}px',
                  value: _fontSize,
                  min: 10,
                  max: 22,
                  onChanged: (v) {
                    setState(() => _fontSize = v);
                    _save();
                  },
                ),
                _panelSlider(
                  label: '不透明度',
                  valueText: '${(_opacity * 100).round()}%',
                  value: _opacity,
                  min: 0.3,
                  max: 1.0,
                  onChanged: (v) {
                    setState(() => _opacity = v);
                    _save();
                  },
                ),
                _panelSlider(
                  label: '速度',
                  valueText: _speed == 1
                      ? '标准'
                      : _speed < 1
                          ? '慢 ${_speed.toStringAsFixed(1)}x'
                          : '快 ${_speed.toStringAsFixed(1)}x',
                  value: _speed,
                  min: 0.5,
                  max: 3.0,
                  onChanged: (v) {
                    setState(() => _speed = v);
                    _save();
                  },
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text('屏幕下缘避让（不挡字幕）',
                          style: t(13, w: FontWeight.w600, color: D.text)),
                    ),
                    AppSwitch(
                      value: _bottomArea,
                      semanticLabel: '屏幕下缘避让',
                      onChanged: (v) {
                        setState(() => _bottomArea = v);
                        _save();
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

// ============================================================================
//  4. 字幕与音频时间微调（右侧面板子页面复用）
// ============================================================================

class SyncOffsetView extends StatefulWidget {
  const SyncOffsetView({
    super.key,
    required this.subDelay,
    required this.audioDelay,
    required this.onChanged,
    this.onBack,
    this.onClose,
  });

  final double subDelay;
  final double audioDelay;
  final void Function({double? sub, double? audio}) onChanged;
  final VoidCallback? onBack;
  final VoidCallback? onClose;

  @override
  State<SyncOffsetView> createState() => _SyncOffsetViewState();
}

class _SyncOffsetViewState extends State<SyncOffsetView> {
  late double _sub;
  late double _audio;

  @override
  void initState() {
    super.initState();
    _sub = widget.subDelay;
    _audio = widget.audioDelay;
  }

  void _setSub(double next) {
    final v = ((next * 10).round() / 10.0).clamp(-15.0, 15.0);
    setState(() => _sub = v);
    widget.onChanged(sub: v);
  }

  void _setAudio(double next) {
    final v = ((next * 10).round() / 10.0).clamp(-5.0, 5.0);
    setState(() => _audio = v);
    widget.onChanged(audio: v);
  }

  String _fmt(double d) {
    if (d.abs() < 0.05) return '0.0s';
    return '${d > 0 ? '+' : ''}${d.toStringAsFixed(1)}s';
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppThemeColor.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        buildPlayerPanelHeader(
          title: '字幕与音频微调',
          subtitle: '蓝牙耳机或字幕不同步时调节',
          onBack: widget.onBack,
          actions: [
            if (widget.onClose != null)
              IconButton(
                onPressed: widget.onClose,
                icon: const Icon(Icons.close_rounded, size: 18),
                color: Colors.white70,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                padding: EdgeInsets.zero,
              ),
          ],
        ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text('字幕偏移 (sub-delay)',
                        style: t(13, w: FontWeight.w700, color: D.text)),
                    const Spacer(),
                    Text(
                      _fmt(_sub),
                      style: T2.tabular(t(13,
                          w: FontWeight.w700,
                          color: _sub.abs() >= 0.05 ? accent : D.text3)),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _offsetChip(label: '-1s', onTap: () => _setSub(_sub - 1)),
                    _offsetChip(
                        label: '-0.5s', onTap: () => _setSub(_sub - 0.5)),
                    _offsetChip(
                        label: '-0.1s', onTap: () => _setSub(_sub - 0.1)),
                    _offsetChip(
                        label: '归零',
                        active: _sub.abs() < 0.05,
                        onTap: () => _setSub(0)),
                    _offsetChip(
                        label: '+0.1s', onTap: () => _setSub(_sub + 0.1)),
                    _offsetChip(
                        label: '+0.5s', onTap: () => _setSub(_sub + 0.5)),
                    _offsetChip(label: '+1s', onTap: () => _setSub(_sub + 1)),
                  ],
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text('音频偏移 (audio-delay)',
                        style: t(13, w: FontWeight.w700, color: D.text)),
                    const Spacer(),
                    Text(
                      _fmt(_audio),
                      style: T2.tabular(t(13,
                          w: FontWeight.w700,
                          color: _audio.abs() >= 0.05 ? accent : D.text3)),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text('蓝牙耳机音画不同步时微调（切集自动保留）',
                    style: t(11, color: D.text3)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _offsetChip(
                        label: '-0.5s', onTap: () => _setAudio(_audio - 0.5)),
                    _offsetChip(
                        label: '-0.2s', onTap: () => _setAudio(_audio - 0.2)),
                    _offsetChip(
                        label: '-0.1s', onTap: () => _setAudio(_audio - 0.1)),
                    _offsetChip(
                        label: '归零',
                        active: _audio.abs() < 0.05,
                        onTap: () => _setAudio(0)),
                    _offsetChip(
                        label: '+0.1s', onTap: () => _setAudio(_audio + 0.1)),
                    _offsetChip(
                        label: '+0.2s', onTap: () => _setAudio(_audio + 0.2)),
                    _offsetChip(
                        label: '+0.5s', onTap: () => _setAudio(_audio + 0.5)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
