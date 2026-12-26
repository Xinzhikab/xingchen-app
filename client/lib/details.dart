import 'package:material_ui/material_ui.dart';

import 'artwork.dart';
import 'library_entry.dart';
import 'room.dart';

/// Kazumi-style detail page entry point.
///
/// The previous Star/Fladder composite page is kept in details_legacy.dart for
/// history only and is not part of the runtime route.
class WorkDetails extends StatefulWidget {
  const WorkDetails({
    super.key,
    this.correct,
    this.localLookup,
    this.personal,
    this.refresh,
    required this.item,
    required this.room,
    required this.favorite,
    this.initiallySaved = false,
    required this.onPlay,
    this.episode,
  });

  final VoidCallback? correct, refresh;
  final Future<Map?> Function(bool force)? localLookup;
  final Map? personal;
  final LibraryEntry item;
  final Room room;
  final bool initiallySaved;
  final Object? episode;
  final Future<bool> Function()? favorite;
  final VoidCallback onPlay;

  @override
  State<WorkDetails> createState() => _WorkDetailsState();
}

class _WorkDetailsState extends State<WorkDetails> {
  late bool saved = widget.initiallySaved;
  bool saving = false;

  Future<void> toggleFavorite() async {
    if (saving || widget.favorite == null) return;
    setState(() => saving = true);
    try {
      final value = await widget.favorite!();
      if (mounted) setState(() => saved = value);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Widget tabBody(String title, {String? body}) => CustomScrollView(
    key: PageStorageKey<String>(title),
    slivers: [
      SliverOverlapInjector(
        handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
      ),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 120),
        sliver: SliverList.list(
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            if (body != null) ...[
              const SizedBox(height: 12),
              Text(body, style: Theme.of(context).textTheme.bodyLarge),
            ],
          ],
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final backdrop = Artwork(
      room: widget.room,
      entry: widget.item,
      slot: 'backdrop',
      fallback: const ColoredBox(color: Color(0xff171923)),
    );
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        backgroundColor: const Color(0xff15161b),
        body: NestedScrollView(
          headerSliverBuilder: (context, innerBoxIsScrolled) => [
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: SliverAppBar.medium(
                pinned: true,
                title: innerBoxIsScrolled ? Text(widget.item.title) : null,
                actions: [
                  IconButton(
                    tooltip: saved ? '取消收藏' : '收藏',
                    onPressed: saving ? null : toggleFavorite,
                    icon: Icon(saved ? Icons.favorite : Icons.favorite_border),
                  ),
                ],
                flexibleSpace: FlexibleSpaceBar(
                  background: Stack(
                    fit: StackFit.expand,
                    children: [
                      backdrop,
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xff15161b)],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                bottom: const TabBar(
                  isScrollable: true,
                  tabs: [
                    Tab(text: '概览'),
                    Tab(text: '吐槽'),
                    Tab(text: '角色'),
                    Tab(text: '关联'),
                    Tab(text: '制作人员'),
                  ],
                ),
              ),
            ),
          ],
          body: TabBarView(
            children: [
              tabBody('概览', body: widget.item.title),
              tabBody('吐槽', body: '暂无吐槽'),
              tabBody('角色', body: '暂无角色资料'),
              tabBody('关联', body: '暂无关联作品'),
              tabBody('制作人员', body: '暂无制作人员资料'),
            ],
          ),
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: widget.onPlay,
          icon: const Icon(Icons.play_arrow_rounded),
          label: const Text('开始观看'),
        ),
      ),
    );
  }
}
