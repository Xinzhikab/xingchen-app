part of 'library.dart';

class _LocalDetailSurface extends StatelessWidget {
  const _LocalDetailSurface({
    required this.posterUrl,
    required this.title,
    required this.child,
  });
  final String posterUrl, title;
  final Widget child;
  @override
  Widget build(BuildContext context) => AppSquircleCard(
    radius: P.rCardLg,
    elevated: true,
    child: ClipPath(
      clipper: ShapeBorderClipper(shape: P.squircle(P.rCardLg)),
      child: Stack(
        children: [
          if (posterUrl.trim().isNotEmpty)
            Positioned.fill(
              child: Opacity(
                opacity: .16,
                child: _Poster(url: posterUrl, fallbackText: title),
              ),
            ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    P.surface.withValues(alpha: .2),
                    P.surface.withValues(alpha: .95),
                  ],
                ),
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.all(14), child: child),
        ],
      ),
    ),
  );
}

class _LibraryEntry {
  const _LibraryEntry({
    required this.id,
    required this.title,
    this.local,
    this.room,
    this.kind = '电视剧',
    this.year = '',
    this.genres = const [],
    this.regions = const [],
    this.aliases = const [],
    this.added = 0,
  });
  final String id, title, kind, year;
  final List<String> genres, regions, aliases;
  final int added;
  final SeriesGroup? local;
  final SourceResource? room;
}

class _LibraryFilters {
  _LibraryFilters({
    Set<String>? genres,
    Set<String>? regions,
    Set<String>? years,
  }) : genres = genres ?? {},
       regions = regions ?? {},
       years = years ?? {};
  final Set<String> genres, regions, years;
  _LibraryFilters copy() => _LibraryFilters(
    genres: {...genres},
    regions: {...regions},
    years: {...years},
  );
  bool matches(_LibraryEntry item) =>
      (genres.isEmpty || item.genres.any(genres.contains)) &&
      (regions.isEmpty || item.regions.any(regions.contains)) &&
      (years.isEmpty || years.contains(item.year));
}

