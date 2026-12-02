import 'package:flutter/material.dart';

import '../library_meta.dart';
import '../log.dart';
import '../quark_scanner.dart';
import '../theme.dart';
import '../widgets.dart';

/// 递归扫描的预览页。
///
/// 用户从夸克浏览页点「扫描整个目录」→ 这里列出扫到的所有候选剧，
/// 每行可以：改名、取消勾选、看已导入多少集。
/// 底部一键「导入选中的 N 部」。
///
/// 为什么要有这一页：直接扫描就导入的话，扫错了没法挽回（污染片库）。
/// 先给一张清单让用户过一眼，多一步但省很多事。
class ScanPreviewScreen extends StatefulWidget {
  const ScanPreviewScreen({
    super.key,
    required this.rootPath,
    required this.onDone,
  });

  /// 扫描根目录（OpenList 路径）
  final String rootPath;

  /// 导入完成后的回调（参数：成功导入的剧数）
  final void Function(int importedSeries)? onDone;

  @override
  State<ScanPreviewScreen> createState() => _ScanPreviewScreenState();
}

class _ScanPreviewScreenState extends State<ScanPreviewScreen> {
  List<ScanCandidate> _cands = const [];
  bool _scanning = true;
  bool _importing = false;
  String _status = '正在扫描…';
  double _ratio = 0;
  String _curDir = '';

  // 导入进度
  int _importDone = 0;
  int _importTotal = 0;
  String _importName = '';

  /// 拆分模式：把每个候选目录里的每个视频文件当成一部独立的电影导入。
  ///
  /// 对应场景：「蜡笔小新 剧场版」这种文件夹，里面 30 个 .ts/.flv 是 30 部
  /// 电影，不是一部剧的 30 集。开了这个开关，导入时按文件名每文件建一部。
  bool _splitMovies = false;

  @override
  void initState() {
    super.initState();
    _startScan();
  }

  @override
  void dispose() {
    // 用户中途返回：停止扫描，避免后台继续打 OpenList
    QuarkScanner.I.cancel();
    super.dispose();
  }

