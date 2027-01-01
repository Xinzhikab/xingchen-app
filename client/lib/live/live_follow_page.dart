import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import '../collection_cover.dart';
import '../kazumi/bean/widget/loading_indicator.dart';
import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../theme_pack/theme_pack_widgets.dart';
import 'live_follow_store.dart';
import 'live_site.dart';

class LiveFollowPage extends StatefulWidget {
  const LiveFollowPage({
    super.key,
    required this.registry,
    required this.session,
    required this.onOpen,
  });
  final LiveSiteRegistry registry;
  final int session;
  final Future<LivePlaybackRequest?> Function(BuildContext, LiveFollowEntry)
  onOpen;

  @override
  State<LiveFollowPage> createState() => _LiveFollowPageState();
}

typedef _Status = ({bool live, int? online, LiveFollowEntry entry});

class _LiveFollowPageState extends State<LiveFollowPage> {
  final _store = LiveFollowStore.instance;
  final _statuses = <String, _Status?>{};
  LivePlatform? _platform;
  bool _busy = false;
  bool get _current => mounted && widget.session == _store.generation;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    await _store.ready;
    if (!_current) return;
    final pending = _store.entries.iterator;
    final updates = <LiveFollowEntry>[];
    Future<void> worker() async {
      while (_current && pending.moveNext()) {
        final entry = pending.current;
        if (!_store.contains(entry.key)) continue;
        _Status? status;
        try {
          final room = await widget.registry[entry.platform].getRoomDetail(
            entry.roomId,
          );
          if (!_current) return;
          final fresh = entry.withMetadata(
            LiveFollowEntry.fromRoom(room, entry.roomId),
          );
          status = (live: room.isLive, online: room.online, entry: fresh);
          updates.add(fresh);
        } catch (error) {
          if (error is LiveException && error.code == LiveError.offline) {
            status = (live: false, online: null, entry: entry);
          }
        }
        if (_current) setState(() => _statuses[entry.key] = status);
      }
    }

    await Future.wait(List.generate(3, (_) => worker()));
    if (!_current) return;
    if (updates.isNotEmpty) await _store.updateMetadata(updates);
    if (_current) setState(() => _busy = false);
  }

  Future<void> _open(LiveFollowEntry entry) async {
    if (!_current || !widget.registry.platforms.contains(entry.platform)) {
      return;
    }
    final request = await widget.onOpen(context, entry);
    if (mounted &&
        _current &&
        request != null &&
        ModalRoute.of(context)?.isCurrent == true) {
      Navigator.pop(context, request);
    }
  }

  Future<void> _remove(LiveFollowEntry entry) async {
    if (!_current) return;
    final saved = await _store.remove(entry.siteId, entry.roomId);
    if (!mounted || !_current) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          content: Text(saved ? '已取消关注' : '取消关注失败，请重试'),
          action: !saved
              ? null
              : SnackBarAction(
                  label: '撤销',
                  onPressed: () {
                    if (_current) _store.restore(entry);
                  },
                ),
        ),
      );
  }

  Widget _list() {
    if (!_current) {
      return const Center(child: Text('账号已切换，请重新打开页面'));
    }
    if (_store.loading) {
      return const Center(child: LoadingIndicator());
    }
    if (!_store.available) {
      return const Center(child: Text('暂时无法读取关注列表'));
    }
    final rows = _store.entries
        .where((e) => _platform == null || e.platform == _platform)
        .toList();
    final sorted = [
      ...rows.where((e) => _statuses[e.key]?.live == true),
      ...rows.where((e) => _statuses[e.key]?.live != true),
    ];
    if (sorted.isEmpty) {
      return Center(
        child: Text(
          _platform == null ? '在直播间点击爱心即可关注主播' : '还没有关注${_platform!.label}主播',
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
      itemCount: sorted.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final saved = sorted[i];
        final fresh = _statuses[saved.key]?.entry;
        final entry = fresh != null && fresh.followedAtMs == saved.followedAtMs
            ? fresh
            : saved;
        return _FollowCard(
          key: ValueKey(entry.key),
          entry: entry,
          status: _statuses[entry.key],
          pending: _busy && !_statuses.containsKey(entry.key),
          open: () => _open(entry),
          remove: () => _remove(entry),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _store,
    builder: (context, _) => ColoredBox(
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
            title: const Text('全平台关注'),
            actions: [
              if (_busy && _current)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: LoadingIndicator(size: 24, semanticsLabel: '刷新开播状态'),
                )
              else
                IconButton(
                  tooltip: '刷新开播状态',
                  icon: const Icon(Icons.refresh_rounded),
                  onPressed: _current ? _refresh : null,
                ),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                      child: Row(
                        children: [
                          for (final site in <LivePlatform?>[
                            null,
                            ...LivePlatform.values,
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(site?.label ?? '全部'),
                                selected: site == _platform,
                                shape: const StadiumBorder(),
                                side: BorderSide.none,
                                showCheckmark: false,
                                onSelected: (_) =>
                                    setState(() => _platform = site),
                              ),
                            ),
                        ],
                      ),
                    ),
                    Expanded(child: _list()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _FollowCard extends StatelessWidget {
  const _FollowCard({
    super.key,
    required this.entry,
    required this.status,
    required this.pending,
    required this.open,
    required this.remove,
  });
  final LiveFollowEntry entry;
  final _Status? status;
  final bool pending;
  final VoidCallback open, remove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pack = ThemePackScope.resolve(context).data;
    final live = status?.live == true;
    final online = status?.online;
    final label = live
        ? 'LIVE'
        : pending
        ? '查询中'
        : status == null
        ? '状态未知'
        : '未开播';
    return Material(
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
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: open,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 4, 14),
          child: Row(
            children: [
              CollectionCover(
                entry.cover.isEmpty ? entry.avatar : entry.cover,
                placeholder: Icons.live_tv_rounded,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.anchorName.isEmpty
                          ? '直播间 ${entry.roomId}'
                          : entry.anchorName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (entry.title.isNotEmpty)
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    const SizedBox(height: 6),
                    DefaultTextStyle(
                      style: theme.textTheme.labelMedium!.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (live)
                            Icon(
                              Icons.circle,
                              size: 8,
                              color: colors.error,
                              semanticLabel: '直播中',
                            ),
                          Text(
                            label,
                            style: live
                                ? TextStyle(
                                    color: colors.error,
                                    fontWeight: FontWeight.bold,
                                  )
                                : null,
                          ),
                          Text(entry.platform.label),
                          if (live && online != null) Text('$online 在线'),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '取消关注',
                onPressed: remove,
                icon: Icon(Icons.favorite_rounded, color: colors.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