/// All mutations retain a membership token. A late page action cannot operate on
/// the next room, even when the account/room storage key is unchanged.
mixin _LibraryBrowseBehavior on State<LibraryScreen> {
  LibrarySources? _sources;
  NetworkLookup? _network;
  final _search = TextEditingController();
  final _catalogScroll = ScrollController();
  final _resumeHidden = _ResumeHidden();
  final _localLists = _LocalLibraryLists();
  List<SeriesGroup> _groups = [];
  List<String> _catalogOrder = [];
  final Map<String, _LibraryEntry> _snapshot = {};
  Map<String, bool> _localFavorites = {};
  Object? _scope;
  String? _storage;
  bool? _enabled, _owner;
  final _favoriteStates = <String, bool>{};
  final _favoriteVersions = <String, int>{};
  final _batchVersions = <String, int>{};
  int _epoch = 0, _favoriteRevision = 0;
  bool _loading = true, _showSearch = false, _expandedShelf = false;
  bool _selectMode = false, _batchSaving = false, _refreshing = false;
  String _shelf = '全部', _channel = '全部', _searchChannel = '全部', _keyword = '';
  double _beforeSearchOffset = 0;
  int _beforeSearchPage = 18, _pageSize = 18;
  final _selectedIds = <String>{};
  final Map<String, _LibraryEntry> _batchAdded = {};
  _LibraryFilters _filters = _LibraryFilters();
  bool get _overviewMode => !_expandedShelf && !_showSearch;
  String get _activeChannel =>
      _keyword.trim().isEmpty ? _channel : _searchChannel;
  String get _preferenceScope => _sources?.storageKey ?? 'local-device';

  Future<void> _openAuthorized(SourceResource resource);
  void _openSeries(SeriesGroup group);
  Future<void> _onMoreAction(String value);
  void _openRoomResource(SourceResource resource) => _openAuthorized(resource);

  @override
  void initState() {
    super.initState();
    _sources =
        widget.sources ??
        (widget.initialGroups == null ? LibrarySourceHub.I : null);
    _scope = _sources?.source.scopeIdentity;
    _storage = _sources?.storageKey;
    _enabled = _sources?.source.enabled;
    _owner = _sources?.source.owner;
    _sources?.addListener(_sourceChanged);
    _sources?.source.addListener(_sourceChanged);
    _resumeHidden.addListener(_hiddenChanged);
    _localLists.addListener(_hiddenChanged);
    _resumeHidden.bind(_preferenceScope);
    _localLists.bind(_preferenceScope, _epoch);
    _restoreLocalFavorites();
    _search.addListener(_syncKeyword);
    _catalogScroll.addListener(_paginate);
    LibraryStore.I.addListener(_onStore);
    if (widget.initialSection == 'favorites') {
      _expandedShelf = true;
      _shelf = '收藏';
      _filters = _LibraryFilters();
    }
    _load();
    if (_sources?.ready != true) _sources?.refresh();
  }

  @override
  void dispose() {
    _sources?.removeListener(_sourceChanged);
    _sources?.source.removeListener(_sourceChanged);
    LibraryStore.I.removeListener(_onStore);
    _resumeHidden.removeListener(_hiddenChanged);
    _resumeHidden.dispose();
    _localLists.removeListener(_hiddenChanged);
    _localLists.dispose();
    _search.dispose();
    _catalogScroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant LibraryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sources != widget.sources && widget.sources != null) {
      _sources?.removeListener(_sourceChanged);
      _sources?.source.removeListener(_sourceChanged);
      _sources = widget.sources;
      _sources!.addListener(_sourceChanged);
      _sources!.source.addListener(_sourceChanged);
      _sourceChanged();
    }
    if (oldWidget.initialSection != widget.initialSection &&
        widget.initialSection == 'favorites') {
      _filters = _LibraryFilters();
      _showSearch = false;
      _keyword = '';
      _search.clear();
      _expandedShelf = true;
      _shelf = '收藏';
      _exitSelection();
      _top();
    }
  }

  void _hiddenChanged() {
    if (mounted) setState(() {});
  }

  bool _current(int epoch) => mounted && epoch == _epoch;
  void _sourceChanged() {
    if (!mounted) return;
    final model = _sources;
    if (_scope != model?.source.scopeIdentity ||
        _storage != model?.storageKey ||
        _enabled != model?.source.enabled ||
        _owner != model?.source.owner) {
      final identityChanged = _storage != model?.storageKey;
      _scope = model?.source.scopeIdentity;
      _storage = model?.storageKey;
      _enabled = model?.source.enabled;
      _owner = model?.source.owner;
      _epoch++;
      _favoriteStates.clear();
      _favoriteVersions.clear();
      _batchVersions.clear();
      _network = null;
      _snapshot.clear();
      _catalogOrder.clear();
      _exitSelection();
      if (identityChanged) {
        _pageSize = 18;
        _showSearch = false;
        _keyword = '';
        _search.clear();
        _channel = '全部';
        _filters = _LibraryFilters();
        _localFavorites = {};
      }
      _resumeHidden.bind(_preferenceScope);
      _localLists.bind(_preferenceScope, _epoch);
      _restoreLocalFavorites();
    }
    _captureCatalog();
    for (final e in _liveEntries()) {
      final favorite = _favorite(e);
      if (_favoriteStates.containsKey(e.id) &&
          _favoriteStates[e.id] != favorite) {
        _favoriteVersions[e.id] = (_favoriteVersions[e.id] ?? 0) + 1;
      }
      _favoriteStates[e.id] = favorite;
    }
    setState(() {});
  }

  Future<void> _restoreLocalFavorites() async {
    final epoch = _epoch, revision = _favoriteRevision;
    final key = 'library.local-favorites.v1.$_preferenceScope';
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonDecode(prefs.getString(key) ?? '{}');
      if (!_current(epoch) || revision != _favoriteRevision || raw is! Map) {
        return;
      }
      setState(() {
        _localFavorites = {
          for (final e in raw.entries)
            if (e.key is String && e.value is bool)
              e.key as String: e.value as bool,
        };
      });
    } catch (_) {
      /* A failed read leaves the real local bookmark state usable. */
    }
  }

  Future<void> _load() async {
    if (widget.initialGroups == null) await LibraryStore.I.load();
    if (!mounted) return;
    setState(() {
      _groups = List.of(widget.initialGroups ?? LibraryStore.I.groups());
      _loading = false;
      _captureCatalog();
    });
  }

  void _onStore() {
    if (!mounted || widget.initialGroups != null) return;
    setState(() {
      _groups = LibraryStore.I.groups();
      _captureCatalog();
    });
  }

  List<_LibraryEntry> _liveEntries() {
    final model = _sources;
    return [
      if (model != null)
        for (final r in model.search('', favoritesOnly: true)) _roomEntry(r),
      if (model != null)
        for (final r in model.search('')) _roomEntry(r),
      for (final g in _groups)
        _LibraryEntry(
          id: 'local:${g.meta.id}',
          title: g.meta.title,
          local: g,
          kind: g.meta.tags.any((v) => ['动画', '动漫', 'Animation'].contains(v))
              ? '动漫'
              : g.meta.isMovie
              ? '电影'
              : '电视剧',
          year: g.meta.year,
          genres: g.meta.tags,
        ),
    ];
  }

  _LibraryEntry _roomEntry(SourceResource r) {
    final work = _sources!.source.workInfo(r.work);
    return _LibraryEntry(
      id: 'room:${r.identity}',
      title: _sources!.displayTitle(r),
      room: r,
      kind: contentKind(work),
      year: WorkInfo.fromRoom(work, movie: _isFilm(work), episodes: 0).year,
      genres: workNames(work?['genres']),
      aliases: workNames(work?['aliases']),
      regions: workNames(
        work?['regions'] ?? work?['countries'] ?? work?['region'],
      ),
      added: int.tryParse('${work?['addedAt'] ?? work?['createdAt']}') ?? 0,
    );
  }

  void _captureCatalog({bool refresh = false}) {
    final live = <String, _LibraryEntry>{
      for (final e in _liveEntries()) e.id: e,
    };
    if (refresh || _catalogOrder.isEmpty) {
      final original = <String, int>{};
      var index = 0;
      for (final id in live.keys) {
        original[id] = index++;
      }
      final entries = live.values.toList()
        ..sort(
          (a, b) => b.added.compareTo(a.added) != 0
              ? b.added.compareTo(a.added)
              : original[a.id]!.compareTo(original[b.id]!),
        );
      _catalogOrder = entries.map((e) => e.id).toList();
    } else if (!_catalogOrder.any((id) => id.startsWith('room:')) &&
        _sources?.ready == true) {
      _catalogOrder.insertAll(
        0,
        live.keys.where((id) => id.startsWith('room:')),
      );
    }
    // Keep a failed refresh visible, but never keep a no-longer-authorized room's metadata.
    for (final id in _catalogOrder) {
      if (live[id] != null) _snapshot[id] = live[id]!;
    }
  }

  bool _favorite(_LibraryEntry e) => e.room != null
      ? _sources?.isFavorite(e.room!) == true
      : _localFavorites[e.local!.meta.id] ?? e.local!.meta.bookmarked;

  List<_LibraryEntry> _matches({String? channel, _LibraryFilters? filters}) {
    final model = _sources;
    final favorites = _shelf == '收藏';
    final roomMatches =
        model
            ?.search(_keyword, favoritesOnly: favorites)
            .map((e) => e.identity)
            .toSet() ??
        <String>{};
    final query = TitleQuery(_keyword);
    final live = {for (final e in _liveEntries()) e.id: e};
    final result = <_LibraryEntry>[];
    for (final id in _catalogOrder) {
      final e = live[id] ?? _snapshot[id];
      if (e == null) continue;
      if (e.room != null) {
        final r = e.room!;
        if (model == null ||
            !model.source.enabled ||
            !model.containsResource(r)) {
          final keep =
              model?.source.enabled == true &&
              (model!.source.busy ||
                  model.source.code == 'SOURCE_UPSTREAM_FAILED') &&
              _snapshot.containsKey(id);
          if (!keep) {
            continue;
          }
          if (!query.matches(e.title, e.aliases)) continue;
        } else if (!roomMatches.contains(r.identity)) {
          continue;
        }
        if (!favorites && r.unavailable) continue;
      } else {
        if (favorites && !_favorite(e)) continue;
        if (favorites && model?.onlyUpdates == true) continue;
        if (!query.matches(e.title, e.local!.meta.aliases)) continue;
      }
      if ((channel ?? _activeChannel) != '全部' &&
          e.kind != (channel ?? _activeChannel)) {
        continue;
      }
      if (!(filters ?? _filters).matches(e)) continue;
      result.add(e);
    }
    return query.rank(result, (e) => e.title);
  }

  AppSession? get _interruptedSession {
    final source = _sources?.source;
    if (source is! SessionSourceV2Controller || source.enabled) return null;
    final session = source.session;
    return session.roomEventEnvelopeEnabled &&
            session.me.isNotEmpty &&
            (!session.connected || session.roomGeneration == null)
        ? session
        : null;
  }

  Future<void> _refreshLibrary() async {
    if (_selectMode || _refreshing) return;
    final epoch = _epoch;
    _refreshing = true;
    try {
      final interrupted = _interruptedSession;
      await _load();
      if (interrupted != null) {
        await interrupted.reconnectManually();
      } else {
        await _sources?.refresh();
      }
      if (!_current(epoch)) return;
      if (_sources?.error.isNotEmpty == true ||
          _sources?.source.code.isNotEmpty == true) {
        _message('刷新失败，保留原列表，请重试');
      } else {
        setState(() => _captureCatalog(refresh: true));
      }
    } catch (_) {
      if (_current(epoch)) _message('刷新失败，保留原列表，请重试');
    } finally {
      _refreshing = false;
    }
  }

  void _paginate() {
    if (_catalogScroll.hasClients &&
        _catalogScroll.position.extentAfter < 450 &&
        _pageSize < _matches().length) {
      setState(() => _pageSize += 18);
    }
  }

  void _top() {
    if (_catalogScroll.hasClients) _catalogScroll.jumpTo(0);
  }

  void _pickChannel(String name) {
    if (_selectMode) return;
    setState(() {
      if (_keyword.trim().isNotEmpty) {
        _searchChannel = name;
      } else {
        _channel = name;
      }
      _expandedShelf = true;
      if (_shelf != '收藏') _shelf = '全部';
      _pageSize = 18;
    });
    _top();
  }

  void _syncKeyword() {
    if (_selectMode ||
        !_search.value.composing.isCollapsed ||
        _keyword == _search.text) {
      return;
    }
    final before = _keyword.trim().isEmpty, after = _search.text.trim().isEmpty;
    if (before && !after) {
      _beforeSearchOffset = _catalogScroll.hasClients
          ? _catalogScroll.offset
          : 0;
      _beforeSearchPage = _pageSize;
      _searchChannel = '全部';
    }
    setState(() {
      _keyword = _search.text;
      _pageSize = after ? _beforeSearchPage : 18;
    });
    if (after && !before) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _catalogScroll.hasClients) {
          _catalogScroll.jumpTo(
            _beforeSearchOffset.clamp(
              0,
              _catalogScroll.position.maxScrollExtent,
            ),
          );
        }
      });
    } else {
      _top();
    }
  }

  void _toggleSearch() {
    if (_selectMode) return;
    setState(() {
      _showSearch = !_showSearch;
      if (!_showSearch) {
        _search.clear();
        _keyword = '';
      }
    });
  }

  void _showShelf(String shelf) {
    if (shelf == '继续观看') {
      _openResumeAll();
      return;
    }
    setState(() {
      if (shelf == '收藏') {
        _keyword = '';
        _search.clear();
        _filters = _LibraryFilters();
      }
      _shelf = shelf;
      _expandedShelf = true;
      _pageSize = 18;
    });
    _top();
  }

  void _message(String text) => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
  );

  Future<bool> _setFavorite(_LibraryEntry e, bool value, int epoch) async {
    if (!_current(epoch)) return false;
    if (e.room != null) {
      final model = _sources!;
      final current = model.resources
          .where((r) => r.identity == e.room!.identity)
          .firstOrNull;
      if (current == null || !model.ready) return false;
      return model.setFavorite(current, value);
    }
    final key = 'library.local-favorites.v1.$_preferenceScope';
    final next = {..._localFavorites, e.local!.meta.id: value};
    _favoriteRevision++;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!_current(epoch)) return false;
      if (!await prefs.setString(key, jsonEncode(next))) {
        await prefs.reload();
        return false;
      }
      if (!_current(epoch)) return false;
      setState(() => _localFavorites = next);
      _favoriteVersions[e.id] = (_favoriteVersions[e.id] ?? 0) + 1;
      return true;
    } catch (_) {
      return false;
    }
  }

  void _exitSelection() {
    _selectMode = false;
    _selectedIds.clear();
    _batchAdded.clear();
    _batchVersions.clear();
    _batchSaving = false;
  }

  void _toggleSelect(_LibraryEntry e) {
    if (_batchSaving || _favorite(e)) return;
    setState(() {
      if (!_selectedIds.remove(e.id)) _selectedIds.add(e.id);
    });
  }

  void _selectAll() {
    final eligible = _matches()
        .where((e) => !_favorite(e))
        .map((e) => e.id)
        .toSet();
    setState(() {
      if (_selectedIds.containsAll(eligible)) {
        _selectedIds.clear();
      } else {
        _selectedIds.addAll(eligible);
      }
    });
  }

  Future<void> _batchFavorite() async {
    if (_batchSaving || _selectedIds.isEmpty) return;
    final epoch = _epoch;
    setState(() => _batchSaving = true);
    for (final id in List.of(_selectedIds)) {
      if (!_current(epoch)) return;
      final e = _matches().where((e) => e.id == id).firstOrNull;
      if (e == null) continue;
      if (_favorite(e)) {
        _selectedIds.remove(id);
        continue;
      }
      final ok = await _setFavorite(e, true, epoch);
      if (!_current(epoch)) return;
      if (ok) {
        _batchAdded[id] = e;
        _batchVersions[id] = _favoriteVersions[id] ?? 0;
        _selectedIds.remove(id);
      }
    }
    if (!_current(epoch)) return;
    final added = Map.of(_batchAdded);
    final versions = Map.of(_batchVersions);
    setState(() {
      _batchSaving = false;
      if (_selectedIds.isEmpty) {
        _selectMode = false;
        _batchAdded.clear();
      }
    });
    if (_selectedIds.isNotEmpty) {
      _message('部分收藏失败，剩余 ${_selectedIds.length} 部可重试');
    } else if (added.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('已收藏 ${added.length} 部'),
          duration: const Duration(seconds: 6),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              var failed = 0;
              for (final e in added.values) {
                if (!_current(epoch)) return;
                if ((_favoriteVersions[e.id] ?? 0) != versions[e.id]) continue;
                if (_favorite(e) && !await _setFavorite(e, false, epoch)) {
                  failed++;
                }
              }
              if (_current(epoch) && failed > 0) _message('部分撤销失败，请重试');
            },
          ),
        ),
      );
    }
  }

  Future<void> _menu(_LibraryEntry e) async {
    if (_selectMode) return;
    final epoch = _epoch;
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          ListTile(
            leading: const Icon(Icons.favorite_border),
            title: Text(_favorite(e) ? '取消收藏' : '加入收藏'),
            onTap: () => Navigator.pop(sheet, 'favorite'),
          ),
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('加入片单'),
            onTap: () => Navigator.pop(sheet, 'membership'),
          ),
          ListTile(
            leading: const Icon(Icons.check_circle_outline),
            title: const Text('多选'),
            onTap: () => Navigator.pop(sheet, 'select'),
          ),
        ],
      ),
    );
    if (!_current(epoch) || !mounted) return;
    if (action == 'favorite') {
      if (!await _setFavorite(e, !_favorite(e), epoch) && _current(epoch)) {
        _message('收藏保存失败，请重试');
      }
    } else if (action == 'membership') {
      if (e.room != null) {
        showLibraryMembership(context, _sources!, e.room!);
      } else {
        _showLocalMembership(context, _localLists, e.local!.meta.id);
      }
    } else if (action == 'select') {
      setState(() {
        _expandedShelf = true;
        _shelf = '全部';
        _selectMode = true;
        _selectedIds.clear();
        _batchAdded.clear();
        _batchVersions.clear();
        if (!_favorite(e)) _selectedIds.add(e.id);
      });
    }
  }

  Future<void> _filterSheet() async {
    if (_selectMode) return;
    final epoch = _epoch;
    final draft = _filters.copy();
    final all = _liveEntries();
    final genres = all.expand((e) => e.genres).toSet().toList()..sort();
    final regions = all.expand((e) => e.regions).toSet().toList()..sort();
    final years =
        all.map((e) => e.year).where((s) => s.isNotEmpty).toSet().toList()
          ..sort((a, b) => b.compareTo(a));
    final apply = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, update) {
          Widget row(String label, List<String> values, Set<String> selected) =>
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    SizedBox(width: 62, child: Text(label)),
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final v in ['不限', ...values])
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text(v),
                                  selected: v == '不限'
                                      ? selected.isEmpty
                                      : selected.contains(v),
                                  onSelected: (_) => update(() {
                                    if (v == '不限') {
                                      selected.clear();
                                    } else if (!selected.remove(v)) {
                                      selected.add(v);
                                    }
                                  }),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Expanded(child: Text('筛选作品')),
                    IconButton(
                      tooltip: '放弃筛选修改',
                      onPressed: () => Navigator.pop(sheet, false),
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
                row('题材', genres, draft.genres),
                row('地区', regions, draft.regions),
                row('年份', years, draft.years),
                Row(
                  children: [
                    TextButton(
                      onPressed: () => update(() {
                        draft.genres.clear();
                        draft.regions.clear();
                        draft.years.clear();
                      }),
                      child: const Text('重置'),
                    ),
                    Expanded(
                      child: Text(
                        '匹配 ${_matches(filters: draft).length} 部',
                        textAlign: TextAlign.center,
                      ),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(sheet, true),
                      child: const Text('确定'),
                    ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
    if (!_current(epoch) || apply != true) return;
    setState(() {
      _filters = draft;
      _pageSize = 18;
    });
    _top();
  }

  void _openEntry(_LibraryEntry e) {
    if (_selectMode) {
      _toggleSelect(e);
      return;
    }
    if (e.room != null) {
      _openRoomResource(e.room!);
    } else {
      _openSeries(e.local!);
    }
  }

  Widget _entryArt(_LibraryEntry e) => e.room != null
      ? _roomArt(_sources!, e.room!, 'poster')
      : _Poster(url: e.local!.meta.posterUrl, fallbackText: e.title);
  String _metadata(_LibraryEntry e) {
    final count = e.room == null
        ? e.local!.count
        : _sources!.resources
              .where((r) => r.identity == e.room!.identity && r.episode != null)
              .map((r) => (r.season, r.episode))
              .toSet()
              .length;
    return [
      if (e.year.isNotEmpty) e.year,
      e.kind == '电影' ? '电影' : '$count 集',
    ].join(' · ');
  }

  Widget _entryCard(_LibraryEntry e, {bool favorites = false}) {
    final favorite = _favorite(e), selected = _selectedIds.contains(e.id);
    final badge = favorites && e.room != null
        ? _sources!.updateLabel(e.room!)
        : '';
    final unavailable = e.room?.unavailable == true;
    final card = GestureDetector(
      key: ValueKey('${favorites ? 'favorite' : 'catalog'}-${e.id}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _openEntry(e),
      onLongPress: () => _menu(e),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: selected
                    ? Border.all(color: P.primary, width: 3)
                    : null,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _entryArt(e),
                    if (unavailable)
                      ColoredBox(
                        color: Colors.black54,
                        child: Center(
                          child: Text(
                            '暂无片源',
                            style: t(12, color: Colors.white),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    if (_selectMode)
                      Align(
                        alignment: Alignment.center,
                        child: favorite
                            ? const Chip(label: Text('已收藏'))
                            : Icon(
                                selected
                                    ? Icons.check_circle
                                    : Icons.radio_button_unchecked,
                                color: Colors.white,
                                shadows: const [
                                  Shadow(blurRadius: 4, color: Colors.black),
                                ],
                                size: 30,
                              ),
                      ),
                    if (badge.isNotEmpty)
                      Positioned(
                        top: 4,
                        right: 4,
                        left: 4,
                        child: Align(
                          alignment: Alignment.topRight,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: P.primary,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              badge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(10, color: P.onPrimary),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            e.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t(12.5, color: P.ink, w: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(
            _metadata(e),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: t(11, color: P.ink3),
          ),
        ],
      ),
    );
    return e.room == null
        ? card
        : Semantics(
            key: ValueKey(
              'authorized-${favorites ? 'favorite' : 'catalog'}-${e.room!.id}',
            ),
            container: true,
            label: '${favorites ? '本房收藏' : '本房授权片目'}：${e.title}',
            child: card,
          );
  }

  SliverGrid _grid(List<_LibraryEntry> items, {bool favorites = false}) =>
      SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: MediaQuery.textScalerOf(context).scale(1) > 1.3
              ? 2
              : 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 14,
          mainAxisExtent: MediaQuery.textScalerOf(context).scale(1) > 1.3
              ? 300
              : null,
          childAspectRatio: .56,
        ),
        delegate: SliverChildBuilderDelegate(
          (_, i) => _entryCard(items[i], favorites: favorites),
          childCount: items.length,
        ),
      );

  Widget _status() {
    final model = _sources, session = _interruptedSession;
    if (session != null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('本房授权片目', style: T2.cardTitle),
          Text(
            session.sessionExpired
                ? '登录已失效，请返回首页重新登录'
                : session.serverDisconnected
                ? '服务器已断开连接，重新连接可能使其他设备下线'
                : '房间连接中断，恢复后自动刷新片目',
            style: T2.caption,
          ),
          if (!session.sessionExpired)
            TextButton(
              onPressed: session.reconnectManually,
              child: const Text('重新连接'),
            ),
        ],
      );
    }
    if (model == null || !model.source.enabled && _overviewMode) {
      return const SizedBox.shrink();
    }
    final code = model.source.code;
    if (model.ready && code.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        sourceProviderDirectFailure(code) ??
            (code == 'FORBIDDEN'
                ? '当前无权读取本房片目'
                : model.source.busy
                ? '正在读取本房片目…'
                : '连接本房并刷新后查看授权片目'),
        style: T2.caption,
      ),
    );
  }

  Widget _controls() => Column(
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(P.pageH, 0, P.pageH, 6),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const Key('library-search'),
                controller: _search,
                enabled: !_selectMode,
                decoration: InputDecoration(
                  hintText: '搜索片名或别名',
                  isDense: true,
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _keyword.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空关键词',
                          onPressed: _selectMode ? null : _search.clear,
                          icon: const Icon(Icons.close),
                        ),
                ),
              ),
            ),
            if (_showSearch || !_overviewMode)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('匹配 ${_matches().length} 部', style: T2.caption),
              ),
          ],
        ),
      ),
      Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  for (final name in ['全部', '电影', '电视剧', '动漫', '综艺'])
                    TextButton(
                      onPressed: _selectMode ? null : () => _pickChannel(name),
                      child: Text(
                        name,
                        style: TextStyle(
                          color: _activeChannel == name ? P.primary : P.ink2,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24, child: VerticalDivider()),
          TextButton.icon(
            onPressed: _selectMode ? null : _filterSheet,
            icon: const Icon(Icons.tune, size: 16),
            label: const Text('筛选'),
          ),
        ],
      ),
    ],
  );

  Widget _header() => Padding(
    padding: const EdgeInsets.fromLTRB(P.pageH, 10, P.pageH, 8),
    child: Row(
      children: [
        if (_expandedShelf && !_selectMode)
          AppGlassButton(
            icon: Icons.arrow_back_ios_new_rounded,
            size: 36,
            tooltip: '返回片库总览',
            onTap: () => setState(() {
              _expandedShelf = false;
              _shelf = '全部';
            }),
          ),
        Expanded(
          child: Text(
            _selectMode
                ? '已选 ${_selectedIds.length} 部'
                : _expandedShelf
                ? _shelf == '收藏'
                      ? '我的收藏'
                      : '片库'
                : '片库',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: T2.pageTitle,
          ),
        ),
        if (_selectMode) ...[
          TextButton(
            onPressed: _batchSaving || _matches().every(_favorite)
                ? null
                : _selectAll,
            child: Text(
              _selectedIds.isNotEmpty &&
                      _matches()
                          .where((e) => !_favorite(e))
                          .every((e) => _selectedIds.contains(e.id))
                  ? '取消全选'
                  : '全选',
            ),
          ),
          TextButton(
            onPressed: _batchSaving ? null : () => setState(_exitSelection),
            child: const Text('取消'),
          ),
        ] else ...[
          if (!_showSearch)
            IconButton(
              tooltip: '我的收藏',
              onPressed: () => _showShelf('收藏'),
              icon: Badge(
                isLabelVisible:
                    _sources
                        ?.search('', favoritesOnly: true)
                        .any((r) => _sources!.updateLabel(r).isNotEmpty) ==
                    true,
                child: const Icon(Icons.favorite_border),
              ),
            ),
          AppGlassButton(
            icon: _showSearch ? Icons.close : Icons.search,
            size: 38,
            tooltip: '搜索片库',
            onTap: _toggleSearch,
          ),
          PopupMenuButton<String>(
            tooltip: '本地片库整理',
            onSelected: _onMoreAction,
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'live', child: Text('直播')),
              PopupMenuItem(value: 'rebuild', child: Text('重建分集标题')),
              PopupMenuItem(value: 'diagnose', child: Text('诊断重复集号')),
            ],
          ),
        ],
      ],
    ),
  );

  Widget _overview() {
    final all = _matches();
    final saved = _liveEntries()
        .where(_favorite)
        .fold<Map<String, _LibraryEntry>>({}, (map, e) => map..[e.id] = e)
        .values
        .take(3)
        .toList();
    return RefreshIndicator(
      onRefresh: _refreshLibrary,
      child: CustomScrollView(
        controller: _catalogScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(child: _resumeShelf()),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: P.pageH),
              child: _status(),
            ),
          ),
          if (_sources?.source.enabled == true &&
              all.any((e) => e.room != null))
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: P.pageH),
                child: Row(
                  children: [
                    Expanded(child: Text('本房授权片目', style: T2.cardTitle)),
                    TextButton(
                      onPressed: () => _showShelf('全部'),
                      child: const Text('查看全部'),
                    ),
                  ],
                ),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: P.pageH),
            sliver: _grid(all.take(3).toList()),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 16, P.pageH, 8),
              child: Row(
                children: [
                  Expanded(child: Text('我的收藏', style: T2.cardTitle)),
                  TextButton(
                    onPressed: () => _showShelf('收藏'),
                    child: const Text('全部 ›'),
                  ),
                ],
              ),
            ),
          ),
          if (saved.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(P.pageH),
                child: Text('暂无收藏，从上方分类发现内容', style: T2.caption),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: P.pageH),
              sliver: _grid(saved, favorites: true),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 18, P.pageH, 0),
              child: _sources == null
                  ? Text('我的片单', style: T2.cardTitle)
                  : LibraryCollections(
                      model: _sources!,
                      onOpen: _openRoomResource,
                    ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: P.pageH),
              child: ListTile(
                leading: const Icon(Icons.phone_android),
                title: const Text('本机片单'),
                subtitle: const Text('仅此设备可见'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => _LocalListsHome(
                      store: _localLists,
                      groups: () => _groups,
                      onOpen: _openSeries,
                    ),
                  ),
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: CapsuleTabBar.floatingBottomSpace(context)),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_overviewMode && !_selectMode) return _overview();
    final all = _matches(), favorites = _shelf == '收藏';
    final other =
        all.isEmpty &&
        _keyword.trim().isNotEmpty &&
        _activeChannel != '全部' &&
        _matches(channel: '全部').isNotEmpty;
    return RefreshIndicator(
      onRefresh: _refreshLibrary,
      child: CustomScrollView(
        controller: _catalogScroll,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_showSearch) SliverToBoxAdapter(child: _resumeShelf()),
          if (favorites && _sources != null)
            SliverToBoxAdapter(child: LibraryUpdateBar(model: _sources!)),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: P.pageH),
              child: _status(),
            ),
          ),
          if (_loading)
            const SliverToBoxAdapter(child: LoadingBlock(label: '正在读取片库…'))
          else if (all.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(P.pageH),
                child: Column(
                  children: [
                    Text(favorites ? '暂无收藏' : '没有匹配的内容'),
                    if (other)
                      TextButton(
                        onPressed: () => _pickChannel('全部'),
                        child: const Text('切换到全部分类'),
                      )
                    else if (_keyword.isNotEmpty)
                      TextButton(
                        onPressed: _search.clear,
                        child: const Text('清空关键词'),
                      ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(P.pageH, 8, P.pageH, 0),
              sliver: _grid(all.take(_pageSize).toList(), favorites: favorites),
            ),
          SliverToBoxAdapter(
            child: SizedBox(height: CapsuleTabBar.floatingBottomSpace(context)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.transparent,
    body: SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _header(),
          // Siblings of the scroll view stay fixed, including while results are empty.
          if (_showSearch || _expandedShelf || _selectMode)
            _controls()
          else
            Row(
              children: [
                Expanded(
                  child: ContentChannels(
                    selected: _channel,
                    select: _pickChannel,
                  ),
                ),
                TextButton(
                  onPressed: () {
                    _showShelf('全部');
                    _filterSheet();
                  },
                  child: const Text('筛选'),
                ),
              ],
            ),
          Expanded(child: _body()),
          if (_selectMode)
            Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                CapsuleTabBar.floatingBottomSpace(context, extra: 4),
              ),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _selectedIds.isEmpty || _batchSaving
                      ? null
                      : _batchFavorite,
                  child: Text(
                    _batchSaving ? '正在收藏…' : '收藏所选 ${_selectedIds.length} 部',
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}
