import 'dart:collection';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_widgets.dart';

typedef RowData = Map<String, dynamic>;
typedef FolderRead = Future<({List<RowData> items, bool more})> Function(
  String? folder,
  int page,
);
typedef ImportFile = Future<int> Function(RowData file);

/// The managed drive imports all cuts of one episode in the same directory
/// with one driveAdd. A plain mount imports individual file handles instead.
class FolderMatch {
  FolderMatch(this.path, this.file);
  final String path;
  RowData file;
  int count = 0, existing = 0, imported = 0;
  bool selected = true;
  String? error;
  bool get done => imported > 0;
  String get label => [
    if (file['group'] != null) 'TMDB ${file['group']}',
    if (file['episode'] != null)
      '第 ${file['season']} 季 · 第 ${file['episode']} 集',
    if (count > 1) '$count 个版本',
  ].join(' · ');
}

class FolderPlan {
  final matches = <FolderMatch>[];
  int skipped = 0, folders = 0;
  static final video = RegExp(
    r'[.](mp4|mkv|avi|mov|m4v|webm|ts|flv)$',
    caseSensitive: false,
  );

  Future<void> scan({
    required String? root,
    required String title,
    required FolderRead read,
    required bool managed,
    required bool Function() active,
    required VoidCallback progress,
  }) async {
    final queue = Queue<(String?, String)>()..add((root, title));
    final visited = <String?>{root};
    final files = <String>{};
    while (queue.isNotEmpty && active()) {
      final (folder, path) = queue.removeFirst();
      final groups = <(String, Object?, Object?), FolderMatch>{};
      folders++;
      for (int page = 1; ; page++) {
        if (!active()) return;
        final batch = await read(folder, page);
        if (!active()) return;
        for (final item in batch.items) {
          final ref = item['ref'], name = item['name'];
          if (ref is! String ||
              ref.isEmpty ||
              name is! String ||
              name.isEmpty ||
              item['directory'] is! bool) {
            throw const FormatException();
          }
          if (item['directory'] == true) {
            if (visited.add(ref)) queue.add((ref, '$path / $name'));
            continue;
          }
          if (!files.add(ref)) continue;
          final group = item['group'];
          if (managed
              ? group is! String || group.isEmpty
              : !video.hasMatch(name)) {
            skipped++;
            continue;
          }
          final key = (
            managed ? group as String : ref,
            item['season'],
            item['episode'],
          );
          final match = groups.putIfAbsent(key, () => FolderMatch(path, item));
          match.count++;
          if (item['added'] == true) match.existing++;
          if (item['preferred'] == true ||
              (item['added'] == true && match.file['added'] != true)) {
            match.file = item;
          }
        }
        progress();
        if (!batch.more) break;
        // These are the page limits of driveBrowse and OpenList browse.
        if (page >= (managed ? 1000 : 10000)) throw const FormatException();
      }
      for (final match in groups.values) {
        if (match.count == match.existing) {
          skipped += match.count;
        } else {
          matches.add(match);
        }
      }
    }
  }
}

class FolderImportPage extends StatefulWidget {
  const FolderImportPage({
    super.key,
    required this.title,
    required this.root,
    required this.read,
    required this.add,
    required this.valid,
    required this.managed,
    this.lookup,
  });
  final String title;
  final String? root;
  final FolderRead read;
  final ImportFile add;
  final bool Function() valid;
  final bool managed;
  final Future<String?> Function(String group)? lookup;
  @override
  State<FolderImportPage> createState() => _FolderImportPageState();
}

class _FolderImportPageState extends State<FolderImportPage> {
  final FolderPlan plan = FolderPlan();
  final titles = <String, String>{};
  bool scanning = true, importing = false, stopped = false, finished = false;
  String? failure;
  int identified = 0, works = 0;
  int processed = 0, total = 0;
  bool get active => mounted && !stopped && widget.valid();
  Iterable<FolderMatch> get pending =>
      plan.matches.where((m) => !m.done && m.selected);
  int get success => plan.matches.where((m) => m.done).length;
  @override
  void initState() {
    super.initState();
    scan();
  }

  Future<void> scan() async {
    try {
      await plan.scan(
        root: widget.root,
        title: widget.title,
        managed: widget.managed,
        read: widget.read,
        active: () => active,
        progress: () {
          if (active) setState(() {});
        },
      );
      if (!active) return;
      final lookup = widget.lookup;
      if (lookup != null) {
        final groups = plan.matches
            .map((m) => m.file['group'])
            .whereType<String>()
            .toSet();
        works = groups.length;
        for (final group in groups) {
          if (!active) return;
          try {
            final name = await lookup(group);
            if (name != null) titles[group] = name;
          } catch (_) {
            /* Existing works can still be imported by ID. */
          }
          if (active) setState(() => identified++);
        }
      }
    } catch (_) {
      failure = '目录读取不完整，请返回后重新扫描。';
    } finally {
      if (mounted) setState(() => scanning = false);
    }
  }

