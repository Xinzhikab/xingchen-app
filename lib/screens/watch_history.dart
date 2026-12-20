import 'package:flutter/material.dart';

import '../library_meta.dart';
import '../library_sources_session.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import '../library_work_info.dart';
import 'library.dart';
import 'media_archive.dart';
import 'year_review.dart';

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
    required this.workKey,
    this.episode,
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
  final Object workKey;
  final EpisodeMeta? episode;
  String get progressLabel => isFinished
      ? '已看完'
      : duration > 0
      ? '${_fmtSec(progress)} / ${_fmtSec(duration)}'
      : _fmtSec(progress);
}

DateTime? parseHistoryTime(dynamic v) {
  if (v == null) return null;
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  final n = v is num ? v : num.tryParse(s);
  if (n != null) {
    if (!n.isFinite || n <= 0 || n > 8640000000000000) return null;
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

int _calendarDays(DateTime now, DateTime date) => DateTime.utc(
  now.year,
  now.month,
  now.day,
).difference(DateTime.utc(date.year, date.month, date.day)).inDays;

String fmtHistoryRelativeTime(DateTime? dt, {DateTime? clock}) {
  if (dt == null) return '';
  final now = clock ?? DateTime.now();
  String pad(int n) => n.toString().padLeft(2, '0');
  final time = '${pad(dt.hour)}:${pad(dt.minute)}';
  final date = '${pad(dt.month)}/${pad(dt.day)}';
  if (now.year != dt.year) return '${dt.year}/$date $time';
  final diff = now.difference(dt);
  final days = _calendarDays(now, dt);
  if (days == 0) {
    if (diff.inSeconds < 60) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    return '今天 $time';
  }
  if (days == 1) return '昨天 $time';
  if (days > 1 && days < 7) return '$days 天前';
  return '$date $time';
}

/// 将服务端 history 原始项解析成带片库海报、干净标题、来源徽标、相对时间的展示对象
HistoryDisplayItem resolveHistoryItem(Map<String, dynamic> raw) {
  final s = AppSession.I;
  final fileId = (raw['fileId'] ?? '').toString().trim();
  double seconds(Object? value) {
    final n = double.tryParse('$value');
    return n != null && n.isFinite && n > 0 ? n : 0;
  }

  final recorded = seconds(raw['progress']);
  final duration = seconds(raw['duration']);
  final progress = duration > 0 && recorded > duration ? 0.0 : recorded;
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

  final SeriesMeta? series = ep != null
      ? LibraryStore.I.seriesById(ep.seriesId)
      : null;
  String title;
  String seriesTitle;
  String episodeLabel = '';

  if (series != null && ep != null) {
    seriesTitle = series.title;
    if (series.isMovie) {
      title = series.title;
      episodeLabel = '电影';
    } else {
      episodeLabel = '第${ep.episode}集';
      final epTitle = ep.title.trim();
      final usable =
          epTitle.isNotEmpty &&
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
    final rawTitle = (raw['title'] ?? '').toString().trim();
    seriesTitle = rawTitle.isEmpty ? s.nameOfFile(fileId) : rawTitle;
    final n = int.tryParse('${raw['episode']}') ?? 0;
    if (n > 0) episodeLabel = '第$n集';
    title = episodeLabel.isEmpty || seriesTitle.contains(episodeLabel)
        ? seriesTitle
        : '$seriesTitle · $episodeLabel';
  }

  final watchedAt = parseHistoryTime(raw['lastWatchTime'] ?? raw['updatedAt']);
  final keyId = AppSession.historyRecordId(raw);
  final seriesKey = series?.id ?? (raw['seriesKey'] ?? '').toString().trim();
  final room = (raw['roomId'] ?? '').toString();
  final Object workKey = seriesKey.isNotEmpty
      ? (room, 'series', seriesKey)
      : keyId.isNotEmpty
      ? (room, 'record', keyId)
      : raw;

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
    workKey: workKey,
    episode: ep,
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
    this.onResume,
    this.onExpand,
    this.partial = false,
    this.groupSize = 1,
    this.expanded = false,
    this.selecting = false,
    this.selected = false,
  });

  final HistoryDisplayItem item;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onResume, onExpand;
  final int groupSize;
  final bool expanded, partial;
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
              if (onResume != null)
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
              // 删除统一在管理模式确认。
              const SizedBox(height: 10),
            ],
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'play') {
      onResume?.call();
    } else if (action == 'archive' && item.fileId.isNotEmpty) {
      await showMediaArchiveSheet(
        context,
        fileId: item.fileId,
        title: item.title,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final progText = item.progressLabel;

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
                  tristate: true,
                  value: partial ? null : selected,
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
                        child: Icon(
                          Icons.check_rounded,
                          size: 10,
                          color: P.onPrimary,
                        ),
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
                      groupSize > 1
                          ? '${item.seriesTitle} · $groupSize 集'
                          : item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: T2.titleSmall.copyWith(color: P.ink),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        DecoratedBox(
                          decoration: ShapeDecoration(
                            color: badgeBg,
                            shape: P.squircle(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            child: Text(
                              item.sourceLabel,
                              style: T2.labelSmall.copyWith(
                                color: badgeFg,
                                fontSize: 10,
                              ),
                            ),
                          ),
                        ),
                        if (item.timeLabel.isNotEmpty)
                          Text(
                            item.timeLabel,
                            style: T2.tabular(
                              T2.bodySmall.copyWith(color: P.ink3),
                            ),
                          ),
                        Text(
                          progText,
                          style: T2.tabular(
                            T2.labelSmall.copyWith(
                              color: item.isFinished ? P.primary : P.ink2,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (!item.isFinished) ...[
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: item.ratio,
                        borderRadius: BorderRadius.circular(999),
                        color: P.primary,
                        backgroundColor: P.surfaceHighest,
                        semanticsLabel: '观看进度',
                      ),
                    ],
                  ],
                ),
              ),
              if (onExpand != null)
                IconButton(
                  tooltip: expanded ? '收起各集' : '展开各集',
                  onPressed: onExpand,
                  icon: Icon(
                    expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                  ),
                )
              else if (!selecting) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () => _openMenu(context),
                  icon: Icon(Icons.more_vert_rounded, size: 20, color: P.ink2),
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

/// 扁平记录用于确认和删除，作品行只用于展示和选择。
typedef _RowId = (String, Object);
typedef _Section = Map<Object, List<HistoryDisplayItem>>;

String _period(DateTime? date, DateTime now) {
  if (date == null) return '更早';
  final days = _calendarDays(now, date);
  if (days <= 0) return '今天';
  if (days == 1) return '昨天';
  return days < 7 ? '近 7 天' : '更早';
}

class _HistoryView {
  _HistoryView(
    List<HistoryDisplayItem> all,
    String text,
    this.finished,
    this.source,
  ) {
    final now = DateTime.now();
    final words = text.toLowerCase().trim().split(RegExp(r'\s+'));
    for (final item in all) {
      final haystack = '${item.title} ${item.episodeLabel} ${item.sourceLabel}'
          .toLowerCase();
      if (!words.every(haystack.contains)) continue;
      final group = _period(item.watchedAt, now);
      final row = (group, item.workKey);
      _all.add(row);
      final matchesStatus = finished == null || item.isFinished == finished;
      final matchesSource = source == null || item.sourceKind == source;
      if (matchesSource) (_counts[item.isFinished] ??= {}).add(row);
      if (matchesStatus) (_counts[item.sourceKind] ??= {}).add(row);
      if (!matchesStatus || !matchesSource) continue;
      visible.add(item);
      final rows = sections[group] ??= {};
      final entries = rows[item.workKey] ??= [];
      entries.add(item);
      if (entries.length == 2) collapsible.add(row);
    }
  }

  final bool? finished;
  final String? source;
  final sections = <String, _Section>{};
  final visible = <HistoryDisplayItem>[];
  final collapsible = <_RowId>{};
  final _all = <_RowId>{};
  final _counts = <Object, Set<_RowId>>{};
  int count(Object? condition) =>
      condition == null ? _all.length : (_counts[condition]?.length ?? 0);
}

Object get _historyScope {
  final session = AppSession.I;
  return (session.baseUrl, session.me['username'], session.roomMembershipEpoch);
}

Widget _guardHistory(Object scope, WidgetBuilder builder) => ListenableBuilder(
  listenable: AppSession.I,
  builder: (context, _) => scope == _historyScope
      ? builder(context)
      : const Material(
          child: SafeArea(
            child: ListTile(
              title: Text('会话已变化，请重新打开'),
              trailing: CloseButton(),
            ),
          ),
        ),
);

/// 「我的」与历史页共用同一面板，打开和关闭时不额外压入历史页。
void showPersonalYearReview(
  BuildContext context, {
  ValueChanged<HistoryDisplayItem>? onResume,
}) {
  final scope = _historyScope;
  showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxHeight: MediaQuery.sizeOf(context).height * .8,
    ),
    builder: (sheet) => SafeArea(
      child: _guardHistory(
        scope,
        (_) => YearReview(
          now: DateTime.now(),
          entries: [
            for (final item in sortedResolvedHistory())
              ReviewEntry(
                date: item.watchedAt,
                finished: item.isFinished,
                workKey: item.workKey,
                title: item.title,
                subtitle: '${item.sourceLabel} · ${item.progressLabel}',
                onTap: () {
                  if (!sheet.mounted || scope != _historyScope) return;
                  _openHistoryDetails(
                    sheet,
                    item,
                    onResume: onResume == null
                        ? null
                        : (record) {
                            if (!sheet.mounted || scope != _historyScope) {
                              return;
                            }
                            Navigator.pop(sheet);
                            onResume(record);
                          },
                  );
                },
              ),
          ],
        ),
      ),
    ),
  );
}

