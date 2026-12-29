import 'package:material_ui/material_ui.dart';

import 'ui/liquid_glass/surfaces.dart';
import 'watch_history.dart';

class WatchHistoryPage extends StatelessWidget {
  WatchHistoryPage({
    super.key,
    required this.accountScope,
    WatchHistoryStore? store,
    this.onResume,
    this.canResume,
    this.accountChanges,
    this.isAccountCurrent,
  }) : store = store ?? WatchHistoryStore.instance;

  final String? accountScope;
  final WatchHistoryStore store;
  final Future<void> Function(WatchHistoryEntry)? onResume;
  final bool Function(WatchHistoryEntry)? canResume;
  final Listenable? accountChanges;
  final bool Function()? isAccountCurrent;

  Future<void> _clear(BuildContext context, String account) async {
    final confirmed = await showGlassConfirmation(
      context,
      title: '清空观影历史？',
      message: '这会删除当前账号在本机的观影历史与续播进度。',
      confirm: '清空',
      destructive: true,
    );
    if (confirmed == true &&
        context.mounted &&
        (isAccountCurrent?.call() ?? true)) {
      await _perform(context, () => store.clear(account));
    }
  }

  Future<void> _perform(
    BuildContext context,
    Future<void> Function() action,
  ) async {
    if (isAccountCurrent?.call() == false) return;
    try {
      await action();
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('操作未完成，请重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([store, accountChanges]),
      builder: (context, _) {
        final account = (isAccountCurrent?.call() ?? true)
            ? accountScope
            : null;
        return FutureBuilder(
          key: ValueKey(account),
          future: account == null ? null : store.entries(account),
          builder: (context, snapshot) {
            final items = snapshot.data ?? const <WatchHistoryEntry>[];
            return Scaffold(
              appBar: AppBar(
                title: const Text('观影历史'),
                actions: [
                  if (account != null)
                    IconButton(
                      tooltip: '清空历史',
                      onPressed: () => _clear(context, account),
                      icon: const Icon(Icons.delete_sweep_outlined),
                    ),
                ],
              ),
              body: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: items.isEmpty ? 1 : items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        if (items.isEmpty) {
                          return Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              account == null
                                  ? '登录后可查看观影历史'
                                  : snapshot.hasError
                                  ? '暂时无法读取观影历史'
                                  : snapshot.connectionState ==
                                        ConnectionState.waiting
                                  ? '正在读取观影历史…'
                                  : '在放映室观看影片后，进度会显示在这里',
                              textAlign: TextAlign.center,
                            ),
                          );
                        }
                        final item = items[index];
                        return _HistoryCard(
                          item: item,
                          onResume:
                              onResume != null &&
                                  (canResume?.call(item) ?? true)
                              ? () => _perform(context, () => onResume!(item))
                              : null,
                          onDelete: () => _perform(
                            context,
                            () => store.delete(account!, item),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.onResume,
    required this.onDelete,
  });

  final WatchHistoryEntry item;
  final VoidCallback? onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
    );
    return Material(
      color: colors.surfaceContainerLow,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onResume,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.media.title,
                          style: theme.textTheme.titleMedium,
                        ),
                        if (item.media.episodeTitle.isNotEmpty)
                          Text(item.media.episodeTitle, style: secondary),
                      ],
                    ),
                  ),
                  if (onResume != null)
                    IconButton(
                      tooltip: item.completed ? '重新播放' : '继续播放',
                      onPressed: onResume,
                      icon: const Icon(Icons.play_circle_outline),
                    ),
                  IconButton(
                    tooltip: '删除记录',
                    onPressed: onDelete,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: LinearProgressIndicator(
                  value: item.positionMs / item.durationMs,
                  minHeight: 5,
                  borderRadius: BorderRadius.circular(8),
                  color: colors.primary.withValues(alpha: .64),
                  backgroundColor: colors.surfaceContainerHighest,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  Text(
                    item.completed
                        ? '已看完'
                        : '已看 ${watchTimeLabel(item.positionMs)} / ${watchTimeLabel(item.durationMs)}',
                    style: secondary,
                  ),
                  Text(_relativeTime(item.watchedAtMs), style: secondary),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _relativeTime(int time) {
  final date = DateTime.fromMillisecondsSinceEpoch(time);
  final elapsed = DateTime.now().difference(date);
  if (elapsed.inMinutes < 1) return '刚刚';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} 分钟前';
  if (elapsed.inDays < 1) return '${elapsed.inHours} 小时前';
  if (elapsed.inDays < 7) return '${elapsed.inDays} 天前';
  return '${date.year} 年 ${date.month} 月 ${date.day} 日';
}
