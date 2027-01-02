import 'dart:convert';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import 'artwork_cache.dart';
import 'kazumi/bean/widget/loading_indicator.dart';
import 'party_covers.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_scope.dart';
import 'theme_pack/theme_pack_widgets.dart';
import 'ui/liquid_glass/surfaces.dart';
import 'watch_history.dart';

class WatchHistoryPage extends StatelessWidget {
  WatchHistoryPage({
    super.key,
    required this.accountScope,
    WatchHistoryStore? store,
    this.artworkCache,
    this.onResume,
    this.canResume,
    this.accountChanges,
    this.isAccountCurrent,
  }) : store = store ?? WatchHistoryStore.instance;

  final String? accountScope;
  final WatchHistoryStore store;
  final ArtworkCache? artworkCache;
  final Future<void> Function(WatchHistoryEntry)? onResume;
  final bool Function(WatchHistoryEntry)? canResume;
  final Listenable? accountChanges;
  final bool Function()? isAccountCurrent;

  Future<void> _clear(BuildContext context, String account) async {
    final confirmed = await showGlassConfirmation(
      context,
      title: '清空观影历史？',
      message: '将删除当前账号在本机的所有观影记录和续播进度。此操作无法撤销。',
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
            final theme = Theme.of(context);
            final colors = theme.colorScheme;
            return ColoredBox(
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
                    centerTitle: false,
                    toolbarHeight: 68,
                    title: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '观影历史',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (snapshot.hasData)
                            Text(
                              '共 ${items.length} 条记录',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    actions: [
                      if (account != null && items.isNotEmpty)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 12),
                          child: IconButton.filledTonal(
                            tooltip: '清空历史',
                            style: IconButton.styleFrom(
                              backgroundColor: colors.surfaceContainerHigh,
                              foregroundColor: colors.onSurfaceVariant,
                            ),
                            onPressed: () => _clear(context, account),
                            icon: const Icon(Icons.delete_sweep_outlined),
                          ),
                        ),
                    ],
                  ),
                  body: SafeArea(
                    top: false,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 720),
                        child: account == null
                            ? const _HistoryNotice(
                                Icons.person_outline_rounded,
                                '登录后可查看观影历史',
                                '每个账号在本机单独保存观影进度',
                              )
                            : snapshot.hasError
                            ? const _HistoryNotice(
                                Icons.error_outline_rounded,
                                '暂时无法读取观影历史',
                                '请稍后重新打开此页',
                              )
                            : !snapshot.hasData
                            ? const LoadingIndicator(
                                semanticsLabel: '正在读取观影历史…',
                              )
                            : items.isEmpty
                            ? const _HistoryNotice(
                                Icons.history_rounded,
                                '还没有观影记录',
                                '在放映室观看影片后，进度会显示在这里',
                              )
                            : _timeline(context, account, items),
                      ),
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

  Widget _timeline(
    BuildContext context,
    String account,
    List<WatchHistoryEntry> items,
  ) {
    final now = DateTime.now();
    // Compare local calendar dates without letting daylight saving shift a day.
    final today = DateTime.utc(now.year, now.month, now.day);
    final groups = <String, List<WatchHistoryEntry>>{};
    for (final item in items) {
      final date = DateTime.fromMillisecondsSinceEpoch(item.watchedAtMs);
      final age = today
          .difference(DateTime.utc(date.year, date.month, date.day))
          .inDays;
      final group = switch (age) {
        <= 0 => '今天',
        1 => '昨天',
        < 7 => '近 7 天',
        _ => '更早',
      };
      (groups[group] ??= []).add(item);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: CustomScrollView(
        slivers: [
          for (final group in groups.entries) ...[
            SliverToBoxAdapter(
              child: _GroupHeading(group.key, group.value.length),
            ),
            SliverList.builder(
              itemCount: group.value.length,
              itemBuilder: (_, index) {
                final item = group.value[index];
                return Padding(
                  key: ValueKey(item.media.key),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _HistoryCard(
                    item: item,
                    cover: _cachedCover(
                      item.media,
                      artworkCache ?? ArtworkCache.shared,
                    ),
                    now: now,
                    onResume:
                        onResume != null && (canResume?.call(item) ?? true)
                        ? () => _perform(context, () => onResume!(item))
                        : null,
                    onDelete: () =>
                        _perform(context, () => store.delete(account, item)),
                  ),
                );
              },
            ),
          ],
          const SliverToBoxAdapter(child: SizedBox(height: 16)),
        ],
      ),
    );
  }
}

