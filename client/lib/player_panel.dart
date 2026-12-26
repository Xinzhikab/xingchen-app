import 'package:material_ui/material_ui.dart';

import 'library_entry.dart';
import 'room.dart';

String seasonName(Object? season) => switch (int.tryParse('$season')) {
  0 => '特别篇',
  final int n => '第 $n 季',
  _ => season?.toString() ?? '未分季',
};

class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.room,
    required this.items,
    required this.live,
    required this.select,
    this.close,
  });
  final Room room;
  final List<Map> items;
  final bool live;
  final ValueChanged<Map>? select;
  final VoidCallback? close;
  @override
  Widget build(BuildContext context) {
    final members = room.members;
    return Material(
      color: Theme.of(context).colorScheme.surface,
      child: DefaultTabController(
        length: 2,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TabBar(
                    tabs: [
                      Tab(text: live ? '频道' : '选集'),
                      const Tab(text: '房间'),
                    ],
                  ),
                ),
                if (close != null)
                  IconButton(
                    tooltip: '关闭面板',
                    onPressed: close,
                    icon: const Icon(Icons.close_rounded),
                  ),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _Episodes(
                    key: ValueKey((room.id, room.currentFile?['work'], live)),
                    panel: this,
                  ),
                  ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      ListTile(
                        title: Text('房间 ${room.id}'),
                        subtitle: Text(
                          '${members.length} 位成员 · ${room.status}',
                        ),
                      ),
                      for (final member in members)
                        ListTile(
                          leading: const CircleAvatar(
                            child: Icon(Icons.person_outline),
                          ),
                          title: Text(
                            (member['nickname'] ?? member['username'] ?? '成员')
                                .toString(),
                          ),
                          trailing:
                              member['isOwner'] == true ||
                                  member['username'] != null &&
                                      member['username'] ==
                                          room.data['ownerUsername']
                              ? const Text('房主')
                              : null,
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Episodes extends StatefulWidget {
  const _Episodes({super.key, required this.panel});
  final PlayerPanel panel;
  @override
  State<_Episodes> createState() => _EpisodesState();
}

class _EpisodesState extends State<_Episodes> {
  bool list = false;
  String? season;
  int? page;
  static const pageSize = 30;
  final currentEpisodeKey = GlobalKey();

  void locateCurrent() {
    setState(() {
      season = null;
      page = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = currentEpisodeKey.currentContext;
      if (target != null) {
        Scrollable.ensureVisible(
          target,
          alignment: .45,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  PlayerPanel get panel => widget.panel;

  @override
  void didUpdateWidget(_Episodes old) {
    super.didUpdateWidget(old);
    if (old.panel.room.playback['fileId'] != panel.room.playback['fileId']) {
      season = null;
      page = null;
    }
  }

  Future<void> pick(List<Map> files) async {
    if (panel.select == null) return;
    if (files.length == 1) {
      panel.select!(files.first);
      return;
    }
    final original = panel.room;
    final choice = await showModalBottomSheet<Map>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Text('选择版本', style: Theme.of(sheet).textTheme.titleMedium),
            ),
            for (final file in files)
              ListTile(
                selected: original.isCurrent(file),
                leading: Icon(
                  original.isCurrent(file)
                      ? Icons.check_circle_rounded
                      : Icons.radio_button_unchecked,
                ),
                title: Text(LibraryEntry.fileName(file)),
                subtitle: file['versionTags'] == null
                    ? null
                    : Text(file['versionTags'].toString()),
                onTap: () => Navigator.pop(sheet, file),
              ),
          ],
        ),
      ),
    );
    if (!mounted ||
        choice == null ||
        original.selection != panel.room.selection ||
        original.data['generation'] != panel.room.data['generation']) {
      return;
    }
    final latest = panel.items
        .where((f) => f['id'] == choice['id'])
        .firstOrNull;
    if (latest != null) panel.select?.call(latest);
  }

  @override
  Widget build(BuildContext context) {
    final room = panel.room, current = room.currentFile;
    String group(Map f) => panel.live ? '' : f['season']?.toString() ?? '';
    final seasons = panel.items.map(group).toSet();
    final selectedSeason = current == null ? '' : group(current);
    final chosen = seasons.contains(season)
        ? season!
        : seasons.contains(selectedSeason)
        ? selectedSeason
        : seasons.firstOrNull ?? '';
    final groups = <Object, List<Map>>{};
    for (final f in panel.items.where((f) => group(f) == chosen)) {
      final key = panel.live ? f : f['episode']?.toString() ?? f;
      (groups[key] ??= []).add(f);
    }
    final rows = groups.values.toList();
    final series =
        !panel.live &&
        rows.isNotEmpty &&
        rows.every((g) => g.first['episode'] != null);
    final grid = series && !list;
    final active = rows.indexWhere((g) => g.any(room.isCurrent));
    final pages = (rows.length / pageSize).ceil();
    final index = (page ?? active ~/ pageSize).clamp(
      0,
      pages > 0 ? pages - 1 : 0,
    );
    final currentRows = rows.skip(index * pageSize).take(pageSize).toList();
    String range(int i) {
      final first = i * pageSize,
          last = (first + pageSize - 1).clamp(0, rows.length - 1);
      return series
          ? '${rows[first].first['episode']}–${rows[last].first['episode']}'
          : '${first + 1}–${last + 1}';
    }

    final colors = Theme.of(context).colorScheme;
    return CustomScrollView(
      key: ValueKey((chosen, index, grid, room.playback['fileId'])),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        current?['workTitle']?.toString() ?? room.title,
                        style: Theme.of(context).textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        [
                          if (series) '共 ${rows.length} 集',
                          if (panel.live) '${rows.length} 个频道',
                          if (!series && !panel.live && rows.isNotEmpty)
                            '${rows.length} 个版本',
                          if (panel.select == null) '跟随播放',
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (seasons.length > 1)
                  PopupMenuButton<String>(
                    tooltip: '切换季',
                    onSelected: (v) => setState(() {
                      season = v;
                      page = 0;
                    }),
                    itemBuilder: (_) => [
                      for (final s in seasons)
                        PopupMenuItem(
                          value: s,
                          child: Text(seasonName(s.isEmpty ? null : s)),
                        ),
                    ],
                    child: Row(
                      children: [
                        Text(seasonName(chosen.isEmpty ? null : chosen)),
                        const Icon(Icons.arrow_drop_down),
                      ],
                    ),
                  ),
                if (panel.items.any(room.isCurrent))
                  IconButton(
                    tooltip: '定位当前集',
                    onPressed: locateCurrent,
                    icon: const Icon(Icons.my_location_rounded, size: 20),
                  ),
                if (series)
                  IconButton(
                    tooltip: grid ? '切换为列表视图' : '切换为网格视图',
                    onPressed: () => setState(() => list = !list),
                    icon: Icon(
                      grid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                      size: 21,
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (pages > 1)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 52,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: pages,
                itemBuilder: (_, i) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    selected: index == i,
                    showCheckmark: false,
                    label: Text(range(i)),
                    onSelected: (_) => setState(() => page = i),
                  ),
                ),
              ),
            ),
          ),
        if (rows.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(child: Text(panel.live ? '暂无其他频道' : '暂无其他集数或版本')),
          )
        else
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: LayoutBuilder(
                builder: (_, constraints) {
                  final columns = grid
                      ? (constraints.maxWidth / 78).ceil().clamp(1, 30)
                      : 1;
                  final width =
                      (constraints.maxWidth - 8 * (columns - 1)) / columns;
                  return Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: currentRows.map((files) {
                      final selected = files.any(room.isCurrent);
                      final f =
                          files.where(room.isCurrent).firstOrNull ??
                          files.first;
                      return SizedBox(
                        width: width,
                        height: grid ? 52 : 60,
                        child: Semantics(
                          key: selected ? currentEpisodeKey : null,
                          selected: selected,
                          child: Material(
                            color: selected
                                ? colors.primaryContainer
                                : colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(12),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              key: ValueKey(('pick', f['id'].toString())),
                              onTap:
                                  panel.select == null ||
                                      (selected && files.length == 1)
                                  ? null
                                  : () => pick(files),
                              child: Padding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: grid ? 4 : 12,
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: grid
                                      ? CrossAxisAlignment.center
                                      : CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      mainAxisAlignment: grid
                                          ? MainAxisAlignment.center
                                          : MainAxisAlignment.start,
                                      children: [
                                        if (selected)
                                          Icon(
                                            Icons.equalizer_rounded,
                                            size: 16,
                                            color: colors.primary,
                                          ),
                                        Flexible(
                                          child: Text(
                                            grid
                                                ? '${f['episode']}'
                                                : LibraryEntry.fileName(f),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: selected
                                                  ? colors.onPrimaryContainer
                                                  : colors.onSurface,
                                              fontWeight: selected
                                                  ? FontWeight.bold
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (files.length > 1)
                                      Text(
                                        '${files.length} 版本',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: colors.onSurfaceVariant,
                                          fontSize: 10,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}
