import 'package:flutter/material.dart';

import '../hongguo_api.dart';
import '../hongguo_prefetch.dart';
import '../library_meta.dart';
import '../log.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';
import 'room.dart';

/// 红果短剧：搜索 + 详情 + 免上传本机解密同步播放。
///
/// 方案 B 架构：
///   · 点任意一集即写入未收藏索引（`bookmarked: false`），不污染片库主列表，
///     但首页「继续看 / 最近看的」与房间 6×9 选集/自动连播立即生效；
///   · 走 `playRemote(https://hongguo.cdn/<sid>/<vid>)` 虚拟地址同步房间，
///     本机解密后直接推入 `RoomScreen` 开播，并后台预取后 3 集；
///   · 点「收藏」后升级为 `bookmarked: true`，固定显示在「片库」主列表。
class HongguoScreen extends StatefulWidget {
  const HongguoScreen({super.key});

  @override
  State<HongguoScreen> createState() => _HongguoScreenState();
}

class _HongguoScreenState extends State<HongguoScreen> {
  final _q = TextEditingController();
  bool _busy = false;
  bool _playInFlight = false;
  String _err = '';
  List<Map<String, dynamic>> _results = const [];

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _err = '';
      _results = const [];
    });
    final list = await HongguoApi.I.search(q, limit: 30);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _results = list;
      if (list.isEmpty) _err = '没搜到，或接口被风控（看日志 hongguo）';
    });
    Log.i('hongguo', '搜索「$q」→ ${list.length} 条');
  }

  Future<void> _openDetail(Map<String, dynamic> item) async {
    final sid = (item['seriesId'] ?? '').toString();
    final title = (item['title'] ?? '').toString();
    if (sid.isEmpty) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Center(
        child: AppGlassDialogSurface(
          radius: P.rCardLg,
          padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
          child: const LoadingBlock(label: '加载详情…'),
        ),
      ),
    );
    // 直接走 App 接口获取完整分集（上游已移除失效的官网 SSR 分集）
    final d = await HongguoApi.I.detail(sid);
    if (!mounted) return;
    Navigator.of(context).pop();
    if (d == null) {
      showToast(context, '取详情失败，看日志 hongguo');
      return;
    }
    if (!mounted) return;
    // 提成 final 局部变量：后面 builder 闭包里要用，var 会被推断成可空
    final Map<String, dynamic> info = d;
    final effectiveTitle = (info['title'] ?? '').toString().trim().isNotEmpty
        ? (info['title'] ?? '').toString().trim()
        : title;
    final effectiveCover = (info['cover'] ?? '').toString().trim().isNotEmpty
        ? (info['cover'] ?? '').toString().trim()
        : (item['cover'] ?? '').toString().trim();
    final effectiveAbstract = (info['abstract'] ?? '').toString();
    // 单集列表（带 vid，取流要用）
    final eps = (info['episodes'] is List)
        ? (info['episodes'] as List)
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList()
        : <Map<String, dynamic>>[];

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      // 必须用 StatefulBuilder：builder 里的 setState 是外层 State 的，
      // 调它不会重建 bottom sheet 的内容，收藏按钮点了「没反应」就是这个原因。
      builder: (ctx) => StatefulBuilder(
        builder: (ctx2, setSheet) => Material(
          color: P.surface,
          shape: P.squircleTop(P.rSheet),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx2).size.height * 0.72,
            ),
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
                        width: 36,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: P.line,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Text(effectiveTitle, style: T2.cardTitle),
                        ),
                        const SizedBox(width: 8),
                        // 收藏：固定展示在「片库」主列表
                        _favBtn(
                          sid,
                          effectiveTitle,
                          effectiveCover,
                          effectiveAbstract,
                          eps,
                          setSheet,
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '共 ${info['total'] ?? eps.length} 集',
                      style: T2.caption,
                    ),
                    if (effectiveAbstract.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        effectiveAbstract,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: t(11.5, color: P.ink3, height: 1.5),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Divider(height: 1, color: P.line),
                    const SizedBox(height: 12),
                    Flexible(
                      child: GridView.builder(
                        shrinkWrap: true,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 6,
                          crossAxisSpacing: 8,
                          mainAxisSpacing: 8,
                          childAspectRatio: 1.5,
                        ),
                        itemCount: eps.length,
                        itemBuilder: (_, i) {
                          final e = eps[i];
                          final vid = (e['vid'] ?? '').toString();
                          final epNo =
                              (e['episode'] as num?)?.toInt() ?? (i + 1);
                          final usable = vid.isNotEmpty;
                          return Material(
                            color: usable ? P.surfaceHigh : P.surfaceAlt,
                            shape: P.squircle(P.rChip),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              customBorder: P.squircle(P.rChip),
                              onTap: usable
                                  ? () => _prepareAndPlay(
                                        sheetCtx: ctx,
                                        seriesId: sid,
                                        seriesTitle: effectiveTitle,
                                        cover: effectiveCover,
                                        abstract: effectiveAbstract,
                                        episodes: eps,
                                        vid: vid,
                                        epNo: epNo,
                                      )
                                  : null,
                              child: Center(
                                child: Text(
                                  '$epNo',
                                  style: T2.tabular(t(13,
                                      w: FontWeight.w700,
                                      color: usable ? P.ink : P.ink3)),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      eps.isEmpty
                          ? '没取到单集 vid，无法播放'
                          : '点集号直接开播（本机解密同步看，首页自动记录续播）',
                      style: t(11, color: P.ink3),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 收藏按钮：把这部剧（连同全部分集）固定展示到「片库」主列表。
  ///
  /// 取消收藏仅把 `bookmarked` 置为 false，保留元数据索引，
  /// 避免首页「继续看 / 最近看的」与房间选集丢失海报和分集。
  Widget _favBtn(
    String seriesId,
    String seriesTitle,
    String cover,
    String abstract,
    List<Map<String, dynamic>> eps,
    void Function(void Function()) setSheet,
  ) {
    final faved = LibraryStore.I.isHongguoFaved(seriesId);
    return AppGlassButton(
      size: 36,
      iconSize: 16,
      preset: faved ? AppGlassPreset.tinted : AppGlassPreset.regular,
      icon: faved ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
      label: faved ? '已收藏' : '收藏',
      onTap: () async {
        Log.i('hongguo', '收藏点击 seriesId=$seriesId 已收藏=$faved 分集=${eps.length}');
        if (faved) {
          await LibraryStore.I.unbookmarkHongguoSeries(seriesId);
          Log.i('hongguo', '已取消收藏（保留试看索引）');
          if (!mounted) return;
          setSheet(() {});
          showToast(context, '已取消收藏');
          return;
        }
        try {
          await LibraryStore.I.saveHongguoSeries(
            seriesId: seriesId,
            title: seriesTitle,
            cover: cover,
            abstract: abstract,
            episodes: eps,
            bookmarked: true,
          );
          Log.i('hongguo',
              '收藏成功 片库展示 ${LibraryStore.I.bookmarkedGroups().length} 部');
          if (!mounted) return;
          setSheet(() {});
          showToast(context, '已收藏到片库');
        } catch (e) {
          Log.i('hongguo', '收藏异常: $e');
          if (!mounted) return;
          showToast(context, '收藏失败：$e');
        }
      },
    );
  }

  /// 点某一集：自动就位房间 → 写未收藏试看索引 → 本地解密 →
  /// 发 `hongguo.cdn` 虚拟地址同步房间 → 后台预取后 3 集 → 直达 `RoomScreen` 开播。
  Future<void> _prepareAndPlay({
    required BuildContext sheetCtx,
    required String seriesId,
    required String seriesTitle,
    required String cover,
    required String abstract,
    required List<Map<String, dynamic>> episodes,
    required String vid,
    required int epNo,
  }) async {
    if (_playInFlight) return;
    _playInFlight = true;
    final s = AppSession.I;
    final nav = Navigator.of(context);
    var dialogOpen = false;

    void closeDialog() {
      if (dialogOpen && mounted) {
        dialogOpen = false;
        nav.pop();
      }
    }

    try {
      dialogOpen = true;
      showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => Center(
          child: AppGlassDialogSurface(
            radius: P.rCardLg,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LoadingDot(size: 28),
                const SizedBox(height: 14),
                Text('第 $epNo 集 准备中…', style: T2.rowTitle),
                const SizedBox(height: 4),
                Text('本机解密中，就绪后自动进入播放', style: T2.caption),
              ],
            ),
          ),
        ),
      );

      // ---- 1. 自动确保已在房间里（未进房时自动进入情侣房）----
      if (s.roomState.isEmpty) {
        final ensured = await s.ensureCoupleRoom();
        final rid = (ensured['roomId'] ?? '').toString();
        if (ensured['success'] == true && rid.isNotEmpty) {
          await s.switchRoom(rid);
        }
        if (s.roomState.isEmpty) {
          closeDialog();
          if (!mounted) return;
          showToast(context, '暂未连接到房间，请检查网络后重试');
          return;
        }
      }

      // ---- 2. 写入试看索引（bookmarked=false 不占片库主列表；已收藏的保持 true）----
      await LibraryStore.I.saveHongguoSeries(
        seriesId: seriesId,
        title: seriesTitle,
        cover: cover,
        abstract: abstract,
        episodes: episodes,
        bookmarked: false,
      );
      await LibraryStore.I.markWatched('hongguo:$seriesId/$vid');

      // ---- 3. 本地取流并解密（命中原生缓存时秒返，避免把坏集广播给房间）----
      final r = await HongguoApi.I.play(vid, seriesId: seriesId);
      final localPath = (r?['path'] ?? '').toString();
      if (localPath.isEmpty) {
        closeDialog();
        if (!mounted) return;
        showToast(context, '第 $epNo 集解密失败，看日志 hongguo');
        return;
      }
      HongguoPrefetch.remember(vid, localPath);
      Log.i('hongguo', '第 $epNo 集解密完成: $localPath');

      // ---- 4. 走虚拟地址同步房间（免上传，两台手机各自本地解密同步进度）----
      final fake = HongguoApi.fakeUrl(seriesId, vid);
      final resp = await s.playRemote(
        url: fake,
        name: '$seriesTitle 第$epNo集',
      );
      if (!mounted) return;
      if (resp['success'] != true) {
        closeDialog();
        final detail = (resp['error'] ?? resp['message'] ?? '').toString();
        showToast(context, detail.isNotEmpty ? detail : '切播失败');
        Log.i('hongguo', '红果 play-remote 失败 resp=$resp');
        return;
      }

      // ---- 5. 后台预取后面 3 集 ----
      final group = LibraryStore.I
          .groups()
          .where((g) => g.meta.id == 'hg_$seriesId' || g.meta.sourceId == seriesId)
          .firstOrNull;
      if (group != null) {
        HongguoPrefetch.I.schedule(
          seriesTitle: group.meta.title,
          seriesId: seriesId,
          episodes: [...group.episodes]
            ..sort((a, b) => a.episode.compareTo(b.episode)),
          currentEpisode: epNo,
        );
      }

      // ---- 6. 关掉弹窗与详情面板，直接进入播放页 ----
      closeDialog();
      if (sheetCtx.mounted) {
        Navigator.of(sheetCtx).pop();
      }
      if (!mounted) return;
      await nav.push(MaterialPageRoute(
        builder: (_) => RoomScreen(
          entry: 'hongguo',
          resumeKey: 'hongguo:$vid',
        ),
      ));
    } catch (e) {
      Log.i('hongguo', '点播异常: $e');
      closeDialog();
      if (mounted) showToast(context, '播放失败：$e');
    } finally {
      closeDialog();
      _playInFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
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
        title: Text('红果短剧', style: T2.titleLarge),
        elevation: 0,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 10),
              child: Row(
                children: [
                  Expanded(
                    child: TicketField(
                      controller: _q,
                      hint: '搜剧名，如「总裁」',
                      icon: Icons.search,
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PillButton(
                    label: '搜索',
                    height: 48,
                    loading: _busy,
                    onTap: _busy ? null : _search,
                  ),
                ],
              ),
            ),
            if (_err.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: P.pageH),
                child: Text(_err,
                    style: t(12, color: P.danger, height: 1.4)),
              ),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        _busy ? '搜索中…' : '搜一部短剧试试',
                        style: T2.caption,
                      ),
                    )
                  : ListView.builder(
                      padding:
                          const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 24),
                      itemCount: _results.length,
                      itemBuilder: (_, i) {
                        final it = _results[i];
                        final title = (it['title'] ?? '').toString();
                        final cover = (it['cover'] ?? '').toString();
                        final cnt = it['episodeCount'] ?? 0;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: AppSquircleCard(
                            radius: P.rCard,
                            elevated: true,
                            padding: const EdgeInsets.all(12),
                            onTap: () => _openDetail(it),
                            child: Row(
                              children: [
                                ClipPath(
                                  clipper: ShapeBorderClipper(
                                    shape: P.squircle(P.rChip),
                                  ),
                                  child: SizedBox(
                                    width: 48,
                                    height: 64,
                                    child: NetPoster(
                                      url: cover,
                                      fallbackText: title,
                                      fallbackSize: 18,
                                      memCacheWidth: 160,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: T2.rowTitle,
                                      ),
                                      const SizedBox(height: 6),
                                      DecoratedBox(
                                        decoration: ShapeDecoration(
                                          color: P.secondaryContainer,
                                          shape: P.squircle(P.rCta),
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          child: Text(
                                            '$cnt 集',
                                            style: T2.labelSmall.copyWith(
                                                color: P.onSecondaryContainer),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(Icons.chevron_right_rounded,
                                    size: 20, color: P.ink3),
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
    );
  }
}
