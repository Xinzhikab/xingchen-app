import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../session.dart';
import '../theme.dart';
import '../widgets.dart';

/// 「我们的记录」：两个人一起看片的累计数据。
///
/// 数据来源全部是 `AppSession.I`：
///   · `coupleStats` —— 服务端在两人同房且都在播放时累计的统计
///   · `history`     —— 观看历史，条目里 `coWatch` 含两人名字的就是「一起看的」
///
/// 这个页面**不做任何计算缓存**：数据量小（coupleStats 是几个数字，
/// history 最多 200 条），每次 build 现算比维护缓存更不容易出错。
class CoupleStatsScreen extends StatelessWidget {
  const CoupleStatsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppSession.I;
    final cs = s.coupleStats;

    // ---- 一起看的时长 ----
    final togetherSeconds = (cs['togetherSeconds'] as num?)?.toInt() ?? 0;
    // ---- 一起看完的集数 ----
    final episodesTogether = (cs['episodesTogether'] as num?)?.toInt() ?? 0;
    // ---- 一起看的次数 ----
    final sessions = (cs['togetherSessions'] as num?)?.toInt() ?? 0;
    // ---- 一起看完的剧 ----
    final finished = (cs['seriesFinished'] as List?) ?? const [];
    final finishedKeys = finished.map((e) => e.toString()).toSet();

    // 一起看的记录：coWatch 里 ≥2 人（说明当时房间里至少两个账号在播）
    final togetherHistory = s.history.where((item) {
      final co = (item['coWatch'] as List?) ?? const [];
      return co.length >= 2;
    }).toList();

