import 'dart:convert';

import 'package:material_ui/material_ui.dart' hide LoadingIndicator;

import 'auth_service.dart';
import 'kazumi/bean/widget/loading_indicator.dart';
import 'room.dart';
import 'library_entry.dart';

String contentKind(Map work) {
  final tags = work['genres'];
  if ((work['links'] is Map && (work['links'] as Map).isNotEmpty) ||
      tags is List &&
          tags.any(
            (v) => const {'动画', '動畫', '动漫', 'Animation', 'Anime'}.contains(v),
          )) {
    return '动漫';
  }
  final external = work['external']?.toString() ?? '';
  return external.startsWith('movie:')
      ? '电影'
      : external.startsWith('tv:')
      ? '电视剧'
      : '';
}

typedef Hit = ({String site, String kind, String title, int ms});
String _norm(String v) =>
    v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class NetworkLookup {
  NetworkLookup(this.source, this.room) : scope = source.cacheScope(room);
  final Room room;
  final AuthService source;
  final Object? scope;
  final _cache = <String, ({DateTime until, List<Hit> hits})>{};
  bool get current =>
      scope != null &&
      source.cacheScope(room) == scope &&
      source.canManageDrive;
  Future<List<Hit>> search(Map rule, String term) async {
    if (!current) throw StateError('stale');
    final key = jsonEncode([rule['uid'], rule['version'], _norm(term)]);
    final cached = _cache[key];
    if (cached != null && DateTime.now().isBefore(cached.until)) {
      return cached.hits;
    }
    final clock = Stopwatch()..start();
    final result = await source.driveRequest(room, {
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
      until: DateTime.now().add(const Duration(minutes: 3)),
      hits: rows,
    );
    return rows;
  }
}

class DiscoverySheet extends StatefulWidget {
  const DiscoverySheet({
    super.key,
    required this.allowed,
    required this.resource,
    required this.lookup,
  });
  final bool Function() allowed;
  final LibraryEntry resource;
  final NetworkLookup lookup;
  @override
  State<DiscoverySheet> createState() => _DiscoveryState();
}

class _DiscoveryState extends State<DiscoverySheet> {
  late final query = TextEditingController(text: widget.resource.title);
  String filter = '全部', term = '', message = '';
  int done = 0, total = 0, errors = 0, run = 0;
  final hits = <Hit>[];
  bool busy = false;
  bool get active => mounted && widget.lookup.current && widget.allowed();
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
      final Map work = widget.resource.meta;
      final preferred = contentKind(work) == '动漫' ? 'kazumi' : 'tvbox';
      final r = await widget.lookup.source.driveRequest(widget.lookup.room, {
        'action': 'rules',
      });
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
                    x['update']?['requiresConfirmation'] != true &&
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
                work['aliases'] is List &&
                term == query.text.trim()) {
              for (final alias
                  in (work['aliases'] as List).whereType<String>().take(2)) {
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.lookup.source.room,
    builder: (context, _) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final rows = hits
          .where((h) => filter == '全部' || h.kind == filter.toLowerCase())
          .toList();
      final exact = rows.where((v) => _norm(v.title) == _norm(term));
      final others = rows.where((v) => _norm(v.title) != _norm(term));
      Widget tile(Hit v) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: colors.surfaceContainer,
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            title: Text(v.title),
            subtitle: Text(
              '${v.site} · ${v.kind == 'kazumi' ? 'Kazumi' : 'TVBox'} · ${v.ms} ms',
            ),
          ),
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '查找片源',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (active)
                  Text('$done / $total', style: theme.textTheme.labelMedium),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              primary: false,
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                if (!active)
                  const Text('房间或作品已变化，请返回重试')
                else ...[
                  TextField(
                    controller: query,
                    enabled: !busy,
                    maxLength: 120,
                    onSubmitted: (_) => search(),
                    textInputAction: TextInputAction.search,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: colors.surfaceContainer,
                      counterText: '',
                      hintText: '修改关键词',
                      suffixIcon: IconButton(
                        tooltip: '重新搜索',
                        onPressed: busy ? null : search,
                        icon: const Icon(Icons.search_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final f in ['全部', 'Kazumi', 'TVBox'])
                        ChoiceChip(
                          label: Text(f),
                          selected: filter == f,
                          shape: const StadiumBorder(),
                          side: BorderSide.none,
                          backgroundColor: colors.surfaceContainer,
                          selectedColor: colors.secondaryContainer,
                          onSelected: (_) => setState(() => filter = f),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Center(child: LoadingIndicator(size: 24)),
                    ),
                  if (message.isNotEmpty) Text(message),
                  if (errors > 0) Text('$errors 个站点查询失败或未授权'),
                  if (rows.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '这里只显示候选片源，可在片库搜索中选择播放。',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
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
            ),
          ),
        ],
      );
    },
  );
}
