import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../hongguo_api.dart';
import '../hongguo_prefetch.dart';
import '../library_meta.dart';
import '../log.dart';
import '../quark_cache.dart';
import '../scraper.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'media_archive.dart';
import 'room.dart';

/// 统一的海报加载组件：磁盘缓存 + 豆瓣/夸克防盗链头。
///
/// 用 CachedNetworkImage 而不是 Image.network：
///   - Image.network 只有内存缓存（Flutter ImageCache），App 退出就没了，
///     每次冷启动进片库都要把所有海报重新下载一遍。
///   - CachedNetworkImage 把图写到磁盘缓存目录，断网也能显示，
///     滚动列表不再反复发请求。
class _Poster extends StatelessWidget {
  const _Poster({
    required this.url,
    required this.fallbackText,
    this.fallbackSize = 30,
  });

  final String url;
  final String fallbackText;
  final double fallbackSize;

  @override
  Widget build(BuildContext context) {
    final u = url.trim();
    // URL 为空：直接显示占位字（这张剧确实没海报）
    if (u.isEmpty) return _fallback();
    // URL 有值：加载期间显示素色块，**不要**显示占位字。
    // 否则会看到「蜡」字闪一下再被海报顶掉，很突兀。
    return CachedNetworkImage(
      imageUrl: u,
      fit: BoxFit.cover,
      // 豆瓣 / 夸克图床统一请求头，并共享 NetPoster 的 cacheKey
      httpHeaders: posterHeadersFor(u),
      cacheKey: u,
      // 限制磁盘缓存图片高度，省空间
      maxHeightDiskCache: 800,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, __) => const _PosterSkeleton(),
      // 加载失败才退回占位字
      errorWidget: (_, __, ___) => _fallback(),
    );
  }

  Widget _fallback() => SizedBox.expand(
        child: Center(
          child: Text(
            fallbackText.isEmpty ? '?' : fallbackText.characters.first,
            style: t(fallbackSize, w: FontWeight.w800, color: P.ink3),
          ),
        ),
      );
}

/// 海报加载中的素色占位：一块浅色底 + 极淡的居中图标，
/// 不用文字（文字闪一下再被顶掉很突兀）。
class _PosterSkeleton extends StatelessWidget {
  const _PosterSkeleton();

  @override
  Widget build(BuildContext context) {
    return SizedBox.expand(
      child: ColoredBox(
        color: P.surfaceAlt,
        child: Center(
          child: Icon(
            Icons.image_outlined,
            size: 20,
            color: P.ink3.withValues(alpha: 0.35),
          ),
        ),
      ),
    );
  }
}

/// 排序方式
enum _SortMode {
  recent('最近观看'),
  added('添加时间'),
  name('名称'),
  year('年份');

  const _SortMode(this.label);
  final String label;
}

