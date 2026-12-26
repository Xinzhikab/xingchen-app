import 'douban.dart';
import 'source_discovery.dart';
import 'library_work_info.dart';
import 'library_settings.dart';
import 'artwork.dart';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'library_entry.dart';
import 'playback.dart';
import 'room.dart';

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
                style: DefaultTextStyle.of(context).style.copyWith(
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

typedef _EpisodeKey = ({String season, int? number, String? id});
String _seasonTitle(String season) => switch (int.tryParse(season)) {
  0 => '特别篇',
  final int n => '第 $n 季',
  _ => season.isEmpty ? '未分季' : season,
};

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
  final auth = AuthService.instance;
  late final scope = auth.cacheScope(widget.room);

  LibraryEntry? updated;
  LibraryEntry get item => updated ?? widget.item;
  Room get room => scope == null ? widget.room : auth.room.value ?? widget.room;
  bool invalidated = false;
  bool get allowed => mounted && !invalidated && inScope;
  bool get inScope =>
      (scope == null ||
      (auth.cacheScope(widget.room) == scope &&
          item.files.any(
            (f) => room.files.any(
              (r) => r['id'] == f['id'] && r['work'] == f['work'],
            ),
          )));
  bool valid(Map row) =>
      allowed &&
      (scope == null ||
          room.files.any(
            (r) =>
                r['unavailable'] != true &&
                r['id'] == row['id'] &&
                r['work'] == row['work'],
          ));
  bool get canTune => item.work != null && auth.canManageDrive;
  bool get canEnrich => widget.localLookup != null;
  bool get canDiscover => auth.canManageDrive;
  bool get canPropose => auth.canControl(room) && !auth.recovering.value;
  bool get voting => room.data['capabilities']?['selectionVote'] == true;
  bool saving = false;
  late bool saved = widget.initiallySaved;
  Future<void> _favorite() async {
    if (!allowed || saving) return;
    setState(() => saving = true);
    try {
      final result = await widget.favorite!();
      if (mounted) setState(() => saved = result);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  _EpisodeKey keyFor(Map row) => (
    season: row['season']?.toString() ?? '',
    number: int.tryParse('${row['episode']}'),
    id: row['episodeId']?.toString(),
  );
  int _priority(Map row) => int.tryParse('${row['priority']}') ?? 0;
  Map<_EpisodeKey, List<Map>> _editions() {
    final rows =
        item.files
            .where(
              (r) =>
                  r['unavailable'] != true &&
                  (item.work == null
                      ? identical(r, item.files.first) ||
                            (r['work'] == null &&
                                r['episodeId'] != null &&
                                r['episodeId'] == item.files.first['episodeId'])
                      : r['work'] == item.work),
            )
            .toList()
          ..sort((a, b) {
            int season(String? value) => switch (int.tryParse(value ?? '')) {
              0 => 10000,
              null => 10001,
              final int n => n,
            };
            final bySeason = season(keyFor(a).season)
                .compareTo(season(keyFor(b).season));
            if (bySeason != 0) return bySeason;
            final byNumber = (keyFor(a).number ?? 0).compareTo(
              keyFor(b).number ?? 0,
            );
            if (byNumber != 0) return byNumber;
            if ((a['provider'] == 'openlist') !=
                (b['provider'] == 'openlist')) {
              return a['provider'] == 'openlist' ? -1 : 1;
            }
            final byPriority = _priority(b).compareTo(_priority(a));
            return byPriority != 0
                ? byPriority
                : '${a['id']}'.compareTo('${b['id']}');
          });
    final groups = <_EpisodeKey, List<Map>>{};
    for (final row in rows) {
      final key = keyFor(row);
      (groups[key] ??= []).add(row);
    }
    return groups;
  }

  late final groups = _editions();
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

  Map? get playing => room.files.where(room.isCurrent).firstOrNull;
  bool get current =>
      playing != null && item.files.any((f) => room.isCurrent(f));
  Map? personal, shared;
  _EpisodeKey? initial;
  int? get deadline {
    final vote = room.data['activeVote'];
    if (vote is! Map ||
        vote['status'] != 'pending' ||
        vote['roomId'] != room.id ||
        vote['selectionVersion'] != room.selection ||
        vote['deadline'] is! int) {
      return null;
    }
    return vote['deadline'];
  }

  void _enter() {
    if (!allowed) return;
    Navigator.pop(context);
    widget.onPlay();
  }

  void _locate() {
    final id = shared?['episodeId'] ?? personal?['episodeId'] ?? widget.episode;
    initial = current
        ? groups.keys.where((k) => groups[k]!.any(room.isCurrent)).firstOrNull
        : null;
    initial ??=
        groups.keys
            .where((k) => id != null && k.id == id.toString())
            .firstOrNull ??
        groups.keys.firstOrNull;
    if (initial?.number == null) return;
    season = initial!.season;
    page =
        episodes.where((e) => e.season == season).toList().indexOf(initial!) ~/
        pageSize;
  }

  Future<void> _state() async {
    if (scope == null ||
        item.work == null ||
        room.data['capabilities']?['libraryActivity'] != true) {
      return;
    }
    try {
      final data = await auth.libraryRequest(room, {
        'op': 'state',
        'work': item.work,
      });
      if (!allowed) return;
      setState(() {
        if (data['personal'] case final Map row) {
          personal = {
            ...row,
            if (row['episodeId'] == personal?['episodeId'] &&
                row['duration'] == null)
              'duration': personal?['duration'],
          };
        }
        if (data['room'] is Map) shared = data['room'];
        if (!touched) _locate();
      });
      await _readNotice();
    } catch (_) {
      /* The room snapshot still supports playback. */
    }
  }

  // Acknowledge only this work, after the room returned its activity state.
  Future<void> _readNotice() async {
    final cursors = <String>{};
    String? after;
    do {
      final page = await auth.libraryRequest(room, {
        'op': 'updates',
        'after': ?after,
      });
      if (!allowed || page['items'] is! List) return;
      final notice = (page['items'] as List)
          .whereType<Map>()
          .where((row) => row['work'] == item.work)
          .firstOrNull?['notice'];
      if (notice is String) {
        await auth.libraryRequest(room, {'op': 'ack', 'notice': notice});
        return;
      }
      after = page['next'] as String?;
    } while (after != null && cursors.add(after));
  }

  void _changed() {
    if (mounted) {
      setState(() {
        invalidated |= !inScope;
        if (allowed && !touched) _locate();
      });
    }
  }

  @override
  void initState() {
    super.initState();
    personal = widget.personal;
    _locate();
    auth.room.addListener(_changed);
    auth.recovering.addListener(_changed);
    _state();
    _modes();
    if (canEnrich) _updateLocal(false);
  }

  @override
  void dispose() {
    auth.room.removeListener(_changed);
    auth.recovering.removeListener(_changed);
    super.dispose();
  }

  bool touched = false;
  late final seasons = episodes.map((e) => e.season).toSet().toList();
  late String season = seasons.first;
  int page = 0;
  bool episodeList = false;
  static const pageSize = 24;
  _EpisodeKey? preview;
  _EpisodeKey? get target => preview ?? initial;
  final choices = <_EpisodeKey, Map>{};
  Map? get selected =>
      groups[target]
          ?.where(valid)
          .where((r) => identical(choices[target], r))
          .firstOrNull ??
      groups[target]?.where(valid).firstOrNull;
  bool updating = false;
  String feedback = '';

  Future<void> _propose() => submit(false);
  Future<void> submit(bool queue) async {
    final file = selected;
    if (file == null ||
        !canPropose ||
        updating ||
        !valid(file) ||
        (!queue && deadline != null)) {
      return;
    }
    setState(() {
      updating = true;
      feedback = queue ? '正在加入待播…' : '等待房间确认…';
    });
    try {
      if (queue) {
        await auth.playerRequest(room, 'queue-action', {
          'action': 'batch-add',
          'fileIds': [file['id']],
        });
        feedback = '已加入待播';
      } else {
        await playFile(room, file);
        if (mounted && allowed && ModalRoute.of(context)?.isCurrent == true) {
          _enter();
        }
      }
    } catch (_) {
      feedback = '未能完成操作，请检查房间权限或重新选择版本';
    } finally {
      if (mounted) setState(() => updating = false);
    }
  }

  void _refresh() {
    if (!allowed) return;
    Navigator.pop(context);
    widget.refresh?.call();
  }

  int localRead = 0;
  bool refreshing = false;
  Future<void> _updateLocal(bool force) async {
    if (!allowed || !canEnrich || refreshing) return;
    final ticket = ++localRead;
    if (force) setState(() => refreshing = true);
    try {
      final data = await widget.localLookup!(force);
      if (!mounted || !allowed || ticket != localRead) return;
      if (data != null) {
        setState(
          () => updated = LibraryEntry(widget.item.files, {
            ...widget.item.meta,
            ...data,
          }),
        );
      }
      if (force) showToast(context, data == null ? '暂无匹配资料' : '本机资料已更新');
    } catch (e) {
      if (force && mounted && allowed) {
        showToast(context, e is MetadataFailure ? e.message : '资料更新失败，已保留本机内容');
      }
    } finally {
      if (force && mounted) setState(() => refreshing = false);
    }
  }

  late final lookup = NetworkLookup(auth, widget.room);
  void _discover() {
    if (!allowed || !canDiscover) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _guard(
        DiscoverySheet(resource: item, allowed: () => allowed, lookup: lookup),
      ),
    );
  }

  List<Map> providers = const [];
  Future<void> _modes() async {
    if (scope == null ||
        !auth.canControl(room) ||
        room.data['capabilities']?['sourceV2'] != true) {
      return;
    }
    try {
      final data = await auth.provider(room, 'providers', {});
      if (allowed && data['providers'] is List) {
        setState(
          () =>
              providers = (data['providers'] as List).whereType<Map>().toList(),
        );
      }
    } catch (_) {
      /* Registry access is optional. */
    }
  }

  bool direct(Map row) {
    if (row['playbackMode'] == 'provider-direct') return true;
    final id = row['provider'];
    if (id == null) return false;
    final exact = providers.where((p) => p['id'] == id);
    final matches = exact.isEmpty
        ? providers.where((p) => p['kind'] == id)
        : exact;
    return matches.isNotEmpty &&
        matches.every(
          (p) => p['features']?['playbackMode'] == 'provider-direct',
        );
  }

  String sourceLabel(Map row) => switch (row['provider']) {
    'openlist' => '网盘',
    'kazumi' => 'Kazumi',
    'tvbox' => 'TVBox',
    _ =>
      (row['sourceLabel'] ?? row['provider'] ?? LibraryEntry.fileName(row))
          .toString(),
  };
  String tags(Map row) => workNames(row['versionTags']).join(' · ');
  Widget art(String slot, Widget fallback) =>
      Artwork(room: room, entry: item, slot: slot, fallback: fallback);

  ColorScheme get colors => Theme.of(context).colorScheme;
  TextStyle t(double size, {FontWeight? w, Color? color}) =>
      TextStyle(fontSize: size, fontWeight: w, color: color);
  Widget _guard(Widget child) => ListenableBuilder(
    listenable: auth.room,
    builder: (_, _) => allowed
        ? child
        : const SafeArea(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text('片目已失效，请重新选择'),
            ),
          ),
  );

  Future<void> _tune(Map row) async {
    bool canEdit() => canTune && valid(row);
    if (!canEdit()) return;
    final changed = await showDialog<bool>(
      context: context,
      builder: (_) => _guard(
        LibrarySettings(
          resource: row,
          call: (args) async =>
              canEdit() ? auth.driveRequest(room, args) : {'success': false},
        ),
      ),
    );
    if (changed != true || !mounted || !allowed) return;
    _refresh();
  }

  Future<void> _pickSource() async {
    final key = target;
    if (key == null || !allowed || updating) return;
    touched = true;
    final versions = groups[key]!.where(valid);
    final result = await showModalBottomSheet<({Map row, bool edit})>(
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
                style: Theme.of(context).textTheme.titleMedium,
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
                  title: Text(LibraryEntry.fileName(row)),
                  subtitle: Text(
                    [
                      if (identical(row, versions.first)) '首选',
                      sourceLabel(row),
                      if (direct(row)) '原始直链',
                      if (tags(row).isNotEmpty) tags(row),
                      '优先级 ${_priority(row)}',
                      '偏移 ${row['delayMs'] ?? 0} ms',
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
                  onTap: () => Navigator.pop(sheet, (row: row, edit: false)),
                ),
            ],
          ),
        ),
      ),
    );
    if (result == null || !mounted || !allowed || !valid(result.row)) {
      return;
    }
    if (result.edit) return _tune(result.row);
    setState(() {
      choices[key] = result.row;
      feedback = '';
    });
  }

  bool get movie =>
      item.meta['external'].toString().startsWith('movie:') ||
      (episodes.isEmpty && item.genre != 2);
  Widget _heroBar() {
    final size = MediaQuery.sizeOf(context);
    final slots = item.meta['artwork'];
    final hasBackdrop =
        item.poster(true) != null ||
        (slots is List && slots.contains('backdrop')) ||
        (scope != null && item.work != null && slots == null);
    final height = hasBackdrop
        ? (size.height * .78).clamp(520.0, 760.0)
        : 250.0;
    Widget capsule(
      Widget child, {
      EdgeInsets padding = const EdgeInsets.all(8),
    }) => DecoratedBox(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: .58),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Padding(padding: padding, child: child),
    );
    return SliverAppBar(
      pinned: true,
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(42),
        child: Align(
          alignment: Alignment.centerLeft,
          child: TabBar(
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
      expandedHeight: height,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      surfaceTintColor: Colors.transparent,
      foregroundColor: colors.onSurface,
      leading: Padding(
        padding: const EdgeInsets.only(left: 12, top: 8),
        child: capsule(
          IconButton(
            tooltip: '返回',
            icon: const BackButtonIcon(),
            color: Colors.white,
            onPressed: () => Navigator.maybePop(context),
          ),
          padding: EdgeInsets.zero,
        ),
      ),
      actions: [
        Padding(
          padding: const EdgeInsets.only(right: 12, top: 8),
          child: capsule(
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: '片源',
                  color: Colors.white,
                  onPressed: _pickSource,
                  icon: const Icon(Icons.download_rounded),
                ),
                IconButton(
                  tooltip: '选集',
                  color: Colors.white,
                  onPressed: episodes.isEmpty
                      ? null
                      : () => Scrollable.ensureVisible(
                          context,
                          duration: const Duration(milliseconds: 250),
                        ),
                  icon: const Icon(Icons.video_library_rounded),
                ),
                IconButton(
                  tooltip: saved ? '取消收藏' : '收藏片目',
                  onPressed: saving || widget.favorite == null
                      ? null
                      : _favorite,
                  icon: Icon(
                    saved
                        ? Icons.favorite_rounded
                        : Icons.favorite_border_rounded,
                    color: saved ? const Color(0xffdc446b) : Colors.white,
                  ),
                ),
                if (item.work != null)
                  IconButton(
                    tooltip: '分享片名',
                    color: Colors.white,
                    onPressed: () => shareWorkTitle(context, item.title),
                    icon: const Icon(Icons.share_outlined),
                  ),
              ],
            ),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          ),
        ),
      ],
      flexibleSpace: LayoutBuilder(
        builder: (context, box) {
          final top = MediaQuery.paddingOf(context).top + kToolbarHeight;
          final collapsed =
              (1 - (box.maxHeight - top) / (hasBackdrop ? 64 : 32)).clamp(
                0.0,
                1.0,
              );
          return Stack(
            fit: StackFit.expand,
            children: [
              if (hasBackdrop)
                art(
                  'backdrop',
                  item.poster(false) != null
                      ? art(
                          'poster',
                          ColoredBox(color: colors.surfaceContainerHigh),
                        )
                      : DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                colors.primaryContainer,
                                colors.surfaceContainerHigh,
                                colors.secondaryContainer,
                              ],
                            ),
                          ),
                        ),
                ),
              if (hasBackdrop)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        colors.surface.withValues(alpha: .93),
                        colors.surface.withValues(alpha: .57),
                        Colors.transparent,
                        Theme.of(context).scaffoldBackgroundColor,
                      ],
                      stops: const [0, .19, .48, 1],
                    ),
                  ),
                ),
              if (hasBackdrop)
                Positioned(
                  left: 18,
                  right: 18,
                  bottom: 22,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 104,
                        height: 156,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: art('poster', _TitlePoster(item.title)),
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: t(
                                  28,
                                  w: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                [
                                  if (item.year > 0) '${item.year}',
                                  movie ? '电影' : '剧集',
                                  if (item.meta['runtime'] != null)
                                    '${item.meta['runtime']} 分钟',
                                ].join('  ·  '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: t(
                                  13,
                                  color: Colors.white.withValues(alpha: .86),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (collapsed > 0)
                Opacity(
                  opacity: collapsed,
                  child: ColoredBox(
                    color: colors.surface,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 58, right: 112),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: t(17, w: FontWeight.w600),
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
    );
  }

  Widget _identity(WorkInfo info, Map data, {required bool showTitle}) {
    final meta = [
      if (info.year.isNotEmpty) info.year,
      movie ? '电影' : '剧集',
      if (info.summary.isNotEmpty) info.summary,
    ].join(' · ');
    final genres = workNames(data['genres']).take(3).join(' / ');
    final title = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (showTitle) ...[
          Text(
            item.title,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w800,
              height: 1.2,
              letterSpacing: -.4,
            ),
          ),
          const SizedBox(height: 8),
        ],
        Text(meta, style: t(13, color: colors.onSurfaceVariant)),
        if (info.rating != null || genres.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Wrap(
              spacing: 10,
              runSpacing: 4,
              children: [
                if (info.rating case final double score)
                  Text(
                    '★ ${score.toStringAsFixed(1)}',
                    style: t(
                      14,
                      w: FontWeight.bold,
                      color: Theme.of(context).brightness == Brightness.dark
                          ? Colors.amber.shade200
                          : const Color(0xff966000),
                    ),
                  ),
                if (genres.isNotEmpty)
                  Text(genres, style: t(13, color: colors.onSurfaceVariant)),
              ],
            ),
          ),
      ],
    );
    if (!showTitle) return title;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 86,
          height: 129,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: kElevationToShadow[3],
          ),
          child: art('poster', _TitlePoster(item.title)),
        ),
        const SizedBox(width: 16),
        Expanded(child: title),
      ],
    );
  }

  Widget _kazumiInfoCard(WorkInfo info, Map data) {
    final score = info.rating;
    final poster = SizedBox(
      width: 148,
      height: 228,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: art('poster', _TitlePoster(item.title)),
      ),
    );
    final stats = Expanded(
      child: SizedBox(
        height: 228,
        child: Padding(
          padding: const EdgeInsets.only(left: 16, top: 4),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 18),
                const Text('放送开始', style: TextStyle(color: Colors.white70)),
                Text(
                  info.year.isEmpty ? '—' : info.year,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 12),
                const Text('评分', style: TextStyle(color: Colors.white70)),
                Row(
                  children: [
                    Text(
                      score?.toStringAsFixed(1) ?? '—',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(width: 6),
                    const Icon(
                      Icons.star_rounded,
                      color: Colors.amber,
                      size: 22,
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.bottomLeft,
                  child: FilledButton.tonalIcon(
                    onPressed: saving || widget.favorite == null
                        ? null
                        : _favorite,
                    icon: Icon(saved ? Icons.favorite : Icons.favorite_border),
                    label: Text(saved ? '已收藏' : '收藏'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [poster, stats],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final tag in workNames(data['genres']).take(8))
              Chip(
                label: Text(tag),
                backgroundColor: Colors.white.withValues(alpha: .12),
                labelStyle: const TextStyle(color: Colors.white70),
                side: BorderSide.none,
              ),
          ],
        ),
      ],
    );
  }

  String _progressLabel(Map row) {
    final e = groups.keys
        .where((k) => k.id != null && k.id == row['episodeId'])
        .firstOrNull;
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

  void showToast(BuildContext context, String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Widget _actions(bool canVote) {
    final version = selected;

    final ready = !updating;
    final snapshot = current ? room.playback : null;
    final roomRow = snapshot?['currentTime'] is num
        ? <String, dynamic>{
            'episodeId': playing?['episodeId'],
            'seconds': snapshot!['currentTime'],
            'duration': snapshot['duration'],
          }
        : shared;
    final runtime = item.meta['runtime'];
    num knownDuration(Map? row) {
      for (final candidate in [roomRow, personal]) {
        final value = candidate?['duration'];
        if (candidate?['episodeId'] == row?['episodeId'] &&
            value is num &&
            value.isFinite &&
            value > 0) {
          return value;
        }
      }
      return 0;
    }

    bool visible(Map? row) {
      final n = row?['seconds'];
      final length = knownDuration(row);
      return n is num && n.isFinite && n > 0 && (length == 0 || n <= length);
    }

    final roomProgress = visible(roomRow) ? roomRow : null;
    final personalProgress = visible(personal) ? personal : null;
    bool matches(Map? row) =>
        row != null &&
        (movie ||
            (row['episodeId'] != null && row['episodeId'] == target?.id) ||
            (current &&
                identical(row, roomProgress) &&
                playing != null &&
                keyFor(playing!) == target));
    final progress = matches(roomProgress)
        ? roomProgress
        : matches(personalProgress)
        ? personalProgress
        : null;
    final measured = knownDuration(progress);
    final duration = measured > 0
        ? measured
        : runtime is num && movie
        ? runtime * 60
        : 0;
    final seconds = progress?['seconds'];
    final enter = current && preview == null && !choices.containsKey(target);
    final start = FilledButton.icon(
      icon: Icon(enter ? Icons.groups_rounded : Icons.play_arrow_rounded),
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      onPressed: updating
          ? null
          : enter
          ? _enter
          : canVote && preview == null
          ? _propose
          : null,
      label: enter
          ? const Text('进入房间')
          : _label(version == null ? '暂无片源' : '一起看'),
    );
    final count = groups[target]?.where(valid).length ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: start),
            if (auth.canControl(room)) ...[
              const SizedBox(width: 10),
              IconButton.filledTonal(
                tooltip: '加入待播',
                onPressed: ready && version != null ? () => submit(true) : null,
                icon: const Icon(Icons.playlist_add_rounded),
                style: IconButton.styleFrom(
                  minimumSize: const Size.square(50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (seconds is num && duration > 0 && seconds <= duration)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: LinearProgressIndicator(
              borderRadius: BorderRadius.circular(3),
              value: (seconds / duration).clamp(0.0, 1.0),
            ),
          ),
        const SizedBox(height: 8),
        if (roomProgress != null)
          Text(
            '房间 · ${_progressLabel(roomProgress)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (personalProgress != null)
          Text(
            '个人 · ${_progressLabel(personalProgress)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (!current && playing != null)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.play_circle_outline),
            title: Text(
              LibraryEntry.fileName(playing!),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Text('进入房间'),
            onTap: _enter,
          ),
        if (roomProgress != null || personalProgress != null)
          const SizedBox(height: 10),
        if (version != null)
          Material(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(14),
            child: InkWell(
              onTap: ready ? _pickSource : null,
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Icon(
                      version['provider'] == 'openlist'
                          ? Icons.cloud_outlined
                          : Icons.video_file_outlined,
                      size: 21,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            [
                              if (target?.number != null)
                                '${_seasonTitle(target!.season)} · 第 ${target!.number} 集',
                              sourceLabel(version),
                            ].join(' · '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: t(14, w: FontWeight.w600),
                          ),
                          if (count > 1 || tags(version).isNotEmpty)
                            Text(
                              [
                                if (count > 1) '$count 个版本',
                                if (tags(version).isNotEmpty) tags(version),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: t(12, color: colors.onSurfaceVariant),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '换源',
                      style: t(13, color: colors.primary, w: FontWeight.w600),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: colors.primary,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
          ),
        if (version != null && (feedback.isNotEmpty || !canPropose)) ...[
          const SizedBox(height: 8),
          Text(
            feedback.isNotEmpty ? feedback : '由房主选片，成员可在房间跟随播放',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }

  Widget _grid(bool canSelect) {
    final all = episodes.where((key) => key.season == season).toList();
    final current = all.skip(page * pageSize).take(pageSize);
    final large = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final pages = (all.length / pageSize).ceil();
    VoidCallback? selectEpisode(_EpisodeKey key) => !groups.containsKey(key)
        ? () => showToast(context, '第 ${key.number} 集暂无可用片源')
        : canSelect
        ? () => setState(() {
            touched = true;
            preview = key == initial ? null : key;
            feedback = '';
          })
        : null;
    Widget episodeTile(_EpisodeKey key) {
      final versions = groups[key]?.where(valid).toList() ?? [];
      final file =
          versions.where((v) => identical(v, choices[key])).firstOrNull ??
          versions.firstOrNull;
      final selected = target == key;
      return ListTile(
        key: ValueKey('episode-${key.season}-${key.number}'),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
        selected: selected,
        selectedTileColor: colors.primaryContainer,
        selectedColor: colors.onPrimaryContainer,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        leading: Text(
          '${key.number}',
          style: t(
            17,
            w: FontWeight.bold,
            color: file == null ? colors.outline : colors.primary,
          ),
        ),
        title: Text(
          file == null ? '第 ${key.number} 集暂无片源' : LibraryEntry.fileName(file),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: file == null
            ? null
            : Text(
                [
                  if (file['provider'] != null) sourceLabel(file),
                  if (tags(file).isNotEmpty) tags(file),
                  '${versions.length} 个版本',
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
        trailing: selected
            ? const Icon(Icons.check_circle_rounded)
            : versions.any(room.isCurrent)
            ? const Icon(Icons.equalizer_rounded)
            : null,
        onTap: selectEpisode(key),
      );
    }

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
            Expanded(
              child: Text('选集', style: Theme.of(context).textTheme.titleMedium),
            ),
            IconButton(
              tooltip: episodeList ? '网格选集' : '列表选集',
              onPressed: () => setState(() => episodeList = !episodeList),
              icon: Icon(
                episodeList
                    ? Icons.grid_view_rounded
                    : Icons.view_list_outlined,
              ),
            ),
            if (seasons.length > 1)
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: season,
                  borderRadius: BorderRadius.circular(16),
                  items: [
                    for (final s in seasons)
                      DropdownMenuItem(value: s, child: Text(_seasonTitle(s))),
                  ],
                  onChanged: !canSelect
                      ? null
                      : (value) {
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
                      onSelected: !canSelect
                          ? null
                          : (_) => setState(() {
                              touched = true;
                              page = i;
                            }),
                    ),
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        if (episodeList)
          ...current.map(episodeTile)
        else
          LayoutBuilder(
            builder: (_, box) {
              final columns = large
                  ? 3
                  : (box.maxWidth / 48).floor().clamp(3, 8);
              final width = (box.maxWidth - (columns - 1) * 6) / columns;
              return Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final key in current)
                    SizedBox(
                      width: width,
                      height: large ? 60 : 48,
                      child: CustomPaint(
                        foregroundPainter: groups.containsKey(key)
                            ? null
                            : _MissingEpisodeBorder(colors.outline),
                        child: Material(
                          color: target == key
                              ? colors.primary
                              : colors.surfaceContainerHigh,
                          borderRadius: BorderRadius.circular(11),
                          child: InkWell(
                            key: ValueKey(
                              'episode-${key.season}-${key.number}',
                            ),
                            borderRadius: BorderRadius.circular(11),
                            onTap: selectEpisode(key),
                            child: Center(
                              child: Text(
                                '${key.number}',
                                style: t(
                                  14,
                                  w: FontWeight.w600,
                                  color: !groups.containsKey(key)
                                      ? colors.outline
                                      : target == key
                                      ? colors.onPrimary
                                      : colors.onSurface,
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
          color: colors.surfaceContainerHigh,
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
                style: t(13, color: colors.onSurface),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: key == null || !canVote ? null : _propose,
              child: _label(voting ? '发起投票' : '一起看'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!allowed) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('片目已失效，请重新选择'),
          ),
        ),
      );
    }
    if (item.files.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('暂无可播放版本')),
      );
    }
    final data = <String, dynamic>{
      if (item.year > 0) 'year': item.year,
      ...Map<String, dynamic>.from(item.meta),
    };
    final info = WorkInfo.fromRoom(
      data,
      movie: movie,
      episodes: episodes.length,
    );
    final ready = !updating;
    final canVote = ready && deadline == null && canPropose && selected != null;
    return DefaultTabController(
      length: 5,
      child: Scaffold(
        key: const Key('room-work-detail'),
        backgroundColor: const Color(0xff15161b),
        bottomNavigationBar:
            episodes.length > 1 && (voting || auth.canControl(room))
            ? _voteBar(canVote)
            : null,
        body: CustomScrollView(
          slivers: [
            _heroBar(),
            SliverToBoxAdapter(
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(18, 0, 18, 100),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _kazumiInfoCard(info, data),
                          const SizedBox(height: 20),
                          DefaultTextStyle.merge(
                            style: const TextStyle(color: Colors.white),
                            child: _identity(info, data, showTitle: false),
                          ),
                          const SizedBox(height: 18),
                          _actions(canVote),
                          if (episodes.isNotEmpty) ...[
                            const SizedBox(height: 16),
                            _grid(ready),
                          ],
                          const SizedBox(height: 18),
                          if (item.meta['doubanId'] != null)
                            Text(
                              '资料来源 · 豆瓣',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: .7),
                              ),
                            ),
                          WorkSummary(
                            info: info,
                            showMetadata: false,
                            avatar: (i, fallback) => item.work == null
                                ? fallback
                                : art('cast$i', fallback),
                            listen: auth.room,
                            allowed: () => allowed,
                          ),
                          Wrap(
                            children: [
                              if (widget.correct != null)
                                TextButton(
                                  onPressed: ready
                                      ? () {
                                          Navigator.pop(context);
                                          widget.correct!();
                                        }
                                      : null,
                                  child: const Text('纠正本机匹配'),
                                ),
                            ],
                          ),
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
                                      onPressed: ready && !refreshing
                                          ? () => _updateLocal(true)
                                          : null,
                                      label: Text(
                                        refreshing ? '正在更新…' : '刷新本机资料',
                                      ),
                                    ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
