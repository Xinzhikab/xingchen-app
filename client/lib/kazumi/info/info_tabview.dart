// Adapted from Predidit/Kazumi under GPLv3.
import 'package:material_ui/material_ui.dart';

import '../../artwork.dart';
import '../../library_entry.dart';
import '../../library_work_info.dart';
import '../../room.dart';

class InfoTabView extends StatefulWidget {
  const InfoTabView({
    super.key,
    required this.tabController,
    required this.item,
    required this.info,
    required this.room,
    required this.loading,
  });
  final TabController tabController;
  final LibraryEntry item;
  final WorkInfo info;
  final Room room;
  final bool loading;
  @override
  State<InfoTabView> createState() => _InfoTabViewState();
}

class _InfoTabViewState extends State<InfoTabView> {
  bool fullIntro = false;
  Widget page(String name, List<Widget> content, String empty) => Builder(
    builder: (context) => CustomScrollView(
      key: PageStorageKey<String>(name),
      slivers: [
        SliverOverlapInjector(
          handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          sliver: SliverList.list(
            children: content.isEmpty
                ? [Text(widget.loading ? '正在读取本机资料…' : empty)]
                : content,
          ),
        ),
      ],
    ),
  );
  List<Widget> rows(dynamic data, String field) => [
    for (final entry in data is List ? data : const [])
      if (entry is String && entry.trim().isNotEmpty)
        ListTile(title: Text(entry))
      else if (entry is Map && (entry[field] ?? entry['name']) is String)
        ListTile(
          title: Text(entry[field] ?? entry['name']),
          subtitle: entry['role'] is String ? Text(entry['role']) : null,
        ),
  ];
  @override
  Widget build(BuildContext context) {
    final info = widget.info, meta = widget.item.meta;
    final tags = workNames(meta['genres'] ?? meta['genre']);
    return TabBarView(
      controller: widget.tabController,
      children: [
        page('概览', [
          Text('简介', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (info.overview.isEmpty)
            Text(widget.loading ? '正在读取本机资料…' : '暂无简介')
          else
            LayoutBuilder(
              builder: (context, box) {
                final tp = TextPainter(
                  text: TextSpan(
                    text: info.overview,
                    style: DefaultTextStyle.of(context).style,
                  ),
                  textDirection: Directionality.of(context),
                  textScaler: MediaQuery.textScalerOf(context),
                  maxLines: 7,
                )..layout(maxWidth: box.maxWidth);
                final more = tp.didExceedMaxLines;
                tp.dispose();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      info.overview,
                      maxLines: fullIntro ? null : 7,
                      overflow: fullIntro
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                    ),
                    if (more)
                      TextButton(
                        onPressed: () => setState(() => fullIntro = !fullIntro),
                        child: Text(fullIntro ? '收起' : '展开全文'),
                      ),
                  ],
                );
              },
            ),
          if (tags.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Wrap(
                spacing: 8,
                children: [for (final tag in tags) Chip(label: Text(tag))],
              ),
            ),
          if (info.aliases.isNotEmpty) Text('别名 · ${info.aliases.join(' / ')}'),
        ], ''),
        page('吐槽', rows(meta['comments'], 'content'), '暂无本机短评'),
        page('角色', [
          ...rows(meta['characters'], 'name'),
          for (final (i, name) in info.cast.indexed)
            ListTile(
              leading: ClipOval(
                child: SizedBox.square(
                  dimension: 44,
                  child: Artwork(
                    room: widget.room,
                    entry: widget.item,
                    slot: 'cast$i',
                    fallback: const Icon(Icons.person_outline),
                  ),
                ),
              ),
              title: Text(name),
              subtitle: const Text('演员'),
            ),
        ], '暂无角色或演员资料'),
        page('关联', rows(meta['relations'], 'title'), '暂无关联作品'),
        page('制作人员', [
          for (final name in info.directors)
            ListTile(title: Text(name), subtitle: const Text('导演')),
          ...rows(meta['staff'], 'name'),
        ], '暂无制作人员资料'),
      ],
    );
  }
}
