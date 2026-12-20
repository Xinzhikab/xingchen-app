part of 'library.dart';

class _ResumeRecord {
  const _ResumeRecord(
    this.entry,
    this.updated,
    this.seconds,
    this.duration,
    this.episode,
  );
  final _LibraryEntry entry;
  final int updated, seconds, duration;
  final String episode;
  double get progress => duration > 0 ? (seconds / duration).clamp(0, 1) : 0;
  String get label => '$episode · ${playbackClock(seconds)}';
}

/// Only stable IDs and the removed record's timestamp are written. A new watch
/// naturally supersedes a hidden record without touching history or progress.
class _ResumeHidden extends ChangeNotifier {
  String? _key;
  int _epoch = 0, _revision = 0;
  bool _disposed = false;
  Map<String, int> _hidden = {};
  Future<void> _tail = Future.value();
  bool ready = false;
  void bind(String scope) {
    final key = 'library.resume-hidden.v1.$scope';
    if (_key == key) return;
    _key = key;
    _hidden = {};
    ready = false;
    final epoch = ++_epoch, revision = _revision;
    () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = jsonDecode(prefs.getString(key) ?? '{}');
        if (_disposed || epoch != _epoch || revision != _revision) return;
        if (raw is Map) {
          _hidden = {
            for (final e in raw.entries)
              if (e.key is String && e.value is int)
                e.key as String: e.value as int,
          };
        }
      } catch (_) {
        /* A new remove operation can retry the local store. */
      }
      if (!_disposed && epoch == _epoch) {
        ready = true;
        notifyListeners();
      }
    }();
  }

  bool visible(_ResumeRecord row) =>
      ready && (_hidden[row.entry.id] ?? -1) < row.updated;
  Future<bool> remove(List<_ResumeRecord> records) {
    final epoch = _epoch, key = _key;
    final completer = Completer<bool>();
    _tail = _tail.then((_) async {
      if (_disposed || epoch != _epoch || key == null) {
        completer.complete(false);
        return;
      }
      final next = {
        ..._hidden,
        for (final row in records) row.entry.id: row.updated,
      };
      _revision++;
      try {
        final prefs = await SharedPreferences.getInstance();
        if (_disposed || epoch != _epoch) {
          completer.complete(false);
          return;
        }
        if (!await prefs.setString(key, jsonEncode(next))) {
          await prefs.reload();
          throw StateError('Save failed');
        }
        if (_disposed || epoch != _epoch) {
          completer.complete(false);
          return;
        }
        _hidden = next;
        notifyListeners();
        completer.complete(true);
      } catch (_) {
        completer.complete(false);
      }
    });
    return completer.future;
  }

  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}

extension _LibraryResumeProjection on _LibraryBrowseBehavior {
  List<_ResumeRecord> get _resumeRows {
    final rows = <_ResumeRecord>[];
    final model = _sources;
    final latest = <String, Map<String, dynamic>>{};
    if (model != null && model.source.enabled && model.ready) {
      for (final row in model.historyRows) {
        final work = row['work'];
        if (work is! String) continue;
        if ((int.tryParse('${row['updated']}') ?? 0) >
            (int.tryParse('${latest[work]?['updated']}') ?? -1)) {
          latest[work] = row;
        }
      }
      for (final row in latest.values) {
        final resources = model.resources
            .where((r) => r.work == row['work'] && !r.unavailable)
            .toList();
        if (resources.isEmpty) continue;
        final resource =
            resources
                .where((r) => r.episodeId == row['episodeId'])
                .firstOrNull ??
            resources.first;
        final seconds = (row['seconds'] as num?)?.toInt() ?? 0;
        final duration = (row['duration'] as num?)?.toInt() ?? 0;
        if (seconds <= 0 || (duration > 0 && seconds / duration >= .92)) continue;
        rows.add(
          _ResumeRecord(
            _roomEntry(resource),
            (row['updated'] as num?)?.toInt() ?? 0,
            seconds,
            duration,
            _isFilm(model.source.workInfo(resource.work))
                ? '电影'
                : resource.episode == null
                ? '上次观看'
                : '第 ${resource.episode} 集',
          ),
        );
      }
    }
    for (final group in continueWatchingGroups(_groups)) {
      final episode = [...group.episodes]
        ..sort((a, b) => b.lastWatchedAt.compareTo(a.lastWatchedAt));
      final row = episode.first;
      rows.add(
        _ResumeRecord(
          _LibraryEntry(
            id: 'local:${group.meta.id}',
            title: group.meta.title,
            local: group,
          ),
          row.lastWatchedAt,
          row.watchedSeconds,
          row.durationSeconds,
          group.meta.isMovie ? '电影' : '第 ${row.episode} 集',
        ),
      );
    }
    rows.sort((a, b) => b.updated.compareTo(a.updated));
    return rows.where(_resumeHidden.visible).toList();
  }

