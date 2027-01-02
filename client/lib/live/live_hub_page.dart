import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';

import '../bilibili/bili_account.dart';
import '../bilibili/bili_auth.dart';
import '../douyin/douyin_account.dart';
import '../douyin/douyin_auth.dart';
import '../party_covers.dart';
import '../remote_diagnostics.dart';
import '../ui/liquid_glass/controls.dart';
import '../video_log.dart';
import 'douyin_live_site.dart';
import 'live_follow_page.dart';
import 'live_follow_store.dart';
import 'live_link_parser.dart';
import 'live_site.dart';

export 'live_models.dart' show LivePlaybackRequest;

part 'live_play_sheet.dart';

Color _blue(ColorScheme colors) => colors.brightness == Brightness.dark
    ? const Color(0xffa9caff)
    : const Color(0xff174b92);

Color _tint(ColorScheme colors) => Color.alphaBlend(
  _blue(colors).withValues(alpha: .055),
  colors.brightness == Brightness.dark
      ? colors.surfaceContainer
      : colors.surface,
);

String _error(Object error) =>
    error is LiveException ? error.code.message : LiveError.network.message;

class LiveHubPage extends StatefulWidget {
  const LiveHubPage({
    super.key,
    required this.onPlayLive,
    this.registry,
    this.linkParser = const LiveLinkParser(),
    this.auth,
    this.douyinAuth,
  });
  final BiliAuth? auth;
  final DouyinAuth? douyinAuth;
  final ValueChanged<LivePlaybackRequest> onPlayLive;
  final LiveSiteRegistry? registry;
  final LiveLinkParser linkParser;
  @override
  State<LiveHubPage> createState() => _LiveHubPageState();
}

