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
      notice = queue ? null : '等待房间确认…';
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

  @override
  Widget build(BuildContext context) {
    final item = widget.item, files = item.files;
    final series =
        files.any((f) => f['episode'] != null || f['season'] != null) ||
        item.genre == 2;
    final seasons = files.map(season).toSet().toList()..sort();
    final group = files.where((f) => season(f) == season(file));
    final episodes = group.map(episode).toSet().toList()..sort();
    final versions = group.where((f) => episode(file) == episode(f)).toList();
    final slots = item.meta['artwork'];
    final slot = slots is List && slots.contains('backdrop')
        ? 'backdrop'
        : 'poster';
    final theme = Theme.of(context);
    final backdrop = item.poster(true);
    return Scaffold(
      backgroundColor: const Color(0xff081225),
      body: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            expandedHeight: 300,
            backgroundColor: const Color(0xff081225),
            foregroundColor: Colors.white,
            title: null,
            flexibleSpace: FlexibleSpaceBar(
              background: Stack(
                fit: StackFit.expand,
                children: [
                  if (item.work != null &&
                      slots is List &&
                      slots.contains(slot))
                    Artwork(
                      room: widget.room,
                      work: item.work!,
                      slot: slot,
                      fallback: const SizedBox.shrink(),
                    )
                  else if (backdrop != null)
                    Image.network(
                      backdrop,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Color(0x22000000), Color(0xf2081225)],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 20,
                    right: 20,
                    bottom: 20,
                    child: Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            sliver: SliverList.list(
              children: [
                const SizedBox(height: 4),
                Wrap(
                  spacing: 8,
                  children: [
                    _InfoChip(label: item.caption),
                    _InfoChip(label: series ? '剧集' : '电影'),
                  ],
                ),
                if (widget.correct != null)
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xff9ec4ff),
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    onPressed: busy
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.correct!();
                          },
                    child: const Text('纠正本机匹配'),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                      foregroundColor: const Color(0xff9ec4ff),
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                    ),
                    onPressed: busy || widget.favorite == null
                        ? null
                        : () {
                            Navigator.pop(context);
                            widget.favorite!();
                          },
                    icon: const Icon(Icons.favorite_border),
                    label: Text(widget.label),
                  ),
                ),
                if (item.meta['overview'] is String)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 8),
                    child: Text(
                      item.meta['overview'],
                      style: const TextStyle(
                        color: Color(0xffb7c5df),
                        height: 1.5,
                      ),
                    ),
                  ),
                if (series) ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final s in seasons)
                        ChoiceChip(
                          label: Text('第 $s 季'),
                          backgroundColor: const Color(0xff132747),
                          selectedColor: const Color(0xff315da8),
                          labelStyle: TextStyle(
                            color: s == season(file)
                                ? Colors.white
                                : const Color(0xffc7d7f5),
                          ),
                          selected: s == season(file),
                          onSelected: busy
                              ? null
                              : (_) => setState(() {
                                  final list = files.where(
                                    (f) => season(f) == s,
                                  );
                                  file = preferred(
                                    list.where(
                                      (f) => episode(f) == episode(list.first),
                                    ),
                                  );
                                }),
                        ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final e in episodes)
                        ChoiceChip(
                          label: Text('第 $e 集'),
                          backgroundColor: const Color(0xff132747),
                          selectedColor: const Color(0xff315da8),
                          labelStyle: TextStyle(
                            color: e == episode(file)
                                ? Colors.white
                                : const Color(0xffc7d7f5),
                          ),
                          selected: e == episode(file),
                          onSelected: busy
                              ? null
                              : (_) => setState(
                                  () => file = preferred(
                                    group.where((f) => episode(f) == e),
                                  ),
                                ),
                        ),
                    ],
                  ),
                ],
                for (final (i, f) in versions.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    selected: file == f,
                    trailing: f["priority"] == 100 ? const Text("首选") : null,
                    leading: Icon(
                      file == f
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                    ),
                    title: Text('版本 ${i + 1} · ${LibraryEntry.fileName(f)}'),
                    subtitle: f['versionTags'] == null
                        ? null
                        : Text(f['versionTags'].toString()),
                    onTap: busy ? null : () => setState(() => file = f),
                  ),
                if (notice != null) Text(notice!),
                if (auth.canControl(widget.room)) ...[
                  FilledButton(
                    onPressed: busy ? null : () => submit(false),
                    child: const Text('立即播放'),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : () => submit(true),
                    child: const Text('加入待播'),
                  ),
                ] else
                  const Text('由房主选片，成员可在房间跟随播放'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Chip(
    label: Text(label),
    backgroundColor: const Color(0xff162a4e),
    labelStyle: const TextStyle(color: Color(0xffc7d7f5)),
  );
}