void _openHistoryDetails(
  BuildContext context,
  HistoryDisplayItem item, {
  ValueChanged<HistoryDisplayItem>? onResume,
}) {
  final scope = _historyScope;
  final series = item.episode == null
      ? null
      : LibraryStore.I
            .groups()
            .where((g) => g.meta.id == item.episode!.seriesId)
            .firstOrNull;
  final progress = [
    if (item.episodeLabel.isNotEmpty) item.episodeLabel,
    item.sourceLabel,
    item.progressLabel,
  ].join(' · ');
  Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _guardHistory(scope, (ctx) {
        if(item.raw['libraryEpisode']==true){
          final model=LibrarySourceHub.I;
          final matches=model.resources.where((r)=>r.work==item.raw['seriesKey']);
          final resource=matches.where((r)=>r.episodeId==item.raw['episodeId']).firstOrNull??matches.firstOrNull;
          if(resource!=null)return libraryHistoryDetail(model,resource);
        }
        if (series != null) {
          return historySeriesDetail(
            series,
            item.episode,
            progress,
            stillCurrent: () => scope == _historyScope,
          );
        }
        // 未关联本机片库的历史仍可查阅当时的观看信息，不凭同名猜测片源。
        return Scaffold(
          appBar: AppBar(
            leading: const BackButton(),
            title: const Text('作品详情'),
          ),
          body: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(item.title, style: T2.titleLarge),
              const SizedBox(height: 12),
              Text(progress, style: T2.bodyMedium),
              Text(item.timeLabel, style: T2.caption),
              const Divider(height: 32),
              WorkSummary(
                info: WorkInfo(
                  overview: item.raw['overview'] is String
                      ? item.raw['overview'] as String
                      : '',
                ),
                listen: AppSession.I,
                allowed: () => scope == _historyScope,
              ),
              if (onResume != null && item.fileId.isNotEmpty)
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('继续播放'),
                  onPressed: () {
                    if (scope != _historyScope) return;
                    Navigator.pop(ctx);
                    onResume(item);
                  },
                ),
            ],
          ),
        );
      }),
    ),
  );
}

