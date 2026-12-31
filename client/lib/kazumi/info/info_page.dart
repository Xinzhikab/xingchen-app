// Adapted from Predidit/Kazumi under GPLv3. See third_party/kazumi.
import 'dart:ui';

import 'package:material_ui/material_ui.dart';

import '../../artwork.dart';
import '../../library_entry.dart';
import '../../library_work_info.dart';
import '../../room.dart';
import '../../ui/liquid_glass/controls.dart';
import '../bean/card/bangumi_info_card.dart';
import 'info_tabview.dart';

class InfoPage extends StatefulWidget {
  const InfoPage({
    super.key,
    required this.item,
    required this.room,
    required this.playback,
    this.favorite,
    this.initiallySaved = false,
    this.lookup,
    this.correct,
  });
  final LibraryEntry item;
  final Room room;
  final Widget Function(BuildContext, LibraryEntry) playback;
  final Future<bool> Function()? favorite;
  final bool initiallySaved;
  final Future<Map?> Function(bool)? lookup;
  final VoidCallback? correct;
  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage>
    with SingleTickerProviderStateMixin {
  static const List<String> _infoTabs = <String>[
    '概览',
    '吐槽',
    '角色',
    '关联',
    '制作人员',
  ];
  late final TabController infoTabController;
  late LibraryEntry item = widget.item;
  late bool saved = widget.initiallySaved;
  bool saving = false, loading = false;
  @override
  void initState() {
    super.initState();
    infoTabController = TabController(length: _infoTabs.length, vsync: this);
    _load(false);
  }

  @override
  void dispose() {
    infoTabController.dispose();
    super.dispose();
  }

  Future<void> _load(bool force) async {
    if (widget.lookup == null || loading) return;
    setState(() => loading = true);
    try {
      final data = await widget.lookup!(force);
      if (!mounted) return;
      if (data != null) {
        item = LibraryEntry(widget.item.files, {...widget.item.meta, ...data});
      } else if (force) {
        _message('暂无匹配资料');
      }
    } catch (_) {
      if (mounted) _message('资料更新失败，已保留本机内容');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _collect() async {
    if (saving) return;
    setState(() => saving = true);
    try {
      final value = await widget.favorite!();
      if (mounted) saved = value;
    } catch (_) {
      if (mounted) _message('收藏更新失败');
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> _showActions(BuildContext anchor) async {
    final action = await showGlassPopupMenu<String>(
      context: anchor,
      width: 228,
      builder: (menu) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            enabled: !loading,
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('刷新本机资料'),
            onTap: loading ? null : () => Navigator.pop(menu, 'refresh'),
          ),
          if (widget.correct != null)
            ListTile(
              leading: const Icon(Icons.manage_search_rounded),
              title: const Text('纠正本机匹配'),
              onTap: () => Navigator.pop(menu, 'correct'),
            ),
        ],
      ),
    );
    if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (action == 'refresh') {
      await _load(true);
    } else if (action == 'correct') {
      Navigator.pop(context);
      widget.correct?.call();
    }
  }

  void _startWatching() {
    showGlassSheet<void>(
      context: context,
      builder: (sheet) => FractionallySizedBox(
        heightFactor: .88,
        child: Theme(
          data: Theme.of(sheet).copyWith(
            scaffoldBackgroundColor: Colors.transparent,
            appBarTheme: const AppBarThemeData(
              backgroundColor: Colors.transparent,
              surfaceTintColor: Colors.transparent,
            ),
          ),
          child: widget.playback(context, item),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final episodes = item.files
        .where((f) => f['episode'] != null)
        .map((f) => (f['season'], f['episode']))
        .toSet();
    final info = WorkInfo.fromRoom(
      {
        ...item.meta.cast<String, dynamic>(),
        if (item.year > 0) 'year': item.year,
      },
      movie: episodes.isEmpty && item.genre != 2,
      episodes: episodes.length,
    );
    final collect = widget.favorite == null
        ? null
        : IconButton(
            tooltip: saved ? '取消收藏' : '收藏片目',
            onPressed: saving ? null : _collect,
            icon: Icon(saved ? Icons.favorite : Icons.favorite_border),
          );
    Widget poster(Widget fallback) => Artwork(
      room: widget.room,
      entry: item,
      slot: 'poster',
      fallback: fallback,
    );
    return Scaffold(
      body: NestedScrollView(
        headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
          return <Widget>[
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: SliverLayoutBuilder(
                builder: (context, constraints) {
                  final collapsed = constraints.scrollOffset >= 208;
                  return SliverAppBar.medium(
                    pinned: true,
                    automaticallyImplyLeading: false,
                    scrolledUnderElevation: 0,
                    leading: IconButton(
                      tooltip: '返回',
                      onPressed: () => Navigator.maybePop(context),
                      icon: const Icon(Icons.arrow_back),
                    ),
                    actions: [
                      if (collapsed) ?collect,
                      if (widget.lookup != null)
                        Builder(
                          builder: (anchor) => IconButton(
                            tooltip: '资料操作',
                            icon: const Icon(Icons.more_vert_rounded),
                            onPressed: () => _showActions(anchor),
                          ),
                        ),
                    ],
                    stretch: true,
                    centerTitle: false,
                    expandedHeight: 308 + kTextTabBarHeight + kToolbarHeight,
                    flexibleSpace: FlexibleSpaceBar(
                      centerTitle: false,
                      titlePadding: EdgeInsets.only(
                        left: 56,
                        right: widget.lookup != null && collect != null
                            ? 108
                            : 56,
                        bottom: kTextTabBarHeight + 14,
                      ),
                      title: collapsed
                          ? Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            )
                          : null,
                      collapseMode: CollapseMode.pin,
                      background: Stack(
                        children: [
                          Positioned.fill(
                            bottom: kTextTabBarHeight,
                            child: IgnorePointer(
                              child: _InfoHeaderBackground(
                                image: poster(const SizedBox.shrink()),
                              ),
                            ),
                          ),
                          if (!collapsed)
                            SafeArea(
                              bottom: false,
                              child: Align(
                                alignment: Alignment.topCenter,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    kToolbarHeight,
                                    16,
                                    0,
                                  ),
                                  child: BangumiInfoCardV(
                                    item: item,
                                    info: info,
                                    poster: poster(
                                      ColoredBox(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerHighest,
                                        child: const Center(
                                          child: Icon(
                                            Icons.movie_outlined,
                                            size: 40,
                                          ),
                                        ),
                                      ),
                                    ),
                                    collect: collect,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    forceElevated: innerBoxIsScrolled,
                    bottom: TabBar(
                      controller: infoTabController,
                      isScrollable: true,
                      tabAlignment: TabAlignment.center,
                      dividerHeight: 0,
                      tabs: _infoTabs.map((name) => Tab(text: name)).toList(),
                    ),
                  );
                },
              ),
            ),
          ];
        },
        body: InfoTabView(
          tabController: infoTabController,
          item: item,
          info: info,
          room: widget.room,
          loading: loading,
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        tooltip: '开始观看',
        onPressed: _startWatching,
        label: const Text('开始观看'),
        icon: const Icon(Icons.play_arrow_rounded),
      ),
    );
  }
}

class _InfoHeaderBackground extends StatelessWidget {
  const _InfoHeaderBackground({required this.image});

  static const double _downsample = 0.5;
  static const double _blurSigma = 15.0;
  static const double _opacity = 0.4;
  static const double _edgeBleed = 32.0;
  static const double _bottomFeatherHeight = 48.0;

  final Widget image;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }

        final rasterWidth = width * _downsample;
        final rasterHeight = (height + _edgeBleed) * _downsample;

        final backgroundColor = Theme.of(context).scaffoldBackgroundColor;

        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ShaderMask(
                shaderCallback: (bounds) {
                  return const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.transparent],
                    stops: [0.8, 1],
                  ).createShader(bounds);
                },
                child: Align(
                  alignment: Alignment.topCenter,
                  child: RepaintBoundary(
                    child: Transform.scale(
                      scale: 1 / _downsample,
                      alignment: Alignment.topCenter,
                      filterQuality: FilterQuality.low,
                      child: SizedBox(
                        width: rasterWidth,
                        height: rasterHeight,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: _blurSigma * _downsample,
                            sigmaY: _blurSigma * _downsample,
                          ),
                          child: Opacity(opacity: _opacity, child: image),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _bottomFeatherHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        backgroundColor.withValues(alpha: 0),
                        backgroundColor.withValues(alpha: 0.55),
                        backgroundColor,
                      ],
                      stops: const [0, 0.72, 1],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