  Widget _resumeShelf() => Padding(
    padding: const EdgeInsets.fromLTRB(P.pageH, 6, P.pageH, 16),
    child: _ResumeShelf(
      rows: _resumeRows,
      art: _entryArt,
      onOpen: (row) => _openEntry(row.entry),
      onAll: _openResumeAll,
    ),
  );

  void _openResumeAll() {
    final epoch = _epoch;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _ResumePage(
          rows: () => _current(epoch) ? _resumeRows : [],
          listen: Listenable.merge([_resumeHidden, ?_sources, LibraryStore.I]),
          current: () => _current(epoch),
          art: _entryArt,
          onOpen: (row) {
            if (_current(epoch)) _openEntry(row.entry);
          },
          remove: (records) async =>
              _current(epoch) && await _resumeHidden.remove(records),
        ),
      ),
    );
  }
}

class _ResumeShelf extends StatefulWidget {
  const _ResumeShelf({
    required this.rows,
    required this.art,
    required this.onOpen,
    required this.onAll,
  });
  final List<_ResumeRecord> rows;
  final Widget Function(_LibraryEntry) art;
  final ValueChanged<_ResumeRecord> onOpen;
  final VoidCallback onAll;
  @override
  State<_ResumeShelf> createState() => _ResumeShelfState();
}

