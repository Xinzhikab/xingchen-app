part of 'live_hub_page.dart';

class _PlaySheet extends StatefulWidget {
  const _PlaySheet({
    required this.site,
    required this.id,
    required this.cover,
    required this.session,
  });
  final int session;
  final String cover;
  final LiveSite site;
  final String id;
  @override
  State<_PlaySheet> createState() => _PlaySheetState();
}

class _PlaySheetState extends State<_PlaySheet> {
  LiveRoomDetail? _room;
  List<LivePlayQuality> _qualities = const [];
  LivePlayQuality? _selected;
  LivePlayUrl? _source;
  String? _failure;
  bool _followFailed = false;
  int _line = 0, _epoch = 0;

  bool get _current =>
      mounted && widget.session == LiveFollowStore.instance.generation;
  bool _accept(int epoch) => _current && _epoch == epoch;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    if (!_current) return;
    final epoch = ++_epoch;
    final session = RemoteDiagnostics.sessionRevision;
    setState(() {
      _failure = null;
      _room = null;
      _source = null;
      _qualities = const [];
      _selected = null;
    });
    var stage = '直播详情';
    try {
      final room = await widget.site.getRoomDetail(widget.id);
      if (!_accept(epoch)) return;
      setState(() => _room = room);
      if (!room.isLive) {
        if (session == RemoteDiagnostics.sessionRevision) {
          VideoLog.instance.add(
            '直播详情 · ${widget.site.platform.name} · offline',
          );
        }
        return;
      }
      stage = '直播清晰度';
      final qualities = await widget.site.getPlayQualities(room);
      if (!_accept(epoch)) return;
      if (qualities.isEmpty) throw const LiveException(LiveError.unavailable);
      _qualities = qualities;
      await _choose(qualities.first);
    } catch (e) {
      if (_accept(epoch)) {
        if (session == RemoteDiagnostics.sessionRevision) {
          VideoLog.instance.addFailure(
            '$stage · ${widget.site.platform.name}',
            e,
          );
        }
        setState(() => _failure = _error(e));
      }
    }
  }

  Future<void> _choose(LivePlayQuality quality) async {
    if (!_current) return;
    final epoch = ++_epoch;
    final session = RemoteDiagnostics.sessionRevision;
    setState(() {
      _selected = quality;
      _source = null;
      _failure = null;
      _line = 0;
    });
    try {
      final source = await widget.site.getPlayUrls(_room!, quality);
      if (_accept(epoch)) setState(() => _source = source);
    } catch (e) {
      if (_accept(epoch)) {
        if (session == RemoteDiagnostics.sessionRevision) {
          VideoLog.instance.addFailure(
            '直播线路 · ${widget.site.platform.name}',
            e,
          );
        }
        setState(() => _failure = _error(e));
      }
    }
  }

  String _label(int i, String url) {
    final path = Uri.parse(url).path.toLowerCase();
    final format = path.endsWith('.m3u8')
        ? ' · HLS'
        : path.endsWith('.flv')
        ? ' · FLV'
        : '';
    return '线路 ${i + 1}$format';
  }

  Widget _option(String label, bool selected, VoidCallback select) =>
      ChoiceChip(
        label: Text(label, overflow: TextOverflow.ellipsis),
        selected: selected,
        onSelected: (_) => select(),
        showCheckmark: false,
        side: BorderSide.none,
        shape: const StadiumBorder(),
        backgroundColor: _tint(Theme.of(context).colorScheme),
        selectedColor: _blue(Theme.of(context).colorScheme)
            .withValues(alpha: .2),
        labelStyle: TextStyle(
          fontWeight: selected ? FontWeight.bold : FontWeight.normal,
          color: selected
              ? _blue(Theme.of(context).colorScheme)
              : Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: LiveFollowStore.instance,
    builder: (context, _) => _current
        ? _content(context)
        : const SafeArea(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('账号已变化，请重新打开直播广场'),
            ),
          ),
  );

  // Huya aliases resolve to a numeric profileRoom. Both follows and shared
  // playback require that number, while other sites keep the public input id.
  String _publicId(LiveRoomDetail room) =>
      room.platform == LivePlatform.huya &&
          RegExp(r'[a-zA-Z]').hasMatch(widget.id)
      ? room.roomId
      : widget.id;

  Widget _followButton(LiveRoomDetail room, ThemeData theme) {
    final store = LiveFollowStore.instance;
    final active = store.isFollowed(room.platform.name, _publicId(room));
    return IconButton(
      tooltip: active ? '取消关注' : '关注主播',
      icon: Icon(
        active ? Icons.favorite_rounded : Icons.favorite_outline_rounded,
        color: active ? theme.colorScheme.primary : null,
      ),
      onPressed: () async {
        if (!_current) return;
        final saved = await store.toggle(
          LiveFollowEntry.fromRoom(
            room,
            _publicId(room),
            listCover: widget.cover,
          ),
        );
        if (_current) {
          setState(() => _followFailed = !saved);
        }
      },
    );
  }

  Widget _content(BuildContext context) {
    final theme = Theme.of(context);
    final room = _room;
    final source = _source;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '清晰度与线路选择',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (room != null && LiveFollowStore.instance.available)
                  _followButton(room, theme),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            if (_followFailed)
              Text(
                '关注状态保存失败，请重试',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (room != null) ...[
              Text(
                room.title.isEmpty ? '直播间 ${room.roomId}' : room.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                [
                  if (room.anchor.isNotEmpty) room.anchor,
                  room.isLive ? '直播中' : '暂未开播',
                ].join(' · '),
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            if (_qualities.isNotEmpty) ...[
              const SizedBox(height: 16),
              const Text('清晰度'),
              Wrap(
                spacing: 8,
                children: [
                  for (final q in _qualities)
                    _option(q.name, _selected == q, () => _choose(q)),
                ],
              ),
            ],
            if (_failure != null) ...[
              const SizedBox(height: 16),
              Text(_failure!, textAlign: TextAlign.center),
              TextButton(onPressed: _fetch, child: const Text('重试')),
            ] else if (source != null) ...[
              const SizedBox(height: 12),
              const Text('线路'),
              Wrap(
                spacing: 8,
                children: [
                  for (final (i, url) in source.urls.indexed)
                    _option(_label(i, url), _line == i, () {
                      if (_current) setState(() => _line = i);
                    }),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: _blue(theme.colorScheme),
                  foregroundColor: theme.brightness == Brightness.dark
                      ? const Color(0xff0b2853)
                      : Colors.white,
                  minimumSize: const Size(0, 48),
                ),
                onPressed: () {
                  if (!_current) return;
                  Navigator.pop(
                    context,
                    LivePlaybackRequest(
                      room: room!,
                      quality: _selected!,
                      publicRoomId: _publicId(room),
                      listCover: widget.cover,
                      source: source,
                      line: _line,
                    ),
                  );
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('开始播放'),
              ),
            ] else if (room?.isLive != false)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                  child: LoadingIndicator(
                    color: Theme.of(context).colorScheme.tertiaryContainer,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
