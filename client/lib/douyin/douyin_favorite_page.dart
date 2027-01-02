import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../collection_cover.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../theme_pack/theme_pack_widgets.dart';
import 'douyin_favorite_store.dart';
import 'douyin_models.dart';

class DouyinFavoritePage extends StatelessWidget {
  const DouyinFavoritePage({super.key, required this.session});
  final int session;
  DouyinFavoriteStore get _store => DouyinFavoriteStore.instance;
  bool get _current => session == _store.generation;

  Future<void> _copy(BuildContext context, String url) async {
    if (!_current) return;
    var message = '链接已复制';
    try {
      await Clipboard.setData(ClipboardData(text: url));
    } catch (_) {
      message = '复制失败，请长按链接手动复制';
    }
    if (context.mounted && _current) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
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
          title: const Text('抖音收藏'),
        ),
        body: SafeArea(
          top: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListenableBuilder(
                listenable: _store,
                builder: (context, _) {
                  if (!_current) {
                    return const Center(child: Text('账号已切换，请重新打开页面'));
                  }
                  if (_store.loading) {
                    return const Center(child: LoadingIndicator());
                  }
                  if (!_store.available) {
                    return const Center(child: Text('暂时无法读取收藏列表'));
                  }
                  final entries = _store.entries;
                  if (entries.isEmpty) {
                    return const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.favorite_outline_rounded, size: 40),
                            SizedBox(height: 16),
                            Text(
                              '在播放 抖音视频时点击顶部爱心即可收藏',
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: entries.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) => _card(context, entries[i]),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _card(BuildContext context, DouyinFavoriteItem entry) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pack = ThemePackScope.resolve(context).data;
    return Material(
      key: ValueKey(entry.awemeId),
      color: pack.cardFill(colors.surfaceContainerLow),
      shape: RoundedRectangleBorder(
        borderRadius: pack.radiusForCard(20),
        side: pack.cardSide(
          BorderSide(
            color: colors.outlineVariant.withValues(alpha: .65),
            width: .5,
          ),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                CollectionCover(
                  entry.cover,
                  placeholder: Icons.smart_display_outlined,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '作者 · ${entry.author.isEmpty ? '未知' : entry.author}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '取消收藏',
                  icon: Icon(Icons.favorite_rounded, color: colors.primary),
                  onPressed: () async {
                    if (!_current) return;
                    final removed = await _store.remove(entry.url);
                    if (!removed && context.mounted && _current) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('取消收藏失败，请重试')),
                      );
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 12),
            SelectableText(
              entry.url,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.primary,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _copy(context, entry.url),
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('复制链接'),
                ),
                FilledButton.tonalIcon(
                  onPressed: () {
                    if (_current) Navigator.pop(context, entry.url);
                  },
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: const Text('填入解析'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
