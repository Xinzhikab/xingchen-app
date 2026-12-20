import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../library_sources.dart';
import '../source_v2.dart';
import '../theme.dart';
import '../widgets.dart';

String contentKind(Map? work) {
  final tags = work?['genres'];
  if ((work?['links'] is Map && (work!['links'] as Map).isNotEmpty) ||
      tags is List &&
          tags.any(
            (v) => const {'动画', '動畫', '动漫', 'Animation', 'Anime'}.contains(v),
          )) {
    return '动漫';
  }
  final external = work?['external']?.toString() ?? '';
  return external.startsWith('movie:')
      ? '电影'
      : external.startsWith('tv:')
      ? '电视剧'
      : '';
}

class ContentChannels extends StatelessWidget {
  const ContentChannels({
    super.key,
    required this.selected,
    required this.select,
  });
  final String selected;
  final ValueChanged<String> select;
  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 4,
    children: [
      for (final name in ['全部', '电影', '电视剧', '动漫'])
        ChoiceChip(
          showCheckmark: false,
          label: Text(name),
          selected: selected == name,
          onSelected: (_) => select(name),
        ),
    ],
  );
}

class RoomArtwork extends StatelessWidget {
  const RoomArtwork({
    super.key,
    required this.source,
    required this.work,
    required this.slot,
    required this.fallback,
    this.placeholder,
  });
  final SourceV2Controller source;
  final String work, slot;
  final Widget fallback;
  final Widget? placeholder;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: source,
    builder: (_, _) {
      if (!source.hasArtwork(work, slot)) return fallback;
      return _ArtworkImage(
        this,
        key: ValueKey((source, source.artworkRevision, work, slot)),
      );
    },
  );
}

class _ArtworkImage extends StatefulWidget {
  const _ArtworkImage(this.art, {super.key});
  final RoomArtwork art;
  @override
  State<_ArtworkImage> createState() => _ArtworkImageState();
}

class _ArtworkImageState extends State<_ArtworkImage> {
  RoomArtwork get art => widget.art;
  late final cached = art.source.cachedArtwork(art.work, art.slot);
  late final image = art.source.loadArtwork(art.work, art.slot);
  Widget show(Uint8List bytes) => Image.memory(
    bytes,
    fit: BoxFit.cover,
    cacheWidth: art.slot == 'poster' ? 360 : 780,
    errorBuilder: (_, _, _) {
      art.source.discardArtwork(art.work, art.slot, bytes);
      return art.fallback;
    },
  );
  @override
  Widget build(BuildContext context) => cached != null
      ? show(cached!)
      : FutureBuilder<Uint8List?>(
          future: image,
          builder: (_, s) {
            if (s.connectionState != ConnectionState.done) {
              return art.placeholder ?? art.fallback;
            }
            return s.data == null ? art.fallback : show(s.data!);
          },
        );
}

typedef Hit = ({String site, String kind, String title, int ms});
String _norm(String v) =>
    v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class NetworkLookup {
  NetworkLookup(this.source) : scope = source.scopeIdentity;
  final SourceV2Controller source;
  final Object? scope;
  final _cache = <String, ({DateTime until, List<Hit> hits})>{};
  bool get current =>
      source.enabled && source.scopeIdentity == scope && source.manager;
  Future<List<Hit>> search(Map rule, String term) async {
    if (!current) throw StateError('stale');
    final key = jsonEncode([rule['uid'], rule['version'], _norm(term)]);
    final cached = _cache[key];
    if (cached != null && source.now().isBefore(cached.until)) {
      return cached.hits;
    }
    final clock = Stopwatch()..start();
    final result = await source.post('room-drive', {
      'action': 'ruleSearch',
      'ruleId': rule['uid'],
      'query': term,
    });
    if (!current || result['success'] != true || result['items'] is! List) {
      throw StateError('failed');
    }
    final rows = <Hit>[
      for (final v in (result['items'] as List).whereType<Map>().take(100))
        if (v['title'] is String)
          (
            site: rule['name'] as String,
            kind: rule['kind'] as String,
            title: v['title'] as String,
            ms: clock.elapsedMilliseconds,
          ),
    ];
    if (_cache.length >= 40) _cache.remove(_cache.keys.first);
    _cache[key] = (
      until: source.now().add(const Duration(minutes: 3)),
      hits: rows,
    );
    return rows;
  }
}

class DiscoverySheet extends StatefulWidget {
  const DiscoverySheet({
    super.key,
    required this.library,
    required this.resource,
    required this.lookup,
  });
  final LibrarySources library;
  final SourceResource resource;
  final NetworkLookup lookup;
  @override
  State<DiscoverySheet> createState() => _DiscoveryState();
}

