import 'library_meta.dart';
import 'log.dart';
import 'session.dart';

/// 递归扫描结果里的一部「候选剧」。
///
/// 扫描器只负责「发现」，不写片库——用户要先在预览页确认/改名，
/// 才真正导入。这样扫错了可以取消，不会污染片库。
class ScanCandidate {
  ScanCandidate({
    required this.dirPath,
    required this.dirName,
    required this.title,
    required this.files,
    required this.depth,
  });

  /// 文件所在的 OpenList 目录（导入时的 dirPath）
  final String dirPath;

  /// 目录原始名（可能是 S01 / 第二季 这种季号噪音）
  final String dirName;

  /// 建议剧名（已清洗；可能为空，需要用户填）
  String title;

  /// 目录里的视频文件名（已按自然序排好）
  final List<String> files;

  /// 相对扫描根的深度（0 = 根目录本身）
  final int depth;

  /// 用户在预览页勾选/取消
  bool picked = true;

  /// 是否识别为「电影」（单文件 + 目录里就一个视频）
  bool get isMovie => files.length == 1;

  /// 已导入过（片库里已有同 quarkPath 的集）
  bool alreadyImported = false;

  /// 已导入的集数（用于显示「已有 12/82」）
  int importedCount = 0;

  int get count => files.length;

  String get displayTitle => title.trim().isEmpty ? dirName : title.trim();
}

/// 递归扫描的进度回调。
class ScanProgress {
  ScanProgress({
    required this.dirPath,
    required this.dirsDone,
    required this.dirsTotal,
    required this.found,
  });

  final String dirPath;
  final int dirsDone;
  final int dirsTotal;
  final int found;

  double get ratio => dirsTotal <= 0 ? 0 : (dirsDone / dirsTotal).clamp(0.0, 1.0);
}

/// 夸克目录递归扫描器。
///
/// 为什么需要：现在导入必须「进到目标文件夹 → 点导入图标 → 一次一个目录」。
/// 用户导入一部电影要手动点进去，导入一整套番剧要一个个文件夹点，
/// 非常麻烦（用户原话「我导入电影时很麻烦」）。
///
/// 这里改成：选一个根目录 → 递归往下走 → 自动把「含视频的目录」
/// 归成候选剧 → 一次性预览 + 批量导入。
///
/// 归组规则（尽量贴合真实网盘结构）：
///   · 目录里有 ≥1 个视频文件 → 这个目录是一部候选剧
///   · 单文件目录 → 标记为电影
///   · 目录里还有子目录且自己也含视频 → 自己也成候选，子目录各自成候选
///   · 全是子目录、自己没视频（如 /动画/某番/S01） → 自己不成候选，只往下走
///
/// 不做的事：不猜测「子目录是不是同一部剧的季」——那需要联网刮削，
/// 容易猜错。用户可以在预览页手动合并（后续迭代）。
class QuarkScanner {
  QuarkScanner._();
  static final QuarkScanner I = QuarkScanner._();

  /// 递归最大深度，防止用户选了根目录 `/` 把整个网盘扫穿
  static const int maxDepth = 4;

  /// 最多扫描多少个目录（安全阀）
  static const int maxDirs = 400;

  /// 单个目录最多算多少个视频（一季 500+ 集正常，上限放宽到 3000）
  static const int maxFilesPerDir = 3000;

  /// 扫描中，用于 UI 判断和取消
  bool _cancelled = false;

  void cancel() => _cancelled = true;

  /// 递归扫描 [rootPath]。
  ///
  /// [includeImported] 为 false 时，片库里已经有全部文件的目录会被跳过
  /// （避免重复扫描已经导入过的库）。
  Future<List<ScanCandidate>> scan(
    String rootPath, {
    void Function(ScanProgress)? onProgress,
    bool includeImported = true,
  }) async {
    _cancelled = false;
    final s = AppSession.I;
    final out = <ScanCandidate>[];
    final visited = <String>{};
    final queue = <({String path, int depth})>[(path: rootPath, depth: 0)];
    var dirsDone = 0;

    // 已有片库路径集合，用于「已导入」标记
    await LibraryStore.I.load();
    final existing = <String>{};
    for (final g in LibraryStore.I.groups()) {
      for (final e in g.episodes) {
        existing.add(e.quarkPath);
      }
    }

    // 估算总目录数（用于进度条）：先按已知子目录数走，
    // 拿不到就退化成「已扫 N 个目录」的不确定进度
    final estTotal = 1 + maxDirs ~/ 4;

    while (queue.isNotEmpty) {
      if (_cancelled) {
        Log.i('scan', '用户取消，已发现 ${out.length} 部');
        break;
      }
      if (dirsDone >= maxDirs) {
        Log.i('scan', '达到目录上限 $maxDirs，停止');
        break;
      }

      final cur = queue.removeAt(0);
      if (cur.path.isEmpty || visited.contains(cur.path)) continue;
      visited.add(cur.path);
      dirsDone++;

      final entries = await s.quarkListAll(cur.path);
      if (_cancelled) break;

      final videos = <String>[];
      final subDirs = <String>[];
      for (final e in entries) {
        final name = (e['name'] ?? '').toString();
        if (name.isEmpty) continue;
        if (e['is_dir'] == true) {
          subDirs.add(name);
        } else if (LibraryStore.isVideoFile(name)) {
          videos.add(name);
        }
      }
      videos.sort(LibraryStore.naturalCompare);

      if (videos.isNotEmpty) {
        final dirName = cur.path.split('/').where((x) => x.trim().isNotEmpty).isEmpty
            ? ''
            : cur.path.split('/').where((x) => x.trim().isNotEmpty).last;
        final cand = ScanCandidate(
          dirPath: cur.path,
          dirName: dirName,
          title: LibraryStore.cleanFolderName(dirName),
          files: videos.take(maxFilesPerDir).toList(),
          depth: cur.depth,
        );
        // 统计已导入的集数
        for (final v in cand.files) {
          final full = '${cur.path.endsWith('/') ? cur.path : '${cur.path}/'}$v'
              .replaceAll('//', '/');
          if (existing.contains(full)) cand.importedCount++;
        }
        cand.alreadyImported =
            cand.importedCount > 0 && cand.importedCount >= cand.files.length;
        if (includeImported || !cand.alreadyImported) {
          out.add(cand);
        }
      }

      // 往下走
      if (cur.depth < maxDepth) {
        for (final d in subDirs) {
          final p = '${cur.path.endsWith('/') ? cur.path : '${cur.path}/'}$d'
              .replaceAll('//', '/');
          queue.add((path: p, depth: cur.depth + 1));
        }
      }

      onProgress?.call(ScanProgress(
        dirPath: cur.path,
        dirsDone: dirsDone,
        dirsTotal: estTotal,
        found: out.length,
      ));
    }

    Log.i('scan',
        '扫描完成 root=$rootPath → ${out.length} 部候选，扫了 $dirsDone 个目录');
    return out;
  }
}
