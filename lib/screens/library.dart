import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../hongguo_api.dart';
import '../hongguo_prefetch.dart';
import '../library_meta.dart';
import '../library_home.dart';
import '../library_work_info.dart';
import '../player/playback_clock.dart';
import '../library_sources.dart';
import '../library_sources_session.dart';
import '../source_v2.dart';
import '../source_provider.dart';
import '../source_v2_session.dart';
import '../log.dart';
import '../quark_cache.dart';
import '../scraper.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'media_archive.dart';
import 'library_settings.dart';
import 'library_collections.dart';
import 'quickwin_routes.dart';
import 'room.dart';
import 'source_hub.dart';
import 'source_discovery.dart';

part 'library_room_detail.dart';
part 'library_browse.dart';
part 'library_resume.dart';
part 'library_local_lists.dart';

/// 统一的海报加载组件：磁盘缓存 + 豆瓣/夸克防盗链头。
///
/// 用 CachedNetworkImage 而不是 Image.network：
///   - Image.network 只有内存缓存（Flutter ImageCache），App 退出就没了，
///     每次冷启动进片库都要把所有海报重新下载一遍。
///   - CachedNetworkImage 把图写到磁盘缓存目录，断网也能显示，
///     滚动列表不再反复发请求。
class _Poster extends StatelessWidget {
  const _Poster({required this.url, required this.fallbackText});

  final String url;
  final String fallbackText;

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

  Widget _fallback() => _TitlePoster(fallbackText);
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

/// 片库海报墙：只显示已经绑定过剧集信息的云盘文件。
///
/// 对照 Emby/Kazumi 的形态——海报网格 + 点进去看集列表，
/// 但数据来源不是公网刮削，而是本机的 LibraryStore 绑定记录。
/// 没绑定的文件不会出现在这里（「只显示识别出来的」）。
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.initialGroups,
    this.initialSection,
    this.sources,
  });
  final String? initialSection;
  final LibrarySources? sources;
  @visibleForTesting
  final List<SeriesGroup>? initialGroups;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with _LibraryBrowseBehavior {
  @override
  Future<void> _onMoreAction(String v) async {
    if (v == 'live') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => const MediaSourceCategoryScreen(
            category: MediaSourceCategory.live,
          ),
        ),
      );
      return;
    }
    if (v == 'clear') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 28,
            vertical: 24,
          ),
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
                      child: Text(
                        '取消',
                        style: T2.subheadline.copyWith(color: P.ink2),
                      ),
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
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 28,
            vertical: 24,
          ),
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
                    child: Text(
                      '知道了',
                      style: t(13.5, w: FontWeight.w700, color: P.primary),
                    ),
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
    Log.i(
      'diag',
      '直链=${url.isEmpty ? "(失败) ${s.quarkLastError}" : url.substring(0, url.length.clamp(0, 100))}',
    );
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
                  child: Text(
                    '知道了',
                    style: t(13.5, w: FontWeight.w700, color: P.primary),
                  ),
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
        '动漫',
        '动画',
        '电影',
        '电视剧',
        '剧集',
        '番剧',
        '视频',
        'video',
        'Video',
        '影视',
        '资源',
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

  @override
  Future<void> _openAuthorized(SourceResource resource) async {
    final model = _sources!;
    if (!model.containsResource(resource)) return;
    final scope = model.source.scopeIdentity;
    FocusScope.of(context).unfocus();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _RoomWorkDetail(
          model: model,
          resource: resource,
          scope: scope,
          lookup: () => _network ??= NetworkLookup(model.source),
        ),
      ),
    );
  }

  @override
  void _openSeries(SeriesGroup g) {
    final epoch = _epoch;
    final entry = _LibraryEntry(
      id: 'local:${g.meta.id}',
      title: g.meta.title,
      local: g,
    );
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => _SeriesDetailScreen(
              group: g,
              onChanged: _load,
              stillCurrent: () => mounted && epoch == _epoch,
              isFavorite: () => _favorite(entry),
              onFavorite: () async =>
                  _setFavorite(entry, !_favorite(entry), epoch),
            ),
          ),
        )
        .then((_) => _load());
  }
}

