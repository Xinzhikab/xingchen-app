import 'package:flutter/material.dart';

import '../library_sources.dart';
import '../source_v2.dart';
import '../session.dart';
import '../theme.dart';
import 'source_discovery.dart';

Future<bool> _confirm(
  BuildContext context,
  LibrarySources model,
  String title,
  String body,
  String action,
) async {
  final scope = model.source.scopeIdentity;
  final identity = model.storageKey;
  bool current() =>
      scope == model.source.scopeIdentity &&
      identity == model.storageKey &&
      model.ready;
  return await showDialog<bool>(
            context: context,
            builder: (ctx) => ListenableBuilder(
              listenable: model,
              builder: (_, _) => !current()
                  ? const AlertDialog(title: Text('片库已变化，请返回'))
                  : AlertDialog(
                      title: Text(title),
                      content: SingleChildScrollView(child: Text(body)),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('取消'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: Text(action),
                        ),
                      ],
                    ),
            ),
          ) ==
          true &&
      current();
}

class LibraryUpdateBar extends StatelessWidget {
  const LibraryUpdateBar({super.key, required this.model});
  final LibrarySources? model;
  @override
  Widget build(BuildContext context) {
    final m = model;
    if (m == null || !m.source.libraryActivity || !m.ready) {
      return const SizedBox.shrink();
    }
    return ListenableBuilder(
      listenable: m,
      builder: (context, _) {
        final ids = m.notices.values
            .map((n) => n['notice'])
            .whereType<String>()
            .toList();
        return Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${ids.length} 部未读', style: T2.caption),
            FilterChip(
              label: const Text('仅看更新'),
              selected: m.onlyUpdates,
              onSelected: (v) => m.onlyUpdates = v,
            ),
            if (ids.isEmpty && m.onlyUpdates)
              TextButton(
                onPressed: () => m.onlyUpdates = false,
                child: const Text('查看全部收藏'),
              ),
            if (ids.isNotEmpty)
              TextButton(
                onPressed: () async {
                  if (!await _confirm(
                    context,
                    m,
                    '全部已读',
                    '将本房 ${ids.length} 部作品的更新标为已读？',
                    '确认',
                  )) {
                    return;
                  }
                  final ok = await m.markRead(ids);
                  if (!ok && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('未能全部标为已读，请刷新后重试')),
                    );
                  }
                },
                child: const Text('全部已读'),
              ),
          ],
        );
      },
    );
  }
}

Future<void> showLibraryMembership(
  BuildContext context,
  LibrarySources model,
  SourceResource resource,
) async {
  if (!model.containsResource(resource) ||
      resource.work == null ||
      !model.source.libraryActivity) {
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('请先关联到本房作品并启用片单')));
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      builder: (_) => _Lists(model: model, member: resource, onOpen: (_) {}),
    ),
  );
}

class LibraryCollections extends StatelessWidget {
  const LibraryCollections({
    super.key,
    required this.model,
    required this.onOpen,
  });
  final LibrarySources? model;
  final ValueChanged<SourceResource> onOpen;
  @override
  Widget build(BuildContext context) {
    final m = model;
    final enabled = m != null && m.source.libraryActivity && m.ready;
    return ListTile(
      leading: const Icon(Icons.video_library_outlined),
      title: const Text('我的片单'),
      subtitle: Text(
        enabled
            ? '个人片单 · 房间片单'
            : m?.source.libraryActivity == true
            ? '正在读取片库…'
            : '当前房间未启用片单',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: !enabled
          ? null
          : () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => _Lists(model: m, onOpen: onOpen),
              ),
            ),
    );
  }
}

class _Lists extends StatefulWidget {
  const _Lists({required this.model, required this.onOpen, this.member});
  final LibrarySources model;
  final ValueChanged<SourceResource> onOpen;
  final SourceResource? member;
  @override
  State<_Lists> createState() => _ListsState();
}

