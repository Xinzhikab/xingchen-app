import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'bili_account.dart';
import 'bili_auth.dart';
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
  final _input = TextEditingController();
  List<BiliSearchResult>? _results;
  BiliVideoDetail? _detail;
  BiliPage? _page;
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
    if (_page case final page?) _load(page);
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
    _page = null;
    _source = null;
    _sources = const [];
    _error = null;
    _retry = null;
  }

  @override
  void dispose() {
    widget.auth?.removeListener(_authChanged);
    _input.dispose();
    super.dispose();
  }

  bool _current(int request) => mounted && request == _request;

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
      final initial = video.pages.where((p) => p.page == id.page).firstOrNull;
      if (initial == null) throw const BiliException('视频中没有这个分 P，请检查链接');
      _detail = video;
      _load(initial);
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

  Future<void> _load(BiliPage page) async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _page = page;
      _sources = const [];
      _source = null;
      _error = null;
    });
    try {
      final items = await widget.service.playSources(
        bvid: _detail!.bvid,
        cid: page.cid,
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
          _retry = () => _load(page);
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
    final video = _detail!;
    final result = BiliSelectionResult(
      payload: BiliWatchPayload(
        bvid: video.bvid,
        cid: _page!.cid,
        page: _page!.page,
        title: video.title,
        cover: video.cover,
      ),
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
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          backgroundColor: colors.surface,
          scrolledUnderElevation: 0,
          leading: video == null
              ? null
              : BackButton(onPressed: () => setState(_reset)),
          title: Text(video == null ? 'B站视频一起看' : '选 P 与画质'),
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
                  if (video == null) _searchBar(colors) else ..._choices(video),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 20),
                      child: Column(
                        children: [
                          Text(_error!, style: TextStyle(color: colors.error)),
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
                      height: 48,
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
    );
  }

  Widget _searchBar(ColorScheme colors) => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _input,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _submit(),
          onChanged: (_) {
            _request++;
            if (_busy || _error != null) setState(_reset);
          },
          decoration: InputDecoration(
            hintText: '输入 B 站视频链接、BV/av 号或关键词搜索',
            hintMaxLines: 2,
            filled: true,
            fillColor: colors.surfaceContainerLow,
            suffixIcon: IconButton(
              tooltip: '粘贴并解析',
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: _paste,
            ),
          ),
        ),
      ),
      const SizedBox(width: 8),
      IconButton.filled(
        tooltip: '搜索',
        onPressed: () => _submit(),
        style: IconButton.styleFrom(minimumSize: const Size.square(48)),
        icon: const Icon(Icons.search_rounded),
      ),
    ],
  );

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
        duration: _page!.duration,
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
      Text(
        '分 P · 共 ${video.pages.length} 集',
        style: theme.textTheme.titleMedium,
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final p in video.pages)
            ChoiceChip(
              label: Text(
                'P${p.page}  ${p.part}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              selected: p == _page,
              onSelected: (_) {
                if (p != _page) _load(p);
              },
            ),
        ],
      ),
      const SizedBox(height: 20),
      Text('播放画质', style: theme.textTheme.titleMedium),
      if (selected != null) ...[
        const SizedBox(height: 8),
        Text(
          selected.isDash ? '高清 DASH 音画合流 · ${selected.codec}' : '标准 MP4',
          style: TextStyle(color: colors.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final item in _sources)
              ChoiceChip(
                label: Text(item.label),
                selected: item == selected,
                onSelected: (_) => setState(() => _source = item),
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

class _VideoCard extends StatelessWidget {
  const _VideoCard({
    required this.cover,
    required this.title,
    required this.author,
    required this.duration,
    this.playCount,
    this.onTap,
  });
  final String cover, title, author;
  final int duration;
  final int? playCount;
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
    final count = playCount;
    final fallback = ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Icon(Icons.smart_display_outlined, color: colors.onSurfaceVariant),
    );
    return Card(
      elevation: 0,
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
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
                  aspectRatio: 16 / 9,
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
