import 'dart:async';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import 'auth_service.dart';
import 'douban.dart';
import 'kazumi/bean/widget/loading_indicator.dart';
import 'library_entry.dart';
import 'library_settings.dart';
import 'library_work_info.dart';
import 'playback.dart';
import 'room.dart';
import 'source_discovery.dart';
import 'theme_pack/theme_pack_scope.dart';

/// Uses the room sheets' top corners, handle, and theme surface while allowing
/// the playback controls to span the screen at every window size.
Future<T?> showWorkPlaybackSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxHeightFactor = .82,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  showDragHandle: false,
  backgroundColor: Colors.transparent,
  elevation: 0,
  constraints: const BoxConstraints(),
  shape: const RoundedRectangleBorder(),
  clipBehavior: Clip.none,
  sheetAnimationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final viewport = MediaQuery.of(context);
    final background =
        ThemePackScope.resolve(context).colors['sheetBg'] ??
        theme.bottomSheetTheme.modalBackgroundColor ??
        colors.surface;
    return Padding(
      padding: EdgeInsets.only(bottom: viewport.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: viewport.size.height * maxHeightFactor,
        ),
        child: Material(
          color: background,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  label: MaterialLocalizations.of(context)
                      .modalBarrierDismissLabel,
                  onDismiss: () => Navigator.of(context).maybePop(),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Center(
                      child: Container(
                        width: 32,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.onSurfaceVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
                Flexible(child: Builder(builder: builder)),
              ],
            ),
          ),
        ),
      ),
    );
  },
);

class _SheetHeader extends StatelessWidget {
  const _SheetHeader(this.title, {this.actions = const []});
  final String title;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 8),
          ...actions,
          IconButton.filledTonal(
            tooltip: '关闭',
            onPressed: () => Navigator.pop(context),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}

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

typedef _EpisodeKey = ({String season, int? number, String? id});
String _seasonTitle(String season) => switch (int.tryParse(season)) {
  0 => '特别篇',
  final int n => '第 $n 季',
  _ => season.isEmpty ? '未分季' : season,
};

class PlaybackSheet extends StatefulWidget {
  const PlaybackSheet({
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
    this.service,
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
  final AuthService? service;
  @override
  State<PlaybackSheet> createState() => _PlaybackSheetState();
}

class _PlaybackSheetState extends State<PlaybackSheet> {
  late final auth = widget.service ?? AuthService.instance;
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
    if (!allowed || ModalRoute.of(context)?.isCurrent != true) return;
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
      _prewarmSelected();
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
      _prewarmSelected();
    }
  }

  String? _lastPrewarmed;
  void _prewarmSelected() {
    if (scope == null || !allowed || auth.recovering.value || updating) return;
    final file = selected;
    final id = file?['id'];
    if (file == null ||
        id is! String ||
        id.isEmpty ||
        id == _lastPrewarmed ||
        file['provider'] != 'openlist' ||
        file['directory'] == true ||
        file['isLive'] == true ||
        file['syncOnly'] == true) {
      return;
    }
    _lastPrewarmed = id;
    unawaited(auth.prewarmRoomStream(room, file).catchError((Object _) {}));
  }

  @override
  void initState() {
    super.initState();
    personal = widget.personal;
    _locate();
    // Long seasons are easier to scan and cheaper to render as a list on phones.
    if (episodes.length > 48) episodeList = true;
    auth.room.addListener(_changed);
    auth.recovering.addListener(_changed);
    _prewarmSelected();
    _state();
    _modes();
    if (canEnrich) _updateLocal(false);
  }