  String reason(Object e) => switch (e is SourceFailure ? e.code : null) {
    'SOURCE_CREDENTIALS_REQUIRED' => '请房主配置 TMDB 后首次导入',
    'NOT_FOUND' => '未匹配到作品，请核对 TMDB 编号',
    'FORBIDDEN' => '当前账号没有导入权限',
    'STALE_REQUEST' || 'STALE_SOURCE' => '目录已变化，请重新扫描',
    'BUSY' => '网盘正忙，请稍后重试',
    _ => '结果未确认，请刷新片库核对',
  };
  Future<void> submit() async {
    if (importing || scanning || !widget.valid()) return;
    final queue = pending.toList();
    if (queue.isEmpty) return;
    setState(() {
      stopped = false;
      importing = true;
      processed = 0;
      total = queue.length;
    });
    for (final match in queue) {
      if (!active) break;
      try {
        final n = await widget.add(match.file);
        if (n < 1) throw const FormatException();
        match.imported = n;
        match.error = null;
      } catch (e) {
        match.error = reason(e);
        if (e is! SourceFailure || e.code != 'NOT_FOUND') stopped = true;
      }
      if (!mounted) return;
      setState(() => processed++);
    }
    if (mounted) {
      setState(() {
        importing = false;
        finished = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: AuthService.instance.room,
    builder: (context, _) => content(context),
  );
  Widget content(BuildContext context) {
    final valid = widget.valid();
    final n = pending.length;
    final remaining = plan.matches.where((m) => !m.done);
    final count = remaining.length;
    return PopScope(
      canPop: !importing || !valid,
      onPopInvokedWithResult: (popped, _) {
        if (popped) stopped = true;
      },
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: ThemePackBackground(
          slot: ThemeAssetSlot.otherBg,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            appBar: AppBar(
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
              elevation: 0,
              scrolledUnderElevation: 0,
              title: Text(
                scanning
                    ? '自动匹配'
                    : importing
                    ? '正在导入'
                    : finished
                    ? '导入结果'
                    : '核对导入',
              ),
              automaticallyImplyLeading: !importing || !valid,
            ),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!valid)
                      const Text('房间或权限已变化，请返回片源重新打开。')
                    else if (failure != null)
                      Text(failure!)
                    else if (scanning) ...[
                      const LinearProgressIndicator(),
                      const SizedBox(height: 16),
                      if (works > 0)
                        Text('正在匹配作品 $identified / $works')
                      else
                        Text(
                          '正在扫描 ${widget.title} 和子目录，已读取 ${plan.folders} 个文件夹',
                        ),
                      TextButton(
                        onPressed: () {
                          stopped = true;
                          Navigator.pop(context);
                        },
                        child: const Text('取消扫描'),
                      ),
                    ] else ...[
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      if (importing) ...[
                        LinearProgressIndicator(value: processed / total),
                        Text('已处理 $processed / $total'),
                      ],
                      Text('共 ${plan.folders} 个文件夹 · 跳过 ${plan.skipped} 个文件'),
                      if (finished)
                        Text(
                          '已导入 $success 项 · 失败 ${plan.matches.where((m) => m.error != null).length} 项 · 未处理 ${remaining.where((m) => m.error == null).length} 项',
                        ),
                      if (plan.matches.isEmpty)
                        Text(
                          widget.managed
                              ? '没有可新增的影片。请检查是否已入库，或使用 [M][123] 片名.mp4、[TV][123] 剧名/S01E01.mkv 等命名。'
                              : '没有可导入的视频。如为绑定网盘，请从网盘列表进入。',
                        )
                      else if (!finished && !importing)
                        Text(
                          widget.managed
                              ? '按作品编号和季集自动匹配。同目录同集的版本一并导入，优先沿用已选版本。'
                              : '已筛选视频并识别 S01E01 格式的季集。普通挂载按文件导入。',
                        ),
                      if (count > 0 && !importing)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton(
                            onPressed: () => setState(() {
                              for (final m in remaining) {
                                m.selected = n != count;
                              }
                            }),
                            child: Text(n == count ? '取消全选' : '全选'),
                          ),
                        ),
                      Expanded(
                        child: ListView.builder(
                          itemCount: plan.matches.length,
                          itemBuilder: (_, i) {
                            final m = plan.matches[i];
                            final title = titles[m.file['group']];
                            return CheckboxListTile(
                              contentPadding: EdgeInsets.zero,
                              value: m.selected,
                              onChanged: importing || m.done
                                  ? null
                                  : (v) =>
                                        setState(() => m.selected = v == true),
                              title: Text(
                                title ?? m.file['name'],
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  if (title != null) m.file['name'],
                                  if (widget.managed &&
                                      title == null &&
                                      !m.done)
                                    '导入时按编号匹配',
                                  m.path,
                                  if (m.label.isNotEmpty) m.label,
                                  if (m.done) '已导入 ${m.imported} 个版本',
                                  ?m.error,
                                ].join(' · '),
                              ),
                            );
                          },
                        ),
                      ),
                      if (importing)
                        OutlinedButton(
                          onPressed: stopped
                              ? null
                              : () => setState(() => stopped = true),
                          child: Text(stopped ? '正在完成当前项…' : '停止后续导入'),
                        )
                      else ...[
                        if (count > 0)
                          FilledButton(
                            onPressed: n == 0 ? null : submit,
                            child: Text('确认导入（$n 项）'),
                          ),
                        if (success > 0)
                          OutlinedButton(
                            onPressed: () => Navigator.pop(context, true),
                            child: const Text('查看房间片库'),
                          ),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