class _ResumeShelfState extends State<_ResumeShelf> {
  final _pages = PageController();
  String? _selected;
  int _index = 0;
  @override
  void didUpdateWidget(covariant _ResumeShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.rows.indexWhere((r) => r.entry.id == _selected);
    _index = next < 0 ? 0 : next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _pages.hasClients &&
          widget.rows.isNotEmpty &&
          _pages.page?.round() != _index) {
        _pages.jumpToPage(_index);
      }
    });
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.textScalerOf(context).scale(1) > 1.3
        ? 174.0
        : 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('继续观看', style: T2.cardTitle)),
            if (widget.rows.isNotEmpty)
              Tooltip(
                message: '全部续看',
                child: TextButton(
                  onPressed: widget.onAll,
                  style: TextButton.styleFrom(minimumSize: const Size(48, 44)),
                  child: const Text('全部 ›'),
                ),
              )
            else
              const SizedBox(height: 44),
          ],
        ),
        SizedBox(
          height: height,
          child: widget.rows.isEmpty
              ? AppSquircleCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    children: [
                      const Expanded(
                        flex: 1,
                        child: Icon(Icons.landscape_outlined, size: 44),
                      ),
                      Expanded(
                        flex: 3,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '从第一部开始',
                              style: T2.cardTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '看过之后，就能在这里续看',
                              style: T2.caption,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : PageView.builder(
                  key: const Key('library-resume-pager'),
                  controller: _pages,
                  itemCount: widget.rows.length,
                  onPageChanged: (index) => setState(() {
                    _index = index;
                    _selected = widget.rows[index].entry.id;
                  }),
                  itemBuilder: (_, index) {
                    final row = widget.rows[index];
                    return AppSquircleCard(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 74,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: widget.art(row.entry),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: () => widget.onOpen(row),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    row.entry.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: t(
                                      14,
                                      color: P.ink,
                                      w: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    row.label,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: T2.caption,
                                  ),
                                  const SizedBox(height: 8),
                                  if (row.duration > 0)
                                    LinearProgressIndicator(
                                      value: row.progress,
                                      minHeight: 3,
                                    )
                                  else
                                    const SizedBox(height: 3),
                                ],
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '查看续看详情',
                            icon: const Icon(Icons.play_circle_outline),
                            onPressed: () => widget.onOpen(row),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        SizedBox(
          height: 22,
          child: widget.rows.length < 2
              ? null
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    for (var i = 0; i < widget.rows.length; i++)
                      if ((i - _index).abs() <= 3)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          child: Semantics(
                            label: '续看 ${i + 1}/${widget.rows.length}',
                            selected: i == _index,
                            child: Container(
                              width: i == _index ? 14 : 5,
                              height: 5,
                              decoration: BoxDecoration(
                                color: i == _index
                                    ? P.primary
                                    : P.ink3.withValues(alpha: .4),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
        ),
      ],
    );
  }
}

class _ResumePage extends StatefulWidget {
  const _ResumePage({
    required this.rows,
    required this.listen,
    required this.current,
    required this.art,
    required this.onOpen,
    required this.remove,
  });
  final List<_ResumeRecord> Function() rows;
  final Listenable listen;
  final bool Function() current;
  final Widget Function(_LibraryEntry) art;
  final ValueChanged<_ResumeRecord> onOpen;
  final Future<bool> Function(List<_ResumeRecord>) remove;
  @override
  State<_ResumePage> createState() => _ResumePageState();
}

class _ResumePageState extends State<_ResumePage> {
  bool _manage = false, _saving = false;
  final _selected = <String>{};
  @override
  void initState() {
    super.initState();
    widget.listen.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    setState(() {
      _selected.retainAll(widget.rows().map((r) => r.entry.id));
      if (!widget.current()) {
        _selected.clear();
        _manage = false;
      }
    });
  }

  @override
  void dispose() {
    widget.listen.removeListener(_changed);
    super.dispose();
  }

  Future<void> _remove() async {
    final selected = widget
        .rows()
        .where((r) => _selected.contains(r.entry.id))
        .toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('移除 ${selected.length} 部续看？'),
        content: const Text('只从继续观看中移除，保留观看历史和进度。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('确认移除'),
          ),
        ],
      ),
    );
    if (!mounted || !widget.current() || ok != true) return;
    setState(() => _saving = true);
    final success = await widget.remove(selected);
    if (!mounted || !widget.current()) return;
    setState(() {
      _saving = false;
      if (success) {
        _selected.clear();
        _manage = false;
      }
    });
    if (!success) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('移除保存失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows();
    return Scaffold(
      appBar: AppBar(
        title: Text(_manage ? '已选 ${_selected.length} 部' : '继续观看'),
        actions: [
          if (_manage)
            TextButton(
              onPressed: _selected.isEmpty || _saving ? null : _remove,
              child: const Text('移除'),
            ),
          TextButton(
            onPressed: _saving || rows.isEmpty
                ? null
                : () => setState(() {
                    _manage = !_manage;
                    _selected.clear();
                  }),
            child: Text(_manage ? '取消' : '管理'),
          ),
        ],
      ),
      body: rows.isEmpty
          ? const Center(child: Text('暂无继续观看'))
          : GridView.builder(
              key: const PageStorageKey('resume-all-grid'),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: 10,
                mainAxisSpacing: 14,
                mainAxisExtent: MediaQuery.textScalerOf(context).scale(1) > 1.3
                    ? 270
                    : null,
                childAspectRatio: .5,
              ),
              itemCount: rows.length,
              itemBuilder: (_, index) {
                final row = rows[index],
                    selected = _selected.contains(rows[index].entry.id);
                return GestureDetector(
                  key: ValueKey('resume-${row.entry.id}'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (_saving) return;
                    if (_manage) {
                      setState(() {
                        if (!_selected.remove(row.entry.id)) {
                          _selected.add(row.entry.id);
                        }
                      });
                    } else {
                      widget.onOpen(row);
                    }
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Container(
                          foregroundDecoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: selected
                                ? Border.all(color: P.primary, width: 3)
                                : null,
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                widget.art(row.entry),
                                if (row.duration > 0)
                                  Align(
                                    alignment: Alignment.bottomCenter,
                                    child: LinearProgressIndicator(
                                      value: row.progress,
                                      minHeight: 4,
                                    ),
                                  ),
                                if (_manage)
                                  Center(
                                    child: Icon(
                                      selected
                                          ? Icons.check_circle
                                          : Icons.radio_button_unchecked,
                                      color: Colors.white,
                                      size: 32,
                                      shadows: const [
                                        Shadow(
                                          blurRadius: 6,
                                          color: Colors.black,
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        row.entry.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: T2.caption,
                      ),
                      Text(
                        row.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: T2.caption,
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
