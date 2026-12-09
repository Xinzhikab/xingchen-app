import 'dart:async';

import 'hongguo_api.dart';
import 'library_meta.dart';
import 'log.dart';

/// 红果分集预取（**只解密，不上传**）。
///
/// 设计前提：服务器只当遥控器，两台手机各自本地解密、各自播本地文件。
/// 所以预取只需要把后面几集解密好放在本地，点播时直接播本地文件，
/// 秒开（`Stream.prepare` 命中 `cachedPath`）。
///
/// 为什么留 3 集：
///   单集 1080p 约 4-10MB，3 集 30MB 以内。红果短剧用户连续看，
///   3 集足够覆盖「下一集 / 下下集」的提前量。
class HongguoPrefetch {
  HongguoPrefetch._();
  static final HongguoPrefetch I = HongguoPrefetch._();

  /// 往后预取几集
  static const int lookahead = 3;

  /// 正在预取中的 vid，防重复
  final Set<String> _inFlight = {};

  /// vid → 本地解密路径
  static final Map<String, String> _paths = {};

  /// 预取任务队列（串行，避免并发下载抢带宽）
  Future<void> _queue = Future.value();

  /// 这一集是否已经解密好
  static bool isReady(String vid) => _paths.containsKey(vid);

  /// 取本地路径（没有就返回 null）
  static String? pathOf(String vid) => _paths[vid];

  /// 登记一个已解密的本地文件
  static void remember(String vid, String path) {
    if (vid.isEmpty || path.isEmpty) return;
    _paths[vid] = path;
  }

  /// 用户开始看某一集后调用：预取它后面 [lookahead] 集。
  void schedule({
    required String seriesTitle,
    required String seriesId,
    required List<EpisodeMeta> episodes,
    required int currentEpisode,
  }) {
    if (episodes.isEmpty) return;
    final idx = episodes.indexWhere((e) => e.episode == currentEpisode);
    if (idx < 0) return;

    for (var i = 1; i <= lookahead; i++) {
      final next = idx + i;
      if (next >= episodes.length) break;
      final e = episodes[next];
      if (e.vid.isEmpty) continue;
      if (_paths.containsKey(e.vid)) continue;
      if (_inFlight.contains(e.vid)) continue;
      _enqueue(e, seriesId);
    }
  }

  void _enqueue(EpisodeMeta e, String seriesId) {
    _inFlight.add(e.vid);
    _queue = _queue.then((_) async {
      try {
        Log.i('hg-cache', '预取 第${e.episode}集 开始');
        // 带重试：红果 CDN 偶发 Connection reset
        for (var attempt = 0; attempt < 2; attempt++) {
          final r = await HongguoApi.I.play(e.vid, seriesId: seriesId);
          final p = (r?['path'] ?? '').toString();
          if (p.isNotEmpty) {
            _paths[e.vid] = p;
            Log.i('hg-cache', '预取 第${e.episode}集 完成 $p');
            return;
          }
          if (attempt == 0) {
            await Future<void>.delayed(const Duration(seconds: 1));
          }
        }
        Log.i('hg-cache', '预取 第${e.episode}集 放弃');
      } catch (err) {
        Log.i('hg-cache', '预取 第${e.episode}集 异常: $err');
      } finally {
        _inFlight.remove(e.vid);
      }
    });
  }

  /// 清掉超出保留范围的索引（磁盘文件由 Java 侧 Stream.pruneCache 管）
  static int prune({required Set<String> keepVids}) {
    var removed = 0;
    _paths.removeWhere((vid, _) {
      if (keepVids.contains(vid)) return false;
      removed += 1;
      return true;
    });
    if (removed > 0) Log.i('hg-cache', '清理 $removed 条预取索引');
    return removed;
  }

  void clearIndex() {
    _paths.clear();
    _inFlight.clear();
  }
}