  @override
  void dispose() {
    _noticeTimer?.cancel();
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
        await playFile(room, file, service: auth);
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
      if (force) _showNotice(data == null ? '暂无匹配资料' : '本机资料已更新');
    } catch (e) {
      if (force && mounted && allowed) {
        _showNotice(e is MetadataFailure ? e.message : '资料更新失败，已保留本机内容');
      }
    } finally {
      if (force && mounted) setState(() => refreshing = false);
    }
  }

  late final lookup = NetworkLookup(auth, widget.room);
  void _discover() {
    if (!allowed ||
        !canDiscover ||
        updating ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    showWorkPlaybackSheet<void>(
      context: context,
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
    final candidates = groups[key];
    if (key == null ||
        candidates == null ||
        !allowed ||
        updating ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    touched = true;
    final result = await showWorkPlaybackSheet<({Map row, bool edit})>(
      context: context,
      maxHeightFactor: .7,
      builder: (sheet) => _guard(
        Builder(
          builder: (context) {
            final versions = candidates.where(valid).toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SheetHeader(
                  key.number == null ? '切换片源' : '切换片源 · 第 ${key.number} 集',
                ),
                Flexible(
                  child: ListView.separated(
                    primary: false,
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                    itemCount: versions.isEmpty ? 1 : versions.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      if (versions.isEmpty) return const Text('暂无片源');
                      final row = versions[i];
                      final active = identical(row, selected);
                      return Material(
                        color: active
                            ? colors.secondaryContainer
                            : colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          selected: active,
                          selectedColor: colors.onSecondaryContainer,
                          leading: _iconTile(
                            active ? Icons.check_rounded : _sourceIcon(row),
                            selected: active,
                          ),
                          title: Text(LibraryEntry.fileName(row)),
                          subtitle: Text(
                            [
                              if (i == 0) '首选',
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
                                  onPressed: () => Navigator.pop(sheet, (
                                    row: row,
                                    edit: true,
                                  )),
                                )
                              : null,
                          onTap: () =>
                              Navigator.pop(sheet, (row: row, edit: false)),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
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
    _prewarmSelected();
  }

  bool get movie =>
      item.meta['external'].toString().startsWith('movie:') ||
      (episodes.isEmpty && item.genre != 2);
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

  Timer? _noticeTimer;
  String? _notice;

  void _showNotice(String text) {
    _noticeTimer?.cancel();
    setState(() => _notice = text);
    _noticeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  IconData _sourceIcon(Map row) => row['provider'] == 'openlist'
      ? Icons.cloud_outlined
      : Icons.video_file_outlined;

  Widget _iconTile(IconData icon, {bool selected = false}) => Ink(
    width: 40,
    height: 40,
    decoration: BoxDecoration(
      color: selected ? colors.secondary : colors.secondaryContainer,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Icon(
      icon,
      size: 22,
      color: selected ? colors.onSecondary : colors.onSecondaryContainer,
    ),
  );

  Widget _actionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required String action,
    required VoidCallback? onTap,
    bool roomCard = false,
  }) {
    final theme = Theme.of(context);
    final foreground = onTap == null ? colors.onSurfaceVariant : colors.primary;
    return Material(
      color: roomCard ? colors.surfaceContainerHigh : colors.surfaceContainer,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              _iconTile(icon),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Ink(
                decoration: ShapeDecoration(
                  color: roomCard
                      ? colors.primaryContainer
                      : colors.surfaceContainerHighest,
                  shape: const StadiumBorder(),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      action,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: roomCard
                            ? colors.onPrimaryContainer
                            : foreground,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (!roomCard)
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: foreground,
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

  Widget _progressCard(List<String> labels, double? value) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Icon(Icons.schedule_rounded, size: 18, color: colors.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final label in labels)
                    Text(label, style: Theme.of(context).textTheme.labelMedium),
                  if (value != null) ...[
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(3),
                      backgroundColor: colors.surfaceContainerHighest,
                      color: colors.primary,
                      value: value,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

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
        minimumSize: const Size(0, 52),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        shape: const StadiumBorder(),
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
                  minimumSize: const Size.square(52),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
              ),
            ],
          ],
        ),
        if (roomProgress != null || personalProgress != null) ...[
          const SizedBox(height: 12),
          _progressCard(
            [
              if (roomProgress != null) '房间 · ${_progressLabel(roomProgress)}',
              if (personalProgress != null)
                '个人 · ${_progressLabel(personalProgress)}',
            ],
            seconds is num && duration > 0 && seconds <= duration
                ? (seconds / duration).clamp(0.0, 1.0)
                : null,
          ),
        ],
        if (playing case final row? when !current) ...[
          const SizedBox(height: 12),
          _actionCard(
            icon: Icons.play_circle_outline_rounded,
            title: LibraryEntry.fileName(row),
            subtitle: '当前放映室正在播放',
            action: '进入房间',
            roomCard: true,
            onTap: _enter,
          ),
        ],
        if (version != null) ...[
          const SizedBox(height: 8),
          _actionCard(
            icon: _sourceIcon(version),
            title: sourceLabel(version),
            subtitle: [
              '当前片源',
              if (target?.number case final number?)
                '${_seasonTitle(target!.season)} · 第 $number 集',
              if (count > 1) '$count 个版本',
              if (tags(version).isNotEmpty) tags(version),
            ].join(' · '),
            action: '换源',
            onTap: ready ? _pickSource : null,
          ),
          if (feedback.isNotEmpty || !canPropose) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                if (updating) ...[
                  const LoadingIndicator(size: 20),
                  const SizedBox(width: 8),
                ],
                Flexible(
                  child: Semantics(
                    liveRegion: feedback.isNotEmpty,
                    child: Text(
                      feedback.isNotEmpty ? feedback : '由房主选片，成员可在房间跟随播放',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                ),
              ],
            ),
          ],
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
        ? () => _showNotice('第 ${key.number} 集暂无可用片源')
        : canSelect
        ? () {
            setState(() {
              touched = true;
              preview = key == initial ? null : key;
              feedback = '';
            });
            _prewarmSelected();
          }
        : null;
    Widget episodeTile(_EpisodeKey key) {
      final versions = groups[key]?.where(valid).toList() ?? [];
      final file =
          versions.where((v) => identical(v, choices[key])).firstOrNull ??
          versions.firstOrNull;
      final selected = target == key;
      return Material(
        color: selected ? colors.primaryContainer : colors.surfaceContainer,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: ValueKey('episode-${key.season}-${key.number}'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 3,
          ),
          selected: selected,
          selectedColor: colors.onPrimaryContainer,
          leading: Text(
            '${key.number}',
            style: t(
              17,
              w: FontWeight.bold,
              color: file == null
                  ? colors.onSurfaceVariant
                  : selected
                  ? colors.onPrimaryContainer
                  : colors.primary,
            ),
          ),
          title: Text(
            file == null
                ? '${_seasonTitle(key.season)} · 第 ${key.number} 集暂无片源'
                : '${_seasonTitle(key.season)} · 第 ${key.number} 集',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: file == null
              ? null
              : Text(
                  [
                    if (file['provider'] != null) sourceLabel(file),
                    if (tags(file).isNotEmpty) tags(file),
                    LibraryEntry.fileName(file),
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
        ),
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
            IconButton.filledTonal(
              tooltip: episodeList ? '网格选集' : '列表选集',
              onPressed: () => setState(() => episodeList = !episodeList),
              icon: Icon(
                episodeList
                    ? Icons.grid_view_rounded
                    : Icons.view_list_outlined,
              ),
            ),
            if (seasons.length > 1) ...[
              const SizedBox(width: 8),
              DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: season,
                  borderRadius: BorderRadius.circular(20),
                  dropdownColor: colors.surfaceContainerHigh,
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
                      shape: const StadiumBorder(),
                      side: BorderSide.none,
                      backgroundColor: colors.surfaceContainer,
                      selectedColor: colors.secondaryContainer,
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
          for (final key in current)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: episodeTile(key),
            )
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
                            : _MissingEpisodeBorder(colors.outlineVariant),
                        child: Material(
                          color: !groups.containsKey(key)
                              ? Colors.transparent
                              : target == key
                              ? colors.primaryContainer
                              : colors.surfaceContainer,
                          borderRadius: BorderRadius.circular(12),
                          child: InkWell(
                            key: ValueKey(
                              'episode-${key.season}-${key.number}',
                            ),
                            borderRadius: BorderRadius.circular(12),
                            onTap: selectEpisode(key),
                            child: Center(
                              child: Text(
                                '${key.number}',
                                style: t(
                                  14,
                                  w: FontWeight.w600,
                                  color: !groups.containsKey(key)
                                      ? colors.onSurfaceVariant
                                      : target == key
                                      ? colors.onPrimaryContainer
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
    return Container(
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final ready = !updating;
    final canVote = ready && deadline == null && canPropose && selected != null;
    return Material(
      type: MaterialType.transparency,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SheetHeader(
            item.title,
            actions: [
              if (allowed && widget.favorite != null)
                IconButton(
                  tooltip: saved ? '取消收藏' : '收藏片目',
                  onPressed: saving ? null : _favorite,
                  icon: saving
                      ? const LoadingIndicator(size: 20)
                      : Icon(saved ? Icons.favorite : Icons.favorite_border),
                ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!allowed)
                    const Text('片目已失效，请重新选择')
                  else ...[
                    if (item.files.isEmpty)
                      const Text('暂无片源')
                    else
                      _actions(canVote),
                    if (canDiscover) ...[
                      const SizedBox(height: 8),
                      FilledButton.tonalIcon(
                        onPressed: ready ? _discover : null,
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 48),
                        ),
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('查找片源'),
                      ),
                    ],
                    if (episodes.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _grid(ready),
                    ],
                    if (widget.correct != null || canEnrich)
                      Wrap(
                        spacing: 8,
                        children: [
                          if (widget.correct != null)
                            TextButton.icon(
                              onPressed: ready
                                  ? () {
                                      Navigator.pop(context);
                                      widget.correct!();
                                    }
                                  : null,
                              icon: const Icon(Icons.edit_outlined),
                              label: const Text('纠正本机匹配'),
                            ),
                          if (canEnrich)
                            TextButton.icon(
                              onPressed: ready && !refreshing
                                  ? () => _updateLocal(true)
                                  : null,
                              icon: refreshing
                                  ? const LoadingIndicator(size: 20)
                                  : const Icon(Icons.refresh_rounded),
                              label: Text(refreshing ? '正在更新…' : '刷新本机资料'),
                            ),
                        ],
                      ),
                  ],
                ],
              ),
            ),
          ),
          if (_notice case final notice? when allowed)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      notice,
                      style: TextStyle(color: colors.onSecondaryContainer),
                    ),
                  ),
                ),
              ),
            ),
          if (allowed &&
              episodes.length > 1 &&
              (voting || auth.canControl(room)))
            _voteBar(canVote),
        ],
      ),
    );
  }
}