class WatchHistoryScreen extends StatefulWidget {
  const WatchHistoryScreen({super.key, this.onResume});
  final Future<void> Function(Map<String, dynamic> item)? onResume;
  @override
  State<WatchHistoryScreen> createState() => _WatchHistoryScreenState();
}

class _WatchHistoryScreenState extends State<WatchHistoryScreen> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _expanded = <_RowId>{};
  final _selected = <String>{};
  final _s = AppSession.I;
  bool? _finished;
  String? _source;
  bool _selecting = false, _busy = false;
  Object get _scope => _historyScope;
  late Object _lastScope;

  @override
  void initState() {
    super.initState();
    _lastScope = _scope;
    _s.addListener(_changed);
  }

  @override
  void dispose() {
    _s.removeListener(_changed);
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      if (_lastScope != _scope) {
        _lastScope = _scope;
        _search.clear();
        _finished = null;
        _source = null;
        _expanded.clear();
        _selecting = false;
        _busy = false;
        _selected.clear();
      }
      _selected.retainAll(_s.history.map(AppSession.historyRecordId));
      if (_s.history.isEmpty) _selecting = false;
    });
  }

  void _filter({bool? finished, String? source, bool clear = false}) {
    if (_selecting) return;
    setState(() {
      _finished = finished;
      _source = source;
      if (clear) _search.clear();
      _expanded.clear();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  ValueChanged<HistoryDisplayItem>? get _resumeAction =>
      widget.onResume == null ? null : _resume;

  void _resume(HistoryDisplayItem item) {
    if (widget.onResume == null) return;
    Navigator.pop(context);
    widget.onResume!(item.raw);
  }

  void _toggle(List<HistoryDisplayItem> entries) {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    final keys = entries.map((e) => e.keyId);
    setState(() {
      _selecting = true;
      if (keys.every(_selected.contains)) {
        _selected.removeAll(keys);
      } else {
        _selected.addAll(keys);
      }
    });
  }

  Future<void> _confirm(
    String title,
    List<HistoryDisplayItem> targets,
    String range,
  ) async {
    if (targets.isEmpty || _busy) return;
    final scope = _scope;
    final snapshot = [
      for (final item in targets) Map<String, dynamic>.of(item.raw),
    ];
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text('$range，共 ${snapshot.length} 条记录。对应的「继续观看」记录也会移除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: P.destructive,
              foregroundColor: Colors.white,
            ),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || scope != _scope) return;
    setState(() => _busy = true);
    final result = await _s.deleteWatchHistory(items: snapshot);
    if (!mounted || scope != _scope) return;
    final success = result['success'] == true;
    setState(() {
      _busy = false;
      if (success) {
        _selecting = false;
        _selected.clear();
      }
    });
    showToast(
      context,
      success
          ? '已移除 ${snapshot.length} 条观看记录'
          : (result['error'] ?? result['message'] ?? '删除失败，请重试').toString(),
    );
  }

  Widget _menu(_HistoryView view, List<HistoryDisplayItem> all) {
    final finished = all.where((e) => e.isFinished).toList();
    final collapse = view.collapsible.every(_expanded.contains);
    final scope = _scope;
    return PopupMenuButton<String>(
      tooltip: '历史操作',
      enabled: !_busy,
      onSelected: (value) {
        if (!mounted || scope != _scope) return;
        switch (value) {
          case 'expand':
            setState(() {
              if (collapse) {
                _expanded.removeAll(view.collapsible);
              } else {
                _expanded.addAll(view.collapsible);
              }
            });
          case 'review':
            showPersonalYearReview(context, onResume: _resumeAction);
          case 'clean':
            _confirm('清理已看完记录', finished, '将清理全部历史中进度达到 92% 的记录，包含筛选外的记录');
          case 'clear':
            _confirm('清空全部历史', all, '将清空全部历史，包含筛选外的记录');
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          value: 'expand',
          enabled: view.collapsible.isNotEmpty,
          child: Text(
            collapse && view.collapsible.isNotEmpty ? '全部收起' : '全部展开',
          ),
        ),
        const PopupMenuItem(value: 'review', child: Text('年度回顾')),
        PopupMenuItem(
          value: 'clean',
          enabled: finished.isNotEmpty,
          child: const Text('清理已看完记录'),
        ),
        PopupMenuItem(
          value: 'clear',
          enabled: all.isNotEmpty,
          child: const Text('清空全部历史'),
        ),
      ],
    );
  }

  Widget _filters(_HistoryView view, List<HistoryDisplayItem> all) {
    Widget chip(
      String label,
      Object? key,
      bool active,
      VoidCallback callback,
    ) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text('$label ${view.count(key)}'),
        selected: active,
        showCheckmark: false,
        onSelected: _selecting ? null : (_) => callback(),
      ),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: P.pageH),
      child: Row(
        children: [
          chip(
            '全部',
            null,
            _source == null && _finished == null,
            () => _filter(),
          ),
          for (final done in [false, true])
            chip(
              done ? '已看完' : '未看完',
              done,
              _finished == done,
              () => _filter(
                finished: _finished == done ? null : done,
                source: _source,
              ),
            ),
          for (final src in {
            'quark': '夸克',
            'hongguo': '红果',
            'room': '房间',
          }.entries)
            if (_source == src.key || all.any((e) => e.sourceKind == src.key))
              chip(
                src.value,
                src.key,
                _source == src.key,
                () => _filter(
                  finished: _finished,
                  source: _source == src.key ? null : src.key,
                ),
              ),
        ],
      ),
    );
  }

  Widget _row(String label, Object key, List<HistoryDisplayItem> entries) {
    final id = (label, key);
    final merged = entries.length > 1;
    final open = _expanded.contains(id);
    void expand() => setState(() {
      if (!_expanded.add(id)) _expanded.remove(id);
    });
    Widget tile(List<HistoryDisplayItem> batch) {
      final item = batch.first;
      final count = batch.where((e) => _selected.contains(e.keyId)).length;
      final parent = batch.length > 1;
      return WatchHistoryTile(
        item: item,
        selecting: _selecting,
        selected: count == batch.length,
        partial: count > 0 && count < batch.length,
        groupSize: batch.length,
        expanded: open,
        onExpand: parent ? expand : null,
        onTap: _selecting
            ? () => _toggle(batch)
            : parent
            ? expand
            : () => _openHistoryDetails(context, item, onResume: _resumeAction),
        onResume: widget.onResume == null ? null : () => _resume(item),
        onLongPress: _selecting ? null : () => _toggle(batch),
      );
    }

    return Column(
      children: [
        tile(entries),
        if (merged && open)
          for (final item in entries)
            Padding(
              padding: const EdgeInsets.only(left: 14),
              child: tile([item]),
            ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = sortedResolvedHistory();
    final view = _HistoryView(all, _search.text, _finished, _source);
    final picked = view.visible
        .where((e) => _selected.contains(e.keyId))
        .toList();
    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        title: Text(
          _selecting ? '已选 ${picked.length} 条' : '观看历史',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: T2.titleLarge,
        ),
        actions: [
          if (all.isNotEmpty || _selecting)
            IconButton(
              tooltip: _selecting ? '取消多选' : '批量管理',
              icon: Icon(
                _selecting ? Icons.close_rounded : Icons.checklist_rounded,
              ),
              onPressed: _busy || (!_selecting && view.visible.isEmpty)
                  ? null
                  : () {
                      FocusScope.of(context).unfocus();
                      setState(() {
                        _selecting = !_selecting;
                        _selected.clear();
                      });
                    },
            ),
          if (!_selecting) _menu(view, all),
        ],
      ),
      body: Column(
        children: [
          if (all.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 8),
              child: AppGlassPill(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: TextField(
                  enabled: !_selecting,
                  controller: _search,
                  onChanged: (_) =>
                      _filter(finished: _finished, source: _source),
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    hintText: '搜索片名、集数、来源',
                    hintMaxLines: 1,
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded),
                            onPressed: _selecting
                                ? null
                                : () => _filter(
                                    finished: _finished,
                                    source: _source,
                                    clear: true,
                                  ),
                          ),
                  ),
                ),
              ),
            ),
            _filters(view, all),
          ],
          Expanded(
            child: view.visible.isEmpty
                ? Center(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.history_rounded,
                            size: 38,
                            color: P.primary,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            all.isEmpty ? '还没有观看记录' : '没有符合条件的记录',
                            style: T2.titleMedium,
                          ),
                          if (all.isNotEmpty)
                            TextButton(
                              onPressed: () => _filter(clear: true),
                              child: const Text('一键重置'),
                            ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 28),
                    children: [
                      for (final section in view.sections.entries) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 12,
                            horizontal: 6,
                          ),
                          child: Row(
                            children: [
                              Text(
                                section.key,
                                style: T2.labelLarge.copyWith(color: P.primary),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${section.value.length} 部',
                                style: T2.labelSmall,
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
                            for (final row in section.value.entries)
                              _row(section.key, row.key, row.value),
                          ],
                        ),
                      ],
                    ],
                  ),
          ),
        ],
      ),
      bottomNavigationBar: !_selecting
          ? null
          : SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    TextButton(
                      onPressed: _busy || view.visible.isEmpty
                          ? null
                          : () => _toggle(view.visible),
                      child: Text(
                        picked.length == view.visible.length &&
                                picked.isNotEmpty
                            ? '取消全选'
                            : '全选',
                      ),
                    ),
                    FilledButton.tonal(
                      onPressed: _busy || picked.isEmpty
                          ? null
                          : () => _confirm('删除观看记录', picked, '将删除所选的观看历史'),
                      style: FilledButton.styleFrom(
                        backgroundColor: P.errorContainer,
                        foregroundColor: P.onErrorContainer,
                      ),
                      child: Text(_busy ? '删除中…' : '删除所选 (${picked.length})'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
