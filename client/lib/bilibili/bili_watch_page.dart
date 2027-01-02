import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart' hide LoadingIndicator;
import 'package:xingchen/kazumi/bean/widget/loading_indicator.dart';

import '../theme_pack/theme_pack_manifest.dart';
import '../theme_pack/theme_pack_scope.dart';
import '../theme_pack/theme_pack_widgets.dart';
import '../ui/liquid_glass/controls.dart';
import 'bili_account.dart';
import 'bili_auth.dart';
import 'bili_favorite_page.dart';
import 'bili_favorite_store.dart';
import 'bili_models.dart';
import 'bili_service.dart';

/// The caller owns the account-bound service and navigation after selection.
class BiliWatchPage extends StatefulWidget {
  const BiliWatchPage({
    super.key,
    this.auth,
    this.canSelect = true,
    required this.service,
    required this.onSelectVideo,
  });
  final BiliAuth? auth;
  final bool canSelect;
  final BiliService service;
  final ValueChanged<BiliSelectionResult> onSelectVideo;

  @override
  State<BiliWatchPage> createState() => _BiliWatchPageState();
}

class _BiliWatchPageState extends State<BiliWatchPage> {
  final _session = BiliFavoriteStore.instance.generation;
  final _input = TextEditingController();
  List<BiliSearchResult>? _results;
  BiliVideoDetail? _detail;
  BiliEpisode? _episode;
  List<BiliEpisode> _episodes = const [];
  ScrollController? _parts;
  static const _partWidth = 164.0;
  List<BiliPlaySource> _sources = const [];
  BiliPlaySource? _source;
  bool _busy = false;
  String? _error;
  VoidCallback? _retry;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    widget.auth?.addListener(_authChanged);
  }

  void _authChanged() {
    if (widget.auth?.available != true) {
      _input.clear();
      setState(() {
        _reset();
        _results = null;
      });
      return;
    }
    if (_episode case final episode?) _load(episode);
  }

  @override
  void didUpdateWidget(BiliWatchPage oldWidget) {
    if (oldWidget.auth != widget.auth) {
      oldWidget.auth?.removeListener(_authChanged);
      widget.auth?.addListener(_authChanged);
    }
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      _input.clear();
      _results = null;
      _reset();
    }
  }

  void _reset() {
    _request++;
    _busy = false;
    _detail = null;
    _episode = null;
    _episodes = const [];
    _source = null;
    _sources = const [];
    _error = null;
    _retry = null;
  }

  @override
  void dispose() {
    widget.auth?.removeListener(_authChanged);
    _input.dispose();
    _parts?.dispose();
    super.dispose();
  }

  bool _current(int request) => mounted && request == _request;

  Future<void> _favorites() async {
    final store = BiliFavoriteStore.instance;
    if (_session != store.generation) return;
    FocusScope.of(context).unfocus();
    final url = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => BiliFavoritePage(session: _session)),
    );
    if (!mounted || url == null || _session != store.generation) return;
    _input.text = url;
    await _submit();
  }

  Future<void> _paste() async {
    final request = ++_request;
    try {
      final value = (await Clipboard.getData(Clipboard.kTextPlain))?.text
          ?.trim();
      if (!_current(request)) return;
      if (value == null || value.isEmpty) {
        throw const BiliException('剪贴板里没有视频链接');
      }
      _input.text = value;
      _submit();
    } catch (_) {
      if (_current(request)) {
        setState(() {
          _reset();
          _error = '未读到剪贴板内容，请手动输入';
          _retry = _paste;
        });
      }
    }
  }

  Future<void> _submit([String? bvid]) async {
    final text = bvid ?? _input.text.trim();
    if (text.isEmpty) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _reset();
      if (bvid == null) _results = null;
      _busy = true;
    });
    final request = _request;
    final service = widget.service;
    try {
      final id = await service.parse(text);
      if (!_current(request)) return;
      if (id == null) {
        final items = await service.search(text);
        if (_current(request)) {
          setState(() {
            _results = items;
            _busy = false;
          });
        }
        return;
      }
      final video = await service.detail(bvid: id.bvid, aid: id.aid);
      if (!_current(request)) return;
      final page = video.pages.where((p) => p.page == id.page).firstOrNull;
      if (page == null) throw const BiliException('视频中没有这个分 P，请检查链接');
      final episodes = video.episodes;
      final index = episodes.indexWhere((e) => e.matches(video.bvid, page.cid));
      if (index == -1) throw const BiliException('未找到当前分集');
      _parts?.dispose();
      _parts = ScrollController(initialScrollOffset: index * _partWidth);
      _detail = video;
      _episodes = episodes;
      _load(episodes[index]);
    } on BiliException catch (e) {
      if (_current(request)) {
        setState(() {
          _error = e.message;
          _busy = false;
          _retry = () => _submit(bvid);
        });
      }
    }
  }

  Future<void> _load(BiliEpisode episode) async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _episode = episode;
      _sources = const [];
      _source = null;
      _error = null;
    });
    try {
      final items = await widget.service.playSources(
        bvid: episode.bvid,
        cid: episode.cid,
      );
      if (_current(request)) {
        setState(() {
          _sources = items;
          _source = items.first;
          _busy = false;
        });
      }
    } on BiliException catch (e) {
      if (_current(request)) {
        setState(() {
          _busy = false;
          _error = e.message;
          _retry = () => _load(episode);
        });
      }
    }
  }

  void _select() {
    if (!widget.canSelect || _busy || _source == null) return;
    if (widget.service.isClosed) {
      setState(() {
        _reset();
        _results = null;
        _error = '账号已切换，请重新打开页面';
      });
      return;
    }
    final result = BiliSelectionResult(
      payload: _episode!.payload,
      source: _source!,
    );
    setState(_reset);
    widget.onSelectVideo(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final video = _detail;
    return PopScope(
      canPop: video == null,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && video != null) setState(_reset);
      },
      child: ColoredBox(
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
              leading: video == null
                  ? null
                  : BackButton(onPressed: () => setState(_reset)),
              title: Text(video == null ? 'B站视频一起看' : '选集与画质'),
              actions: [
                IconButton(
                  tooltip: 'B 站收藏',
                  icon: const Icon(Icons.favorite_outline_rounded),
                  onPressed: _favorites,
                ),
              ],
            ),
            body: SafeArea(
              top: false,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: ListView(
                    key: ValueKey(video?.bvid),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      if (widget.auth case final auth?) BiliAccount(auth),
                      if (!widget.canSelect)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 12),
                          child: Text('可在本机管理 B 站账号，房间选片由房主发起。'),
                        ),
                      if (video == null)
                        _searchBar(colors)
                      else
                        ..._choices(video),
                      if (_busy)
                        const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(child: LoadingIndicator(size: 40)),
                        ),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 20),
                          child: Column(
                            children: [
                              Text(
                                _error!,
                                style: TextStyle(color: colors.error),
                              ),
                              if (_retry != null)
                                TextButton.icon(
                                  onPressed: _retry,
                                  icon: const Icon(Icons.refresh_rounded),
                                  label: const Text('重试'),
                                ),
                            ],
                          ),
                        ),
                      if (video == null && !_busy && _error == null)
                        ..._searchResults(colors),
                    ],
                  ),
                ),
              ),
            ),
            bottomNavigationBar: video == null || !widget.canSelect
                ? null
                : SafeArea(
                    top: false,
                    minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Center(
                      heightFactor: 1,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 728),
                        child: SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: FilledButton.icon(
                            onPressed: _source == null ? null : _select,
                            icon: const Icon(Icons.people_alt_outlined),
                            label: const Text('一起看'),
                          ),
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _searchBar(ColorScheme colors) => TextField(
    controller: _input,
    textInputAction: TextInputAction.search,
    onSubmitted: (_) => _submit(),
    onChanged: (_) {
      _request++;
      if (_busy || _error != null) setState(_reset);
    },
    decoration: InputDecoration(
      hintText: '关键词、视频链接或 BV/av 号',
      hintStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 14),
      filled: true,
      fillColor: Color.alphaBlend(
        colors.primary.withValues(alpha: .055),
        colors.surfaceContainer,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(24),
        borderSide: BorderSide.none,
      ),
      isDense: true,
      prefixIcon: IconButton(
        tooltip: '搜索',
        onPressed: () => _submit(),
        icon: const Icon(Icons.search_rounded),
      ),
      suffixIcon: ValueListenableBuilder(
        valueListenable: _input,
        builder: (_, value, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '粘贴并解析',
              icon: const Icon(Icons.content_paste_rounded, size: 20),
              onPressed: _paste,
            ),
            if (value.text.isNotEmpty)
              IconButton(
                tooltip: '清空搜索',
                icon: const Icon(Icons.cancel_rounded, size: 20),
                onPressed: () {
                  _input.clear();
                  setState(() {
                    _reset();
                    _results = null;
                  });
                },
              ),
          ],
        ),
      ),
    ),
  );

  Future<void> _showEpisodes() async {
    final episodes = _episodes;
    final selected = episodes.indexOf(_episode!);
    final episode = await showGlassSheet<BiliEpisode>(
      context: context,
      builder: (_) => _EpisodeSheet(episodes: episodes, selected: selected),
    );
    if (!mounted || episode == null || _episodes != episodes) return;
    final scroll = _parts!;
    if (scroll.hasClients) {
      final position = episodes.indexOf(episode) * _partWidth;
      scroll.jumpTo(position.clamp(0.0, scroll.position.maxScrollExtent));
    }
    if (_episode != episode) _load(episode);
  }

  ChoiceChip _pill(
    String label, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colors = Theme.of(context).colorScheme;
    return ChoiceChip(
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      selected: selected,
      shape: const StadiumBorder(),
      backgroundColor: colors.surfaceContainerLow,
      selectedColor: colors.secondaryContainer,
      side: BorderSide(
        color: selected ? Colors.transparent : colors.outlineVariant,
      ),
      showCheckmark: false,
      onSelected: (_) => onTap(),
    );
  }

  List<Widget> _searchResults(ColorScheme colors) {
    final results = _results;
    if (results == null || results.isEmpty) {
      return [
        const SizedBox(height: 40),
        Icon(Icons.video_library_outlined, size: 44, color: colors.primary),
        const SizedBox(height: 16),
        Text(
          results == null ? '搜一部想一起看的视频' : '没有找到视频，换个关键词试试',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (results == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              '支持 BV 号、av 号和 b23.tv 分享链接',
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ),
      ];
    }
    return [
      const SizedBox(height: 12),
      for (final item in results)
        _VideoCard(
          title: item.title,
          author: item.author,
          cover: item.cover,
          duration: item.duration,
          playCount: item.playCount,
          onTap: () => _submit(item.bvid),
        ),
    ];
  }

  List<Widget> _choices(BiliVideoDetail video) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selected = _source;
    final summary = <Widget>[
      _VideoCard(
        title: video.title,
        author: video.author,
        cover: video.cover,
        duration: _episode!.duration,
        playCount: video.playCount,
        aspectRatio: 16 / 10,
      ),
      if (video.description.isNotEmpty)
        Text(
          video.description,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
    ];
    final options = <Widget>[
      Row(
        children: [
          Expanded(
            child: Text(
              '${video.usesSeason ? '合集' : '分 P'} · 第 ${_episodes.indexOf(_episode!) + 1} / ${_episodes.length} 集',
              style: theme.textTheme.titleMedium,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (_episodes.length > 1)
            TextButton(onPressed: _showEpisodes, child: const Text('全部选集')),
        ],
      ),
      SizedBox(
        height: 48,
        child: ListView.builder(
          key: const ValueKey('bili-episode-strip'),
          controller: _parts,
          scrollDirection: Axis.horizontal,
          itemExtent: _partWidth,
          itemCount: _episodes.length,
          itemBuilder: (_, index) {
            final episode = _episodes[index];
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Tooltip(
                  message: episode.title,
                  child: _pill(
                    episode.title,
                    selected: episode == _episode,
                    onTap: () {
                      if (episode != _episode) _load(episode);
                    },
                  ),
                ),
              ),
            );
          },
        ),
      ),
      const SizedBox(height: 12),
      Text('播放画质', style: theme.textTheme.titleMedium),
      if (selected != null) ...[
        const SizedBox(height: 8),
        Text(
          selected.isDash ? 'DASH 音视频 · ${selected.codec}' : '标准 MP4',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final item in _sources)
              _pill(
                '${item.label} · ${item.codec}',
                selected: item == selected,
                onTap: () => setState(() => _source = item),
              ),
          ],
        ),
      ],
    ];
    if (MediaQuery.sizeOf(context).width >= 680) {
      return [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: summary,
              ),
            ),
            const SizedBox(width: 24),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: options,
              ),
            ),
          ],
        ),
      ];
    }
    return [...summary, const SizedBox(height: 20), ...options];
  }
}

