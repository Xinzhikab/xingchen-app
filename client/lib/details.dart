import 'colors.dart';
import 'artwork.dart';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'library_entry.dart';
import 'playback.dart';
import 'room.dart';

class WorkDetails extends StatefulWidget {
  const WorkDetails({
    super.key,
    this.correct,
    required this.item,
    required this.room,
    required this.favorite,
    required this.label,
    required this.onPlay,
    this.episode,
  });
  final VoidCallback? correct;
  final LibraryEntry item;
  final Room room;
  final String label;
  final Object? episode;
  final VoidCallback? favorite;
  final VoidCallback onPlay;
  @override
  State<WorkDetails> createState() => _WorkDetailsState();
}

class _WorkDetailsState extends State<WorkDetails> {
  final auth = AuthService.instance;
  late final scope = auth.cacheScope(widget.room);
  late Map file;
  bool busy = false;
  String? notice;
  int season(Map f) => int.tryParse('${f['season']}') ?? 1;
  int episode(Map f) => int.tryParse('${f['episode']}') ?? 1;
  Map preferred(Iterable<Map> files) => List<Map>.of(files)
      .reduce((a, b) => (a['priority'] ?? 0) >= (b['priority'] ?? 0) ? a : b);
  @override
  void initState() {
    super.initState();
    final files = widget.item.files;
    if (files.isEmpty) return;
    final first =
        files
            .where(
              (f) => widget.episode != null && f['episodeId'] == widget.episode,
            )
            .firstOrNull ??
        files.first;
    file = preferred(
      files.where(
        (f) => season(f) == season(first) && episode(f) == episode(first),
      ),
    );
    if (scope != null) auth.room.addListener(validate);
  }

  void validate() {
    if (auth.cacheScope(widget.room) != scope && mounted) {
      Navigator.of(context).removeRoute(ModalRoute.of(context)!);
    }
  }

  @override
  void dispose() {
    auth.room.removeListener(validate);
    super.dispose();
  }

  Future<void> submit(bool queue) async {
    setState(() {
      busy = true;
      notice = queue ? '正在加入待播…' : '等待房间确认…';
    });
    try {
      final r = auth.room.value!;
      if (auth.cacheScope(r) != scope ||
          !r.files.any((f) => f['id'] == file['id'])) {
        throw StateError('片源变化');
      }
      if (queue) {
        await auth.playerRequest(r, 'queue-action', {
          'action': 'batch-add',
          'fileIds': [file['id']],
        });
        notice = '已加入待播';
      } else {
        await playFile(r, file);
        if (mounted) {
          Navigator.pop(context);
          widget.onPlay();
        }
      }
    } catch (_) {
      notice = '未能完成操作，请检查房间权限或重新选择版本';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static const night = Color(0xff081225);
  bool expanded = false;

  @override
  Widget build(BuildContext context) => Theme(
    data: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: starBlue,
        brightness: Brightness.dark,
        surface: night,
      ),
      scaffoldBackgroundColor: night,
    ),
    child: Builder(builder: buildPage),
  );

