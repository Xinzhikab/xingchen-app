import 'package:flutter/material.dart';

import '../hongguo_api.dart';
import '../library_meta.dart';
import '../log.dart';
import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

/// 红果短剧：搜索 + 详情（第一阶段只验证取数，暂不播放）。
///
/// 为什么先做这一步：红果的取流要过签名（SM3+PureSign）和视频解密（AES-V3），
/// 是最不确定的环节。先把「能不能搜到剧、能不能拿到集数」验证通，
/// 再谈播放和一起看同步。
class HongguoScreen extends StatefulWidget {
  const HongguoScreen({super.key});

  @override
  State<HongguoScreen> createState() => _HongguoScreenState();
}

class _HongguoScreenState extends State<HongguoScreen> {
  final _q = TextEditingController();
  bool _busy = false;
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
      builder: (_) => const LoadingBlock(),
    );
    // 优先走官网分集（免签、快），拿不到再退回 AppSource
    var d = await HongguoApi.I.webEpisodes(sid);
    var fromWeb = d != null;
    if (d == null) {
      d = await HongguoApi.I.detail(sid);
    }
    if (!mounted) return;
    Navigator.of(context).pop();
    if (d == null) {
      showToast(context, '取详情失败，看日志 hongguo');
      return;
    }
    if (!mounted) return;
    // 提成 final 局部变量：后面 builder 闭包里要用，var 会被推断成可空
    final Map<String, dynamic> info = d;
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
        builder: (ctx2, setSheet) => Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx2).size.height * 0.72,
          ),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius:
                const BorderRadius.vertical(top: Radius.circular(P.rSheet)),
          ),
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
                    child: Text((info['title'] ?? title).toString(),
                        style: T2.cardTitle),
                  ),
                  // 收藏：写进片库，之后能在「片库」页直接找到
                  _favBtn(sid, info, eps, setSheet),
                ],
              ),
            const SizedBox(height: 4),
            Text(
              '共 ${info['total'] ?? 0} 集',
              style: T2.caption,
            ),
            if ((info['abstract'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                (info['abstract'] ?? '').toString(),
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
                  final epNo = e['episode'] ?? (i + 1);
                  // 官网标记这集不可用（付费集）→ 灰掉
                  final webOk = e['webAvailable'] != false;
                  final usable = vid.isNotEmpty && (!fromWeb || webOk);
                  return Material(
                    color: usable ? P.surfaceHigh : P.surfaceAlt,
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: usable
                          ? () => _prepareAndPlay(
                                sid,
                                (info['title'] ?? title).toString(),
                                vid,
                                '$epNo',
                                fromWeb,
                                // 整季列表：服务端存下来供「下一集」用
                                [
                                  for (var k = 0; k < eps.length; k++)
                                    {
                                      'quarkPath':
                                          'hongguo:$sid/${(eps[k]['vid'] ?? '').toString()}',
                                      'name':
                                          '${(info['title'] ?? title).toString()} · 第${eps[k]['episode'] ?? (k + 1)}集',
                                      'episode': eps[k]['episode'] ?? (k + 1),
                                    },
                                ],
                              )
                          : null,
                      child: Center(
                        child: Text(
                          '$epNo',
                          style: t(13,
                              w: FontWeight.w700,
                              color: usable ? P.ink : P.ink3),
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
                  : '点集号验证取流（下载+解密，约 3-10 秒）',
              style: t(11, color: P.ink3),
            ),
          ],
          ),
        ),
      ),
    );
  }

  /// 收藏按钮：把这部剧（连同全部分集）写进片库。
  ///
  /// 为什么要存分集而不是只存剧：
  ///   红果的集是 vid，取流时必须有它。只存剧名的话，
  ///   下次从片库点进去还得重新搜一遍、拿一遍详情，很慢。
  Widget _favBtn(String seriesId, Map<String, dynamic> info,
      List<Map<String, dynamic>> eps,
      void Function(void Function()) setSheet) {
    final faved = LibraryStore.I.isHongguoFaved(seriesId);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        Log.i('hongguo', '收藏点击 seriesId=$seriesId 已收藏=$faved 分集=${eps.length}');
        if (faved) {
          await LibraryStore.I.removeHongguoSeries(seriesId);
          Log.i('hongguo', '已取消收藏');
          if (!mounted) return;
          setSheet(() {});
          showToast(context, '已取消收藏');
          return;
        }
        try {
          await LibraryStore.I.saveHongguoSeries(
            seriesId: seriesId,
            title: (info['title'] ?? '').toString(),
            cover: (info['cover'] ?? '').toString(),
            abstract: (info['abstract'] ?? '').toString(),
            episodes: eps,
          );
          Log.i('hongguo', '收藏成功 片库共 ${LibraryStore.I.seriesCount} 部');
          if (!mounted) return;
          setSheet(() {});
          showToast(context, '已收藏到片库');
        } catch (e) {
          Log.i('hongguo', '收藏异常: $e');
          if (!mounted) return;
          showToast(context, '收藏失败：$e');
        }
      },
      child: Material(
        color: faved ? P.primaryContainer : P.surfaceHigh,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                faved ? Icons.bookmark : Icons.bookmark_border,
                size: 15,
                color: faved ? P.onPrimaryContainer : P.ink2,
              ),
              const SizedBox(width: 4),
              Text(
                faved ? '已收藏' : '收藏',
                style: t(12,
                    w: FontWeight.w600,
                    color: faved ? P.onPrimaryContainer : P.ink2),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 点某一集：本地取流 → 上传到服务器 → 切播（一起看同步自动生效）。
  ///
  /// 为什么这么设计（「服务器只存不管」）：
  ///   · 红果的完整集要签名 + AES 解密，这套逻辑在 App 里（内嵌的 Java 包），
  ///     NAS 上跑 Java 麻烦且容易崩；
  ///   · 服务器只需要**存文件 + 发 Range 流**，这两件事它已经做得很好
  ///     （/host-media/:roomId/:fileId 用的就是 serveMediaRange）；
  ///   · 所以让房主手机在本地解密，再把普通 mp4 传上去，
  ///     服务器零改动，两台手机拉同一个地址就能一起看。
  ///
  /// 代价：房主点播要等上传（4MB/集，取决于 NAS 上行）。
  Future<void> _prepareAndPlay(
    String seriesId,
    String seriesTitle,
    String vid,
    String epNo,
    bool preferWeb,
    List<Map<String, dynamic>> playlist,
  ) async {
    final s = AppSession.I;
    if (s.roomState.isEmpty) {
      showToast(context, '先去「一起看」进一个房间，再回来点播');
      return;
    }

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
          decoration: BoxDecoration(
            color: P.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 12),
              Text('第 $epNo 集 准备中…', style: t(12.5, color: P.ink2)),
              const SizedBox(height: 4),
              Text('下载解密 → 上传到服务器', style: t(11, color: P.ink3)),
            ],
          ),
        ),
      ),
    );

    // ---- 1. 本地取流（Java 解密，产出标准 mp4）----
    final r = await HongguoApi.I.play(vid);
    final localPath = (r?['path'] ?? '').toString();
    if (localPath.isEmpty) {
      if (!mounted) return;
      Navigator.of(context).pop();
      showToast(context, '第 $epNo 集解密失败，看日志 hongguo');
      return;
    }
    Log.i('hongguo', '第 $epNo 集解密完成: $localPath');

    // ---- 2. 上传到服务器（走现有 /api/upload）----
    final uploadName = '$seriesTitle 第$epNo集.mp4';
    final up = await s.uploadFile(localPath, displayName: uploadName);
    if (!mounted) return;
    Navigator.of(context).pop();

    final fileId = (up['file']?['id'] ?? up['id'] ?? '').toString();
    if (up['success'] != true || fileId.isEmpty) {
      showToast(
          context, '上传失败：${up['error'] ?? up['message'] ?? '未知原因'}');
      return;
    }
    Log.i('hongguo', '第 $epNo 集已上传 fileId=$fileId');

    // ---- 3. 切播（服务器广播，对方自动拉同一个 /host-media 地址）----
    final resp = await s.selectFile(fileId);
    if (!mounted) return;
    if (resp['success'] == false) {
      showToast(context, (resp['error'] ?? '切播失败').toString());
      return;
    }
    if (!mounted) return;
    showToast(context, '第 $epNo 集已就绪，回「一起看」观看');
    Navigator.of(context).popUntil((r) => r.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        title: Text('红果短剧', style: T2.titleLarge),
        elevation: 0,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 10),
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
                    height: 44,
                    loading: _busy,
                    onTap: _busy ? null : _search,
                  ),
                ],
              ),
            ),
            if (_err.isNotEmpty)
              Padding(
                padding: EdgeInsets.symmetric(horizontal: P.pageH),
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
                      padding: EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 20),
                      itemCount: _results.length,
                      itemBuilder: (_, i) {
                        final it = _results[i];
                        final title = (it['title'] ?? '').toString();
                        final cover = (it['cover'] ?? '').toString();
                        final cnt = it['episodeCount'] ?? 0;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Material(
                            color: P.surface,
                            borderRadius: BorderRadius.circular(P.rCard),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () => _openDetail(it),
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Row(
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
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
                                          Text(title,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: t(14,
                                                  w: FontWeight.w600,
                                                  color: P.ink)),
                                          const SizedBox(height: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: P.secondaryContainer,
                                              borderRadius:
                                                  BorderRadius.circular(999),
                                            ),
                                            child: Text(
                                              '$cnt 集',
                                              style: T2.labelSmall.copyWith(
                                                  color: P.onSecondaryContainer),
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