class _ListsState extends State<_Lists> {
  LibrarySources get m => widget.model;
  late final scope = m.source.scopeIdentity;
  late final identity = m.storageKey;
  bool get valid =>
      mounted &&
      scope == m.source.scopeIdentity &&
      identity == m.storageKey &&
      m.ready &&
      m.source.enabled &&
      m.source.code.isEmpty;
  bool room = false,
      loading = true,
      failed = false,
      saving = false,
      canCreateRoom = false,
      changed = false;
  int request = 0;
  String? unavailableMessage;
  final personalScroll = ScrollController(), roomScroll = ScrollController();
  List<LibraryRow> rows = [];
  final changes = <String>{};
  String? opened;
  String mode = '', query = '', sort = '添加时间';
  bool ascending = false;
  final selected = <String>{};
  final scroll = ScrollController();
  LibraryRow? get current => rows.where((r) => r['id'] == opened).firstOrNull;
  List<String> works(LibraryRow r) =>
      (r['works'] as List).whereType<String>().toList();
  bool get member => widget.member != null;
  bool get favorites => opened == '*';
  bool get managing => mode.isNotEmpty;
  @override
  void initState() {
    super.initState();
    m.addListener(_sync);
    AppSession.I.playlistChanges.addListener(_external);
    _load();
  }

