import 'package:flutter/material.dart';

import '../library_meta.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'media_archive.dart';

/// 解析后用于 UI 展示的单条观看历史
class HistoryDisplayItem {
  const HistoryDisplayItem({
    required this.raw,
    required this.fileId,
    required this.title,
    required this.seriesTitle,
    required this.episodeLabel,
    required this.posterUrl,
    required this.sourceKind,
    required this.sourceLabel,
    required this.progress,
    required this.duration,
    required this.ratio,
    required this.isFinished,
    required this.watchedAt,
    required this.timeLabel,
    required this.keyId,
  });

  final Map<String, dynamic> raw;
  final String fileId;
  final String title;
  final String seriesTitle;
  final String episodeLabel;
  final String posterUrl;
  final String sourceKind; // 'quark' | 'hongguo' | 'room'
  final String sourceLabel;
  final double progress;
  final double duration;
  final double ratio;
  final bool isFinished;
  final DateTime? watchedAt;
  final String timeLabel;
  final String keyId;
}

DateTime? parseHistoryTime(dynamic v) {
  if (v == null) return null;
  if (v is num) {
    final ms = v > 1e12 ? v.round() : (v * 1000).round();
    if (ms <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  }
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  final n = num.tryParse(s);
  if (n != null) {
    final ms = n > 1e12 ? n.round() : (n * 1000).round();
    if (ms <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms).toLocal();
  }
  return DateTime.tryParse(s)?.toLocal();
}

String _fmtSec(double seconds) {
  final t = seconds.round().clamp(0, 30 * 24 * 3600);
  final h = t ~/ 3600;
  final m = (t % 3600) ~/ 60;
  final sec = t % 60;
  if (h > 0) {
    return '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }
  return '$m:${sec.toString().padLeft(2, '0')}';
}

String fmtHistoryRelativeTime(DateTime? dt) {
  if (dt == null) return '';
  final now = DateTime.now();
  final diff = now.difference(dt);
  if (diff.inSeconds < 60) return '刚刚';
  if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
  final hhmm =
      '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  final todayStart = DateTime(now.year, now.month, now.day);
  final itemDay = DateTime(dt.year, dt.month, dt.day);
  final dayDiff = todayStart.difference(itemDay).inDays;
  if (dayDiff == 0) return '今天 $hhmm';
  if (dayDiff == 1) return '昨天 $hhmm';
  if (dayDiff > 1 && dayDiff < 7) return '$dayDiff 天前';
  return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}

/// 将服务端 history 原始项解析成带片库海报、干净标题、来源徽标、相对时间的展示对象
HistoryDisplayItem resolveHistoryItem(Map<String, dynamic> raw) {
  final s = AppSession.I;
  final fileId = (raw['fileId'] ?? '').toString().trim();
  final progress = (num.tryParse('${raw['progress'] ?? 0}') ?? 0).toDouble();
  final duration = (num.tryParse('${raw['duration'] ?? 0}') ?? 0).toDouble();
  final ratio = duration > 0 ? (progress / duration).clamp(0.0, 1.0) : 0.0;
  final isFinished = duration > 0 && ratio >= 0.92;

  String sourceKind = 'room';
  String sourceLabel = '房间';
  EpisodeMeta? ep;
  if (fileId.startsWith('remote:')) {
    sourceKind = 'quark';
    sourceLabel = '夸克';
    ep = LibraryStore.I.episodeByPlayPath(
      fileId.substring('remote:'.length),
      mediaPrefix: s.quarkMediaPrefix,
    );
  } else if (fileId.startsWith('hongguo:')) {
    sourceKind = 'hongguo';
    sourceLabel = '红果';
    ep = LibraryStore.I.episodeByVid(fileId.substring('hongguo:'.length));
  }

  final SeriesMeta? series =
      ep != null ? LibraryStore.I.seriesById(ep.seriesId) : null;
  String title;
  String seriesTitle;
  String episodeLabel = '';

  if (series != null && ep != null) {
    seriesTitle = series.title;
    final grp = LibraryStore.I.groups().where((g) => g.meta.id == series.id);
    final isMovie = grp.isEmpty || grp.first.episodes.length <= 1;
    if (isMovie) {
      title = series.title;
      episodeLabel = '电影';
    } else {
      episodeLabel = '第${ep.episode}集';
      final epTitle = ep.title.trim();
      final usable = epTitle.isNotEmpty &&
          !RegExp(r'^\d+$').hasMatch(epTitle) &&
          epTitle != ep.vid;
      title = usable
          ? '${series.title} · 第${ep.episode}集 $epTitle'
          : '${series.title} · 第${ep.episode}集';
    }
    if (title.isNotEmpty) {
      s.cacheFileName(fileId, title);
    }
  } else {
    title = s.nameOfFile(fileId);
    seriesTitle = title;
  }

  final watchedAt =
      parseHistoryTime(raw['lastWatchTime'] ?? raw['updatedAt']);
  final idVal = (raw['id'] ?? '').toString().trim();
  final keyId = idVal.isNotEmpty
      ? idVal
      : '$fileId:${raw['lastWatchTime'] ?? raw['progress'] ?? ''}';

  return HistoryDisplayItem(
    raw: raw,
    fileId: fileId,
    title: title,
    seriesTitle: seriesTitle,
    episodeLabel: episodeLabel,
    posterUrl: series?.posterUrl ?? '',
    sourceKind: sourceKind,
    sourceLabel: sourceLabel,
    progress: progress,
    duration: duration,
    ratio: ratio,
    isFinished: isFinished,
    watchedAt: watchedAt,
    timeLabel: fmtHistoryRelativeTime(watchedAt),
    keyId: keyId,
  );
}

List<HistoryDisplayItem> sortedResolvedHistory() {
  final rawList = AppSession.I.history.reversed.toList();
  final items = rawList.map(resolveHistoryItem).toList();
  items.sort((a, b) {
    final ta = a.watchedAt?.millisecondsSinceEpoch ?? 0;
    final tb = b.watchedAt?.millisecondsSinceEpoch ?? 0;
    return tb.compareTo(ta);
  });
  return items;
}

/// MD3 分组列表行：嵌入 `Material(color: P.surface)` 分组卡内部使用
class WatchHistoryTile extends StatelessWidget {
  const WatchHistoryTile({
    super.key,
    required this.item,
    this.onTap,
    this.onLongPress,
    this.onDelete,
    this.selecting = false,
    this.selected = false,
  });

  final HistoryDisplayItem item;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onDelete;
  final bool selecting;
  final bool selected;

  Future<void> _openMenu(BuildContext context) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: P.surface,
        shape: P.squircleTop(P.rSheet),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: P.line,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        item.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
              ListTile(
                leading: Icon(Icons.play_arrow_rounded, color: P.primary),
                title: Text('继续播放', style: T2.bodyLarge),
                onTap: () => Navigator.pop(ctx, 'play'),
              ),
              ListTile(
                leading: Icon(Icons.forum_outlined, color: P.ink2),
                title: Text('查看弹幕与聊天归档', style: T2.bodyLarge),
                onTap: () => Navigator.pop(ctx, 'archive'),
              ),
              if (onDelete != null)
                ListTile(
                  leading:
                      Icon(Icons.delete_outline_rounded, color: P.destructive),
                  title: Text('删除这条记录',
                      style: T2.bodyLarge.copyWith(color: P.destructive)),
                  onTap: () => Navigator.pop(ctx, 'delete'),
                ),
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'play') {
      onTap?.call();
    } else if (action == 'archive' && item.fileId.isNotEmpty) {
      await showMediaArchiveSheet(
        context,
        fileId: item.fileId,
        title: item.title,
      );
    } else if (action == 'delete') {
      onDelete?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final progText = item.isFinished
        ? '已看完'
        : item.duration > 0
            ? '${_fmtSec(item.progress)} / ${_fmtSec(item.duration)}'
            : _fmtSec(item.progress);

    final Color badgeBg;
    final Color badgeFg;
    switch (item.sourceKind) {
      case 'hongguo':
        badgeBg = P.tertiaryContainer;
        badgeFg = P.onTertiaryContainer;
      case 'quark':
        badgeBg = P.secondaryContainer;
        badgeFg = P.onSecondaryContainer;
      default:
        badgeBg = P.surfaceHigh;
        badgeFg = P.ink2;
    }

    return Material(
      color: selected
          ? P.primaryContainer.withValues(alpha: 0.35)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              if (selecting) ...[
                Checkbox(
                  value: selected,
                  onChanged: (_) => onTap?.call(),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 4),
              ],
              Stack(
                children: [
                  ClipPath(
                    clipper: ShapeBorderClipper(shape: P.squircle(P.rChip)),
                    child: SizedBox(
                      width: 48,
                      height: 66,
                      child: item.posterUrl.isNotEmpty
                          ? NetPoster(
                              url: item.posterUrl,
                              fallbackText: item.seriesTitle,
                              memCacheWidth: 160,
                            )
                          : Container(
                              color: P.secondaryContainer,
                              child: Icon(
                                item.sourceKind == 'hongguo'
                                    ? Icons.bolt_rounded
                                    : item.sourceKind == 'quark'
                                        ? Icons.cloud_outlined
                                        : Icons.movie_outlined,
                                size: 22,
                                color: P.onSecondaryContainer,
                              ),
                            ),
                    ),
                  ),
                  if (item.isFinished)
                    Positioned(
                      right: 3,
                      bottom: 3,
                      child: Container(
                        padding: const EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          color: P.primary,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.check_rounded,
                            size: 10, color: P.onPrimary),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: T2.titleSmall.copyWith(color: P.ink),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: badgeBg,
                            shape: P.squircle(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 2),
                            child: Text(
                              item.sourceLabel,
                              style: T2.labelSmall
                                  .copyWith(color: badgeFg, fontSize: 10),
                            ),
                          ),
                        ),
                        if (item.timeLabel.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              item.timeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: T2.tabular(
                                  T2.bodySmall.copyWith(color: P.ink3)),
                            ),
                          ),
                        ] else
                          const Spacer(),
                        if (item.timeLabel.isNotEmpty) const Spacer(),
                        const SizedBox(width: 8),
                        Text(
                          progText,
                          style: T2.tabular(T2.labelSmall.copyWith(
                            color: item.isFinished ? P.primary : P.ink2,
                            fontWeight: FontWeight.w600,
                          )),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LayoutBuilder(
                        builder: (ctx, box) {
                          final w = box.maxWidth;
                          final filled = item.ratio <= 0
                              ? 0.0
                              : (w * item.ratio).clamp(10.0, w);
                          return Stack(
                            children: [
                              Container(height: 4, color: P.surfaceHighest),
                              Container(
                                height: 4,
                                width: filled,
                                decoration: BoxDecoration(
                                  color: P.primary,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              if (!selecting) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () => _openMenu(context),
                  icon: Icon(Icons.more_vert_rounded,
                      size: 20, color: P.ink2),
                  tooltip: '更多操作',
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 完整观看历史页（MD3 风格：SearchBar + FilterChip + 日期分组 Tonal 卡 + 批量管理）
class WatchHistoryScreen extends StatefulWidget {
  const WatchHistoryScreen({super.key, this.onResume});

  final Future<void> Function(Map<String, dynamic> item)? onResume;

  @override
  State<WatchHistoryScreen> createState() => _WatchHistoryScreenState();
}

enum _HistFilter { all, unfinished, finished, quark, hongguo }

class _WatchHistoryScreenState extends State<WatchHistoryScreen> {
  final TextEditingController _search = TextEditingController();
  _HistFilter _filter = _HistFilter.all;
  bool _selecting = false;
  final Set<String> _selectedKeys = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    AppSession.I.addListener(_onSession);
    _search.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    AppSession.I.removeListener(_onSession);
    _search.dispose();
    super.dispose();
  }

  void _onSession() {
    if (mounted) setState(() {});
  }

  String _groupLabel(DateTime? dt) {
    if (dt == null) return '更早';
    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final itemDay = DateTime(dt.year, dt.month, dt.day);
    final diff = todayStart.difference(itemDay).inDays;
    if (diff <= 0) return '今天';
    if (diff == 1) return '昨天';
    if (diff < 7) return '近 7 天';
    return '更早';
  }

  List<HistoryDisplayItem> _applyFilters(List<HistoryDisplayItem> all) {
    final kw = _search.text.trim().toLowerCase();
    return all.where((item) {
      switch (_filter) {
        case _HistFilter.unfinished:
          if (item.isFinished) return false;
        case _HistFilter.finished:
          if (!item.isFinished) return false;
        case _HistFilter.quark:
          if (item.sourceKind != 'quark') return false;
        case _HistFilter.hongguo:
          if (item.sourceKind != 'hongguo') return false;
        case _HistFilter.all:
          break;
      }
      if (kw.isNotEmpty) {
        return item.title.toLowerCase().contains(kw) ||
            item.sourceLabel.toLowerCase().contains(kw);
      }
      return true;
    }).toList();
  }

  Future<void> _deleteSingle(HistoryDisplayItem item) async {
    final resp = await AppSession.I.deleteWatchHistory(items: [item.raw]);
    if (!mounted) return;
    showToast(
      context,
      resp['success'] == true
          ? '已删除该记录'
          : (resp['error'] ?? '删除失败').toString(),
    );
  }

  Future<void> _deleteSelected(List<HistoryDisplayItem> visible) async {
    final targets =
        visible.where((e) => _selectedKeys.contains(e.keyId)).toList();
    if (targets.isEmpty) return;
    setState(() => _busy = true);
    final resp = await AppSession.I
        .deleteWatchHistory(items: [for (final t in targets) t.raw]);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selecting = false;
      _selectedKeys.clear();
    });
    showToast(
      context,
      resp['success'] == true
          ? '已删除 ${targets.length} 条记录'
          : (resp['error'] ?? '删除失败').toString(),
    );
  }

  Future<void> _cleanFinished(List<HistoryDisplayItem> all) async {
    final finished = all.where((e) => e.isFinished).toList();
    if (finished.isEmpty) {
      showToast(context, '没有已看完的记录');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: AppGlassDialogSurface(
          radius: P.rCardLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('清理已看完记录', style: T2.title2),
              const SizedBox(height: 10),
              Text(
                '确定删除全部 ${finished.length} 条已看完（≥92%）的历史记录吗？',
                style: T2.bodyMedium.copyWith(color: P.ink2),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text('取消',
                        style: T2.subheadline.copyWith(color: P.ink2)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    child: const Text('清理'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final resp = await AppSession.I
        .deleteWatchHistory(items: [for (final f in finished) f.raw]);
    if (!mounted) return;
    setState(() => _busy = false);
    showToast(
      context,
      resp['success'] == true
          ? '已清理 ${finished.length} 条已看完记录'
          : (resp['error'] ?? '清理失败').toString(),
    );
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
        child: AppGlassDialogSurface(
          radius: P.rCardLg,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('清空全部历史', style: T2.title2),
              const SizedBox(height: 10),
              Text(
                '清空后首页「继续看」和这里的所有记录都会移除，确认清空吗？',
                style: T2.bodyMedium.copyWith(color: P.ink2),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: Text('取消',
                        style: T2.subheadline.copyWith(color: P.ink2)),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    style: FilledButton.styleFrom(
                      backgroundColor: P.destructive,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(0, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                    ),
                    child: const Text('清空'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final resp = await AppSession.I.deleteWatchHistory(clearAll: true);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _selecting = false;
      _selectedKeys.clear();
    });
    showToast(
      context,
      resp['success'] == true
          ? '观看历史已清空'
          : (resp['error'] ?? '清空失败').toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = sortedResolvedHistory();
    final filtered = _applyFilters(all);
    final grouped = <String, List<HistoryDisplayItem>>{};
    for (final item in filtered) {
      final label = _groupLabel(item.watchedAt);
      (grouped[label] ??= []).add(item);
    }
    const order = ['今天', '昨天', '近 7 天', '更早'];
    final activeGroups =
        order.where((g) => (grouped[g]?.isNotEmpty ?? false)).toList();

    final countUnfinished = all.where((e) => !e.isFinished).length;
    final countFinished = all.where((e) => e.isFinished).length;
    final countQuark = all.where((e) => e.sourceKind == 'quark').length;
    final countHongguo = all.where((e) => e.sourceKind == 'hongguo').length;

    final chips = <({String label, _HistFilter filter})>[
      (label: '全部 ${all.length}', filter: _HistFilter.all),
      (label: '未看完 $countUnfinished', filter: _HistFilter.unfinished),
      (label: '已看完 $countFinished', filter: _HistFilter.finished),
      if (countQuark > 0) (label: '夸克 $countQuark', filter: _HistFilter.quark),
      if (countHongguo > 0)
        (label: '红果 $countHongguo', filter: _HistFilter.hongguo),
    ];

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        leadingWidth: 64,
        leading: Center(
          child: AppGlassButton(
            onTap: () => Navigator.pop(context),
            icon: Icons.arrow_back_ios_new_rounded,
            size: 38,
            iconSize: 18,
            tooltip: '返回',
          ),
        ),
        title: Text(
          _selecting ? '已选 ${_selectedKeys.length} 项' : '观看历史',
          style: T2.titleLarge,
        ),
        actions: [
          if (all.isNotEmpty)
            Center(
              child: AppGlassButton(
                onTap: () => setState(() {
                  _selecting = !_selecting;
                  _selectedKeys.clear();
                }),
                icon: _selecting ? Icons.close_rounded : Icons.checklist_rounded,
                size: 38,
                iconSize: 19,
                preset:
                    _selecting ? AppGlassPreset.tinted : AppGlassPreset.regular,
                tooltip: _selecting ? '取消多选' : '批量管理',
              ),
            ),
          if (all.isNotEmpty) ...[
            const SizedBox(width: 8),
            Center(
              child: PopupMenuButton<String>(
                color: P.surface,
                onSelected: (v) {
                  if (v == 'clean_finished') _cleanFinished(all);
                  if (v == 'clear_all') _clearAll();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'clean_finished',
                    child: Text('清理已看完记录'),
                  ),
                  PopupMenuItem(
                    value: 'clear_all',
                    child: Text('清空全部历史'),
                  ),
                ],
                child: AppGlassSurface(
                  preset: AppGlassPreset.regular,
                  child: SizedBox(
                    width: 38,
                    height: 38,
                    child: Center(
                      child: Icon(Icons.more_vert_rounded,
                          size: 19, color: P.ink),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: P.pageH),
          ],
        ],
      ),
      body: Column(
        children: [
          // 液态玻璃胶囊搜索框
          Padding(
            padding: const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 10),
            child: AppGlassPill(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
              child: SizedBox(
                height: 46,
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 20, color: P.ink2),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _search,
                        style: T2.bodyMedium.copyWith(color: P.ink),
                        decoration: InputDecoration(
                          hintText: '搜索剧名、集数…',
                          hintStyle: T2.bodyMedium.copyWith(color: P.ink3),
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          filled: false,
                          contentPadding: EdgeInsets.zero,
                          isDense: true,
                        ),
                      ),
                    ),
                    if (_search.text.isNotEmpty)
                      IconButton(
                        onPressed: () => _search.clear(),
                        icon:
                            Icon(Icons.close_rounded, size: 18, color: P.ink3),
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
              ),
            ),
          ),

          // 液态玻璃胶囊筛选条
          SizedBox(
            height: 42,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 6),
              itemCount: chips.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final c = chips[i];
                final active = _filter == c.filter;
                return AppGlassPill(
                  onTap: () => setState(() => _filter = c.filter),
                  preset:
                      active ? AppGlassPreset.tinted : AppGlassPreset.pill,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                  child: Center(
                    child: Text(
                      c.label,
                      style: T2.labelMedium.copyWith(
                        color: active ? P.onPrimary : P.ink2,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),

          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          DecoratedBox(
                            decoration: ShapeDecoration(
                              color: P.secondaryContainer,
                              shape: P.squircle(P.rBlock),
                            ),
                            child: SizedBox(
                              width: 64,
                              height: 64,
                              child: Icon(Icons.history_rounded,
                                  size: 30, color: P.onSecondaryContainer),
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            all.isEmpty ? '还没有观看记录' : '没有符合条件的记录',
                            style: T2.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            all.isEmpty
                                ? '去片库挑一部片和 TA 一起看吧'
                                : '换个关键词或筛选条件试试',
                            style: T2.caption,
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 28),
                    children: [
                      for (final gLabel in activeGroups) ...[
                        Padding(
                          padding: const EdgeInsets.fromLTRB(6, 12, 4, 8),
                          child: Row(
                            children: [
                              Text(
                                gLabel,
                                style: T2.labelLarge.copyWith(
                                  color: P.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 8),
                              DecoratedBox(
                                decoration: ShapeDecoration(
                                  color: P.secondaryContainer,
                                  shape: P.squircle(P.rCta),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  child: Text(
                                    '${grouped[gLabel]!.length}',
                                    style: T2.labelSmall.copyWith(
                                        color: P.onSecondaryContainer,
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        AppGroupedSection(
                          radius: P.rCard,
                          elevated: true,
                          dividerIndent: 76,
                          dividerEndIndent: 16,
                          children: [
                            for (var i = 0; i < grouped[gLabel]!.length; i++)
                              WatchHistoryTile(
                                item: grouped[gLabel]![i],
                                selecting: _selecting,
                                selected: _selectedKeys
                                    .contains(grouped[gLabel]![i].keyId),
                                onTap: _selecting
                                    ? () => setState(() {
                                          final k = grouped[gLabel]![i].keyId;
                                          if (!_selectedKeys.add(k)) {
                                            _selectedKeys.remove(k);
                                          }
                                        })
                                    : () async {
                                        final handler = widget.onResume;
                                        if (handler == null) {
                                          showToast(context, '当前页面无法续播');
                                          return;
                                        }
                                        Navigator.of(context).pop();
                                        await handler(grouped[gLabel]![i].raw);
                                      },
                                onLongPress: _selecting
                                    ? null
                                    : () => setState(() {
                                          _selecting = true;
                                          _selectedKeys
                                              .add(grouped[gLabel]![i].keyId);
                                        }),
                                onDelete: () =>
                                    _deleteSingle(grouped[gLabel]![i]),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),

          if (_selecting)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 12),
                child: AppGlassSurface(
                  preset: AppGlassPreset.menu,
                  radius: P.rCard,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          setState(() {
                            if (_selectedKeys.length == filtered.length &&
                                filtered.isNotEmpty) {
                              _selectedKeys.clear();
                            } else {
                              _selectedKeys
                                ..clear()
                                ..addAll(filtered.map((e) => e.keyId));
                            }
                          });
                        },
                        child: Text(
                          _selectedKeys.length == filtered.length &&
                                  filtered.isNotEmpty
                              ? '取消全选'
                              : '全选',
                        ),
                      ),
                      const Spacer(),
                      FilledButton.tonalIcon(
                        onPressed: _selectedKeys.isEmpty || _busy
                            ? null
                            : () => _deleteSelected(filtered),
                        style: FilledButton.styleFrom(
                          backgroundColor: P.errorContainer,
                          foregroundColor: P.onErrorContainer,
                          minimumSize: const Size(0, 42),
                        ),
                        icon: const Icon(Icons.delete_outline_rounded,
                            size: 18),
                        label: Text(
                          _busy ? '删除中…' : '删除所选 (${_selectedKeys.length})',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