/// 片库海报墙：只显示已经绑定过剧集信息的云盘文件。
///
/// 对照 Emby/Kazumi 的形态——海报网格 + 点进去看集列表，
/// 但数据来源不是公网刮削，而是本机的 LibraryStore 绑定记录。
/// 没绑定的文件不会出现在这里（「只显示识别出来的」）。
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  bool _loading = true;
  List<SeriesGroup> _groups = [];
  final TextEditingController _search = TextEditingController();
  _SortMode _sort = _SortMode.recent;
  String _selectedTag = '';
  bool _onlyCached = false;

  /// 多选模式：长按海报进入，勾选多部后底部批量刮削。
  bool _selectMode = false;
  final Set<String> _selectedIds = {};

  /// 批量刮削进度（选模式下底部进度条用）
  bool _batchScraping = false;
  int _batchDone = 0;
  int _batchTotal = 0;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
    // 另一台手机改了片库（导入/编辑/刮削/看进度）时，
    // LibraryStore 收到 library-updated 会 notify，这里跟着刷新。
    LibraryStore.I.addListener(_onStore);
    QuarkCacheService.I.addListener(_onCacheUpdate);
    _load();
  }

  @override
  void dispose() {
    LibraryStore.I.removeListener(_onStore);
    QuarkCacheService.I.removeListener(_onCacheUpdate);
    _search.dispose();
    super.dispose();
  }

  void _onCacheUpdate() {
    if (mounted) setState(() {});
  }

  bool _seriesHasCache(SeriesGroup g) =>
      !g.meta.isHongguo &&
      g.episodes.any(
          (e) => e.quarkPath.isNotEmpty && QuarkCacheService.I.isCached(e.quarkPath));

  int get _cachedSeriesCount => _groups.where(_seriesHasCache).length;

  void _onStore() {
    if (!mounted) return;
    final next = LibraryStore.I.bookmarkedGroups();
    setState(() {
      _groups = next;
      if (_selectedTag.isNotEmpty &&
          !next.any((g) => g.meta.tags.contains(_selectedTag))) {
        _selectedTag = '';
      }
    });
  }

  Future<void> _load() async {
    await LibraryStore.I.load();
    if (!mounted) return;
    final next = LibraryStore.I.bookmarkedGroups();
    setState(() {
      _groups = next;
      if (_selectedTag.isNotEmpty &&
          !next.any((g) => g.meta.tags.contains(_selectedTag))) {
        _selectedTag = '';
      }
      _loading = false;
    });
  }

  List<({String tag, int count})> get _allTags {
    final counts = <String, int>{};
    for (final g in _groups) {
      for (final raw in g.meta.tags) {
        final tg = raw.trim();
        if (tg.isEmpty) continue;
        counts[tg] = (counts[tg] ?? 0) + 1;
      }
    }
    final list = [
      for (final e in counts.entries) (tag: e.key, count: e.value),
    ];
    list.sort((a, b) {
      final c = b.count.compareTo(a.count);
      return c != 0 ? c : a.tag.compareTo(b.tag);
    });
    return list;
  }

  /// 按搜索词过滤 + 标签过滤 + 离线缓存过滤 + 按当前排序方式排序
  List<SeriesGroup> get _visible {
    final kw = _search.text.trim().toLowerCase();
    var list = _groups;
    if (_onlyCached) {
      list = list.where(_seriesHasCache).toList();
    }
    if (_selectedTag.isNotEmpty) {
      list = list.where((g) => g.meta.tags.contains(_selectedTag)).toList();
    }
    if (kw.isNotEmpty) {
      list = list
          .where((g) =>
              g.meta.title.toLowerCase().contains(kw) ||
              g.meta.tags.any((tg) => tg.toLowerCase().contains(kw)))
          .toList();
    }
    final sorted = [...list];
    switch (_sort) {
      case _SortMode.recent:
        // 最近观看：按该剧最后观看时间倒序，没看过的排后面
        sorted.sort((a, b) {
          final at = LibraryStore.I.lastWatched(a.meta.id)?.lastWatchedAt ?? 0;
          final bt = LibraryStore.I.lastWatched(b.meta.id)?.lastWatchedAt ?? 0;
          if (at != bt) return bt.compareTo(at);
          return a.meta.title.compareTo(b.meta.title);
        });
      case _SortMode.added:
        // 添加时间：groups() 本身就是按年份+名称，这里退化成名称
        sorted.sort((a, b) => a.meta.title.compareTo(b.meta.title));
      case _SortMode.name:
        sorted.sort((a, b) => a.meta.title.compareTo(b.meta.title));
      case _SortMode.year:
        sorted.sort((a, b) {
          final ay = int.tryParse(a.meta.year) ?? 0;
          final by = int.tryParse(b.meta.year) ?? 0;
          if (ay != by) return by.compareTo(ay);
          return a.meta.title.compareTo(b.meta.title);
        });
    }
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: P.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 10, P.pageH, 8),
              child: Row(
                children: [
                  if (_selectMode) ...[
                    AppGlassButton(
                      onTap: _exitSelectMode,
                      icon: Icons.close_rounded,
                      size: 38,
                      iconSize: 19,
                      tooltip: '退出多选',
                    ),
                    const SizedBox(width: 10),
                    Text('已选 ${_selectedIds.length} 部', style: T2.pageTitle),
                    const Spacer(),
                    AppGlassButton(
                      onTap: _toggleSelectAll,
                      label: _selectedIds.length == _visible.length
                          ? '取消全选'
                          : '全选',
                      size: 36,
                      foregroundColor: P.primary,
                    ),
                  ] else ...[
                    const Wordmark(size: 23),
                    const SizedBox(width: 10),
                    Text('片库', style: T2.pageTitle),
                    const Spacer(),
                    if (_groups.isNotEmpty)
                      AppGlassPill(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 11, vertical: 5),
                        child: Text(
                          '${_groups.length} 部',
                          style: T2.labelMedium.copyWith(
                            color: P.ink2,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            if (_groups.isNotEmpty && !_selectMode) _searchBar(),
            if ((_allTags.isNotEmpty || _cachedSeriesCount > 0 || _onlyCached) &&
                !_selectMode)
              _tagFilterBar(),
            Expanded(child: _body()),
            if (_selectMode) _selectModeBar(),
          ],
        ),
      ),
    );
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selectedIds.length == _visible.length) {
        _selectedIds.clear();
      } else {
        _selectedIds.addAll(_visible.map((g) => g.meta.id));
      }
    });
  }

  /// 批量刮削选中的剧
  Future<void> _batchScrape() async {
    if (_batchScraping || _selectedIds.isEmpty) return;
    setState(() {
      _batchScraping = true;
      _batchDone = 0;
      _batchTotal = _selectedIds.length;
    });

    var ok = 0;
    var fail = 0;
    for (final id in _selectedIds.toList()) {
      if (!mounted) break;
      // 每轮都从 store 重新取，因为上一轮改名可能已经改掉 id
      final g = LibraryStore.I.groups().where((x) => x.meta.id == id).firstOrNull;
      if (g == null) {
        Log.i('scrape', '批量刮削跳过 $id（已不存在，可能被上一轮改名）');
        continue;
      }
      try {
        // 搜索前先清洗剧名（去掉文件名残留的技术参数）
        final kw = Scraper.cleanQuery(g.meta.title);
        final search = kw.isNotEmpty ? kw : g.meta.title;
        Log.i('scrape', '批量刮削「${g.meta.title}」→ 搜「$search」');
        final results = await Scraper.searchAll(search);
        if (results.isNotEmpty) {
          final r = results.first;
          Log.i('scrape', '  命中「${r.title}」(${r.year}) 海报=${r.posterUrl.isEmpty ? "无" : "有"}');
          // 用 updateSeriesInfo 而不是 updatePoster——把正式片名也写回去
          final newId = await LibraryStore.I.updateSeriesInfo(
            g.meta.id,
            title: r.title.trim().isNotEmpty ? r.title.trim() : g.meta.title,
            year: r.year,
            posterUrl: r.posterUrl,
            overview: r.overview,
            keepExisting: true,
          );
          Log.i('scrape', '  写入完成 id=$newId');
          ok++;
        } else {
          Log.i('scrape', '  没搜到');
          fail++;
        }
      } catch (e) {
        Log.i('scrape', '  异常: $e');
        fail++;
      }
      if (mounted) setState(() => _batchDone++);
    }

    if (!mounted) return;
    setState(() {
      _batchScraping = false;
      _selectMode = false;
      _selectedIds.clear();
      _groups = LibraryStore.I.bookmarkedGroups();
    });
    showToast(context, '刮削完成：$ok 成功，$fail 没找到');
  }

  /// 多选模式底部操作栏（悬浮在玻璃 Dock 上方）
  Widget _selectModeBar() {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        P.pageH,
        8,
        P.pageH,
        CapsuleTabBar.floatingBottomSpace(context, extra: 4),
      ),
      child: AppGlassSurface(
        preset: AppGlassPreset.menu,
        radius: P.rCard,
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            if (_batchScraping) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '正在刮削 $_batchDone/$_batchTotal…',
                      style: t(12, color: P.ink2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  value: _batchTotal <= 0 ? null : _batchDone / _batchTotal,
                  minHeight: 4,
                  backgroundColor: P.track,
                  valueColor: AlwaysStoppedAnimation<Color>(P.primary),
                ),
              ),
              const SizedBox(height: 10),
            ],
            PillButton(
              expand: true,
              height: 48,
              loading: _batchScraping,
              label: _batchScraping
                  ? '刮削中…'
                  : '一键刮削 ${_selectedIds.length} 部海报',
              onTap: (_selectedIds.isEmpty || _batchScraping)
                  ? null
                  : _batchScrape,
            ),
          ],
        ),
      ),
    );
  }

  Widget _tagFilterBar() {
    final tags = _allTags;
    final showCachedChip = _cachedSeriesCount > 0 || _onlyCached;
    final chips = <({String label, String kind, String tag})>[
      (label: '全部', kind: 'all', tag: ''),
      if (showCachedChip)
        (label: '已缓存 $_cachedSeriesCount', kind: 'cached', tag: ''),
      for (final tg in tags)
        (label: '${tg.tag} ${tg.count}', kind: 'tag', tag: tg.tag),
    ];
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 6),
        itemCount: chips.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (_, i) {
          final c = chips[i];
          final active = switch (c.kind) {
            'all' => _selectedTag.isEmpty && !_onlyCached,
            'cached' => _onlyCached,
            _ => _selectedTag == c.tag,
          };
          return AppGlassPill(
            preset: active ? AppGlassPreset.tinted : AppGlassPreset.pill,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 0),
            onTap: () => setState(() {
              if (c.kind == 'all') {
                _selectedTag = '';
                _onlyCached = false;
              } else if (c.kind == 'cached') {
                _onlyCached = !_onlyCached;
              } else {
                _selectedTag = _selectedTag == c.tag ? '' : c.tag;
              }
            }),
            child: Center(
              child: Text(
                c.label,
                style: t(
                  12.5,
                  w: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? P.onPrimary : P.ink2,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _searchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(P.pageH, 4, P.pageH, 8),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: AppGlassPill(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 0),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      children: [
                        Icon(Icons.search_rounded, size: 20, color: P.ink2),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _search,
                            style: t(14, color: P.ink),
                            cursorColor: P.primary,
                            decoration: InputDecoration(
                              isDense: true,
                              border: InputBorder.none,
                              enabledBorder: InputBorder.none,
                              focusedBorder: InputBorder.none,
                              filled: false,
                              contentPadding: EdgeInsets.zero,
                              hintText: '搜剧名',
                              hintStyle: t(14, color: P.ink3),
                            ),
                          ),
                        ),
                        if (_search.text.isNotEmpty)
                          IconButton(
                            onPressed: () => _search.clear(),
                            icon: Icon(Icons.close_rounded,
                                size: 18, color: P.ink2),
                            visualDensity: VisualDensity.compact,
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                                width: 32, height: 32),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 排序切换：点一下弹菜单
              PopupMenuButton<_SortMode>(
                initialValue: _sort,
                onSelected: (m) => setState(() => _sort = m),
                itemBuilder: (_) => [
                  for (final m in _SortMode.values)
                    PopupMenuItem(
                      value: m,
                      child: Text(
                        m.label,
                        style: t(13,
                            w: m == _sort ? FontWeight.w700 : FontWeight.w500,
                            color: m == _sort ? P.primary : P.ink),
                      ),
                    ),
                ],
                child: AppGlassPill(
                  preset: AppGlassPreset.regular,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 13, vertical: 0),
                  child: SizedBox(
                    height: 44,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.sort_rounded, size: 17, color: P.ink),
                        const SizedBox(width: 5),
                        Text(_sort.label,
                            style: t(12.5,
                                w: FontWeight.w600, color: P.ink)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // 更多操作：修复老数据 / 重建标题 / 诊断
              PopupMenuButton<String>(
                itemBuilder: (_) => const [
                  PopupMenuItem(
                    value: 'clear',
                    child: Text('清空夸克片库（准备重导）'),
                  ),
                  PopupMenuItem(
                    value: 'diagplay',
                    child: Text('诊断播放（查直链）'),
                  ),
                  PopupMenuItem(
                    value: 'repair',
                    child: Text('修复挂载点路径'),
                  ),
                  PopupMenuItem(
                    value: 'sample',
                    child: Text('导出路径样本到日志'),
                  ),
                  PopupMenuItem(
                    value: 'rebuild',
                    child: Text('重建分集标题'),
                  ),
                  PopupMenuItem(
                    value: 'diagnose',
                    child: Text('诊断重复集号'),
                  ),
                ],
                onSelected: _onMoreAction,
                child: AppGlassSurface(
                  preset: AppGlassPreset.regular,
                  child: SizedBox(
                    height: 44,
                    width: 44,
                    child: Center(
                      child: Icon(Icons.more_vert_rounded,
                          size: 20, color: P.ink),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _onMoreAction(String v) async {
    if (v == 'clear') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: AppGlassDialogSurface(
            radius: P.rCardLg,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('清空夸克片库？', style: T2.title2),
                const SizedBox(height: 10),
                Text(
                  '会删掉所有夸克片源的剧和分集绑定，红果收藏保留。\n\n'
                  '清空后去「夸克」页重新导入一遍，路径就会是正确的。',
                  style: T2.footnote.copyWith(color: P.ink2, height: 1.5),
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
      final r = await LibraryStore.I.clearQuarkLibrary();
      if (!mounted) return;
      await _load();
      if (mounted) {
        showToast(context, '已删除 ${r.series} 部 / ${r.episodes} 集，去夸克页重新导入');
      }
      return;
    }
    if (v == 'diagplay') {
      await _diagnosePlay();
      return;
    }
    if (v == 'repair') {
      await _repairPaths();
      return;
    }
    if (v == 'sample') {
      LibraryStore.I.logPathSamples(n: 8);
      if (mounted) showToast(context, '路径样本已写入日志');
      return;
    }
    if (v == 'rebuild') {
      final n = await LibraryStore.I.rebuildAllEpisodeTitles();
      if (!mounted) return;
      await _load();
      if (mounted) showToast(context, '重建了 $n 条分集标题');
      return;
    }
    if (v == 'diagnose') {
      final dups = LibraryStore.I.diagnoseDuplicateEpisodes();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: AppGlassDialogSurface(
            radius: P.rCardLg,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('诊断结果', style: T2.title2),
                const SizedBox(height: 10),
                Flexible(
                  child: SingleChildScrollView(
                    child: Text(
                      dups.isEmpty ? '没有发现重复集号' : dups.join('\n'),
                      style: T2.footnote.copyWith(color: P.ink2, height: 1.5),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('知道了',
                        style: t(13.5, w: FontWeight.w700, color: P.primary)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
  }

  /// 诊断：拿片库第一部剧的第一集，实际去 OpenList 换一次直链，
  /// 把每一步的中间结果写进日志。用于定位「取不到播放直链」。
  Future<void> _diagnosePlay() async {
    final s = AppSession.I;
    await LibraryStore.I.load();

    // 找第一部夸克剧
    SeriesGroup? target;
    for (final g in LibraryStore.I.groups()) {
      if (g.meta.isHongguo) continue;
      if (g.episodes.isEmpty) continue;
      target = g;
      break;
    }
    if (target == null) {
      if (mounted) showToast(context, '片库里没有夸克剧');
      return;
    }
    final e = target.episodes.first;
    final raw = e.quarkPath;

    Log.i('diag', '===== 开始诊断 =====');
    Log.i('diag', '剧名=${target.meta.title}');
    Log.i('diag', '片库原始路径=$raw');

    // 1. 挂载点
    if (s.quarkMountRoot.isEmpty) await s.probeQuarkMountRoot();
    Log.i('diag', '挂载点=${s.quarkMountRoot}');
    if (s.quarkMountRoot.isEmpty) {
      if (mounted) showToast(context, '探测不到挂载点，OpenList 可能离线');
      return;
    }

    // 2. 媒体前缀
    final firstSeg = s.firstSegmentUnderMount(raw);
    Log.i('diag', '首段（剥掉挂载点后）=$firstSeg');
    var prefix = s.quarkMediaPrefix;
    if (prefix.isEmpty && firstSeg.isNotEmpty) {
      prefix = await s.findMediaPrefix(firstSeg);
      if (prefix.isNotEmpty) await s.saveMediaPrefix(prefix);
    }
    Log.i('diag', '媒体前缀=${prefix.isEmpty ? "(未找到)" : prefix}');

    // 3. 纠正后的路径
    final fixed = s.normalizeQuarkPath(raw);
    Log.i('diag', '纠正后路径=$fixed');

    // 4. 验证这个路径在 OpenList 里存在吗
    final dir = fixed.substring(0, fixed.lastIndexOf('/'));
    final name = fixed.substring(fixed.lastIndexOf('/') + 1);
    Log.i('diag', '检查目录=$dir');
    final list = await s.quarkList(dir);
    Log.i('diag', '目录返回 ${list.length} 项');
    final hit = list.any((x) => (x['name'] ?? '').toString() == name);
    Log.i('diag', '文件「$name」是否存在=$hit');
    if (!hit && list.isNotEmpty) {
      final sample = list
          .take(5)
          .map((x) => (x['name'] ?? '').toString())
          .join(' | ');
      Log.i('diag', '目录里前几项: $sample');
    }

    // 5. 换直链
    final url = await s.quarkRawUrl(fixed);
    Log.i('diag', '直链=${url.isEmpty ? "(失败) ${s.quarkLastError}" : url.substring(0, url.length.clamp(0, 100))}');
    Log.i('diag', '===== 诊断结束 =====');

    if (!mounted) return;
    await showDialog<void>(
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
              Text('播放诊断', style: T2.title2),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    '剧名：${target!.meta.title}\n\n'
                    '片库路径：\n$raw\n\n'
                    '挂载点：\n${s.quarkMountRoot}\n\n'
                    '媒体前缀：\n${prefix.isEmpty ? "(未找到)" : prefix}\n\n'
                    '纠正后：\n$fixed\n\n'
                    '目录存在：$hit\n'
                    '直链：${url.isEmpty ? "失败 — ${s.quarkLastError}" : "成功"}\n\n'
                    '详情见日志',
                    style: t(11.5, color: P.ink2, height: 1.45),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('知道了',
                      style: t(13.5, w: FontWeight.w700, color: P.primary)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 修复路径：探测真实挂载点 → 重映射片库所有路径。  ///
  /// 为什么不能只做「字符串清洗」：2026-11-19 日志显示，清洗完 2497 条
  /// 之后仍然「取不到播放直链」。真正的原因是 **OpenList 挂载点变了**：
  ///   /https:/pan.quark.cn/list#/list/all/<id>-<name>/<id>-video
  /// 而片库路径前缀是旧的 /quark/...。
  /// 所以必须拿真实挂载点去重映射，而不是洗字符。
  Future<void> _repairPaths() async {
    // 1. 探测真实挂载点
    final storages = await AppSession.I.quarkStorages();
    String mount = '';
    for (final st in storages) {
      final mp = (st['mount_path'] ?? '').toString().trim();
      if (mp.isEmpty) continue;
      final status = (st['status'] ?? '').toString();
      if (status.isNotEmpty && status != 'work') continue;
      mount = mp.startsWith('/') ? mp : '/$mp';
      Log.i('library', '重映射目标挂载点=$mount 驱动=${st['driver']}');
      break;
    }
    if (mount.isEmpty) {
      // 退化：试着探测常见根
      for (final p in ['/quark', '/夸克', '/Quark']) {
        final l = await AppSession.I.quarkList(p);
        if (l.isNotEmpty) {
          mount = p;
          break;
        }
      }
    }
    if (mount.isEmpty) {
      if (mounted) showToast(context, '探测不到 OpenList 挂载点，检查 OpenList 是否在线');
      return;
    }

    // 1.5 探测媒体前缀：片库路径可能缺中间层
    //     实测：/动漫/xxx 实际在 <挂载点>/夸克自动转存测试/video/动漫/xxx
    AppSession.I.quarkMountRoot = mount;
    var prefix = AppSession.I.quarkMediaPrefix;
    if (prefix.isEmpty) {
      // 用片库第一部夸克剧的首段去探（必须剥掉挂载点前缀）
      String firstSeg = '';
      for (final g in LibraryStore.I.groups()) {
        if (g.meta.isHongguo) continue;
        if (g.episodes.isEmpty) continue;
        final qp = g.episodes.first.quarkPath;
        if (qp.startsWith('hongguo:')) continue;
        firstSeg = AppSession.I.firstSegmentUnderMount(qp);
        if (firstSeg.isNotEmpty && !firstSeg.startsWith('http')) break;
      }
      Log.i('library', '探测媒体前缀，首段=$firstSeg');
      if (firstSeg.isNotEmpty && !firstSeg.startsWith('http')) {
        prefix = await AppSession.I.findMediaPrefix(firstSeg);
        if (prefix.isNotEmpty) {
          await AppSession.I.saveMediaPrefix(prefix);
        }
      }
    }
    Log.i('library', '重映射 mount=$mount prefix=$prefix');

    // 2. 重映射
    final r = await LibraryStore.I.remapToMountRoot(
      mountRoot: mount,
      mediaPrefix: prefix,
      knownSegments: const [
        '动漫', '动画', '电影', '电视剧', '剧集', '番剧',
        '视频', 'video', 'Video', '影视', '资源',
      ],
    );
    if (!mounted) return;
    await _load();
    if (!mounted) return;

    if (r.fixed == 0) {
      showToast(context, '路径已经正确，不用修');
    } else {
      showToast(
        context,
        '已改写 ${r.fixed} 条路径（前缀：${prefix.isEmpty ? "无" : prefix}）',
      );
    }
  }

  Widget _body() {
    if (_loading) {
      return const LoadingBlock(label: '正在读取片库…');
    }
    if (_groups.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: P.pageH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.video_library_outlined, size: 46, color: P.ink3),
              const SizedBox(height: 12),
              Text('片库还是空的', style: T2.cardTitle),
              const SizedBox(height: 6),
              Text(
                '去「夸克」里进到一个文件夹，点右侧的\n'
                '「导入」图标，整个目录的视频会一起进来。',
                textAlign: TextAlign.center,
                style: T2.caption,
              ),
            ],
          ),
        ),
      );
    }
    final list = _visible;
    if (list.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.search_off, size: 40, color: P.ink3),
            const SizedBox(height: 10),
            Text('没有匹配「${_search.text.trim()}」的剧',
                style: T2.caption),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: GridView.builder(
        padding: EdgeInsets.fromLTRB(
          P.pageH,
          8,
          P.pageH,
          CapsuleTabBar.floatingBottomSpace(context),
        ),
        physics: const AlwaysScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 14,
          childAspectRatio: 0.56,
        ),
        itemCount: list.length,
        itemBuilder: (_, i) => _posterCard(list[i]),
      ),
    );
  }

  Widget _posterCard(SeriesGroup g) {
    final poster = g.meta.posterUrl.trim();
    final progress = LibraryStore.I.seriesProgress(g.meta.id);
    final selected = _selectMode && _selectedIds.contains(g.meta.id);
    final posterShape = P.squircle(P.rTile);
    return Pressable(
      scale: 0.97,
      onTap: () {
        if (_selectMode) {
          setState(() {
            if (_selectedIds.contains(g.meta.id)) {
              _selectedIds.remove(g.meta.id);
              if (_selectedIds.isEmpty) _selectMode = false;
            } else {
              _selectedIds.add(g.meta.id);
            }
          });
        } else {
          _openSeries(g);
        }
      },
      onLongPress: () {
        if (_selectMode) return;
        setState(() {
          _selectMode = true;
          _selectedIds.add(g.meta.id);
        });
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: P.surface,
                shape: posterShape,
                shadows: P.cardShadowsE1,
              ),
              child: ClipPath(
                clipper: ShapeBorderClipper(shape: posterShape),
                child: SizedBox(
                  width: double.infinity,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _Poster(
                        url: poster,
                        fallbackText: g.meta.title,
                        fallbackSize: 30,
                      ),
                      // 底部进度条：整部剧的看完比例
                      if (progress > 0 && !_selectMode)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: progress,
                            backgroundColor: Colors.black26,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(P.primary),
                            minHeight: 3,
                          ),
                        ),
                      // 电影角标
                      if (g.meta.isMovie && !_selectMode)
                        Positioned(
                          left: 6,
                          top: 6,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: Colors.black.withValues(alpha: 0.62),
                              shape: P.squircle(8),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              child: Text('电影',
                                  style: t(9.5,
                                      w: FontWeight.w700, color: Colors.white)),
                            ),
                          ),
                        ),
                      // 选择模式：勾选框
                      if (_selectMode)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: Container(
                            width: 22,
                            height: 22,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? P.primary
                                  : Colors.black.withValues(alpha: 0.35),
                              border: Border.all(
                                color: selected ? P.primary : Colors.white70,
                                width: 1.5,
                              ),
                            ),
                            child: selected
                                ? Icon(Icons.check_rounded,
                                    size: 14, color: P.onPrimary)
                                : null,
                          ),
                        ),
                      // 选择模式：选中高亮遮罩
                      if (_selectMode && selected)
                        Positioned.fill(
                          child: ColoredBox(
                            color: P.primary.withValues(alpha: 0.15),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            g.meta.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t(12.5, w: FontWeight.w700, color: P.ink),
          ),
          const SizedBox(height: 2),
          Text(
            [
              if (g.meta.year.trim().isNotEmpty) g.meta.year,
              if (!g.meta.isMovie) '${g.count} 集',
              if (progress > 0) '${(progress * 100).round()}%',
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t(11, color: P.ink3),
          ),
        ],
      ),
    );
  }

  void _openSeries(SeriesGroup g) {
    Navigator.of(context)
        .push(MaterialPageRoute(
          builder: (_) => _SeriesDetailScreen(
            group: g,
            onChanged: _load,
            autoPlay: false,
          ),
        ))
        .then((_) => _load());
  }
}

/// 单个剧的集列表
class _SeriesDetailScreen extends StatefulWidget {
  const _SeriesDetailScreen({
    required this.group,
    required this.onChanged,
    this.autoPlay = false,
  });

  final SeriesGroup group;
  final Future<void> Function() onChanged;

  /// 进页后自动播第一集（电影用：点海报就是「播放」，不是「看分集」）
  final bool autoPlay;

  @override
  State<_SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<_SeriesDetailScreen> {
  late SeriesGroup group;
  bool _scraping = false;

  /// 当前选中的季。多季剧用 Tab 切换，单季剧隐藏 Tab 栏。
  int _season = 0;

  /// 集列表的展示形态：网格（默认，像 Kazumi）或列表（能看标题）
  bool _gridMode = true;

  /// 按季分组的缓存。
  ///
  /// group.bySeason 每次调用都要遍历全部集数并建 Map，1221 集时
  /// 每帧几十万次操作。这里按 group 内容签名缓存，只有集数/季数变化
  /// 才重算。_season 切换时直接查缓存，不重新分组。
  List<({int season, List<EpisodeMeta> episodes})>? _seasonsCache;
  String _seasonsCacheKey = '';

  List<({int season, List<EpisodeMeta> episodes})> _getSeasons() {
    // 签名：集数 + 各季集数，够判断是否需要重算
    final key = '${group.episodes.length}|'
        '${group.episodes.map((e) => e.season).toSet().join(",")}';
    if (_seasonsCache != null && _seasonsCacheKey == key) {
      return _seasonsCache!;
    }
    _seasonsCache = group.bySeason;
    _seasonsCacheKey = key;
    return _seasonsCache!;
  }

  @override
  void initState() {
    super.initState();
    group = widget.group;
    _currentId = group.meta.id;
    _season = _defaultSeason();
    QuarkCacheService.I.addListener(_onCacheChanged);
    // 电影：进来就播，省掉「再点一次分集格子」
    if (widget.autoPlay && group.episodes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final e = group.episodes.first;
        _play(context, e, e.quarkPath.split('/').last);
      });
    }
  }

  @override
  void dispose() {
    QuarkCacheService.I.removeListener(_onCacheChanged);
    super.dispose();
  }

  void _onCacheChanged() {
    if (mounted) setState(() {});
  }

  /// 默认进哪一季：优先「正在看的那一季」→ 第一集没看完的那季 → 第一季
  int _defaultSeason() {
    final seasons = group.bySeason;
    if (seasons.isEmpty) return 1;
    final last = LibraryStore.I.lastWatched(group.meta.id);
    if (last != null) return last.season;
    final next = LibraryStore.I.nextToWatch(group.meta.id);
    if (next != null) return next.season;
    return seasons.first.season;
  }

  /// 重新从 store 拉一次这部剧（编辑/刮削后刷新）
  /// 当前 group 的 id（可能被 updateSeriesInfo 改过，要追踪最新的）
  String _currentId = '';

  void _refresh() {
    // 用最新的 id 查，因为 updateSeriesInfo 改剧名/年份会变 id
    final id = _currentId.isNotEmpty ? _currentId : group.meta.id;
    final fresh = LibraryStore.I
        .groups()
        .where((g) => g.meta.id == id)
        .toList();
    if (fresh.isNotEmpty) {
      setState(() {
        group = fresh.first;
        _currentId = group.meta.id;
        // 数据变了，清掉分组缓存
        _seasonsCache = null;
        _seasonsCacheKey = '';
        // 季可能被编辑掉了，校正一下
        final all = group.bySeason.map((s) => s.season).toList();
        if (all.isNotEmpty && !all.contains(_season)) _season = all.first;
      });
    }
  }

  Future<void> _showBatchCacheSheet(
    List<EpisodeMeta> eps,
    EpisodeMeta? last,
  ) async {
    final qc = QuarkCacheService.I;
    final uncachedAll = eps
        .where((e) => e.quarkPath.isNotEmpty && !qc.isCached(e.quarkPath))
        .toList();
    var startIdx = 0;
    if (last != null) {
      final idx = eps.indexWhere((e) => e.quarkPath == last.quarkPath);
      if (idx >= 0) startIdx = idx;
    }
    final next5 = eps
        .skip(startIdx)
        .where((e) => e.quarkPath.isNotEmpty && !qc.isCached(e.quarkPath))
        .take(5)
        .toList();

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: P.surface,
        shape: P.squircleTop(P.rSheet),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Text('批量离线缓存（本季）', style: T2.sheetTitle),
                const SizedBox(height: 6),
                Text(
                  '未缓存 ${uncachedAll.length} / 共 ${eps.length} 集 · 缓存后在播放页将自动优先走本地文件',
                  style: t(12, color: P.ink2),
                ),
                const SizedBox(height: 14),
                if (qc.isBatchRunning)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.stop_circle_outlined, color: P.danger),
                    title: Text('停止批量缓存',
                        style: t(14, w: FontWeight.w700, color: P.danger)),
                    subtitle: Text('取消当前及队列中的下载任务', style: T2.caption),
                    onTap: () {
                      qc.cancelBatch();
                      Navigator.pop(ctx);
                      showToast(context, '已停止批量缓存');
                    },
                  )
                else if (uncachedAll.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: Text('本季所有分集均已缓存到本地', style: T2.caption),
                    ),
                  )
                else ...[
                  if (next5.isNotEmpty)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.playlist_add_check_rounded,
                          color: P.primary),
                      title: Text('缓存接下来 ${next5.length} 集',
                          style: t(14, w: FontWeight.w700, color: P.ink)),
                      subtitle: Text(
                        next5.map((e) => '第${e.episode}集').join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.caption,
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        showToast(
                            context, '开始后台批量缓存 ${next5.length} 集…');
                        unawaited(qc
                            .downloadBatch([
                              for (final e in next5)
                                (
                                  quarkPath: e.quarkPath,
                                  title: '${group.meta.title} · 第${e.episode}集',
                                ),
                            ])
                            .then((res) {
                          if (mounted) {
                            showToast(
                              context,
                              '批量缓存完成：成功 ${res.done}，跳过 ${res.skipped}，失败 ${res.failed}',
                            );
                          }
                        }));
                      },
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.download_for_offline_outlined,
                        color: P.primary),
                    title: Text('缓存本季全部未缓存（${uncachedAll.length} 集）',
                        style: t(14, w: FontWeight.w700, color: P.ink)),
                    subtitle: Text('按集数顺序下载到应用私有存储', style: T2.caption),
                    onTap: () {
                      Navigator.pop(ctx);
                      showToast(
                          context, '开始后台缓存本季 ${uncachedAll.length} 集…');
                      unawaited(qc
                          .downloadBatch([
                            for (final e in uncachedAll)
                              (
                                quarkPath: e.quarkPath,
                                title: '${group.meta.title} · 第${e.episode}集',
                              ),
                          ])
                          .then((res) {
                        if (mounted) {
                          showToast(
                            context,
                            '本季缓存结束：成功 ${res.done}，跳过 ${res.skipped}，失败 ${res.failed}',
                          );
                        }
                      }));
                    },
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // ---- 性能关键：所有 O(n) 计算在这里做一次，别放进 itemBuilder ----
    //
    // 之前 _episodeCell 每格都调 lastWatched()（内部遍历全部集数），
    // 1221 集时每帧 150 万次循环，滚动直接卡死。
    // 现在统一提到 build 顶部算一次，再通过参数传给格子。
    final seasons = _getSeasons();
    final current = seasons.where((s) => s.season == _season).toList();
    final eps = current.isEmpty ? <EpisodeMeta>[] : current.first.episodes;
    final last = LibraryStore.I.lastWatched(group.meta.id);
    final next = LibraryStore.I.nextToWatch(group.meta.id);
    final progress = LibraryStore.I.seriesProgress(group.meta.id);
    final currentPath = last?.quarkPath ?? '';
    // 季进度也一次算好，避免 Tab 里每个 chip 各遍历一遍
    final seasonProgressMap = <int, double>{
      for (final s in seasons) s.season: group.seasonProgress(s.season),
    };

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leadingWidth: 58,
        leading: Center(
          child: AppGlassButton(
            onTap: () => Navigator.pop(context),
            icon: Icons.arrow_back_ios_new_rounded,
            size: 36,
            iconSize: 17,
            tooltip: '返回',
          ),
        ),
        title: Text(group.meta.title, style: T2.titleLarge),
        actions: [
          if (!group.meta.isHongguo) ...[
            Center(
              child: AppGlassButton(
                onTap: () => _showBatchCacheSheet(eps, last),
                icon: QuarkCacheService.I.isBatchRunning
                    ? Icons.downloading_rounded
                    : Icons.download_for_offline_outlined,
                size: 34,
                iconSize: 17,
                preset: QuarkCacheService.I.isBatchRunning
                    ? AppGlassPreset.tinted
                    : AppGlassPreset.regular,
                tooltip: '批量离线缓存',
              ),
            ),
            const SizedBox(width: 5),
          ],
          // 网格 / 列表切换
          Center(
            child: AppGlassButton(
              onTap: () => setState(() => _gridMode = !_gridMode),
              icon: _gridMode
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
              size: 34,
              iconSize: 17,
              tooltip: _gridMode ? '列表视图' : '网格视图',
            ),
          ),
          const SizedBox(width: 5),
          Center(
            child: AppGlassButton(
              onTap: _scraping ? null : _quickScrape,
              size: 34,
              tooltip: '刮削海报',
              child: _scraping
                  ? const LoadingDot(size: 15, stroke: 2)
                  : Icon(Icons.auto_awesome, size: 17, color: P.ink),
            ),
          ),
          const SizedBox(width: 5),
          Center(
            child: AppGlassButton(
              onTap: _editDialog,
              icon: Icons.edit_outlined,
              size: 34,
              iconSize: 17,
              tooltip: '编辑信息',
            ),
          ),
          const SizedBox(width: 5),
          Center(
            child: AppGlassButton(
              onTap: _deleteThisSeries,
              icon: Icons.delete_outline,
              size: 34,
              iconSize: 17,
              tooltip: '删除这部剧',
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: SafeArea(
        top: false,
        child: CustomScrollView(
          slivers: [
            // ---- 头部信息 ----
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 0),
                child: AppSquircleCard(
                  radius: P.rCardLg,
                  elevated: true,
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipPath(
                        clipper:
                            ShapeBorderClipper(shape: P.squircle(P.rTile)),
                        child: SizedBox(
                          width: 78,
                          height: 116,
                          child: _Poster(
                            url: group.meta.posterUrl,
                            fallbackText: group.meta.title,
                            fallbackSize: 26,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              group.meta.title,
                              style: t(17, w: FontWeight.w700, color: P.ink),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              [
                                if (group.meta.year.trim().isNotEmpty)
                                  group.meta.year,
                                if (group.seasonCount > 1)
                                  '${group.seasonCount} 季'
                                else
                                  '${group.count} 集',
                                if (group.seasonCount > 1) '共 ${group.count} 集',
                                '${(progress * 100).round()}% 已看',
                              ].join(' · '),
                              style: t(12, color: P.ink3),
                            ),
                            if (group.meta.overview.trim().isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Text(
                                group.meta.overview,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: t(12, color: P.ink2, height: 1.4),
                              ),
                            ],
                            if (group.meta.tags.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final tag in group.meta.tags)
                                    DecoratedBox(
                                      decoration: ShapeDecoration(
                                        color: P.secondaryContainer,
                                        shape: P.squircle(P.rCta),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 9, vertical: 3),
                                        child: Text(
                                          tag,
                                          style: T2.labelSmall.copyWith(
                                              color: P.onSecondaryContainer),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 10),
                            if (last != null || next != null)
                              FilledButton.icon(
                                onPressed: () {
                                  final target = last ?? next!;
                                  double resumeSec =
                                      target.watchedSeconds.toDouble();
                                  for (final h
                                      in AppSession.I.history.reversed) {
                                    final fid = (h['fileId'] ?? '').toString();
                                    final matched =
                                        target.quarkPath.startsWith('hongguo:')
                                            ? (target.vid.isNotEmpty &&
                                                fid == 'hongguo:${target.vid}')
                                            : (fid ==
                                                    'remote:${target.quarkPath}' ||
                                                fid.endsWith(target.quarkPath));
                                    if (matched) {
                                      final p =
                                          (h['progress'] as num?)?.toDouble() ??
                                              0;
                                      if (p > resumeSec) resumeSec = p;
                                      break;
                                    }
                                  }
                                  _play(
                                    context,
                                    target,
                                    target.quarkPath.split('/').last,
                                    resumeSeconds: last != null ? resumeSec : 0,
                                  );
                                },
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size(0, 38),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  shape: P.squircle(P.rCta),
                                ),
                                icon: const Icon(Icons.play_arrow_rounded,
                                    size: 18),
                                label: Text(
                                  last != null
                                      ? '继续看 S${last.season.toString().padLeft(2, '0')}E${last.episode.toString().padLeft(2, '0')}'
                                      : '开始看 S${next!.season.toString().padLeft(2, '0')}E${next.episode.toString().padLeft(2, '0')}',
                                  style: t(12.5,
                                      w: FontWeight.w600, color: P.onPrimary),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ---- 季 Tab（多季才显示）----
            if (seasons.length > 1)
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 52,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding:
                        const EdgeInsets.fromLTRB(P.pageH, 12, P.pageH, 0),
                    itemCount: seasons.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 8),
                    itemBuilder: (_, i) {
                      final s = seasons[i];
                      final active = s.season == _season;
                      final sp = seasonProgressMap[s.season] ?? 0;
                      return AppGlassPill(
                        onTap: () => setState(() => _season = s.season),
                        preset: active
                            ? AppGlassPreset.tinted
                            : AppGlassPreset.pill,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 0),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '第 ${s.season} 季',
                              style: t(13,
                                  w: active
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: active ? P.onPrimary : P.ink2),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              sp >= 0.95 ? '✓' : '${s.episodes.length}',
                              style: t(11,
                                  w: FontWeight.w600,
                                  color: active
                                      ? P.onPrimary.withValues(alpha: 0.78)
                                      : P.ink3),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),

            // ---- 集数标题行 ----
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                    P.pageH, seasons.length > 1 ? 14 : 18, P.pageH, 8),
                child: Row(
                  children: [
                    Text(
                      seasons.length > 1
                          ? '第 $_season 季 · ${eps.length} 集'
                          : '全部集数 · ${eps.length} 集',
                      style: T2.cardTitle,
                    ),
                    const Spacer(),
                    if (seasons.length > 1)
                      Text(
                        '${(group.seasonProgress(_season) * 100).round()}% 已看完',
                        style: T2.caption,
                      ),
                  ],
                ),
              ),
            ),

            // ---- 集列表：网格 / 列表 ----
            if (_gridMode)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 24),
                sliver: SliverGrid(
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 6,
                    crossAxisSpacing: 8,
                    mainAxisSpacing: 8,
                    childAspectRatio: 1.35,
                  ),
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _episodeCell(context, eps[i], currentPath),
                    childCount: eps.length,
                  ),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 24),
                sliver: SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _episodeRow(context, eps[i], currentPath),
                    childCount: eps.length,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 网格形态的单个集号方块（Kazumi 风格）。
  ///
  /// [currentPath] 是"当前正在看的那集"的 quarkPath，由 build 里算一次传进来。
  /// 之前这里每格都调 LibraryStore.lastWatched()，那个方法要遍历全部集数——
  /// 1221 集时每帧就是 150 万次循环，列表滚动会卡死。
  Widget _episodeCell(BuildContext context, EpisodeMeta e, String currentPath) {
    final watched = e.isWatched;
    final inProgress = e.watchProgress > 0 && !watched;
    final isCurrent = currentPath.isNotEmpty && currentPath == e.quarkPath;
    final canQuarkCache = !e.isHongguo && _parseHongguoKey(e.quarkPath) == null;
    final cacheProg =
        canQuarkCache ? QuarkCacheService.I.progressOf(e.quarkPath) : null;
    final cached =
        canQuarkCache && QuarkCacheService.I.isCached(e.quarkPath);
    final Color cellBg;
    final Color textColor;
    if (isCurrent) {
      cellBg = P.primaryContainer;
      textColor = P.onPrimaryContainer;
    } else if (watched) {
      cellBg = P.secondaryContainer.withValues(alpha: 0.65);
      textColor = P.onSecondaryContainer;
    } else {
      cellBg = P.surfaceHigh;
      textColor = P.ink;
    }

    return Material(
      color: cellBg,
      shape: P.squircle(P.rChip),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: P.squircle(P.rChip),
        onTap: () => _play(context, e, e.quarkPath.split('/').last),
        onLongPress: () => _episodeMenu(e, e.quarkPath.split('/').last),
        child: Stack(
          children: [
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    cacheProg != null
                        ? '${(cacheProg * 100).round()}%'
                        : '${e.episode}',
                    style: t(cacheProg != null ? 11.5 : 15,
                        w: FontWeight.w700, color: textColor),
                  ),
                  if (inProgress) ...[
                    const SizedBox(height: 3),
                    SizedBox(
                      width: 22,
                      child: LinearProgressIndicator(
                        value: e.watchProgress,
                        backgroundColor: P.surfaceAlt,
                        valueColor: AlwaysStoppedAnimation<Color>(P.primary),
                        minHeight: 2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (cached && cacheProg == null)
              Positioned(
                top: 4,
                right: 4,
                child: Icon(Icons.download_done_rounded,
                    size: 11, color: P.primary),
              ),
          ],
        ),
      ),
    );
  }

  Widget _episodeRow(BuildContext context, EpisodeMeta e, String currentPath) {
    final name = e.quarkPath.split('/').last;
    // 列表模式下已经在某一季的 Tab 里了，徽标只显示集号就够，
    // 不用再写 S07E01 这种重复信息。
    final label = group.seasonCount > 1
        ? '${e.episode}'
        : 'E${e.episode.toString().padLeft(2, '0')}';
    final watched = e.isWatched;
    final progress = e.watchProgress;
    final isCurrent = currentPath.isNotEmpty && currentPath == e.quarkPath;
    final canQuarkCache = !e.isHongguo && _parseHongguoKey(e.quarkPath) == null;
    final cacheProg =
        canQuarkCache ? QuarkCacheService.I.progressOf(e.quarkPath) : null;
    final cached =
        canQuarkCache && QuarkCacheService.I.isCached(e.quarkPath);
    final Color rowBg = isCurrent
        ? P.primaryContainer.withValues(alpha: 0.45)
        : (watched ? P.surfaceAlt : P.surface);
    final Color badgeBg = isCurrent
        ? P.primaryContainer
        : (watched ? P.secondaryContainer : P.surfaceHigh);
    final Color badgeFg = isCurrent
        ? P.onPrimaryContainer
        : (watched ? P.onSecondaryContainer : P.ink2);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: rowBg,
        shape: P.squircle(P.rTile),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          customBorder: P.squircle(P.rTile),
          onTap: () => _play(context, e, name),
          onLongPress: () => _episodeMenu(e, name),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            child: Row(
              children: [
                DecoratedBox(
                  decoration: ShapeDecoration(
                    color: badgeBg,
                    shape: P.squircle(9),
                  ),
                  child: SizedBox(
                    width: group.seasonCount > 1 ? 36 : 46,
                    height: 28,
                    child: Center(
                      child: Text(
                        label,
                        style: t(11, w: FontWeight.w700, color: badgeFg),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        // 集标题为空就显示「第 N 集」，绝不回退到原始文件名
                        // （文件名里全是 2160p/HEVC/FLAC 之类的技术参数）。
                        e.title.trim().isEmpty
                            ? (e.episode > 0 ? '第 ${e.episode} 集' : name)
                            : e.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t(13,
                            w: (isCurrent || !watched)
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: isCurrent
                                ? P.ink
                                : (watched ? P.ink3 : P.ink)),
                      ),
                      if (progress > 0 && !watched) ...[
                        const SizedBox(height: 3),
                        LinearProgressIndicator(
                          value: progress,
                          backgroundColor: P.surfaceAlt,
                          valueColor: AlwaysStoppedAnimation<Color>(P.primary),
                          minHeight: 2,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (cacheProg != null || cached) ...[
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: P.secondaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      cacheProg != null
                          ? '缓存 ${(cacheProg * 100).round()}%'
                          : '已离线',
                      style: T2.labelSmall.copyWith(
                          color: P.onSecondaryContainer),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                GestureDetector(
                  onTap: () => _episodeMenu(e, name),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(Icons.more_horiz, size: 18, color: P.ink3),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  watched ? Icons.check_circle_outline : Icons.play_arrow_rounded,
                  size: 20,
                  color: watched ? P.primary : P.ink2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 删除当前这部剧（详情页右上角垃圾桶）
  Future<void> _deleteThisSeries() async {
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
              Text('删除「${group.meta.title}」？', style: T2.title2),
              const SizedBox(height: 10),
              Text(
                '会删除这部剧和它的 ${group.count} 集绑定。\n\n'
                '网盘里的文件不会被删，只是从片库移除。',
                style: T2.footnote.copyWith(color: P.ink2, height: 1.5),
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
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (ok != true || !mounted) return;
    await LibraryStore.I.removeSeries(group.meta.id);
    if (!mounted) return;
    widget.onChanged();
    Navigator.pop(context);
  }

  /// 单集操作菜单：编辑季集号/标题、离线缓存、标记已看、从剧里移除
  Future<void> _episodeMenu(EpisodeMeta e, String fileName) async {
    final canQuarkCache = !e.isHongguo && _parseHongguoKey(e.quarkPath) == null;
    final cacheProg =
        canQuarkCache ? QuarkCacheService.I.progressOf(e.quarkPath) : null;
    final cached =
        canQuarkCache && QuarkCacheService.I.isCached(e.quarkPath);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Material(
        color: P.surface,
        shape: P.squircleTop(P.rSheet),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  e.title.trim().isEmpty
                      ? (e.episode > 0 ? '第 ${e.episode} 集' : fileName)
                      : e.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: T2.cardTitle,
                ),
                const SizedBox(height: 4),
                Text(
                  'S${e.season.toString().padLeft(2, '0')}E${e.episode.toString().padLeft(2, '0')} · ${e.quarkPath}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: T2.caption,
                ),
                const SizedBox(height: 16),
                _menuItem(ctx, 'edit', Icons.tune, '修改季集号 / 标题'),
                _menuItem(ctx, 'archive', Icons.forum_outlined, '查看本集弹幕 / 聊天归档'),
                if (canQuarkCache && cacheProg != null)
                  _menuItem(ctx, 'cache_cancel', Icons.cancel_outlined,
                      '取消缓存（${(cacheProg * 100).round()}%）')
                else if (canQuarkCache && cached)
                  _menuItem(ctx, 'cache_delete', Icons.delete_sweep_outlined,
                      '删除本地离线缓存',
                      danger: true)
                else if (canQuarkCache)
                  _menuItem(
                      ctx,
                      'cache_download',
                      Icons.download_for_offline_outlined,
                      '缓存本集到本地（离线/零缓冲）'),
                _menuItem(
                  ctx,
                  'watched_toggle',
                  e.isWatched ? Icons.remove_done : Icons.done_all,
                  e.isWatched ? '标记为未看' : '标记为已看完',
                ),
                _menuItem(ctx, 'retitle', Icons.cleaning_services_outlined,
                    '按文件名重洗所有集标题'),
                _menuItem(ctx, 'normalize_season', Icons.merge_type,
                    '按文件夹归一季号（一部剧一季）'),
                _menuItem(ctx, 'renumber', Icons.format_list_numbered,
                    '按文件夹重编集号（修重复的第一集）'),
                _menuItem(ctx, 'diagnose', Icons.bug_report_outlined, '诊断集号重复'),
                _menuItem(ctx, 'remove', Icons.link_off, '从这部剧里移除',
                    danger: true),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;

    if (action == 'edit') {
      await _editEpisode(e);
    } else if (action == 'archive') {
      final hgParsed = _parseHongguoKey(e.quarkPath);
      final vid = hgParsed != null
          ? (hgParsed.vid.isNotEmpty ? hgParsed.vid : e.vid)
          : e.vid;
      final fid = (e.isHongguo || hgParsed != null) && vid.isNotEmpty
          ? 'hongguo:$vid'
          : 'remote:${AppSession.I.normalizeQuarkPath(e.quarkPath)}';
      await showMediaArchiveSheet(
        context,
        fileId: fid,
        title: '${group.meta.title} · 第${e.episode}集',
      );
    } else if (action == 'cache_download') {
      showToast(context, '开始后台缓存第 ${e.episode} 集…');
      QuarkCacheService.I
          .download(
        quarkPath: e.quarkPath,
        title: '${group.meta.title} · 第${e.episode}集',
      )
          .then((r) {
        if (mounted) {
          showToast(
            context,
            r.ok ? '第 ${e.episode} 集已缓存到本地' : r.message,
          );
        }
      });
    } else if (action == 'cache_cancel') {
      QuarkCacheService.I.cancel(e.quarkPath);
      if (mounted) showToast(context, '已取消缓存');
    } else if (action == 'cache_delete') {
      await QuarkCacheService.I.remove(e.quarkPath);
      if (mounted) showToast(context, '已删除本地离线缓存');
    } else if (action == 'watched_toggle') {
      await LibraryStore.I.markWatched(
        e.quarkPath,
        watchedSeconds: e.isWatched ? 0 : (e.durationSeconds > 0 ? e.durationSeconds : 999999),
        durationSeconds: e.durationSeconds > 0 ? e.durationSeconds : 999999,
      );
      _refresh();
      widget.onChanged();
    } else if (action == 'retitle') {
      final n = await LibraryStore.I.rebuildAllEpisodeTitles();
      _refresh();
      widget.onChanged();
      if (mounted) {
        showToast(context, n > 0 ? '已重洗 $n 条集标题' : '标题已经是干净的');
      }
    } else if (action == 'normalize_season') {
      final n = await LibraryStore.I.normalizeSeasonsByDirectory();
      _refresh();
      widget.onChanged();
      if (mounted) {
        showToast(
          context,
          n > 0 ? '已把 $n 集归到各自文件夹对应的季' : '季号已经是一folder一季了',
        );
      }
    } else if (action == 'renumber') {
      final n = await LibraryStore.I.renumberEpisodesByDirectory();
      _refresh();
      widget.onChanged();
      if (mounted) {
        showToast(
          context,
          n > 0 ? '已按文件夹顺序重编 $n 集' : '集号已经是连续的',
        );
      }
    } else if (action == 'diagnose') {
      final list = LibraryStore.I.diagnoseDuplicateEpisodes();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding:
              const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
          child: AppGlassDialogSurface(
            radius: P.rCardLg,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('集号诊断', style: T2.title2),
                const SizedBox(height: 10),
                Flexible(
                  child: list.isEmpty
                      ? Text('没有重复集号', style: T2.caption)
                      : SingleChildScrollView(
                          child: Text(list.join('\n\n'),
                              style: t(12, color: P.ink, height: 1.5)),
                        ),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: Text('关闭', style: t(14, color: P.primary)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } else if (action == 'remove') {
      await LibraryStore.I.unbindEpisode(e.quarkPath);
      _refresh();
      widget.onChanged();
      if (mounted) showToast(context, '已移除');
    }
  }

  Widget _menuItem(BuildContext ctx, String value, IconData icon, String label,
      {bool danger = false}) {
    final color = danger ? P.destructive : P.ink;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: AppSquircleCard(
        radius: P.rTile,
        color: P.surfaceHigh,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        onTap: () => Navigator.pop(ctx, value),
        child: Row(
          children: [
            Icon(icon, size: 18, color: color),
            const SizedBox(width: 10),
            Text(label, style: t(14, w: FontWeight.w600, color: color)),
          ],
        ),
      ),
    );
  }

  /// 编辑单集的季号/集号/标题
  Future<void> _editEpisode(EpisodeMeta e) async {
    final seasonCtrl = TextEditingController(text: '${e.season}');
    final episodeCtrl = TextEditingController(text: '${e.episode}');
    final titleCtrl = TextEditingController(text: e.title);

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Material(
          color: P.surface,
          shape: P.squircleTop(P.rSheet),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: P.line,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('编辑这一集', style: T2.cardTitle),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                          child: _field(seasonCtrl, '季',
                              keyboard: TextInputType.number)),
                      const SizedBox(width: 10),
                      Expanded(
                          child: _field(episodeCtrl, '集',
                              keyboard: TextInputType.number)),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _field(titleCtrl, '这一集的标题'),
                  const SizedBox(height: 16),
                  PillButton(
                    expand: true,
                    height: 48,
                    label: '保存',
                    onTap: () async {
                      await LibraryStore.I.bindEpisode(
                        quarkPath: e.quarkPath,
                        seriesId: e.seriesId,
                        season:
                            int.tryParse(seasonCtrl.text.trim()) ?? e.season,
                        episode:
                            int.tryParse(episodeCtrl.text.trim()) ?? e.episode,
                        title: titleCtrl.text.trim(),
                        durationSeconds: e.durationSeconds,
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    seasonCtrl.dispose();
    episodeCtrl.dispose();
    titleCtrl.dispose();

    if (ok == true && mounted) {
      _refresh();
      widget.onChanged();
    }
  }

  // ============================================================
  //  一键刮削（详情页右上角）
  // ============================================================
  /// 直接拿当前剧名去搜，命中多条时让用户选。
  ///
  /// 不用进编辑弹窗——那样要「点编辑 → 点刮削 → 点选 → 点保存」四步，
  /// 用户很容易在中途退出导致白刮。
  Future<void> _quickScrape() async {
    if (!Scraper.tmdbReady && Scraper.tmdbApiKey.trim().isEmpty) {
      showToast(context, '先去「设置 → 片库刮削」填 TMDB API Key');
      return;
    }
    setState(() => _scraping = true);
    final kw = group.meta.title.trim();
    Log.i('scrape', '刮削「$kw」开始');
    List<ScrapeResult> list = [];
    try {
      list = await Scraper.searchAll(kw);
      Log.i('scrape', '刮削「$kw」返回 ${list.length} 条');
      for (var i = 0; i < list.length && i < 5; i++) {
        final r = list[i];
        Log.i('scrape', '  [$i] ${r.title} (${r.year}) 海报=${r.posterUrl.isEmpty ? "无" : "有"} 来源=${r.source}');
      }
    } catch (e) {
      Log.i('scrape', '刮削「$kw」异常: $e');
    } finally {
      if (mounted) setState(() => _scraping = false);
    }
    if (!mounted) return;
    if (list.isEmpty) {
      showToast(context, '没搜到「$kw」，试试改个剧名');
      return;
    }
    // 只有一条就直接用，多条让用户挑
    if (list.length == 1) {
      await _applyScrape(list.first);
      return;
    }
    _pickScrape(list, (r) => _applyScrape(r));
  }

  /// 把刮削结果写回剧信息
  Future<void> _applyScrape(ScrapeResult r) async {
    Log.i('scrape', '选中刮削结果: ${r.title} (${r.year}) poster=${r.posterUrl.isEmpty ? "无" : r.posterUrl.substring(0, r.posterUrl.length.clamp(0, 80))}');
    final newId = await LibraryStore.I.updateSeriesInfo(
      group.meta.id,
      // 用刮削到的正式片名替换掉文件名式的脏标题
      title: r.title.trim().isNotEmpty ? r.title.trim() : group.meta.title,
      year: r.year,
      posterUrl: r.posterUrl,
      overview: r.overview,
      // 豆瓣结果常常没海报，不能让空值把已有海报抹掉
      keepExisting: true,
    );
    // id 可能变了（剧名/年份变了），记录下来
    _currentId = newId;
    if (!mounted) return;
    _refresh();
    widget.onChanged();
    final updated = LibraryStore.I.groups()
        .where((g) => g.meta.id == _currentId)
        .firstOrNull;
    final hasPoster = updated?.meta.posterUrl.trim().isNotEmpty == true;
    final newTitle = updated?.meta.title ?? '';
    Log.i('scrape', '刮削写入: 剧名=$newTitle 海报=${hasPoster ? "有" : "无"} id=$_currentId');
    showToast(
      context,
      hasPoster
          ? '已更新：$newTitle'
          : '已更新：$newTitle（这条没有海报）',
    );
  }

  // ============================================================
  //  编辑剧信息 + 重新刮削
  // ============================================================
  Future<void> _editDialog() async {
    final titleCtrl = TextEditingController(text: group.meta.title);
    final yearCtrl = TextEditingController(text: group.meta.year);
    final posterCtrl = TextEditingController(text: group.meta.posterUrl);
    final overviewCtrl = TextEditingController(text: group.meta.overview);
    final tagCtrl = TextEditingController();
    final editedTags = List<String>.from(group.meta.tags);
    const presetTags = ['国漫', '日漫', '电影', '短剧', '下饭', '二刷', '悬疑', '喜剧', '恋爱', '科幻'];

    var scraping = false;
    String scrapeMsg = '';

    void addTagsFromInput() {
      final raw = tagCtrl.text.trim();
      if (raw.isEmpty) return;
      for (final part in raw.split(RegExp(r'[,，、\s]+'))) {
        final tg = part.trim();
        if (tg.isEmpty) continue;
        final clipped = tg.length > 12 ? tg.substring(0, 12) : tg;
        if (!editedTags.contains(clipped)) editedTags.add(clipped);
      }
      tagCtrl.clear();
    }

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
        child: Material(
          color: P.surface,
          shape: P.squircleTop(P.rSheet),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
              child: StatefulBuilder(
                builder: (ctx2, setSheet) {
                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 38,
                            height: 4,
                            decoration: BoxDecoration(
                              color: P.line,
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text('编辑剧信息', style: T2.cardTitle),
                        const SizedBox(height: 14),
                        _field(titleCtrl, '剧名'),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(child: _field(yearCtrl, '年份')),
                            const SizedBox(width: 10),
                            Expanded(child: _field(posterCtrl, '海报 URL')),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _field(overviewCtrl, '简介', maxLines: 3),
                        const SizedBox(height: 12),
                        Text('标签',
                            style: t(12.5, w: FontWeight.w600, color: P.ink2)),
                        const SizedBox(height: 8),
                        if (editedTags.isNotEmpty) ...[
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final tg in editedTags)
                                Material(
                                  color: P.primaryContainer,
                                  shape: P.squircle(P.rCta),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    customBorder: P.squircle(P.rCta),
                                    onTap: () =>
                                        setSheet(() => editedTags.remove(tg)),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(tg,
                                              style: t(12,
                                                  w: FontWeight.w600,
                                                  color: P.onPrimaryContainer)),
                                          const SizedBox(width: 4),
                                          Icon(Icons.close,
                                              size: 13,
                                              color: P.onPrimaryContainer),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),
                        ],
                        Row(
                          children: [
                            Expanded(
                                child: _field(tagCtrl, '自定义标签（如 下饭 / 二刷）')),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () => setSheet(addTagsFromInput),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                shape: P.squircle(P.rCta),
                              ),
                              child: const Text('添加'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final tg in presetTags)
                              Builder(builder: (_) {
                                final active = editedTags.contains(tg);
                                return Material(
                                  color: active
                                      ? P.primaryContainer
                                      : P.surfaceHigh,
                                  shape: P.squircle(P.rCta),
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    customBorder: P.squircle(P.rCta),
                                    onTap: () => setSheet(() {
                                      if (active) {
                                        editedTags.remove(tg);
                                      } else {
                                        editedTags.add(tg);
                                      }
                                    }),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 5),
                                      child: Text(
                                        tg,
                                        style: t(
                                          11.5,
                                          w: active
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: active
                                              ? P.onPrimaryContainer
                                              : P.ink2,
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // 重新刮削
                        AppSquircleCard(
                          radius: P.rBlock,
                          color: P.surfaceHigh,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          onTap: scraping
                              ? null
                              : () async {
                                  final kw = titleCtrl.text.trim();
                                  if (kw.isEmpty) {
                                    showToast(context, '先填剧名再刮削');
                                    return;
                                  }
                                  setSheet(() {
                                    scraping = true;
                                    scrapeMsg = '正在搜索…';
                                  });
                                  final list = await Scraper.searchAll(kw);
                                  if (!mounted) return;
                                  setSheet(() {
                                    scraping = false;
                                    if (list.isEmpty) {
                                      scrapeMsg = '没搜到结果';
                                    } else {
                                      scrapeMsg = '搜到 ${list.length} 条，点选替换';
                                    }
                                  });
                                  if (list.isNotEmpty && mounted) {
                                    _pickScrape(list, (r) {
                                      setSheet(() {
                                        if (r.posterUrl.isNotEmpty) {
                                          posterCtrl.text = r.posterUrl;
                                        }
                                        if (r.overview.isNotEmpty) {
                                          overviewCtrl.text = r.overview;
                                        }
                                        if (r.year.isNotEmpty) {
                                          yearCtrl.text = r.year;
                                        }
                                        if (r.title.isNotEmpty) {
                                          titleCtrl.text = r.title;
                                        }
                                        scrapeMsg =
                                            '已选《${r.title}》(${r.source == 'bangumi' ? 'Bangumi' : '豆瓣'})';
                                      });
                                    });
                                  }
                                },
                          child: Row(
                            children: [
                              if (scraping)
                                const LoadingDot(size: 14, stroke: 2)
                              else
                                Icon(Icons.auto_awesome,
                                    size: 15, color: P.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  scrapeMsg.isEmpty
                                      ? '联网刮削（豆瓣 + Bangumi）'
                                      : scrapeMsg,
                                  style: t(12.5,
                                      w: FontWeight.w600,
                                      color: scrapeMsg.isEmpty
                                          ? P.ink2
                                          : P.primary),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        PillButton(
                          expand: true,
                          height: 48,
                          label: '保存',
                          onTap: () async {
                            final nextTitle = titleCtrl.text.trim();
                            if (nextTitle.isEmpty) {
                              showToast(context, '剧名不能为空');
                              return;
                            }
                            addTagsFromInput();
                            final newId = await LibraryStore.I.updateSeriesInfo(
                              group.meta.id,
                              title: nextTitle,
                              year: yearCtrl.text.trim(),
                              posterUrl: posterCtrl.text.trim(),
                              overview: overviewCtrl.text.trim(),
                              tags: editedTags,
                            );
                            // id 可能变了（改了剧名/年份），记录下来供 _refresh 用
                            _currentId = newId;
                            if (ctx.mounted) Navigator.pop(ctx, true);
                          },
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );

    titleCtrl.dispose();
    yearCtrl.dispose();
    posterCtrl.dispose();
    overviewCtrl.dispose();
    tagCtrl.dispose();

    if (ok == true && mounted) {
      _refresh();
      widget.onChanged();
      showToast(context, '已保存');
    }
  }

  /// 刮削结果选择面板
  void _pickScrape(
      List<ScrapeResult> list, void Function(ScrapeResult) onPick) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: P.surface,
        shape: P.squircleTop(P.rSheet),
        clipBehavior: Clip.antiAlias,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: P.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Text('选择匹配的条目', style: T2.cardTitle),
                const SizedBox(height: 10),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: list.length,
                    itemBuilder: (_, i) {
                      final r = list[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: AppSquircleCard(
                          radius: P.rTile,
                          color: P.surfaceHigh,
                          padding: const EdgeInsets.all(10),
                          onTap: () {
                            Navigator.pop(ctx);
                            onPick(r);
                          },
                          child: Row(
                            children: [
                              ClipPath(
                                clipper: ShapeBorderClipper(
                                    shape: P.squircle(10)),
                                child: Container(
                                  width: 40,
                                  height: 58,
                                  color: P.surfaceAlt,
                                  child: r.posterUrl.isEmpty
                                      ? Icon(Icons.movie_outlined,
                                          size: 18, color: P.ink3)
                                      : _Poster(
                                          url: r.posterUrl,
                                          fallbackText: r.title,
                                          fallbackSize: 16,
                                        ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: t(13.5,
                                          w: FontWeight.w700, color: P.ink),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      [
                                        r.source == 'bangumi'
                                            ? 'Bangumi'
                                            : '豆瓣',
                                        if (r.year.isNotEmpty) r.year,
                                      ].join(' · '),
                                      style: t(11, color: P.ink3),
                                    ),
                                    if (r.overview.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        r.overview,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            t(11, color: P.ink2, height: 1.3),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController c, String hint,
      {int maxLines = 1, TextInputType? keyboard}) {
    return TextField(
      controller: c,
      maxLines: maxLines,
      keyboardType: keyboard,
      style: t(13.5, color: P.ink),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: t(13.5, color: P.ink3),
        isDense: true,
        filled: true,
        fillColor: P.surfaceHighest,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(P.rField),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(P.rField),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(P.rField),
          borderSide: BorderSide(color: P.primary, width: 1.6),
        ),
      ),
    );
  }

  /// 解析红果的 quarkPath：`hongguo:<seriesId>/<vid>`
  ///
  /// 为什么不用 e.source 字段：老数据（3.0.0 之前收藏的）没有 source，
  /// 只有 quarkPath 里带 `hongguo:` 前缀。直接看前缀最可靠。
  ({String seriesId, String vid})? _parseHongguoKey(String key) {
    if (!key.startsWith('hongguo:')) return null;
    final rest = key.substring('hongguo:'.length);
    final slash = rest.indexOf('/');
    if (slash <= 0) return (seriesId: rest, vid: '');
    return (
      seriesId: rest.substring(0, slash),
      vid: rest.substring(slash + 1),
    );
  }

  /// 正在播放中的那一集（防重入）。
  ///
  /// 为什么需要：`_play` 里有两次 await（markWatched + playRemote），
  /// 期间用户连点、或列表重建导致的重复点击都会再进来一次。
  /// 每次进来都调 playRemote，服务端就生成一个新的 remote:<uuid>，
  /// 房间页收到多个不同的 fileId，于是同一集被 load 三四遍
  /// （日志实测：13:26:26.152 和 26.592 两次，fileId 分别是
  ///  b8facf6b 和 ee8124c4，seq 都是 1 说明是两个独立实例在播）。
  String _playingKey = '';
  DateTime? _playingAt;
  bool _playInFlight = false;

  Future<void> _play(
      BuildContext context, EpisodeMeta e, String fileName,
      {double resumeSeconds = 0}) async {
    if (_playInFlight) {
      Log.i('library', '忽略并发点击（上一条正在发起）${e.quarkPath.split('/').last}');
      return;
    }
    final s = AppSession.I;
    final messenger = ScaffoldMessenger.of(context);

    // 防重入：同一集在 2 秒内只允许发起一次
    final now = DateTime.now();
    if (_playingKey == e.quarkPath &&
        _playingAt != null &&
        now.difference(_playingAt!) < const Duration(seconds: 2)) {
      Log.i('library', '忽略重复点击 ${e.quarkPath.split('/').last}');
      return;
    }
    _playingKey = e.quarkPath;
    _playingAt = now;
    _playInFlight = true;

    try {
      // 记一下"最近观看"，片库排序和「继续看」都靠这个
      await LibraryStore.I
          .markWatched(e.quarkPath, watchedSeconds: e.watchedSeconds);

      // ---- 红果：走虚拟地址 + 各自本地解密 ----
      //
      // 红果的 quarkPath 是 `hongguo:<sid>/<vid>`，OpenList 不认识它，
      // 拿去做 play-remote 会被服务端转成「问 OpenList 要直链」→ 报
      // 「取不到播放直链，请检查 OpenList 是否在线」（用户反馈的问题）。
      //
      // 判定不依赖 e.source 字段（老数据可能没存），直接看 quarkPath 前缀。
      final hgParsed = _parseHongguoKey(e.quarkPath);
      if (hgParsed != null) {
        final sid = hgParsed.seriesId;
        final vid = hgParsed.vid.isNotEmpty ? hgParsed.vid : e.vid;
        if (vid.isNotEmpty) {
          // 从片库找这部剧（拿标题和全部集）
          SeriesGroup? hgGroup;
          for (final g in LibraryStore.I.groups()) {
            if (g.meta.id == e.seriesId || g.meta.sourceId == sid) {
              hgGroup = g;
              break;
            }
          }
          final title = hgGroup?.meta.title ?? fileName;
          final fake = HongguoApi.fakeUrl(sid, vid);
          Log.i('library', '红果播放 sid=$sid vid=$vid title=$title');
          final resp = await s.playRemote(
            url: fake,
            name: '$title 第${e.episode}集',
          );
          if (!mounted) return;
          if (resp['success'] != true) {
            final detail = (resp['error'] ?? resp['message'] ?? '').toString();
            messenger.showSnackBar(SnackBar(
              content: Text(detail.isNotEmpty ? detail : '播放失败',
                  style: t(13, w: FontWeight.w600, color: Colors.white)),
              backgroundColor: const Color(0xFF8B1A1A),
              behavior: SnackBarBehavior.floating,
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              shape:
                  RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              duration: const Duration(seconds: 5),
            ));
            Log.i('library', '红果 play-remote 失败 resp=$resp');
            return;
          }
          // 预取后面几集（只解密，不上传）
          if (hgGroup != null) {
            HongguoPrefetch.I.schedule(
              seriesTitle: hgGroup.meta.title,
              seriesId: sid,
              episodes: [...hgGroup.episodes]
                ..sort((a, b) => a.episode.compareTo(b.episode)),
              currentEpisode: e.episode,
            );
          }
          if (!mounted) return;
          Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => RoomScreen(
              entry: 'library-hg',
              resumeSeconds: resumeSeconds,
              resumeKey: 'hongguo:$vid',
            ),
          ));
          return;
        }
      }

      // 关键改动：**不在客户端换直链**。
      //
      // OpenList 跑在 NAS 上，服务端用 localhost 直连就能拿到新鲜直链。
      // 以前是每台手机各自去连 OpenList：
      //   ① 对方手机不在同一网络就连不上；
      //   ② 账号密码得每台手机各填一遍；
      //   ③ 手机换出来的链接经常被判成「内网地址」而拒绝入库。
      //
      // 现在只把 quarkPath + 播放列表发过去，服务端负责换链并广播给所有人。
      final playlist = group.episodes
          .map((it) => {
                'quarkPath': it.quarkPath,
                'name': it.quarkPath.split('/').last,
                'season': it.season,
                'episode': it.episode,
              })
          .toList();

      // 必须把当前集在 playlist 里的下标一起传。
      //
      // 服务端收到 play-remote 时自己算 index = playlist.findIndex(路径全等)，
      // 算不出来（路径前缀有差异）就得到 -1，再被 Math.max(0,-1) 夹成 0 →
      // 房间状态里的 index 指向第 1 集，片库面板据此判季 = 第 1 季。
      // 这就是「播第十季，播放页片库显示第一季」的根因。
      final curIdx =
          playlist.indexWhere((m) => m['quarkPath'] == e.quarkPath);

      final resp = await s.playRemote(
        quarkPath: e.quarkPath,
        name: fileName,
        playlist: playlist,
        index: curIdx,
      );

      if (!mounted) return;
      if (resp['success'] != true) {
        // 错误信息可能在 error 或 message 里（_ack 超时用的是 message），
        // 之前只读 error，导致真实原因被吞成「播放失败」。
        final detail = (resp['error'] ?? resp['message'] ?? '').toString();
        final code = (resp['code'] ?? '').toString();
        final why = detail.isNotEmpty
            ? detail
            : (code.isNotEmpty ? '服务端返回 $code' : '播放失败（无详细信息）');
        messenger.showSnackBar(SnackBar(
          content: Text(
            why,
            style: t(13, w: FontWeight.w600, color: Colors.white),
          ),
          backgroundColor: const Color(0xFF8B1A1A),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          duration: const Duration(seconds: 5),
        ));
        // 落到日志里，方便排查
        Log.i('library', 'play-remote 失败 code=$code detail=$detail resp=$resp');
        return;
      }

      // 服务端已经广播了 remote-playback，进房间就能看到画面
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => RoomScreen(
          entry: 'library-quark',
          resumeSeconds: resumeSeconds,
          resumeKey: 'remote:${e.quarkPath}',
        ),
      ));
    } finally {
      _playInFlight = false;
    }
  }
}