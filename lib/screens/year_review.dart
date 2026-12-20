import 'package:flutter/material.dart';

class ReviewEntry {
  const ReviewEntry({
    required this.date,
    required this.finished,
    required this.title,
    required this.workKey,
    required this.subtitle,
    required this.onTap,
  });
  final DateTime? date;
  final bool finished;
  final String title, subtitle;
  final Object workKey;
  final VoidCallback onTap;
}

class YearReview extends StatefulWidget {
  const YearReview({super.key, required this.now, required this.entries});
  final DateTime now;
  final List<ReviewEntry> entries;

  @override
  State<YearReview> createState() => _YearReviewState();
}

class _YearReviewState extends State<YearReview> {
  int? _chosen;
  (int, int)? _month;

  @override
  Widget build(BuildContext context) {
    final header = Row(
      children: [
        Expanded(
          child: Text('年度回顾', style: Theme.of(context).textTheme.headlineSmall),
        ),
        const CloseButton(),
      ],
    );
    final years = <int, List<ReviewEntry>>{};
    for (final entry in widget.entries) {
      final date = entry.date?.toLocal();
      if (date == null || date.isAfter(widget.now)) continue;
      (years[date.year] ??= []).add(entry);
    }
    if (years.isEmpty) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            const SizedBox(height: 12),
            const Text('暂无可按年份统计的观看记录'),
          ],
        ),
      );
    }
    final options = years.keys.toList()..sort((a, b) => b.compareTo(a));
    final year = years.containsKey(_chosen) ? _chosen! : options.first;
    final rows = years[year]!..sort((a, b) => b.date!.compareTo(a.date!));
    final months = <int, List<ReviewEntry>>{};
    for (final row in rows) {
      (months[row.date!.toLocal().month] ??= []).add(row);
    }
    final selected = _month;
    if (selected != null &&
        selected.$1 == year &&
        months.containsKey(selected.$2)) {
      final entries = months[selected.$2]!;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: IconButton(
              tooltip: '返回年度统计',
              onPressed: () => setState(() => _month = null),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
            title: Text('$year 年 ${selected.$2} 月'),
            trailing: const CloseButton(),
          ),
          Flexible(
            child: ListView.builder(
              key: PageStorageKey(selected),
              shrinkWrap: true,
              itemCount: entries.length,
              itemBuilder: (_, i) {
                final entry = entries[i];
                final d = entry.date!.toLocal();
                final time =
                    '${d.day} 日 ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
                return ListTile(
                  title: Text(entry.title),
                  subtitle: Text('$time · ${entry.subtitle}'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: entry.onTap,
                );
              },
            ),
          ),
        ],
      );
    }
    final done = rows.where((e) => e.finished).length;
    final works = rows.map((row) => row.workKey).toSet().length;
    return SingleChildScrollView(
      key: const PageStorageKey('review-stats'),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          const SizedBox(height: 8),
          const Text('按现存记录的最后观看日期统计。重复观看只保留最新进度，已清理的记录不计入。'),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final y in options)
                ChoiceChip(
                  label: Text('$y 年'),
                  selected: y == year,
                  onSelected: (_) => setState(() {
                    _chosen = y;
                    _month = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            '${rows.length} 条记录 · 已看完 $done 条 · $works 部作品',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          for (final month in months.keys)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('$month 月 · ${months[month]!.length} 条'),
              subtitle: LinearProgressIndicator(
                value: months[month]!.length / rows.length,
                semanticsLabel: '$month 月记录占比',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: () => setState(() {
                _chosen = year;
                _month = (year, month);
              }),
            ),
        ],
      ),
    );
  }
}