  @override
  void dispose() {
    AppSession.I.playlistChanges.removeListener(_external);
    m.removeListener(_sync);
    personalScroll.dispose();
    roomScroll.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _sync() {
    if (mounted) setState(() {});
  }

  void _external() {
    if (!valid || saving) return;
    if (changes.isNotEmpty || managing) {
      setState(() => changed = true);
      return;
    }
    _load();
  }

  void _reset() {
    mode = '';
    query = '';
    selected.clear();
  }

  void _open(String? id) {
    setState(() {
      opened = id;
      sort = '添加时间';
      ascending = false;
      _reset();
    });
  }

  void _back() {
    if (saving) return;
    if (managing) {
      setState(_reset);
      return;
    }
    if (opened != null) {
      _open(null);
      return;
    }
    Navigator.pop(context);
  }

  Future<void> _load() async {
    final id = ++request;
    final result = await m.activity('playlists');
    if (!valid || request != id) return;
    setState(() {
      loading = false;
      failed = result?['success'] != true || result?['items'] is! List;
      if (failed) {
        unavailableMessage =
            const {
              'INVALID_INPUT',
              'SOURCE_NOT_CONFIGURED',
            }.contains(result?['code'])
            ? '当前服务器未启用新版片单'
            : '未能读取片单，点此重试';
        return;
      }
      canCreateRoom = result!['canCreateRoom'] == true;
      rows = (result['items'] as List)
          .whereType<LibraryRow>()
          .where(
            (r) =>
                r['id'] is String &&
                r['name'] is String &&
                r['works'] is List &&
                r['revision'] is int,
          )
          .toList();
      if (opened != null && !favorites && current == null) {
        opened = null;
        _reset();
      }
      changed = false;
    });
  }

  void _say(String msg, {SnackBarAction? action}) {
    if (valid) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(msg), action: action));
    }
  }

  Future<bool> _change(String op, LibraryRow data) async {
    if (!valid || saving || changed) return false;
    setState(() => saving = true);
    final result = await m.activity('playlist-$op', data);
    if (!valid) return false;
    if (result?['success'] == true) {
      // Creating a list from the membership picker must not discard the draft.
      // Never replay pending edits against a revision we didn't display.
      final keepDraft = member && op == 'create';
      final pending = {
        if (keepDraft)
          for (final r in rows)
            if (changes.contains(r['id'])) r['id']: r['revision'],
      };
      final item = result?['item'];
      setState(() {
        if (!keepDraft) changes.clear();
        _reset();
      });
      await _load();
      if (keepDraft && valid && !failed) {
        final currentVersions = {for (final r in rows) r['id']: r['revision']};
        setState(() {
          changed =
              changed ||
              pending.entries.any((e) => currentVersions[e.key] != e.value);
          if (item is LibraryRow &&
              item['id'] is String &&
              currentVersions[item['id']] == item['revision'] &&
              changes.length < 50) {
            changes.add(item['id']);
          }
        });
      }
    } else {
      if (result?['code'] == 'REVISION_CONFLICT') {
        setState(() => changed = true);
      }
      _say(switch (result?['code']) {
        'TITLE_EXISTS' || 'DUPLICATE_NAME' => '同组已有这个片单名',
        'REVISION_CONFLICT' => '片单已变化，请刷新后重试',
        'PLAYLIST_LIMIT' =>
          op == 'create' ? '每组最多创建 50 张片单' : '每张片单最多收录 200 部作品',
        'FORBIDDEN' => '当前无权操作',
        _ => '未保存，请重试',
      });
    }
    if (!valid) return false;
    setState(() => saving = false);
    return result?['success'] == true;
  }

  Future<void> _name([LibraryRow? row]) async {
    final isRoom = row == null ? room : row['scope'] == 'room';
    var draft = row?['name'] as String? ?? '';
    final existing = rows
        .where(
          (r) =>
              r['scope'] == (isRoom ? 'room' : 'personal') &&
              r['id'] != row?['id'],
        )
        .map((r) => r['name'])
        .toSet();
    if (!isRoom) existing.add('我的收藏');
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: m,
        builder: (_, _) => !valid
            ? const AlertDialog(title: Text('片库已变化'))
            : StatefulBuilder(
                builder: (_, update) {
                  final duplicate = existing.contains(draft.trim());
                  return AlertDialog(
                    title: Text(
                      row == null ? '新建${isRoom ? "房间" : "个人"}片单' : '修改片单名称',
                    ),
                    content: TextFormField(
                      autofocus: true,
                      initialValue: row?['name'],
                      maxLength: 80,
                      decoration: InputDecoration(
                        labelText: '片单名称',
                        errorText: duplicate ? '同组片单不可重名' : null,
                      ),
                      onChanged: (v) => update(() => draft = v),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('取消'),
                      ),
                      FilledButton(
                        onPressed: duplicate || draft.trim().isEmpty
                            ? null
                            : () => Navigator.pop(ctx, draft.trim()),
                        child: const Text('保存'),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
    if (name == null || !valid) return;
    if (row == null) {
      if (await _change('create', {
            'scope': isRoom ? 'room' : 'personal',
            'name': name,
          }) &&
          valid) {
        final controller = isRoom ? roomScroll : personalScroll;
        if (controller.hasClients) controller.jumpTo(0);
      }
    } else {
      await _change('rename', {..._key(row), 'name': name});
    }
  }

  LibraryRow _key(LibraryRow row) => {
    'id': row['id'],
    'revision': row['revision'],
  };
  Future<void> _saveMembership() async {
    final work = widget.member!.work!;
    final affected = rows.where((r) => changes.contains(r['id'])).toList();
    final removing = affected
        .where((r) => r['scope'] == 'room' && works(r).contains(work))
        .map((r) => r['name']);
    if (removing.isNotEmpty &&
        !await _confirm(
          context,
          m,
          '从房间片单移出？',
          '《${m.displayTitle(widget.member!)}》将从 ${removing.join("、")} 移出，影响本房所有成员。',
          '确认移出',
        )) {
      return;
    }
    if (await _change('edit', {
          'changes': [
            for (final r in affected)
              {
                ..._key(r),
                if (works(r).contains(work))
                  'remove': [work]
                else
                  'add': [work],
              },
          ],
        }) &&
        valid &&
        mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _apply(LibraryRow row) async {
    final removing = mode == '移出', old = works(row), count = selected.length;
    final shared = row['scope'] == 'room';
    if (shared &&
        removing &&
        !await _confirm(
          context,
          m,
          '从房间片单移出？',
          '从「${row['name']}」移出 $count 部作品，影响本房所有成员。',
          '确认移出',
        )) {
      return;
    }
    final ok = await _change('edit', {
      ..._key(row),
      if (removing) 'remove': selected.toList() else 'add': selected.toList(),
    });
    if (!ok || !valid || !removing || shared) return;
    final revision = row['revision'] + 1;
    _say(
      '已移出 $count 部',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (valid) {
            _change('edit', {
              'id': row['id'],
              'revision': revision,
              'works': old,
            });
          }
        },
      ),
    );
  }

  Widget _art(SourceResource? r, {bool wide = false}) {
    final fallback = ColoredBox(
      color: P.primaryContainer,
      child: Center(child: Icon(Icons.movie_outlined, color: P.primary)),
    );
    if (r?.work == null) return fallback;
    return RoomArtwork(
      source: m.source,
      work: r!.work!,
      slot: wide && m.source.hasArtwork(r.work!, 'backdrop')
          ? 'backdrop'
          : 'poster',
      fallback: fallback,
    );
  }

  Widget _groups(Map<String, SourceResource> index) {
    final mine = rows.where((r) => r['scope'] == 'personal').toList();
    final shared = rows.where((r) => r['scope'] == 'room').toList();
    final entries = room ? shared : mine;
    final personalFavorite = !room && !member;
    return Column(
      children: [
        Wrap(
          spacing: 10,
          children: [
            ChoiceChip(
              label: Text('个人片单 ${mine.length + (member ? 0 : 1)}'),
              selected: !room,
              onSelected: (_) => setState(() => room = false),
            ),
            ChoiceChip(
              label: Text('房间片单 ${shared.length}'),
              selected: room,
              onSelected: (_) => setState(() => room = true),
            ),
          ],
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: () async {
              changes.clear();
              await _load();
            },
            child: ListView(
              key: PageStorageKey(('playlist', scope, room)),
              controller: room ? roomScroll : personalScroll,
              physics: const AlwaysScrollableScrollPhysics(),
              children: [
                if (personalFavorite)
                  ListTile(
                    leading: Badge(
                      isLabelVisible: m.notices.isNotEmpty,
                      child: const Icon(Icons.favorite_rounded),
                    ),
                    title: const Text('我的收藏'),
                    subtitle: Text(
                      '${m.favoriteCount ?? 0} 部 · ${m.notices.length} 部未读',
                    ),
                    onTap: () => _open('*'),
                  ),
                for (final r in entries) _tile(r, index),
                if (entries.isEmpty && !personalFavorite)
                  const Padding(
                    padding: EdgeInsets.all(28),
                    child: Center(child: Text('暂无片单')),
                  ),
              ],
            ),
          ),
        ),
        if (member)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: FilledButton(
                onPressed: changes.isEmpty ? null : _saveMembership,
                child: Text(
                  '加入 ${rows.where((r) => changes.contains(r['id']) && !works(r).contains(widget.member!.work)).length} 张 · 移出 ${rows.where((r) => changes.contains(r['id']) && works(r).contains(widget.member!.work)).length} 张',
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _tile(LibraryRow r, Map<String, SourceResource> index) {
    final ids = works(r);
    final original = member && ids.contains(widget.member!.work),
        pending = changes.contains(r['id']);
    final label = [
      '${ids.length} 部',
      if (room && r['creator'] is String && r['creator'] != '')
        r['creatorName'] ?? r['creator'],
      if (original) pending ? '待移除' : '已加入',
    ].join(' · ');
    return ListTile(
      leading: SizedBox(
        width: 72,
        height: 48,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: _art(index[ids.firstOrNull], wide: true),
        ),
      ),
      title: Text(r['name'], maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(label),
      trailing: member
          ? Icon(
              original != pending ? Icons.check_circle : Icons.circle_outlined,
            )
          : const Icon(Icons.chevron_right),
      onTap: () {
        if (!member) return _open(r['id']);
        if (!pending && changes.length >= 50) {
          _say('一次最多修改 50 张片单');
          return;
        }
        setState(() {
          if (!changes.remove(r['id'])) changes.add(r['id']);
        });
      },
    );
  }

  Widget _detail(Map<String, SourceResource> index) {
    final row = current;
    final ids = favorites ? <String>[] : works(row!);
    final adding = mode == '添加';
    final items = favorites
        ? m.search('', favoritesOnly: true)
        : adding
        ? m
              .search(query)
              .where((r) => r.work != null && !ids.contains(r.work))
              .toList()
        : ids.map((w) => index[w]).whereType<SourceResource>().toList();
    if (!adding && !favorites && sort == '片名') {
      items.sort((a, b) => m.displayTitle(a).compareTo(m.displayTitle(b)));
    }
    final list = ascending && !adding && !favorites
        ? items.reversed.toList()
        : items;
    void toggle(SourceResource r) => setState(() {
      if (!selected.remove(r.work)) selected.add(r.work!);
    });
    return Column(
      children: [
        if (favorites)
          LibraryUpdateBar(model: m)
        else if (adding)
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '搜索片名或别名',
              ),
              onChanged: (v) => setState(() => query = v),
            ),
          )
        else if (!managing)
          TextButton.icon(
            icon: const Icon(Icons.sort),
            label: Text('$sort · ${ascending ? "升序" : "降序"}'),
            onPressed: () => setState(() {
              if (ascending) sort = sort == '添加时间' ? '片名' : '添加时间';
              ascending = !ascending;
            }),
          ),
        Expanded(
          child: list.isEmpty
              ? Center(
                  child: Text(
                    favorites
                        ? '暂无匹配的收藏'
                        : adding
                        ? '暂无可添加的作品'
                        : '从右上角「更多 → 添加影片」开始',
                  ),
                )
              : GridView.builder(
                  controller: scroll,
                  padding: const EdgeInsets.all(14),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount:
                        MediaQuery.textScalerOf(context).scale(1) > 1.5 ? 2 : 3,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 14,
                    childAspectRatio: .55,
                  ),
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final r = list[i],
                        marked = selected.contains(r.work),
                        notice = m.updateLabel(r);
                    return InkWell(
                      key: ValueKey(r.identity),
                      onTap: () => managing ? toggle(r) : widget.onOpen(r),
                      onLongPress: managing || favorites
                          ? null
                          : () => setState(() {
                              mode = '移出';
                              selected.add(r.work!);
                            }),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _art(r),
                                  if (r.unavailable)
                                    const ColoredBox(
                                      color: Colors.black54,
                                      child: Center(
                                        child: Text(
                                          '暂无片源',
                                          style: TextStyle(color: Colors.white),
                                        ),
                                      ),
                                    ),
                                  if (managing)
                                    ColoredBox(
                                      color: marked
                                          ? Colors.black45
                                          : Colors.black12,
                                      child: Icon(
                                        marked
                                            ? Icons.check_circle
                                            : Icons.circle_outlined,
                                        size: 32,
                                        color: Colors.white,
                                      ),
                                    ),
                                  if (favorites && notice.isNotEmpty)
                                    Align(
                                      alignment: Alignment.topRight,
                                      child: Badge(label: Text(notice)),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            m.displayTitle(r),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: T2.caption,
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        if (managing)
          SafeArea(
            top: false,
            child: Wrap(
              spacing: 12,
              children: [
                if (!adding)
                  TextButton(
                    onPressed: () => setState(() {
                      if (selected.length == items.length) {
                        selected.clear();
                      } else {
                        selected.addAll(items.map((r) => r.work!));
                      }
                    }),
                    child: Text(
                      selected.length == items.length ? '取消全选' : '全选',
                    ),
                  ),
                FilledButton(
                  onPressed: selected.isEmpty ? null : () => _apply(row!),
                  child: Text('$mode ${selected.length} 部'),
                ),
              ],
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!valid) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('片库已变化，请返回')),
      );
    }
    final index = {
      for (final r in m.resources)
        if (r.work != null) r.work!: r,
    };
    final row = current;
    return PopScope(
      canPop: !managing && opened == null && !saving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _back),
          title: Text(
            managing
                ? mode
                : favorites
                ? '我的收藏'
                : row?['name'] ?? (member ? '加入片单' : '我的片单'),
          ),
          actions: [
            if (!loading &&
                !saving &&
                !failed &&
                opened == null &&
                (!room || canCreateRoom))
              IconButton(
                tooltip: '新建片单',
                icon: const Icon(Icons.add),
                onPressed: () => _name(),
              ),
            if (!saving && row != null && !managing)
              PopupMenuButton<String>(
                tooltip: '更多',
                itemBuilder: (_) => [
                  for (final name in [
                    '添加影片',
                    '移出影片',
                    if (row['canEdit'] == true) ...['修改名称', '删除片单'],
                  ])
                    PopupMenuItem(value: name, child: Text(name)),
                ],
                onSelected: (action) async {
                  if (!valid) return;
                  if (action == '修改名称') {
                    await _name(row);
                    return;
                  }
                  if (action == '删除片单') {
                    if (await _confirm(
                      context,
                      m,
                      '删除片单？',
                      '删除「${row['name']}」后无法恢复。',
                      '删除',
                    )) {
                      await _change('delete', _key(row));
                    }
                    return;
                  }
                  setState(() => mode = action == '添加影片' ? '添加' : '移出');
                },
              ),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
              if (saving) const LinearProgressIndicator(),
              if (changed || failed)
                TextButton(
                  onPressed: () {
                    changes.clear();
                    _reset();
                    _load();
                  },
                  child: Text(
                    changed
                        ? '片单已变化，点此重新加载'
                        : (unavailableMessage ?? '未能读取片单，点此重试'),
                  ),
                ),
              Expanded(
                child: AbsorbPointer(
                  absorbing: saving || changed,
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : failed
                      ? const SizedBox.shrink()
                      : opened == null
                      ? _groups(index)
                      : _detail(index),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