    return Scaffold(
      backgroundColor: P.bg,
      appBar: AppBar(
        backgroundColor: P.bg,
        surfaceTintColor: Colors.transparent,
        title: Text('我们的记录', style: t(17, w: FontWeight.w700)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          _heroCard(
            togetherSeconds: togetherSeconds,
            episodesTogether: episodesTogether,
            sessions: sessions,
            firstAt: (cs['firstTogetherAt'] ?? '').toString(),
            lastAt: (cs['lastTogetherAt'] ?? '').toString(),
          ),
          if (finishedKeys.isNotEmpty) ...[
            const SizedBox(height: 24),
            _sectionTitle('一起看完的剧', '${finishedKeys.length}'),
            const SizedBox(height: 10),
            _finishedList(finishedKeys),
          ],
          const SizedBox(height: 24),
          _sectionTitle('最近一起看的', '${togetherHistory.length}'),
          const SizedBox(height: 10),
          if (togetherHistory.isEmpty)
            _emptyHint('还没有一起看的记录\n进房间和对方一起看一集，这里就会有数据')
          else
            ...togetherHistory.take(30).map(_historyTile),
        ],
      ),
    );
  }

  // ------------------------------------------------------------
  //  顶部大卡：累计时长 + 关键数字
  // ------------------------------------------------------------
  Widget _heroCard({
    required int togetherSeconds,
    required int episodesTogether,
    required int sessions,
    required String firstAt,
    required String lastAt,
  }) {
    final hours = togetherSeconds ~/ 3600;
    final minutes = (togetherSeconds % 3600) ~/ 60;
    // 不到 1 小时就只显示分钟，避免「0 小时 23 分」这种别扭的读法
    final durationText = hours > 0 ? '$hours 小时 $minutes 分' : '$minutes 分钟';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: P.primaryContainer,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.favorite_rounded,
                  size: 20, color: P.onPrimaryContainer),
              const SizedBox(width: 8),
              Text('我们一起看了',
                  style: t(13.5,
                      w: FontWeight.w600,
                      color: P.onPrimaryContainer.withValues(alpha: 0.8))),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            togetherSeconds > 0 ? durationText : '还没开始',
            style: T2.tabular(
                t(30, w: FontWeight.w800, color: P.onPrimaryContainer)),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _miniStat('$episodesTogether', '集'),
              const SizedBox(width: 24),
              _miniStat('$sessions', '次'),
              const SizedBox(width: 24),
              if (firstAt.isNotEmpty)
                Expanded(child: _firstAtText(firstAt)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniStat(String value, String unit) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(value,
            style: T2.tabular(
                t(19, w: FontWeight.w800, color: P.onPrimaryContainer))),
        const SizedBox(width: 3),
        Text(unit,
            style: t(12.5,
                color: P.onPrimaryContainer.withValues(alpha: 0.78))),
      ],
    );
  }

  /// 「第一次一起看」只显示月日，年份只在不是今年时才带。
  Widget _firstAtText(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final sameYear = dt.year == now.year;
    final text = sameYear ? '${dt.month}月${dt.day}日' : '${dt.year}年${dt.month}月${dt.day}日';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('第一次',
            style: t(11.5,
                color: P.onPrimaryContainer.withValues(alpha: 0.7))),
        const SizedBox(height: 2),
        Text(text,
            style: t(13,
                w: FontWeight.w600,
                color: P.onPrimaryContainer.withValues(alpha: 0.9))),
      ],
    );
  }

  // ------------------------------------------------------------
  //  分区标题
  // ------------------------------------------------------------
  Widget _sectionTitle(String text, String count) {
    return Row(
      children: [
        Text(text, style: t(15, w: FontWeight.w700, color: P.ink)),
        const SizedBox(width: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
          decoration: BoxDecoration(
            color: P.surfaceAlt,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(count, style: t(11.5, w: FontWeight.w700, color: P.ink2)),
        ),
      ],
    );
  }

  // ------------------------------------------------------------
  //  一起看完的剧：横向海报条
  // ------------------------------------------------------------
  Widget _finishedList(Set<String> keys) {
    // 从 history 里找出这些剧最近的一条，拿它的海报和剧名。
    // seriesFinished 只存了 key，没有剧名和海报，得从历史里反查。
    final byKey = <String, Map<String, dynamic>>{};
    for (final item in AppSession.I.history) {
      final k = (item['seriesKey'] ?? '').toString();
      if (!keys.contains(k)) continue;
      byKey.putIfAbsent(k, () => item);
    }
    if (byKey.isEmpty) {
      // 历史被清过（只保留 200 条），但 seriesFinished 还在：
      // 这时只知道数量不知道剧名，给个中性提示而不是空白。
      return _emptyHint('看完了 ${keys.length} 部剧\n（详细记录已超出历史保留范围）');
    }
    return SizedBox(
      height: 160,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: byKey.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) {
          final item = byKey.values.elementAt(i);
          return SizedBox(
            width: 92,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(P.rTile),
                  child: SizedBox(
                    width: 92,
                    height: 124,
                    child: _poster(item),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  (item['title'] ?? '').toString(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t(11.5, color: P.ink2),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // ------------------------------------------------------------
  //  历史条目
  // ------------------------------------------------------------
  Widget _historyTile(Map<String, dynamic> item) {
    final title = (item['title'] ?? '').toString();
    final progress = (item['progress'] as num?)?.toDouble() ?? 0;
    final duration = (item['duration'] as num?)?.toDouble() ?? 0;
    final ratio = duration > 0 ? (progress / duration).clamp(0.0, 1.0) : 0.0;
    final at = _relativeTime((item['lastWatchTime'] ?? '').toString());
    final source = (item['source'] ?? '').toString();

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(P.rTile),
            child: SizedBox(width: 64, height: 86, child: _poster(item)),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.isEmpty ? '未知影片' : title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t(13.5, w: FontWeight.w600, color: P.ink),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    if (source.isNotEmpty) ...[
                      _sourceChip(source),
                      const SizedBox(width: 6),
                    ],
                    Text(_fmtPosition(progress),
                        style: T2.tabular(t(11.5, color: P.ink3))),
                    if (duration > 0) ...[
                      Text(' / ${_fmtPosition(duration)}',
                          style: T2.tabular(t(11.5, color: P.ink3))),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                // 进度条：和片库的风格一致（圆角 + 主题色）
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: ratio,
                    minHeight: 3,
                    backgroundColor: P.track,
                    valueColor: AlwaysStoppedAnimation(P.primary),
                  ),
                ),
                const SizedBox(height: 5),
                Text(at, style: t(11, color: P.ink3)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sourceChip(String source) {
    final label = switch (source) {
      'hongguo' => '红果',
      'quark' => '夸克',
      'local' => '房间',
      _ => source,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: P.secondaryContainer,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(label,
          style: t(10, w: FontWeight.w600, color: P.onSecondaryContainer)),
    );
  }

  /// 海报：走全项目统一的 NetPoster（带豆瓣 Referer + 命中片库磁盘缓存）。
  Widget _poster(Map<String, dynamic> item) {
    return NetPoster(
      url: (item['posterUrl'] ?? '').toString(),
      fallbackText: (item['title'] ?? '').toString(),
      memCacheWidth: 264,
    );
  }

  // ------------------------------------------------------------
  //  空态
  // ------------------------------------------------------------
  Widget _emptyHint(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: P.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: t(13, color: P.ink3, height: 1.6),
      ),
    );
  }

  // ------------------------------------------------------------
  //  格式化
  // ------------------------------------------------------------
  /// 秒 → `12:34` 或 `1:02:03`
  String _fmtPosition(double seconds) {
    final total = seconds.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  /// ISO 时间 → 「刚刚 / 5 分钟前 / 昨天 / 3 天前 / 11月20日」
  String _relativeTime(String iso) {
    final dt = DateTime.tryParse(iso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes} 分钟前';
    if (diff.inHours < 24) return '${diff.inHours} 小时前';
    if (diff.inDays == 1) return '昨天';
    if (diff.inDays < 7) return '${diff.inDays} 天前';
    return '${dt.month}月${dt.day}日';
  }
}