  Widget buildPage(BuildContext context) {
    final item = widget.item, files = item.files;
    if (files.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('影片详情')),
        body: const Center(child: Text('暂无可播放版本')),
      );
    }
    final series =
        files.any((f) => f['episode'] != null || f['season'] != null) ||
        item.genre == 2;
    final seasons = files.map(season).toSet().toList()..sort();
    final group = files.where((f) => season(f) == season(file));
    final episodes = group.map(episode).toSet().toList()..sort();
    final versions = group.where((f) => episode(file) == episode(f)).toList();
    final poster = item.poster(true);
    final slots = item.meta['artwork'];
    final slot = slots is List && slots.contains('backdrop')
        ? 'backdrop'
        : 'poster';
    final theme = Theme.of(context);
    final overview = item.meta['overview'];
    final summary = overview is String ? overview.trim() : '';
    final rating = num.tryParse(
      (item.meta['rating'] ?? item.meta['vote_average']).toString(),
    );
    final hasArt =
        poster != null ||
        (item.work != null && slots is List && slots.contains(slot));
    final control = auth.canControl(widget.room);
    final caption = [
      if (rating != null && rating > 0 && rating <= 10)
        '★ ${rating.toStringAsFixed(1)}',
      item.caption,
    ].join('   ·   ');
    final posterUrl = item.poster(false);
    final aliases = item.meta['aliases'];
    final directors = item.meta['directors'] ?? item.meta['director'];
    final cast = item.meta['cast'] ?? item.meta['actors'];
    Widget names(Object? value) => Text(
      value is List ? value.join('、') : value.toString(),
      style: theme.textTheme.bodyMedium,
    );
    final introduction = LayoutBuilder(
      builder: (context, constraints) {
        final titleStyle = theme.textTheme.headlineMedium!.copyWith(
          fontWeight: FontWeight.w800,
        );
        final bodyStyle = theme.textTheme.bodyMedium!.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          height: 1.5,
        );
        bool truncated(String value, TextStyle style, int lines) {
          final painter = TextPainter(
            text: TextSpan(text: value, style: style),
            maxLines: lines,
            textDirection: Directionality.of(context),
            textScaler: MediaQuery.textScalerOf(context),
          )..layout(maxWidth: constraints.maxWidth);
          final result = painter.didExceedMaxLines;
          painter.dispose();
          return result;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (summary.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                summary,
                maxLines: expanded ? null : 3,
                overflow: expanded ? null : TextOverflow.ellipsis,
                style: bodyStyle,
              ),
            ],
            if (expanded ||
                truncated(item.title, titleStyle, 2) ||
                truncated(summary, bodyStyle, 3))
              TextButton(
                onPressed: () => setState(() => expanded = !expanded),
                child: Text(expanded ? '收起' : '展开全文'),
              ),
            TextButton.icon(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                isScrollControlled: true,
                builder: (context) => SafeArea(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                    children: [
                      Text('作品资料', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 16),
                      if (summary.isNotEmpty) ...[
                        Text('剧情简介', style: theme.textTheme.titleSmall),
                        const SizedBox(height: 6),
                        Text(summary),
                      ],
                      if (aliases != null) ...[
                        const SizedBox(height: 16),
                        Text('别名', style: theme.textTheme.titleSmall),
                        names(aliases),
                      ],
                      if (directors != null) ...[
                        const SizedBox(height: 16),
                        Text('导演', style: theme.textTheme.titleSmall),
                        names(directors),
                      ],
                      if (cast != null) ...[
                        const SizedBox(height: 16),
                        Text('主演', style: theme.textTheme.titleSmall),
                        names(cast),
                      ],
                    ],
                  ),
                ),
              ),
              icon: const Icon(Icons.info_outline),
              label: const Text('查看作品资料'),
            ),
          ],
        );
      },
    );
    return Scaffold(
      body: SafeArea(
        top: false,
        child: LayoutBuilder(
          builder: (context, box) {
            final inset = ((box.maxWidth - 728) / 2).clamp(
              16.0,
              double.infinity,
            );
            return CustomScrollView(
              slivers: [
                SliverAppBar(
                  pinned: true,
                  backgroundColor: night,
                  title: Text(series ? '剧集详情' : '电影详情'),
                  expandedHeight: !hasArt
                      ? 96
                      : box.maxHeight < 480
                      ? 128
                      : (box.maxWidth * .6).clamp(180.0, 320.0),
                  flexibleSpace: FlexibleSpaceBar(
                    background: Stack(
                      fit: StackFit.expand,
                      children: [
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [starBlue, night],
                            ),
                          ),
                        ),
                        if (item.work != null &&
                            slots is List &&
                            slots.contains(slot))
                          Artwork(
                            room: widget.room,
                            work: item.work!,
                            slot: slot,
                            fallback: const SizedBox.shrink(),
                          )
                        else if (poster != null)
                          Image.network(
                            poster,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.black87,
                                Colors.black54,
                                Colors.transparent,
                                night,
                              ],
                              stops: [0, .32, .6, 1],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(inset, 0, inset, 28),
                  sliver: SliverList.list(
                    children: [
                      introduction,
                      const SizedBox(height: 8),
                      Text(
                        caption,
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 16),
                      WorkActions(
                        label: widget.label,
                        busy: busy,
                        play: control ? () => submit(false) : null,
                        queue: control ? () => submit(true) : null,
                        favorite: widget.favorite == null
                            ? null
                            : () {
                                Navigator.pop(context);
                                widget.favorite!();
                              },
                      ),
                      if (!control) const Text('由房主选片，成员可在房间跟随播放'),
                      if (busy) const LinearProgressIndicator(),
                      if (notice != null)
                        Semantics(liveRegion: true, child: Text(notice!)),
                      if (widget.correct != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed: busy
                                ? null
                                : () {
                                    Navigator.pop(context);
                                    widget.correct!();
                                  },
                            child: const Text('纠正本机匹配'),
                          ),
                        ),
                      const Divider(height: 32),
                      if (series) ...[
                        Padding(
                          padding: const EdgeInsets.only(top: 8, bottom: 8),
                          child: Text('选集', style: theme.textTheme.titleMedium),
                        ),
                        Wrap(
                          spacing: 8,
                          children: [
                            for (final s in seasons)
                              ChoiceChip(
                                label: Text('第 $s 季'),
                                selected: s == season(file),
                                onSelected: busy
                                    ? null
                                    : (_) => setState(() {
                                        final list = files.where(
                                          (f) => season(f) == s,
                                        );
                                        file = preferred(
                                          list.where(
                                            (f) =>
                                                episode(f) ==
                                                episode(list.first),
                                          ),
                                        );
                                      }),
                              ),
                          ],
                        ),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(inset, 0, inset, 18),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                if (posterUrl != null)
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(14),
                                    child: Image.network(
                                      posterUrl,
                                      width: 94,
                                      height: 138,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) =>
                                          const SizedBox.shrink(),
                                    ),
                                  ),
                                if (posterUrl != null)
                                  const SizedBox(width: 14),
                                Expanded(
                                  child: Text(
                                    item.title,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w800,
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        LayoutBuilder(
                          builder: (context, constraints) {
                            final columns = (constraints.maxWidth / 72)
                                .floor()
                                .clamp(3, 6);
                            final width =
                                (constraints.maxWidth - (columns - 1) * 8) /
                                columns;
                            return Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final e in episodes)
                                  SizedBox(
                                    width: width,
                                    height: 44,
                                    child: OutlinedButton(
                                      style: OutlinedButton.styleFrom(
                                        backgroundColor: e == episode(file)
                                            ? starBlue
                                            : null,
                                        foregroundColor: e == episode(file)
                                            ? Colors.white
                                            : null,
                                        side: BorderSide(
                                          color: e == episode(file)
                                              ? starBlue
                                              : theme.colorScheme.outline,
                                        ),
                                        padding: EdgeInsets.zero,
                                      ),
                                      onPressed: busy
                                          ? null
                                          : () => setState(
                                              () => file = preferred(
                                                group.where(
                                                  (f) => episode(f) == e,
                                                ),
                                              ),
                                            ),
                                      child: Text('第 $e 集'),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                      Padding(
                        padding: EdgeInsets.only(
                          top: series ? 16 : 0,
                          bottom: 8,
                        ),
                        child: Text('播放版本', style: theme.textTheme.titleMedium),
                      ),
                      if (versions.length > 1)
                        OutlinedButton.icon(
                          icon: const Icon(Icons.swap_horiz),
                          label: const Text('切换片源版本'),
                          onPressed: busy
                              ? null
                              : () => showModalBottomSheet<void>(
                                  context: context,
                                  showDragHandle: true,
                                  builder: (context) => SafeArea(
                                    child: ListView(
                                      shrinkWrap: true,
                                      padding: const EdgeInsets.only(
                                        bottom: 16,
                                      ),
                                      children: [
                                        for (final (i, candidate)
                                            in versions.indexed)
                                          ListTile(
                                            leading: Icon(
                                              candidate == file
                                                  ? Icons.check_circle
                                                  : Icons.circle_outlined,
                                            ),
                                            title: Text(
                                              '版本 ${i + 1} · ${LibraryEntry.fileName(candidate)}',
                                            ),
                                            subtitle: Text(
                                              [
                                                if (candidate['versionTags'] !=
                                                    null)
                                                  candidate['versionTags']
                                                      .toString(),
                                                if (candidate['priority'] !=
                                                    null)
                                                  '优先级 ${candidate['priority']}',
                                              ].join(' · '),
                                            ),
                                            onTap: () {
                                              setState(() => file = candidate);
                                              Navigator.pop(context);
                                            },
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                        ),
                      for (final (i, f) in versions.indexed)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          enabled: !busy,
                          selected: file == f,
                          trailing: f["priority"] == 100
                              ? const Text("首选")
                              : null,
                          leading: Icon(
                            file == f
                                ? Icons.radio_button_checked
                                : Icons.radio_button_off,
                          ),
                          title: Text(
                            '版本 ${i + 1} · ${LibraryEntry.fileName(f)}',
                          ),
                          subtitle: f['versionTags'] == null
                              ? null
                              : Text(f['versionTags'].toString()),
                          onTap: busy ? null : () => setState(() => file = f),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class WorkActions extends StatelessWidget {
  const WorkActions({
    super.key,
    required this.label,
    required this.busy,
    required this.play,
    required this.queue,
    required this.favorite,
  });
  final String label;
  final bool busy;
  final VoidCallback? play, queue, favorite;
  @override
  Widget build(BuildContext context) {
    final actions = <Widget>[
      if (play != null)
        FilledButton(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            backgroundColor: starBlue,
            foregroundColor: Colors.white,
          ),
          onPressed: busy ? null : play,
          child: const Text('立即播放'),
        ),
      OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 4),
        ),
        onPressed: busy ? null : favorite,
        child: Text(label, textAlign: TextAlign.center),
      ),
      if (queue != null)
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 4),
          ),
          onPressed: busy ? null : queue,
          child: const Text('加入待播'),
        ),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final stacked =
            box.maxWidth <
            3 * (MediaQuery.textScalerOf(context).scale(14) * 5 + 16);
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in actions)
              SizedBox(
                width: stacked
                    ? box.maxWidth
                    : (box.maxWidth - 8 * (actions.length - 1)) /
                          actions.length,
                child: action,
              ),
          ],
        );
      },
    );
  }
}
