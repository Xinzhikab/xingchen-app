part of 'library.dart';

class _MissingEpisodeBorder extends CustomPainter {
  const _MissingEpisodeBorder(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          (Offset.zero & size).deflate(1),
          const Radius.circular(10),
        ),
      );
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..color = color;
    for (final edge in path.computeMetrics()) {
      for (double n = 0; n < edge.length; n += 7) {
        canvas.drawPath(edge.extractPath(n, n + 4), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_MissingEpisodeBorder old) => color != old.color;
}

class _TitlePoster extends StatelessWidget {
  const _TitlePoster(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    const shades = [
      Color(0xff416792),
      Color(0xff6d528a),
      Color(0xff326e70),
      Color(0xff985660),
    ];
    return ExcludeSemantics(
      child: DecoratedBox(
        key: const Key('title-poster'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              shades[title.hashCode % shades.length],
              const Color(0xff161d37),
            ],
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: RichText(
              textScaler: MediaQuery.textScalerOf(context)
                  .clamp(maxScaleFactor: 1.25),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              text: TextSpan(
                text: title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  height: 1.35,
                  letterSpacing: .6,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

bool _isFilm(Map<String, dynamic>? work) =>
    work?['external']?.toString().startsWith('movie:') ?? false;

Widget _roomArt(LibrarySources model, SourceResource item, String slot) {
  final source = model.source;
  final art = source.workInfo(item.work)?['artwork'];
  final poster = slot == 'poster';
  final fallback = poster
      ? _TitlePoster(model.displayTitle(item))
      : const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xff374a76), Color(0xff493955), Color(0xff12172e)],
            ),
          ),
        );
  if (item.work == null || art is! List || !art.contains(slot)) return fallback;
  return RoomArtwork(
    key: ValueKey((source, source.artworkRevision, item.work, slot)),
    source: source,
    work: item.work!,
    slot: slot,
    placeholder: poster ? const _PosterSkeleton() : fallback,
    fallback: fallback,
  );
}

typedef _EpisodeKey = ({String season, int? number, String? id});
String _seasonTitle(String season) => switch (int.tryParse(season)) {
  0 => '特别篇',
  final int n => '第 $n 季',
  _ => season.isEmpty ? '未分季' : season,
};

/// 只在同一授权作品内合并版本。未关联作品的单文件只能选自己。
Map<_EpisodeKey, List<SourceResource>> _editions(
  LibrarySources model,
  SourceResource item,
) {
  final rows =
      model.resources
          .where(
            (r) =>
                !r.unavailable &&
                (item.work == null ? identical(r, item) : r.work == item.work),
          )
          .toList()
        ..sort((a, b) {
          int season(String? value) => switch (int.tryParse(value ?? '')) {
            0 => 10000,
            null => 10001,
            final int n => n,
          };
          final bySeason = season(a.season).compareTo(season(b.season));
          if (bySeason != 0) return bySeason;
          final byNumber = (a.episode ?? 0).compareTo(b.episode ?? 0);
          if (byNumber != 0) return byNumber;
          if ((a.provider == 'openlist') != (b.provider == 'openlist')) {
            return a.provider == 'openlist' ? -1 : 1;
          }
          final byPriority = b.priority.compareTo(a.priority);
          return byPriority != 0 ? byPriority : a.id.compareTo(b.id);
        });
  final groups = <_EpisodeKey, List<SourceResource>>{};
  for (final row in rows) {
    final key = (
      season: row.season ?? '',
      number: row.episode,
      id: row.episodeId,
    );
    (groups[key] ??= []).add(row);
  }
  return groups;
}

Widget libraryHistoryDetail(LibrarySources model, SourceResource resource) =>
    _RoomWorkDetail(
      model: model,
      resource: resource,
      scope: model.source.scopeIdentity,
      lookup: () => NetworkLookup(model.source),
    );

class _RoomWorkDetail extends StatefulWidget {
  const _RoomWorkDetail({
    required this.model,
    required this.resource,
    required this.scope,
    required this.lookup,
  });
  final LibrarySources model;
  final SourceResource resource;
  final Object? scope;
  final NetworkLookup Function() lookup;
  @override
  State<_RoomWorkDetail> createState() => _RoomWorkDetailState();
}

class _RoomWorkDetailState extends State<_RoomWorkDetail> {
  LibrarySources get model => widget.model;
  SourceV2Controller get source => model.source;
  SourceResource get item => widget.resource;
  bool get allowed =>
      widget.scope == source.scopeIdentity && model.resources.contains(item);
  bool get canEnrich =>
      item.work != null &&
      source.owner &&
      AppSession.I.roomState['capabilities']?['libraryMetadata'] == true;
  bool get canDiscover => source.manager && source.drivePairing;
  bool get canTune => item.work != null && canManageCurrentRoom(AppSession.I);
  late final groups = _editions(model, item);
  late final episodes = _numberedEpisodes();
  List<_EpisodeKey> _numberedEpisodes() {
    final list = <_EpisodeKey>[];
    for (final key in groups.keys.where((e) => e.number != null)) {
      // Only fill internal gaps in a numbered season, never infer a missing finale.
      if (list.isNotEmpty &&
          key.season == list.last.season &&
          key.number! - list.last.number! <= 500) {
        for (var i = list.last.number! + 1; i < key.number!; i++) {
          list.add((season: key.season, number: i, id: null));
        }
      }
      list.add(key);
    }
    return list;
  }

  AppSession? get session => source is SessionSourceV2Controller
      ? (source as SessionSourceV2Controller).session
      : null;
  SourceResource? get playing => model.resources
      .where((r) => !r.unavailable && r.id == session?.playback['fileId'])
      .firstOrNull;
  bool get current => playing?.identity == item.identity;
  LibraryRow? personal, shared;
  _EpisodeKey? initial;
  int? get deadline {
    final s = session;
    final vote = s?.roomState['activeVote'];
    if (s == null ||
        vote is! Map ||
        vote['status'] != 'pending' ||
        vote['roomId'] != (s.roomState['id'] ?? s.roomState['roomId']) ||
        vote['selectionVersion'] != s.selectionVersion ||
        vote['deadline'] is! int) {
      return null;
    }
    return vote['deadline'];
  }

  void _sessionChanged() {
    if (mounted && allowed) {
      setState(() {
        if (deadline == null) feedback = '';
      });
    }
  }

  void _enter() {
    if (!allowed || playing == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const RoomScreen(entry: 'library'),
      ),
    );
  }

  void _locate() {
    final id = current
        ? playing?.episodeId
        : shared?['episodeId'] ?? personal?['episodeId'] ?? item.episodeId;
    initial =
        groups.keys.where((e) => e.id == id).firstOrNull ??
        groups.keys.firstOrNull;
    if (initial?.number == null) return;
    season = initial!.season;
    page =
        episodes.where((e) => e.season == season).toList().indexOf(initial!) ~/
        pageSize;
  }

  Future<void> _state() async {
    if (!allowed || item.work == null || !source.libraryActivity) return;
    final notice = model.notices[item.work]?['notice'];
    final data = await model.activity('state', {'work': item.work});
    if (!mounted || !allowed || data?['success'] != true) return;
    setState(() {
      if (data!['personal'] is LibraryRow) {
        final value = data['personal'] as LibraryRow;
        personal = {
          ...value,
          if (personal?['episodeId'] == value['episodeId'])
            'duration': personal?['duration'],
        };
      }
      if (data['room'] is LibraryRow) shared = data['room'];
      if (!touched) _locate();
    });
    if (notice is String && model.notices[item.work]?['notice'] == notice) {
      await model.readNotice(item);
    }
  }

  bool touched = false;
  @override
  void dispose() {
    session?.removeListener(_sessionChanged);
    super.dispose();
  }

  late final seasons = episodes.map((e) => e.season).toSet().toList();
  late String season = seasons.first;
  int page = 0;
  static const pageSize = 24;
  _EpisodeKey? preview;
  _EpisodeKey? get target => preview ?? initial;
  final choices = <_EpisodeKey, SourceResource>{};
  SourceResource? get selected => choices[target] ?? groups[target]?.first;
  bool updating = false;
  String feedback = '';
  List<SourceProvider> _providers = const [];

  @override
  void initState() {
    super.initState();
    session?.addListener(_sessionChanged);
    if (item.work != null) {
      personal = model.historyRows
          .where((r) => r['work'] == item.work)
          .firstOrNull;
    }
    _locate();
    _state();
    _loadPlaybackModes();
  }

  Future<void> _loadPlaybackModes() async {
    if (!allowed) return;
    try {
      // Read only the public registry projection. Do not resolve a URL, change
      // the catalogue, or let a failed registry read invalidate playable rows.
      final result = await source.post('providers', {});
      if (!mounted || !allowed || result['success'] != true) return;
      final raw = result['providers'];
      if (raw is! List) return;
      final next = raw
          .map((row) => SourceProvider.fromJson(Map<String, dynamic>.from(row)))
          .toList(growable: false);
      if (next.map((p) => p.id).toSet().length != next.length) return;
      setState(() => _providers = next);
    } catch (_) {
      // Unknown playback mode does not mean that the source is unconfigured.
    }
  }

  bool _usesProviderDirect(SourceResource row) {
    final exact = _providers.where((p) => p.id == row.provider);
    final matches = exact.isNotEmpty
        ? exact
        : _providers.where((p) => p.kind == row.provider);
    return matches.isNotEmpty && matches.every((p) => p.usesProviderDirect);
  }

  Future<void> _propose() async {
    final version = selected;
    if (!allowed ||
        deadline != null ||
        version == null ||
        !source.canPropose ||
        source.busy ||
        updating) {
      return;
    }
    setState(() => feedback = '');
    final sent = await source.proposeResource(version);
    if (!mounted || !allowed) return;
    setState(
      () => feedback = sent
          ? session == null
                ? '等待投票'
                : ''
          : '提交失败，请重试',
    );
  }

  Future<void> _enrich() async {
    if (!allowed || !canEnrich || updating || source.busy) return;
    setState(() => updating = true);
    var success = false;
    try {
      final result = await source.post('metadata', {
        'op': 'enrich',
        'work': item.work,
      });
      success = result['success'] == true;
    } catch (_) {
      success = false;
    }
    if (!mounted || !allowed) return;
    setState(() => updating = false);
    if (!success) {
      showToast(context, '补充失败，请检查元数据服务设置');
      return;
    }
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
    await model.refresh();
  }

  Widget _guard(Widget child) => ListenableBuilder(
    listenable: model,
    builder: (_, _) => allowed
        ? child
        : const SafeArea(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('片目已失效，请重新选择'),
            ),
          ),
  );

  void _discover() {
    if (!allowed || !canDiscover) return;
    final lookup = widget.lookup();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _guard(
        DiscoverySheet(library: model, resource: item, lookup: lookup),
      ),
    );
  }

  Future<void> _tune(SourceResource row) async {
    bool valid() => allowed && canTune && model.resources.contains(row);
    if (!valid()) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _guard(
        LibrarySettings(
          resource: row,
          call: (args) async =>
              valid() ? source.post('room-drive', args) : {'success': false},
        ),
      ),
    );
    if (changed != true || !mounted || !allowed) return;
    if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
    await model.refresh();
  }

  Future<void> _pickSource() async {
    final key = target;
    if (key == null || !allowed || updating || source.busy) return;
    touched = true;
    final versions = groups[key]!;
    final result =
        await showModalBottomSheet<({SourceResource row, bool edit})>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .58,
          ),
          builder: (sheet) => _guard(
            SafeArea(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Text(
                    key.number == null ? '切换片源' : '切换片源 · 第 ${key.number} 集',
                    style: T2.cardTitle,
                  ),
                  for (final row in versions)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      selected: identical(row, selected),
                      leading: Icon(
                        identical(row, selected)
                            ? Icons.check_circle_rounded
                            : Icons.circle_outlined,
                      ),
                      title: Text(row.title),
                      subtitle: Text(
                        [
                          row.sourceLabel,
                          if (_usesProviderDirect(row)) '原始直链',
                          if (row.versionTags.isNotEmpty) row.versionTags,
                          '优先级 ${row.priority}',
                          '偏移 ${row.delayMs} ms',
                        ].join(' · '),
                      ),
                      trailing: canTune
                          ? IconButton(
                              tooltip: '版本与片库设置',
                              icon: const Icon(Icons.tune_rounded),
                              onPressed: () =>
                                  Navigator.pop(sheet, (row: row, edit: true)),
                            )
                          : null,
                      onTap: () =>
                          Navigator.pop(sheet, (row: row, edit: false)),
                    ),
                ],
              ),
            ),
          ),
        );
    if (result == null ||
        !mounted ||
        !allowed ||
        !model.resources.contains(result.row)) {
      return;
    }
    if (result.edit) return _tune(result.row);
    setState(() {
      choices[key] = result.row;
      feedback = '';
    });
  }

  Widget _header(WorkInfo info, Map<String, dynamic>? data) {
    final saved = model.isFavorite(item);
    final meta = [
      if (info.year.isNotEmpty) info.year,
      if (_isFilm(data)) '电影',
      ...workNames(data?['genres']).take(2),
      if (info.summary.isNotEmpty) info.summary,
    ].join(' · ');
    Widget circle(
      IconData icon,
      String hint,
      VoidCallback? onTap, {
      Color? color,
    }) => IconButton.filled(
      tooltip: hint,
      onPressed: onTap,
      icon: Icon(icon, color: color),
      style: IconButton.styleFrom(
        backgroundColor: Colors.black45,
        foregroundColor: Colors.white,
      ),
    );
    return Stack(
      children: [
        Positioned.fill(child: _roomArt(model, item, 'backdrop')),
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black26,
                  Colors.transparent,
                  P.bg.withValues(alpha: .93),
                  P.bg,
                ],
                stops: const [0, .25, .70, 1],
              ),
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Column(
              children: [
                Row(
                  children: [
                    circle(
                      Icons.arrow_back_ios_new_rounded,
                      '返回',
                      () => Navigator.maybePop(context),
                    ),
                    const Spacer(),
                    if (item.work != null)
                      circle(
                        Icons.share_outlined,
                        '分享片名',
                        () => shareWorkTitle(context, model.displayTitle(item)),
                      ),
                    circle(
                      saved
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      saved ? '取消收藏' : '收藏片目',
                      model.saving
                          ? null
                          : () {
                              if (allowed) model.toggleFavorite(item);
                            },
                      color: saved ? const Color(0xffff849b) : null,
                    ),
                  ],
                ),
                const SizedBox(height: 48),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: 94,
                      height: 138,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        boxShadow: P.cardShadowsE1,
                      ),
                      child: _roomArt(model, item, 'poster'),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            model.displayTitle(item),
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: t(21, w: FontWeight.w700, color: P.ink),
                          ),
                          if (meta.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 7),
                              child: Text(meta, style: t(13, color: P.ink2)),
                            ),
                          if (info.rating case final double score)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '★ ${score.toStringAsFixed(1)}',
                                style: t(15, w: FontWeight.w700, color: P.ink),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  String _progressLabel(LibraryRow row) {
    final e = groups.keys.where((k) => k.id == row['episodeId']).firstOrNull;
    final n = (row['seconds'] as num?)?.toInt() ?? 0;
    return [
      if (e?.number != null) '第 ${e!.number} 集',
      playbackClock(n),
    ].join(' · ');
  }

  Widget _label(String label) {
    final end = deadline;
    if (end == null) return Text(label);
    return StreamBuilder<int>(
      stream: Stream.periodic(const Duration(seconds: 1), (i) => i),
      builder: (_, _) {
        final seconds = ((end - DateTime.now().millisecondsSinceEpoch) / 1000)
            .ceil()
            .clamp(0, 30);
        return Text(
          seconds > 0 ? '等待投票 $seconds 秒' : '等待结果',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      },
    );
  }

  Widget _actions(bool canVote) {
    final version = selected;
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final ready = !source.busy && !updating;
    final snapshot = current ? session?.playback : null;
    final roomRow = snapshot?['currentTime'] is num
        ? <String, dynamic>{
            'episodeId': playing?.episodeId,
            'seconds': snapshot!['currentTime'],
            'duration': snapshot['duration'],
          }
        : shared;
    final runtime = source.workInfo(item.work)?['runtime'];
    num knownDuration(LibraryRow? row) {
      for (final candidate in [roomRow, personal]) {
        final value = candidate?['duration'];
        if (candidate?['episodeId'] == row?['episodeId'] &&
            value is num && value.isFinite && value > 0) return value;
      }
      return 0;
    }
    bool visible(LibraryRow? row) {
      final n = row?['seconds'];
      final length = knownDuration(row);
      return n is num && n.isFinite && n > 0 && (length == 0 || n <= length);
    }
    final roomProgress = visible(roomRow) ? roomRow : null;
    final personalProgress = visible(personal) ? personal : null;
    final progress = roomProgress ?? personalProgress;
    final measured = knownDuration(progress);
    final duration = measured > 0 ? measured :
        runtime is num && _isFilm(source.workInfo(item.work)) ? runtime * 60 : 0;
    final seconds = progress?['seconds'];
    final enter = current && preview == null;
    final start = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: enter
          ? _enter
          : canVote && preview == null
          ? _propose
          : null,
      child: enter
          ? const Text('进入房间')
          : _label(version == null ? '暂无片源' : '一起看'),
    );
    final choose = OutlinedButton(
      onPressed: version == null || !ready ? null : _pickSource,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      child: const Text('换源'),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: large ? 2 : 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  start,
                  if (seconds is num && duration > 0 && seconds <= duration)
                    LinearProgressIndicator(
                      value: (seconds / duration).clamp(0.0, 1.0),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(child: choose),
          ],
        ),
        const SizedBox(height: 10),
        if (roomProgress != null)
          Text('房间 · ${_progressLabel(roomProgress)}', style: T2.caption),
        if (personalProgress != null)
          Text('个人 · ${_progressLabel(personalProgress)}', style: T2.caption),
        if (!current && playing != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle_outline),
            title: Text(
              model.displayTitle(playing!),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Text('进入房间'),
            onTap: _enter,
          ),
        if (version != null)
          Text(
            [
              if (target?.number != null)
                '${_seasonTitle(target!.season)} · 第 ${target!.number} 集',
              version.sourceLabel,
              if (version.versionTags.isNotEmpty) version.versionTags,
            ].join(' · '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: T2.caption,
          ),
        if (version != null && (feedback.isNotEmpty || !source.canPropose))
          Text(feedback.isNotEmpty ? feedback : '暂无投票权限', style: T2.caption),
        if (model.error == 'LOCAL_STORAGE_FAILED')
          Text('收藏保存失败，请重试', style: T2.caption),
      ],
    );
  }

  Widget _grid(bool canSelect) {
    final all = episodes.where((key) => key.season == season).toList();
    final current = all.skip(page * pageSize).take(pageSize);
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final pages = (all.length / pageSize).ceil();
    String pageLabel(int index) {
      final rows = all.skip(index * pageSize).take(pageSize);
      if (rows.length == 1) return '第 ${rows.first.number} 集';
      return '${rows.first.number}–${rows.last.number}';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('选集', style: T2.cardTitle)),
            if (seasons.length > 1)
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: season,
                  borderRadius: BorderRadius.circular(16),
                  items: [
                    for (final s in seasons)
                      DropdownMenuItem(value: s, child: Text(_seasonTitle(s))),
                  ],
                  onChanged: (value) {
                    if (value != null && allowed) {
                      setState(() {
                        touched = true;
                        season = value;
                        page = 0;
                      });
                    }
                  },
                ),
              ),
          ],
        ),
        if (pages > 1)
          SingleChildScrollView(
            key: ValueKey(season),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < pages; i++)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(pageLabel(i)),
                      selected: i == page,
                      showCheckmark: false,
                      onSelected: (_) => setState(() {
                        touched = true;
                        page = i;
                      }),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (_, box) {
            final columns = large ? 3 : (box.maxWidth / 48).floor().clamp(3, 8);
            final width = (box.maxWidth - (columns - 1) * 6) / columns;
            return Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final key in current)
                  SizedBox(
                    width: width,
                    height: large ? 60 : 44,
                    child: CustomPaint(
                      foregroundPainter: groups.containsKey(key)
                          ? null
                          : _MissingEpisodeBorder(P.ink3),
                      child: Material(
                        color: target == key ? P.primary : P.surfaceHigh,
                        borderRadius: BorderRadius.circular(11),
                        child: InkWell(
                          key: ValueKey('episode-${key.season}-${key.number}'),
                          borderRadius: BorderRadius.circular(11),
                          onTap: !groups.containsKey(key)
                              ? () => showToast(
                                  context,
                                  '第 ${key.number} 集暂无可用片源',
                                )
                              : canSelect
                              ? () => setState(() {
                                  touched = true;
                                  preview = key == initial ? null : key;
                                  feedback = '';
                                })
                              : null,
                          child: Center(
                            child: Text(
                              '${key.number}',
                              style: t(
                                14,
                                w: FontWeight.w600,
                                color: !groups.containsKey(key)
                                    ? P.ink3
                                    : target == key
                                    ? P.onPrimary
                                    : P.ink,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _voteBar(bool canVote) {
    final key = preview;
    return SafeArea(
      top: false,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 6, 16, 10),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: P.surfaceHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                key == null
                    ? '选择想看的集数'
                    : '${_seasonTitle(key.season)} · 第 ${key.number} 集',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t(13, color: P.ink),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: key == null || !canVote ? null : _propose,
              child: _label('发起投票'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      if (!allowed) {
        return Scaffold(
          appBar: AppBar(),
          body: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                sourceProviderDirectFailure(source.code) ?? '片目已失效，请重新选择',
              ),
            ),
          ),
        );
      }
      final data = source.workInfo(item.work);
      final info = WorkInfo.fromRoom(
        data,
        movie: _isFilm(data),
        episodes: episodes.length,
      );
      final ready = !source.busy && !updating;
      final canVote =
          ready && deadline == null && source.canPropose && selected != null;
      return Scaffold(
        key: const Key('room-work-detail'),
        backgroundColor: P.bg,
        bottomNavigationBar: episodes.length > 1 ? _voteBar(canVote) : null,
        body: SingleChildScrollView(
          child: Column(
            children: [
              _header(info, data),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _actions(canVote),
                      WorkSummary(
                        info: info,
                        showMetadata: false,
                        avatar: (i, fallback) => item.work == null
                            ? fallback
                            : RoomArtwork(
                                source: source,
                                work: item.work!,
                                slot: 'cast$i',
                                fallback: fallback,
                              ),
                        listen: model,
                        allowed: () => allowed,
                      ),
                      if (episodes.isNotEmpty) _grid(ready),
                      if (canDiscover || canEnrich)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Wrap(
                            children: [
                              if (canDiscover)
                                TextButton.icon(
                                  icon: const Icon(Icons.travel_explore),
                                  onPressed: ready ? _discover : null,
                                  label: const Text('查找片源'),
                                ),
                              if (canEnrich)
                                TextButton.icon(
                                  icon: const Icon(
                                    Icons.auto_fix_high_outlined,
                                  ),
                                  onPressed: ready ? _enrich : null,
                                  label: Text(updating ? '正在补充…' : '补充资料'),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