/// 历史入口只定位对应季和单集，不触发播放或改变最近观看位置。
Widget historySeriesDetail(
  SeriesGroup group,
  EpisodeMeta? episode,
  String progress, {
  required bool Function() stillCurrent,
}) => _SeriesDetailScreen(
  group: group,
  onChanged: () async {},
  historyEpisode: episode,
  historyProgress: progress,
  stillCurrent: stillCurrent,
);

/// 单个剧的集列表
class _SeriesDetailScreen extends StatefulWidget {
  const _SeriesDetailScreen({
    required this.group,
    required this.onChanged,
    this.historyEpisode,
    this.historyProgress,
    this.stillCurrent,
    this.isFavorite,
    this.onFavorite,
  });

  final SeriesGroup group;
  final Future<void> Function() onChanged;
  final EpisodeMeta? historyEpisode;
  final String? historyProgress;
  final bool Function()? stillCurrent;
  final bool Function()? isFavorite;
  final Future<bool> Function()? onFavorite;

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
    final key =
        '${group.episodes.length}|'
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
    _season = widget.historyEpisode?.season ?? _defaultSeason();
    QuarkCacheService.I.addListener(_onCacheChanged);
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

  // 历史缓存实现保留，一期没有调用入口。
  // ignore: unused_element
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
                    title: Text(
                      '停止批量缓存',
                      style: t(14, w: FontWeight.w700, color: P.danger),
                    ),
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
                      leading: Icon(
                        Icons.playlist_add_check_rounded,
                        color: P.primary,
                      ),
                      title: Text(
                        '缓存接下来 ${next5.length} 集',
                        style: t(14, w: FontWeight.w700, color: P.ink),
                      ),
                      subtitle: Text(
                        next5.map((e) => '第${e.episode}集').join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.caption,
                      ),
                      onTap: () {
                        Navigator.pop(ctx);
                        showToast(context, '开始后台批量缓存 ${next5.length} 集…');
                        unawaited(
                          qc
                              .downloadBatch([
                                for (final e in next5)
                                  (
                                    quarkPath: e.quarkPath,
                                    title:
                                        '${group.meta.title} · 第${e.episode}集',
                                  ),
                              ])
                              .then((res) {
                                if (mounted) {
                                  showToast(
                                    context,
                                    '批量缓存完成：成功 ${res.done}，跳过 ${res.skipped}，失败 ${res.failed}',
                                  );
                                }
                              }),
                        );
                      },
                    ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      Icons.download_for_offline_outlined,
                      color: P.primary,
                    ),
                    title: Text(
                      '缓存本季全部未缓存（${uncachedAll.length} 集）',
                      style: t(14, w: FontWeight.w700, color: P.ink),
                    ),
                    subtitle: Text('按集数顺序下载到应用私有存储', style: T2.caption),
                    onTap: () {
                      Navigator.pop(ctx);
                      showToast(context, '开始后台缓存本季 ${uncachedAll.length} 集…');
                      unawaited(
                        qc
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
                            }),
                      );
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

    final seconds = group.latest?.durationSeconds ?? 0;
    final facts = WorkInfo(
      year: RegExp(r'^\d{4}').stringMatch(group.meta.year.trim()) ?? '',
      summary: group.meta.isMovie
          ? (seconds > 0 && seconds != 999999
                ? filmRuntime((seconds / 60).round())
                : '电影')
          : [
              if (group.seasonCount > 1) '${group.seasonCount} 季',
              '共 ${group.count} 集',
            ].join(' · '),
      overview: group.meta.overview,
      aliases: group.meta.aliases,
    );
    final currentPath =
        widget.historyEpisode?.quarkPath ?? last?.quarkPath ?? '';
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
          if (widget.onFavorite != null)
            IconButton(
              tooltip: widget.isFavorite?.call() == true ? '取消收藏' : '加入收藏',
              icon: Icon(
                widget.isFavorite?.call() == true
                    ? Icons.favorite
                    : Icons.favorite_border,
              ),
              onPressed: () async {
                final ok = await widget.onFavorite!();
                if (!mounted || !context.mounted) return;
                setState(() {});
                if (!ok) showToast(context, '收藏保存失败，请重试');
              },
            ),
          IconButton(
            tooltip: '分享片名',
            icon: const Icon(Icons.ios_share),
            onPressed: () => shareWorkTitle(context, group.meta.title),
          ),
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
                child: _LocalDetailSurface(
                  posterUrl: group.meta.posterUrl,
                  title: group.meta.title,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipPath(
                        clipper: ShapeBorderClipper(shape: P.squircle(P.rTile)),
                        child: SizedBox(
                          width: 78,
                          height: 116,
                          child: _Poster(
                            url: group.meta.posterUrl,
                            fallbackText: group.meta.title,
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
                            if (widget.historyProgress != null)
                              Text(widget.historyProgress!, style: T2.caption),
                            WorkSummary(
                              info: facts,
                              listen: widget.stillCurrent == null
                                  ? null
                                  : AppSession.I,
                              allowed: widget.stillCurrent,
                            ),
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
                                          horizontal: 9,
                                          vertical: 3,
                                        ),
                                        child: Text(
                                          tag,
                                          style: T2.labelSmall.copyWith(
                                            color: P.onSecondaryContainer,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                            const SizedBox(height: 10),
                            Text(
                              group.meta.isHongguo
                                  ? '一起看：授权同步尚未接入，收藏保留'
                                  : '一起看：房间网盘与选片投票尚未接入',
                              style: T2.caption,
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
                    padding: const EdgeInsets.fromLTRB(P.pageH, 12, P.pageH, 0),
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
                          horizontal: 14,
                          vertical: 0,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '第 ${s.season} 季',
                              style: t(
                                13,
                                w: active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? P.onPrimary : P.ink2,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              sp >= 0.95 ? '✓' : '${s.episodes.length}',
                              style: t(
                                11,
                                w: FontWeight.w600,
                                color: active
                                    ? P.onPrimary.withValues(alpha: 0.78)
                                    : P.ink3,
                              ),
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
                  P.pageH,
                  seasons.length > 1 ? 14 : 18,
                  P.pageH,
                  8,
                ),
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
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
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
    final cacheProg = canQuarkCache
        ? QuarkCacheService.I.progressOf(e.quarkPath)
        : null;
    final cached = canQuarkCache && QuarkCacheService.I.isCached(e.quarkPath);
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
        onTap: null,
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
                    style: t(
                      cacheProg != null ? 11.5 : 15,
                      w: FontWeight.w700,
                      color: textColor,
                    ),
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
                child: Icon(
                  Icons.download_done_rounded,
                  size: 11,
                  color: P.primary,
                ),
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
    final cacheProg = canQuarkCache
        ? QuarkCacheService.I.progressOf(e.quarkPath)
        : null;
    final cached = canQuarkCache && QuarkCacheService.I.isCached(e.quarkPath);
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
          onTap: null,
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
                        style: t(
                          13,
                          w: (isCurrent || !watched)
                              ? FontWeight.w600
                              : FontWeight.w400,
                          color: isCurrent ? P.ink : (watched ? P.ink3 : P.ink),
                        ),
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
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: P.secondaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      cacheProg != null
                          ? '缓存 ${(cacheProg * 100).round()}%'
                          : '已离线',
                      style: T2.labelSmall.copyWith(
                        color: P.onSecondaryContainer,
                      ),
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
                  watched
                      ? Icons.check_circle_outline
                      : Icons.play_arrow_rounded,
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
                    child: Text(
                      '取消',
                      style: T2.subheadline.copyWith(color: P.ink2),
                    ),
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
                _menuItem(
                  ctx,
                  'archive',
                  Icons.forum_outlined,
                  '查看本集弹幕 / 聊天归档',
                ),
                _menuItem(
                  ctx,
                  'watched_toggle',
                  e.isWatched ? Icons.remove_done : Icons.done_all,
                  e.isWatched ? '标记为未看' : '标记为已看完',
                ),
                _menuItem(
                  ctx,
                  'retitle',
                  Icons.cleaning_services_outlined,
                  '按文件名重洗所有集标题',
                ),
                _menuItem(
                  ctx,
                  'normalize_season',
                  Icons.merge_type,
                  '按文件夹归一季号（一部剧一季）',
                ),
                _menuItem(
                  ctx,
                  'renumber',
                  Icons.format_list_numbered,
                  '按文件夹重编集号（修重复的第一集）',
                ),
                _menuItem(ctx, 'diagnose', Icons.bug_report_outlined, '诊断集号重复'),
                _menuItem(
                  ctx,
                  'remove',
                  Icons.link_off,
                  '从这部剧里移除',
                  danger: true,
                ),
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
              showToast(context, r.ok ? '第 ${e.episode} 集已缓存到本地' : r.message);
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
        watchedSeconds: e.isWatched
            ? 0
            : (e.durationSeconds > 0 ? e.durationSeconds : 999999),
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
        showToast(context, n > 0 ? '已把 $n 集归到各自文件夹对应的季' : '季号已经是一folder一季了');
      }
    } else if (action == 'renumber') {
      final n = await LibraryStore.I.renumberEpisodesByDirectory();
      _refresh();
      widget.onChanged();
      if (mounted) {
        showToast(context, n > 0 ? '已按文件夹顺序重编 $n 集' : '集号已经是连续的');
      }
    } else if (action == 'diagnose') {
      final list = LibraryStore.I.diagnoseDuplicateEpisodes();
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 28,
            vertical: 24,
          ),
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
                          child: Text(
                            list.join('\n\n'),
                            style: t(12, color: P.ink, height: 1.5),
                          ),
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

  Widget _menuItem(
    BuildContext ctx,
    String value,
    IconData icon,
    String label, {
    bool danger = false,
  }) {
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
            Text(
              label,
              style: t(14, w: FontWeight.w600, color: color),
            ),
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
                        child: _field(
                          seasonCtrl,
                          '季',
                          keyboard: TextInputType.number,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _field(
                          episodeCtrl,
                          '集',
                          keyboard: TextInputType.number,
                        ),
                      ),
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
        Log.i(
          'scrape',
          '  [$i] ${r.title} (${r.year}) 海报=${r.posterUrl.isEmpty ? "无" : "有"} 来源=${r.source}',
        );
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
    Log.i(
      'scrape',
      '选中刮削结果: ${r.title} (${r.year}) poster=${r.posterUrl.isEmpty ? "无" : r.posterUrl.substring(0, r.posterUrl.length.clamp(0, 80))}',
    );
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
    final updated = LibraryStore.I
        .groups()
        .where((g) => g.meta.id == _currentId)
        .firstOrNull;
    final hasPoster = updated?.meta.posterUrl.trim().isNotEmpty == true;
    final newTitle = updated?.meta.title ?? '';
    Log.i(
      'scrape',
      '刮削写入: 剧名=$newTitle 海报=${hasPoster ? "有" : "无"} id=$_currentId',
    );
    showToast(context, hasPoster ? '已更新：$newTitle' : '已更新：$newTitle（这条没有海报）');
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
    const presetTags = [
      '国漫',
      '日漫',
      '电影',
      '短剧',
      '下饭',
      '二刷',
      '悬疑',
      '喜剧',
      '恋爱',
      '科幻',
    ];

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
                        Text(
                          '标签',
                          style: t(12.5, w: FontWeight.w600, color: P.ink2),
                        ),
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
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            tg,
                                            style: t(
                                              12,
                                              w: FontWeight.w600,
                                              color: P.onPrimaryContainer,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Icon(
                                            Icons.close,
                                            size: 13,
                                            color: P.onPrimaryContainer,
                                          ),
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
                              child: _field(tagCtrl, '自定义标签（如 下饭 / 二刷）'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton.tonal(
                              onPressed: () => setSheet(addTagsFromInput),
                              style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 42),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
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
                              Builder(
                                builder: (_) {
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
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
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
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        // 重新刮削
                        AppSquircleCard(
                          radius: P.rBlock,
                          color: P.surfaceHigh,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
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
                                Icon(
                                  Icons.auto_awesome,
                                  size: 15,
                                  color: P.primary,
                                ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  scrapeMsg.isEmpty
                                      ? '联网刮削（豆瓣 + Bangumi）'
                                      : scrapeMsg,
                                  style: t(
                                    12.5,
                                    w: FontWeight.w600,
                                    color: scrapeMsg.isEmpty
                                        ? P.ink2
                                        : P.primary,
                                  ),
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
    List<ScrapeResult> list,
    void Function(ScrapeResult) onPick,
  ) {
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
                                  shape: P.squircle(10),
                                ),
                                child: Container(
                                  width: 40,
                                  height: 58,
                                  color: P.surfaceAlt,
                                  child: r.posterUrl.isEmpty
                                      ? Icon(
                                          Icons.movie_outlined,
                                          size: 18,
                                          color: P.ink3,
                                        )
                                      : _Poster(
                                          url: r.posterUrl,
                                          fallbackText: r.title,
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
                                      style: t(
                                        13.5,
                                        w: FontWeight.w700,
                                        color: P.ink,
                                      ),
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
                                        style: t(
                                          11,
                                          color: P.ink2,
                                          height: 1.3,
                                        ),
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

  Widget _field(
    TextEditingController c,
    String hint, {
    int maxLines = 1,
    TextInputType? keyboard,
  }) {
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
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 13,
        ),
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
    return (seriesId: rest.substring(0, slash), vid: rest.substring(slash + 1));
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

  // 历史路径保留供迁移核对；一期 UI 不调用旧探测及原生取流。
  // ignore: unused_element
  Future<void> _legacyPlay(
    BuildContext context,
    EpisodeMeta e,
    String fileName, {
    double resumeSeconds = 0,
  }) async {
    // 一期只保留合法同步入口，旧收藏不能绕回原生解密取流。
    if (group.meta.isHongguo ||
        e.isHongguo ||
        e.quarkPath.startsWith('hongguo:')) {
      showToast(context, '红果授权同步尚未接入，收藏已保留');
      return;
    }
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
      await LibraryStore.I.markWatched(
        e.quarkPath,
        watchedSeconds: e.watchedSeconds,
      );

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
            messenger.showSnackBar(
              SnackBar(
                content: Text(
                  detail.isNotEmpty ? detail : '播放失败',
                  style: t(13, w: FontWeight.w600, color: Colors.white),
                ),
                backgroundColor: const Color(0xFF8B1A1A),
                behavior: SnackBarBehavior.floating,
                margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                duration: const Duration(seconds: 5),
              ),
            );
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
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => RoomScreen(
                entry: 'library-hg',
                resumeSeconds: resumeSeconds,
                resumeKey: 'hongguo:$vid',
              ),
            ),
          );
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
          .map(
            (it) => {
              'quarkPath': it.quarkPath,
              'name': it.quarkPath.split('/').last,
              'season': it.season,
              'episode': it.episode,
            },
          )
          .toList();

      // 必须把当前集在 playlist 里的下标一起传。
      //
      // 服务端收到 play-remote 时自己算 index = playlist.findIndex(路径全等)，
      // 算不出来（路径前缀有差异）就得到 -1，再被 Math.max(0,-1) 夹成 0 →
      // 房间状态里的 index 指向第 1 集，片库面板据此判季 = 第 1 季。
      // 这就是「播第十季，播放页片库显示第一季」的根因。
      final curIdx = playlist.indexWhere((m) => m['quarkPath'] == e.quarkPath);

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
        messenger.showSnackBar(
          SnackBar(
            content: Text(
              why,
              style: t(13, w: FontWeight.w600, color: Colors.white),
            ),
            backgroundColor: const Color(0xFF8B1A1A),
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            duration: const Duration(seconds: 5),
          ),
        );
        // 落到日志里，方便排查
        Log.i('library', 'play-remote 失败 code=$code detail=$detail resp=$resp');
        return;
      }

      // 服务端已经广播了 remote-playback，进房间就能看到画面
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => RoomScreen(
            entry: 'library-quark',
            resumeSeconds: resumeSeconds,
            resumeKey: 'remote:${e.quarkPath}',
          ),
        ),
      );
    } finally {
      _playInFlight = false;
    }
  }
}