class _DiscoveryState extends State<DiscoverySheet> {
  late final query = TextEditingController(
    text:
        widget.resource.workTitle ??
        widget.library.source.workInfo(widget.resource.work)?['title']
            as String? ??
        (widget.resource.unavailable ? widget.resource.title : ''),
  );
  String filter = '全部', term = '', message = '';
  int done = 0, total = 0, errors = 0, run = 0;
  final hits = <Hit>[];
  bool busy = false;
  bool get active =>
      mounted &&
      widget.lookup.current &&
      widget.library.resources.contains(widget.resource);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (active && query.text.trim().isNotEmpty) search();
    });
  }

  @override
  void dispose() {
    query.dispose();
    super.dispose();
  }

  Future<void> search() async {
    if (!active || query.text.trim().isEmpty || busy) return;
    final id = ++run;
    bool valid() => active && id == run;
    setState(() {
      busy = true;
      term = query.text.trim();
      hits.clear();
      errors = done = total = 0;
      message = '正在读取房间规则';
    });
    try {
      final src = widget.library.source,
          work = src.workInfo(widget.resource.work);
      final preferred = contentKind(work) == '动漫' ? 'kazumi' : 'tvbox';
      final r = await src.post('room-drive', {'action': 'rules'});
      if (!valid()) return;
      if (r['success'] != true || r['rules'] is! List) {
        throw StateError('rules');
      }
      final sites =
          (r['rules'] as List)
              .whereType<Map>()
              .where(
                (x) =>
                    x['enabled'] == true &&
                    ['kazumi', 'tvbox'].contains(x['kind']) &&
                    x['uid'] is String &&
                    x['name'] is String,
              )
              .toList()
            ..sort(
              (a, b) => (a['kind'] == preferred ? 0 : 1).compareTo(
                b['kind'] == preferred ? 0 : 1,
              ),
            );
      setState(() {
        total = sites.length;
        message = total == 0 ? '本房还没有启用的网络规则' : '';
      });
      int next = 0;
      Future<void> worker() async {
        while (valid() && next < sites.length) {
          final site = sites[next++];
          try {
            var rows = await widget.lookup.search(site, term);
            if (!valid()) return;
            if (rows.isEmpty &&
                work?['aliases'] is List &&
                term == query.text.trim()) {
              for (final alias
                  in (work!['aliases'] as List).whereType<String>().take(2)) {
                if (alias.trim().isEmpty ||
                    alias.length > 120 ||
                    _norm(alias) == _norm(term)) {
                  continue;
                }
                rows = await widget.lookup.search(site, alias);
                if (!valid()) return;
                if (rows.isNotEmpty) break;
              }
            }
            hits.addAll(rows);
          } catch (_) {
            errors++;
          }
          if (valid()) setState(() => done++);
        }
      }

      await Future.wait(List.generate(3, (_) => worker()));
    } catch (_) {
      message = '无法读取规则，请检查房间权限后重试';
    } finally {
      if (valid()) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => DraggableScrollableSheet(
    initialChildSize: .62,
    minChildSize: .38,
    maxChildSize: .96,
    expand: false,
    builder: (ctx, scroll) => AppGlassSurface(
      radius: 26,
      padding: EdgeInsets.zero,
      child: Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: widget.library,
          builder: (context, _) {
            final rows = hits
                .where((h) => filter == '全部' || h.kind == filter.toLowerCase())
                .toList();
            final exact = rows.where((v) => _norm(v.title) == _norm(term)),
                others = rows.where((v) => _norm(v.title) != _norm(term));
            Widget tile(Hit v) => ListTile(
              title: Text(v.title),
              subtitle: Text(
                '${v.site} · ${v.kind == 'kazumi' ? 'Kazumi' : 'TVBox'} · ${v.ms} ms',
              ),
            );
            return ListView(
              controller: scroll,
              padding: EdgeInsets.fromLTRB(
                18,
                12,
                18,
                32 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: [
                Center(
                  child: Container(
                    height: 4,
                    width: 38,
                    decoration: BoxDecoration(
                      color: P.ink3,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (!active)
                  const Text('房间或作品已变化，请返回重试')
                else ...[
                  Row(
                    children: [
                      Expanded(child: Text('查找片源', style: T2.title2)),
                      Text('$done / $total'),
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                  TextField(
                    controller: query,
                    enabled: !busy,
                    maxLength: 120,
                    onSubmitted: (_) => search(),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: '修改关键词',
                      suffixIcon: IconButton(
                        tooltip: '重新搜索',
                        onPressed: busy ? null : search,
                        icon: const Icon(Icons.search),
                      ),
                    ),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final f in ['全部', 'Kazumi', 'TVBox'])
                        ChoiceChip(
                          label: Text(f),
                          selected: filter == f,
                          onSelected: (_) => setState(() => filter = f),
                        ),
                    ],
                  ),
                  if (busy) const LinearProgressIndicator(),
                  if (message.isNotEmpty) Text(message),
                  if (errors > 0) Text('$errors 个站点查询失败或未授权'),
                  if (rows.isNotEmpty)
                    Text('网络候选仅供查看，当前接口未提供临时播放授权。', style: T2.caption),
                  if (!busy && rows.isEmpty && total > 0)
                    const Text('未找到匹配结果，可更换关键词重试'),
                  for (final h in exact) tile(h),
                  if (others.isNotEmpty)
                    ExpansionTile(
                      title: Text('其他匹配结果（${others.length}）'),
                      children: others.map(tile).toList(),
                    ),
                ],
              ],
            );
          },
        ),
      ),
    ),
  );
}