class _LiveHubPageState extends State<LiveHubPage> {
  final _session = LiveFollowStore.instance.generation;
  final _search = TextEditingController();
  final _scroll = ScrollController();
  final _rooms = <LiveRoomItem>[];
  final _categories = <String, LiveCategory>{};
  late LiveSiteRegistry _sites;
  late LivePlatform _platform;
  String _keyword = '';
  LiveCategory? _category;
  int _epoch = 0, _page = 0;
  bool _loading = false, _more = true;
  String? _failure;
  int _linkEpoch = 0;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_paginate);
    widget.auth?.addListener(_credentialsChanged);
    widget.douyinAuth?.addListener(_credentialsChanged);
    _start();
  }

  @override
  void didUpdateWidget(LiveHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.auth != widget.auth) {
      oldWidget.auth?.removeListener(_credentialsChanged);
      widget.auth?.addListener(_credentialsChanged);
    }
    if (oldWidget.douyinAuth != widget.douyinAuth) {
      oldWidget.douyinAuth?.removeListener(_credentialsChanged);
      widget.douyinAuth?.addListener(_credentialsChanged);
    }
    if (oldWidget.registry != widget.registry ||
        oldWidget.auth != widget.auth ||
        oldWidget.douyinAuth != widget.douyinAuth) {
      _start();
    }
  }

  void _start() {
    _sites =
        widget.registry ??
        LiveSiteRegistry.defaults(
          localHeaders: widget.auth?.apiHeaders,
          douyinLocalHeaders: widget.douyinAuth?.apiHeaders,
        );
    _selectPlatform(_sites.platforms.first);
  }

  void _credentialsChanged() {
    if (!mounted || widget.registry != null) return;
    final previous = _platform;
    _sites = LiveSiteRegistry.defaults(
      localHeaders: widget.auth?.apiHeaders,
      douyinLocalHeaders: widget.douyinAuth?.apiHeaders,
    );
    final next = _sites.platforms.contains(previous)
        ? previous
        : _sites.platforms.first;
    _selectPlatform(next);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    widget.auth?.removeListener(_credentialsChanged);
    widget.douyinAuth?.removeListener(_credentialsChanged);
    super.dispose();
  }

  void _paginate() {
    if (_scroll.position.extentAfter < 160 &&
        _scroll.offset > 0 &&
        _failure == null) {
      _load();
    }
  }

  void _selectPlatform(LivePlatform platform) {
    _platform = platform;
    _resetCategories();
    _search.clear();
    _submit('');
  }

  void _resetCategories() {
    _categories.clear();
    for (final category in _sites[_platform].categories) {
      _categories[category.id] = category;
    }
  }

  void _submit(String text, {LiveCategory? category}) {
    FocusManager.instance.primaryFocus?.unfocus();
    _cancelLink();
    final query = text.trim();
    final link = LiveLinkParser.extract(query);
    if (link != null) {
      _openLink(link);
      return;
    }
    if (RegExp(r'^[0-9]+$').hasMatch(query)) {
      _open(query);
      return;
    }
    _keyword = query;
    _category = category;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load(reset: true);
  }

  void _cancelLink() {
    _linkEpoch++;
    if (_resolving) setState(() => _resolving = false);
  }

  Future<void> _openLink(String url) async {
    final epoch = _linkEpoch;
    bool current() =>
        epoch == _linkEpoch &&
        _session == LiveFollowStore.instance.generation &&
        ModalRoute.isCurrentOf(context) != false;

    setState(() => _resolving = true);
    try {
      final link = await widget.linkParser.resolve(url);
      if (!mounted || !current()) return;
      if (!_sites.platforms.contains(link.platform)) {
        throw const LiveLinkException('该直播平台暂不可用');
      }
      final site = _sites[link.platform];
      final id = link.isBroadcastId && site is DouyinLiveSite
          ? await site.resolveWebRid(link.roomId)
          : link.roomId;
      if (mounted && current()) _open(id, platform: link.platform);
    } on Exception catch (error) {
      if (!mounted || !current()) return;
      final message = error is LiveLinkException
          ? error.message
          : '无法解析抖音直播间，请重试或粘贴网页版直播间链接';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted && epoch == _linkEpoch) setState(() => _resolving = false);
    }
  }

  Future<void> _load({bool reset = false}) async {
    if (!reset && (_loading || !_more)) return;
    final epoch = ++_epoch;
    final session = RemoteDiagnostics.sessionRevision;
    final page = reset ? 1 : _page + 1;
    final site = _sites[_platform];
    setState(() {
      _loading = true;
      _failure = null;
      if (reset) {
        _rooms.clear();
        _page = 0;
        _more = true;
      }
    });
    try {
      final result = await (_keyword.isEmpty
          ? site.getRecommendRooms(page: page, category: _category)
          : site.searchRooms(_keyword, page: page));
      if (!mounted || epoch != _epoch) return;
      final known = _rooms.map((r) => r.roomId).toSet();
      final fresh = result.items.where((r) => known.add(r.roomId)).toList();
      setState(() {
        _rooms.addAll(fresh);
        if (_keyword.isEmpty && _category == null) {
          if (reset) _resetCategories();
          for (final room in fresh) {
            final category = room.category;
            if (category != null && category.id.isNotEmpty) {
              _categories[category.id] = category;
            }
          }
        }
        _more = result.hasMore && fresh.isNotEmpty;
        _page = page;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || epoch != _epoch) return;
      if (session == RemoteDiagnostics.sessionRevision) {
        VideoLog.instance.addFailure('直播列表 · ${site.platform.name}', e);
      }
      setState(() {
        _loading = false;
        _failure = _error(e);
      });
    }
  }

  Future<void> _open(
    String id, {
    String cover = '',
    LivePlatform? platform,
  }) async {
    _cancelLink();
    FocusManager.instance.primaryFocus?.unfocus();
    // Keep the current feed and tab intact when a share targets another site.
    final sites = _sites;
    final site = sites[platform ?? _platform];
    final request = await _pick(context, site, id, cover);
    if (mounted &&
        request != null &&
        identical(sites, _sites) &&
        _session == LiveFollowStore.instance.generation) {
      widget.onPlayLive(request);
    }
  }

  Future<LivePlaybackRequest?> _pick(
    BuildContext context,
    LiveSite site,
    String id,
    String cover,
  ) => showGlassSheet<LivePlaybackRequest>(
    context: context,
    builder: (_) =>
        _PlaySheet(site: site, id: id, cover: cover, session: _session),
  );

  Future<void> _openFollows() async {
    _cancelLink();
    if (_session != LiveFollowStore.instance.generation) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final sites = _sites;
    final request = await Navigator.push<LivePlaybackRequest>(
      context,
      MaterialPageRoute(
        builder: (_) => LiveFollowPage(
          registry: sites,
          session: _session,
          onOpen: (context, entry) =>
              _pick(context, sites[entry.platform], entry.roomId, entry.cover),
        ),
      ),
    );
    if (mounted &&
        request != null &&
        sites == _sites &&
        _session == LiveFollowStore.instance.generation) {
      widget.onPlayLive(request);
    }
  }

  Widget _platforms(ColorScheme colors) => Container(
    padding: const EdgeInsets.all(4),
    decoration: ShapeDecoration(
      color: _tint(colors),
      shape: const StadiumBorder(),
    ),
    child: Row(
      children: [
        for (final platform in _sites.platforms)
          Expanded(
            child: Semantics(
              selected: platform == _platform,
              button: true,
              child: Material(
                color: platform == _platform
                    ? _blue(colors)
                    : Colors.transparent,
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    if (platform != _platform) _selectPlatform(platform);
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text(
                      platform.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: platform == _platform
                            ? (colors.brightness == Brightness.dark
                                  ? const Color(0xff0b2853)
                                  : Colors.white)
                            : colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _field(ColorScheme colors) => TextField(
    controller: _search,
    onSubmitted: _submit,
    onChanged: (_) => _cancelLink(),
    textInputAction: TextInputAction.search,
    decoration: InputDecoration(
      hintText: '搜主播、房间号或粘贴直播链接',
      hintStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 14),
      filled: true,
      fillColor: _tint(colors),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide.none,
      ),
      isDense: true,
      prefixIcon: IconButton(
        tooltip: '搜索',
        icon: _resolving
            ? const LoadingIndicator(size: 22, semanticsLabel: '正在解析直播链接')
            : const Icon(Icons.search_rounded),
        onPressed: () => _submit(_search.text),
      ),
      suffixIcon: ValueListenableBuilder(
        valueListenable: _search,
        builder: (_, value, _) => value.text.isEmpty
            ? const SizedBox.shrink()
            : IconButton(
                tooltip: '清空搜索',
                onPressed: () {
                  _search.clear();
                  _submit('');
                },
                icon: const Icon(Icons.cancel_rounded, size: 20),
              ),
      ),
    ),
  );

  Widget _header(ColorScheme colors, bool wide) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (Navigator.canPop(context))
                const BackButton()
              else
                Icon(Icons.sensors_rounded, color: _blue(colors)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '直播广场',
                  style: Theme.of(context).textTheme.titleLarge
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              if (wide) Expanded(flex: 2, child: _platforms(colors)),
              IconButton(
                tooltip: '全平台关注',
                icon: const Icon(Icons.favorite_outline_rounded),
                onPressed: _openFollows,
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (!wide) ...[_platforms(colors), const SizedBox(height: 12)],
          _field(colors),
          if (_keyword.isEmpty && _categories.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final cat in <LiveCategory?>[
                    null,
                    ..._categories.values,
                  ])
                    TextButton(
                      onPressed: () {
                        _search.clear();
                        _submit('', category: cat);
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: _category?.id == cat?.id
                            ? _blue(colors)
                            : colors.onSurfaceVariant,
                      ),
                      child: Text(
                        cat?.name ?? '热门',
                        style: TextStyle(
                          fontWeight: _category?.id == cat?.id
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: colors.surface,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (_, box) {
            final wide = box.maxWidth >= 600;
            final tileWidth = (box.maxWidth - 44) / 2;
            final textHeight = MediaQuery.textScalerOf(context).scale(14) * 3;
            return RefreshIndicator(
              onRefresh: () => _load(reset: true),
              child: CustomScrollView(
                controller: _scroll,
                physics: const AlwaysScrollableScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                slivers: [
                  SliverToBoxAdapter(child: _header(colors, wide)),
                  if (_platform == LivePlatform.bilibili && widget.auth != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: BiliAccount(widget.auth!),
                      ),
                    ),
                  if (_platform == LivePlatform.douyin &&
                      widget.douyinAuth != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: DouyinAccount(widget.douyinAuth!),
                      ),
                    ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverGrid.builder(
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: 2,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        mainAxisExtent:
                            tileWidth * (wide ? 0.43 : 9 / 16) +
                            textHeight +
                            24,
                      ),
                      itemCount: _rooms.length,
                      itemBuilder: (_, i) {
                        final room = _rooms[i];
                        return _RoomCard(
                          room: room,
                          onTap: () => _open(room.roomId, cover: room.cover),
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
                      child: Center(
                        child: _loading
                            ? const LoadingIndicator(size: 40)
                            : _failure != null
                            ? Column(
                                children: [
                                  Text(_failure!, textAlign: TextAlign.center),
                                  TextButton(
                                    onPressed: () => _load(reset: _page == 0),
                                    child: const Text('重试'),
                                  ),
                                ],
                              )
                            : _rooms.isEmpty
                            ? const Text('没有找到直播间')
                            : _more
                            ? TextButton(
                                onPressed: _load,
                                child: const Text('加载更多'),
                              )
                            : Text(
                                '已全部加载',
                                style: TextStyle(
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RoomCard extends StatelessWidget {
  const _RoomCard({required this.room, required this.onTap});
  final LiveRoomItem room;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final count = room.online >= 10000
        ? '${(room.online / 10000).toStringAsFixed(1)}万'
        : '${room.online}';
    final placeholder = ColoredBox(
      color: _blue(colors).withValues(alpha: .09),
      child: Icon(Icons.live_tv_rounded, color: _blue(colors), size: 32),
    );
    return Material(
      color: _tint(colors),
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  room.cover.isEmpty
                      ? placeholder
                      : Image.network(
                          room.cover,
                          headers: publicCoverHeaders(room.cover),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => placeholder,
                        ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Color(0xb3000000)],
                        stops: [.52, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 10,
                    right: 10,
                    bottom: 8,
                    child: Row(
                      children: [
                        const Icon(
                          Icons.circle,
                          size: 8,
                          color: Color(0xffff515f),
                          semanticLabel: '直播中',
                        ),
                        const SizedBox(width: 5),
                        Expanded(
                          child: Text(
                            '$count 在线',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
              child: Text(
                room.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.3,
                  color: colors.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
              child: Text(
                room.anchor,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.3,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