class _HistoryNotice extends StatelessWidget {
  const _HistoryNotice(this.icon, this.title, this.subtitle);
  final IconData icon;
  final String title, subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ThemePackEmptyIllustration(
            fallback: Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: colors.secondaryContainer,
                borderRadius: BorderRadius.circular(28),
              ),
              child: Icon(icon, size: 38, color: colors.onSecondaryContainer),
            ),
          ),
          const SizedBox(height: 20),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupHeading extends StatelessWidget {
  const _GroupHeading(this.label, this.count);
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      header: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 10),
        child: Row(
          children: [
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            _Pill(
              '$count',
              colors.secondaryContainer,
              colors.onSecondaryContainer,
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.label, this.fill, this.foreground);
  final String label;
  final Color fill, foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(shape: const StadiumBorder(), color: fill),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: foreground),
      ),
    ),
  );
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.now,
    required this.cover,
    required this.onResume,
    required this.onDelete,
  });
  final WatchHistoryEntry item;
  final DateTime now;
  final ArtworkData? cover;
  final VoidCallback? onResume;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pack = ThemePackScope.resolve(context).data;
    final kind = _MediaKind.of(item.media);
    final episode = item.media.episodeTitle;
    final secondary = theme.textTheme.bodySmall?.copyWith(
      color: colors.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final green = theme.brightness == Brightness.dark
        ? const Color(0xff89dfb4)
        : const Color(0xff176544);
    return Material(
      color: pack.cardFill(colors.surfaceContainerLow),
      shape: RoundedRectangleBorder(
        borderRadius: pack.radiusForCard(20),
        side: pack.cardBorder ?? BorderSide.none,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onResume,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
          child: Row(
            children: [
              _HistoryCover(item, kind, cover),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.media.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        if (kind.isSource ||
                            (episode.isEmpty && !item.completed))
                          _Pill(
                            kind.label,
                            colors.surfaceContainerHighest,
                            colors.onSurfaceVariant,
                          ),
                        if (episode.isNotEmpty)
                          _Pill(
                            episode,
                            colors.surfaceContainerHighest,
                            colors.onSurfaceVariant,
                          ),
                        if (item.completed)
                          _Pill(
                            '已看完',
                            Color.alphaBlend(
                              green.withValues(alpha: .13),
                              colors.surface,
                            ),
                            green,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 2,
                      children: [
                        if (!item.completed)
                          Text(
                            '已看 ${watchTimeLabel(item.positionMs)} / ${watchTimeLabel(item.durationMs)}',
                            style: secondary,
                          ),
                        Text(
                          _relativeTime(item.watchedAtMs, now),
                          style: secondary,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onResume != null)
                    IconButton.filledTonal(
                      tooltip: item.completed ? '重新播放' : '继续播放',
                      onPressed: onResume,
                      style: IconButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: Icon(
                        item.completed
                            ? Icons.replay_rounded
                            : Icons.play_arrow_rounded,
                      ),
                    ),
                  IconButton(
                    tooltip: '删除记录',
                    onPressed: onDelete,
                    color: colors.onSurfaceVariant,
                    iconSize: 19,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _MediaKind {
  movie('影片', Icons.movie_filter_rounded),
  series('剧集', Icons.video_library_rounded),
  bili('B 站', Icons.tv_rounded),
  network('网络', Icons.language_rounded),
  live('直播', Icons.sensors_rounded),
  drive('网盘', Icons.cloud_outlined);

  const _MediaKind(this.label, this.icon);
  final String label;
  final IconData icon;

  bool get isSource => switch (this) {
    bili || network || live || drive => true,
    _ => false,
  };

  // Some remote IDs are stored as digests. Only use explicit source markers.
  static final _source = RegExp(
    r'^(?:remote:)?(?:【|\[)?(bili(?:bili)?|b\s*站|live|直播|drive|quark|webdav|网盘|夸克网盘)(?:[:：_\-\s】\]]|$)',
    caseSensitive: false,
  );
  static final _bv = RegExp(r'^BV[a-zA-Z0-9]{10}(?:$|[\s:_-])');
  static final _biliPart = RegExp(r'^P\d+\s*·\s*');

  static _MediaKind of(WatchMedia media) {
    switch (media.sourceKind) {
      case 'bili':
        return bili;
      case 'network':
        return network;
      case 'live':
        return live;
      case 'drive':
        return drive;
      case null:
        return _legacyKind(media);
    }
    return _movieOrSeries(media);
  }

  static _MediaKind _legacyKind(WatchMedia media) {
    for (final value in {
      media.fileId,
      media.episodeId,
      media.work,
      media.coverKey,
      if (media.title.startsWith('【') ||
          media.title.startsWith('[') ||
          _bv.hasMatch(media.title))
        media.title,
    }.whereType<String>()) {
      if (_bv.hasMatch(value)) return bili;
      final source = _source.firstMatch(value)?[1]?.toLowerCase();
      if (source == null) continue;
      if (source == 'live' || source == '直播') return live;
      if (source.startsWith('b')) return bili;
      return drive;
    }
    if (_biliPart.hasMatch(media.title)) return bili;
    return _movieOrSeries(media);
  }

  static _MediaKind _movieOrSeries(WatchMedia media) =>
      media.episodeNumber != null || media.episodeTitle.isNotEmpty
      ? series
      : movie;
}

// Read only existing bytes. ArtworkCache.load can fetch or refresh a URL.
ArtworkData? _cachedCover(WatchMedia media, ArtworkCache cache) {
  final scope = media.cacheScope;
  for (final key in {media.work?.toString(), media.coverKey}.nonNulls) {
    for (final slot in const ['poster', 'backdrop']) {
      final url = cache.resolve(scope, key, slot, null);
      if (url == null || !url.startsWith('https://')) continue;
      if (cache.peek(url) case final data?) return data;
    }
  }
  // Artwork's playback identity also includes the owner and selected file.
  final owner = (jsonDecode(scope) as List).elementAtOrNull(3);
  final identity = jsonEncode([
    scope,
    media.roomId,
    owner,
    (media.work ?? media.fileId).toString(),
    'playback',
    media.fileId,
  ]);
  final selected = cache.cover(identity);
  return selected == null ? null : cache.peek(selected);
}

class _HistoryCover extends StatelessWidget {
  const _HistoryCover(this.item, this.kind, this.data);
  final ArtworkData? data;
  final WatchHistoryEntry item;
  final _MediaKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final accent = switch (kind) {
      _MediaKind.movie => colors.primary,
      _MediaKind.series => colors.tertiary,
      _MediaKind.network => colors.primary,
      _MediaKind.bili =>
        dark ? const Color(0xffffb1cf) : const Color(0xffa63165),
      _MediaKind.live =>
        dark ? const Color(0xffffb68c) : const Color(0xff994511),
      _MediaKind.drive =>
        dark ? const Color(0xff8bd7f7) : const Color(0xff126082),
    };
    final data = this.data;
    return SizedBox(
      width: 68,
      height: 90,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color.lerp(colors.surface, accent, .10)!,
                    Color.lerp(colors.surface, accent, .32)!,
                  ],
                ),
              ),
              child: Icon(kind.icon, size: 30, color: accent),
            ),
            if (data != null) ...[
              Image.memory(
                data.bytes,
                fit: BoxFit.cover,
                cacheWidth: 240,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
                frameBuilder: (context, child, frame, sync) =>
                    sync || MediaQuery.disableAnimationsOf(context)
                    ? child
                    : AnimatedOpacity(
                        duration: const Duration(milliseconds: 180),
                        opacity: frame == null ? 0 : 1,
                        child: child,
                      ),
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.center,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, Colors.black45],
                  ),
                ),
              ),
            ] else if (item.media.coverUrl case final url?)
              Image.network(
                url,
                fit: BoxFit.cover,
                headers: publicCoverHeaders(url),
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            PositionedDirectional(
              start: 8,
              end: 8,
              bottom: 8,
              child: LinearProgressIndicator(
                value: item.completed ? 1 : item.positionMs / item.durationMs,
                minHeight: 4,
                borderRadius: BorderRadius.circular(4),
                color: data == null ? accent : Colors.white,
                backgroundColor: data == null
                    ? accent.withValues(alpha: .22)
                    : Colors.black54,
                stopIndicatorRadius: 0,
                trackGap: 0,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _relativeTime(int time, DateTime now) {
  final date = DateTime.fromMillisecondsSinceEpoch(time);
  final elapsed = now.difference(date);
  if (elapsed.inMinutes < 1) return '刚刚';
  if (elapsed.inHours < 1) return '${elapsed.inMinutes} 分钟前';
  if (elapsed.inDays < 1) return '${elapsed.inHours} 小时前';
  if (elapsed.inDays < 7) return '${elapsed.inDays} 天前';
  return '${date.year} 年 ${date.month} 月 ${date.day} 日';
}