class _EpisodeSheet extends StatefulWidget {
  const _EpisodeSheet({required this.episodes, required this.selected});
  final List<BiliEpisode> episodes;
  final int selected;

  @override
  State<_EpisodeSheet> createState() => _EpisodeSheetState();
}

class _EpisodeSheetState extends State<_EpisodeSheet> {
  static const _rowHeight = 52.0;
  late final _scroll = ScrollController(
    initialScrollOffset: widget.selected * _rowHeight,
  );

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: SizedBox(
      height: MediaQuery.sizeOf(context).height * .56,
      child: Column(
        children: [
          Text(
            '全部选集 · 共 ${widget.episodes.length} 集',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          Expanded(
            child: Scrollbar(
              controller: _scroll,
              thumbVisibility: true,
              interactive: true,
              child: ListView.builder(
                controller: _scroll,
                itemExtent: _rowHeight,
                itemCount: widget.episodes.length,
                itemBuilder: (context, index) {
                  final episode = widget.episodes[index];
                  return ListTile(
                    selected: index == widget.selected,
                    leading: Text('${index + 1}'),
                    title: Text(
                      episode.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: index == widget.selected
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () => Navigator.pop(context, episode),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _VideoCard extends StatelessWidget {
  const _VideoCard({
    required this.cover,
    required this.title,
    required this.author,
    required this.duration,
    this.playCount,
    this.aspectRatio = 16 / 9,
    this.onTap,
  });
  final String cover, title, author;
  final int duration;
  final int? playCount;
  final double aspectRatio;
  final VoidCallback? onTap;

  String get _time {
    String pad(int n) => n.toString().padLeft(2, '0');
    final hours = duration ~/ 3600;
    return '${hours > 0 ? '$hours:' : ''}${pad(duration ~/ 60 % 60)}:${pad(duration % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final pack = ThemePackScope.resolve(context).data;
    final count = playCount;
    final fallback = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.smart_display_outlined, color: colors.onSurfaceVariant),
    );
    return Card(
      elevation: 0,
      color: pack.cardFill(colors.surfaceContainerLow),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: pack.radiusForCard(20),
        side: pack.cardSide(
          BorderSide(
            color: colors.outlineVariant.withValues(alpha: .65),
            width: .5,
          ),
        ),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Flexible(
                flex: 2,
                child: AspectRatio(
                  aspectRatio: aspectRatio,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (cover.isEmpty)
                          fallback
                        else
                          Image.network(
                            cover,
                            headers: const {
                              'Referer': 'https://www.bilibili.com/',
                              'User-Agent': biliUserAgent,
                            },
                            fit: BoxFit.cover,
                            cacheWidth: 512,
                            errorBuilder: (_, _, _) => fallback,
                          ),
                        if (duration > 0)
                          Positioned(
                            right: 4,
                            bottom: 4,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black87,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                child: Text(
                                  _time,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'UP主  $author',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    if (count != null)
                      Text(
                        '${count >= 10000 ? '${(count / 10000).toStringAsFixed(1)}万' : count} 次播放',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
