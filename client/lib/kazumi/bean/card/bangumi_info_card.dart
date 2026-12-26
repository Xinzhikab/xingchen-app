// Adapted from Predidit/Kazumi under GPLv3.
import 'package:material_ui/material_ui.dart';

import '../../../library_entry.dart';
import '../../../library_work_info.dart';

class BangumiInfoCardV extends StatelessWidget {
  const BangumiInfoCardV({
    super.key,
    required this.item,
    required this.info,
    required this.poster,
    this.collect,
  });
  final LibraryEntry item;
  final WorkInfo info;
  final Widget poster;
  final Widget? collect;
  @override
  Widget build(BuildContext context) {
    return Container(
      height: 300,
      constraints: BoxConstraints(maxWidth: 950),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Flexible(
                  child: AspectRatio(
                    aspectRatio: 0.65,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: poster,
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.topLeft,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.caption,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              if (info.summary.isNotEmpty) Text(info.summary),
                              const SizedBox(height: 12),
                              if (info.rating case final rating?)
                                Row(
                                  children: [
                                    Text(
                                      rating.toStringAsFixed(1),
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium
                                          ?.copyWith(
                                            color: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                          ),
                                    ),
                                    const SizedBox(width: 6),
                                    for (var i = 0; i < 5; i++)
                                      Icon(
                                        rating >= 2 * i + 1.5
                                            ? Icons.star_rounded
                                            : rating >= 2 * i + .5
                                            ? Icons.star_half_rounded
                                            : Icons.star_outline_rounded,
                                        size: 19,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary,
                                      ),
                                  ],
                                )
                              else
                                const Text('暂无评分'),
                              if (item.meta['doubanId'] != null)
                                const Text('资料来源 · 豆瓣'),
                            ],
                          ),
                        ),
                      ),
                      ?collect,
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