  Future<void> _startScan() async {
    setState(() {
      _scanning = true;
      _status = '正在扫描…';
      _ratio = 0;
      _cands = const [];
    });
    try {
      final list = await QuarkScanner.I.scan(
        widget.rootPath,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _ratio = p.ratio;
            _curDir = p.dirPath;
            _status = '已扫 ${p.dirsDone} 个目录 · 发现 ${p.found} 部';
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _cands = list;
        _scanning = false;
        _status = list.isEmpty
            ? '这个目录下没找到视频'
            : '发现 ${list.length} 部，勾选后导入';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scanning = false;
        _status = '扫描出错：$e';
      });
      Log.i('scan', '扫描异常: $e');
    }
  }

  List<ScanCandidate> get _picked =>
      _cands.where((c) => c.picked).toList();

  int get _pickedCount => _picked.length;

  int get _pickedEpisodes =>
      _picked.fold(0, (sum, c) => sum + c.count);

  Future<void> _doImport() async {
    final targets = _picked;
    if (targets.isEmpty) return;
    setState(() {
      _importing = true;
      _importDone = 0;
      _importTotal = _splitMovies
          ? targets.fold(0, (sum, c) => sum + c.files.length)
          : targets.length;
      _importName = '';
    });

    var okCount = 0;
    if (_splitMovies) {
      // 拆分模式：每个文件一部独立电影，剧名 = 文件名（去扩展名）
      for (final c in targets) {
        if (!mounted) break;
        for (final fileName in c.files) {
          if (!mounted) break;
          final title = _stripExt(fileName);
          setState(() => _importName = title);
          try {
            final r = await LibraryStore.I.importDirectory(
              dirPath: c.dirPath,
              fileNames: [fileName],
              seriesTitle: title,
              kind: 'movie',
            );
            if (r.count > 0) okCount++;
          } catch (e) {
            Log.i('scan', '导入「$title」失败: $e');
          }
          if (mounted) setState(() => _importDone++);
        }
      }
      Log.i('scan', '拆分导入完成：$okCount 部电影');
    } else {
      // 整目录模式：一个候选 = 一部剧（N 集）或一部电影（1 集）
      for (final c in targets) {
        if (!mounted) break;
        setState(() => _importName = c.displayTitle);
        try {
          final r = await LibraryStore.I.importDirectory(
            dirPath: c.dirPath,
            fileNames: c.files,
            seriesTitle: c.displayTitle,
            kind: c.isMovie ? 'movie' : 'series',
          );
          if (r.count > 0) okCount++;
          Log.i('scan',
              '导入「${c.displayTitle}」→ ${r.count} 集（${c.isMovie ? "电影" : "剧集"}）');
        } catch (e) {
          Log.i('scan', '导入「${c.displayTitle}」失败: $e');
        }
        if (mounted) setState(() => _importDone++);
      }
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _importName = '';
    });
    widget.onDone?.call(okCount);
    if (mounted) Navigator.pop(context, okCount);
  }

  /// 从文件名去掉扩展名：「第 4部 1996年 《奇异乐园大冒险》.ts」→「第 4部 1996年 《奇异乐园大冒险》」
  static String _stripExt(String name) {
    final i = name.lastIndexOf('.');
    return i > 0 ? name.substring(0, i).trim() : name.trim();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: P.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text('扫描导入', style: T2.cardTitle),
        centerTitle: false,
      ),
      body: Column(
        children: [
          _header(),
          if (_scanning) _scanProgress(),
          Expanded(child: _list()),
          if (!_scanning) _footer(),
        ],
      ),
    );
  }

  Widget _header() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.rootPath,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t(11.5, color: P.ink3),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: Text(_status,
                    style: t(12.5, w: FontWeight.w600, color: P.ink2)),
              ),
              if (_scanning)
                Pressable(
                  onTap: () {
                    QuarkScanner.I.cancel();
                    setState(() => _scanning = false);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: P.surfaceAlt,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text('取消扫描', style: t(11.5, color: P.ink2)),
                  ),
                ),
              if (!_scanning && _cands.isNotEmpty)
                Pressable(
                  onTap: () {
                    final all = _pickedCount == _cands.length;
                    setState(() {
                      for (final c in _cands) {
                        c.picked = !all;
                      }
                    });
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: P.surfaceAlt,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      _pickedCount == _cands.length ? '全不选' : '全选',
                      style: t(11.5, color: P.ink2),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _scanProgress() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: _ratio <= 0 ? null : _ratio,
              minHeight: 3,
              backgroundColor: P.surfaceAlt,
              valueColor: AlwaysStoppedAnimation<Color>(P.primary),
            ),
          ),
          if (_curDir.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              _curDir,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t(10.5, color: P.ink3),
            ),
          ],
        ],
      ),
    );
  }

  Widget _list() {
    if (_scanning && _cands.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(strokeWidth: 2.4),
            ),
            const SizedBox(height: 12),
            Text('正在递归扫描…', style: T2.caption),
            const SizedBox(height: 4),
            Text('大目录可能要几十秒', style: t(11, color: P.ink3)),
          ],
        ),
      );
    }
    if (_cands.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: P.pageH),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.search_off, size: 42, color: P.ink3),
              const SizedBox(height: 12),
              Text('没找到视频', style: T2.cardTitle),
              const SizedBox(height: 6),
              Text(
                '换个目录再试，或者用原来的「导入」按钮\n手动导入单个文件夹。',
                textAlign: TextAlign.center,
                style: T2.caption,
              ),
            ],
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 12),
      itemCount: _cands.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) => _candRow(_cands[i]),
    );
  }

  Widget _candRow(ScanCandidate c) {
    final isMovie = c.isMovie;
    return Pressable(
      onTap: () => setState(() => c.picked = !c.picked),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
        decoration: BoxDecoration(
          color: c.picked ? P.surfaceAlt : P.bg,
          borderRadius: BorderRadius.circular(P.rCard),
          border: Border.all(
            color: c.picked ? P.primary.withValues(alpha: 0.45) : P.line,
            width: c.picked ? 1.2 : 1,
          ),
        ),
        child: Row(
          children: [
            // 勾选框
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: c.picked ? P.primary : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(
                  color: c.picked ? P.primary : P.ink3,
                  width: 1.4,
                ),
              ),
              child: c.picked
                  ? const Icon(Icons.check, size: 14, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 10),
            // 类型角标
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
              decoration: BoxDecoration(
                color: isMovie
                    ? P.primary.withValues(alpha: 0.14)
                    : P.surfaceAlt,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                isMovie ? '电影' : '剧集',
                style: t(10,
                    w: FontWeight.w700,
                    color: isMovie ? P.primary : P.ink3),
              ),
            ),
            const SizedBox(width: 8),
            // 标题 + 信息
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    c.displayTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(13, w: FontWeight.w700, color: P.ink),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      isMovie ? c.files.first : '${c.count} 集',
                      if (c.importedCount > 0)
                        c.alreadyImported
                            ? '已导入'
                            : '已有 ${c.importedCount}/${c.count}',
                      '深度 ${c.depth}',
                    ].join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(10.5,
                        color: c.alreadyImported ? P.primary : P.ink3),
                  ),
                ],
              ),
            ),
            // 改名按钮
            IconButton(
              icon: Icon(Icons.edit_outlined, size: 17, color: P.ink3),
              onPressed: () => _rename(c),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(ScanCandidate c) async {
    final ctrl = TextEditingController(text: c.displayTitle);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: P.bg,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(P.rCard)),
        title: Text('改剧名', style: T2.cardTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: ctrl,
              autofocus: true,
              style: t(13.5, color: P.ink),
              decoration: InputDecoration(
                hintText: '剧名',
                hintStyle: t(13, color: P.ink3),
                filled: true,
                fillColor: P.surfaceAlt,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(P.rCard),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text('目录：${c.dirPath}', style: t(10.5, color: P.ink3)),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: t(13, color: P.ink3)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('确定',
                style: t(13, w: FontWeight.w700, color: P.primary)),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      setState(() => c.title = ctrl.text.trim());
    }
    ctrl.dispose();
  }

  Widget _footer() {
    if (_cands.isEmpty) return const SizedBox.shrink();
    final n = _splitMovies
        ? _picked.fold(0, (sum, c) => sum + c.files.length)
        : _pickedCount;
    final eps = _pickedEpisodes;
    return Container(
      padding: EdgeInsets.fromLTRB(
          P.pageH, 10, P.pageH, 12 + MediaQuery.of(context).padding.bottom),
      decoration: BoxDecoration(
        color: P.bg,
        border: Border(top: BorderSide(color: P.line, width: 1)),
      ),
      child: Column(
        children: [
          // 拆分模式开关：剧场版这种「一个文件夹一堆电影」的场景
          Pressable(
            onTap: _importing
                ? null
                : () => setState(() => _splitMovies = !_splitMovies),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: _splitMovies ? P.primary : Colors.transparent,
                      borderRadius: BorderRadius.circular(5),
                      border: Border.all(
                        color: _splitMovies ? P.primary : P.ink3,
                        width: 1.4,
                      ),
                    ),
                    child: _splitMovies
                        ? const Icon(Icons.check,
                            size: 12, color: Colors.white)
                        : null,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '每个文件单独算一部电影（适合剧场版这种文件夹）',
                      style: t(12, color: P.ink2),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_importing) ...[
            Row(
              children: [
                Expanded(
                  child: Text(
                    '正在导入 $_importDone/$_importTotal · $_importName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t(11.5, color: P.ink2),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: LinearProgressIndicator(
                value: _importTotal <= 0 ? null : _importDone / _importTotal,
                minHeight: 3,
                backgroundColor: P.surfaceAlt,
                valueColor: AlwaysStoppedAnimation<Color>(P.primary),
              ),
            ),
            const SizedBox(height: 10),
          ],
          SizedBox(
            width: double.infinity,
            child: Pressable(
              onTap: (n == 0 || _importing) ? null : _doImport,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14),
                decoration: BoxDecoration(
                  color: n == 0 ? P.line : P.primary,
                  borderRadius: BorderRadius.circular(P.rCard),
                ),
                child: Center(
                  child: Text(
                    _importing
                        ? '导入中…'
                        : (n == 0
                            ? '没有勾选'
                            : (_splitMovies
                                ? '导入 $n 部电影'
                                : '导入 $n 部（共 $eps 个文件）')),
                    style: t(14, w: FontWeight.w700, color: Colors.white),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
