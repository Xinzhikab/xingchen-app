part of 'library.dart';

class _LocalLibraryList {
  const _LocalLibraryList(this.id, this.name, this.items);
  final String id, name;
  final List<String> items;
  _LocalLibraryList withItems(Iterable<String> ids) =>
      _LocalLibraryList(id, name, List.unmodifiable(ids));
  Map<String, Object> toJson() => {'id': id, 'name': name, 'items': items};
}

/// Device-only personal lists. No metadata, paths, URLs or room requests enter
/// this store; its values are user-chosen names and stable local IDs only.
class _LocalLibraryLists extends ChangeNotifier {
  String? _key;
  int _epoch = 0, _membership = -1, revision = 0, _serial = 0;
  bool ready = false, _disposed = false;
  String error = '';
  List<_LocalLibraryList> lists = const [];
  Future<void> _tail = Future.value();
  int get token => _epoch;
  bool valid(int token) => !_disposed && token == _epoch && ready;
  void bind(String scope, int membership) {
    final key = 'library.local-lists.v1.$scope';
    if (_key == key && _membership == membership) return;
    _key = key;
    _membership = membership;
    lists = const [];
    ready = false;
    error = '';
    final epoch = ++_epoch;
    notifyListeners();
    () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = jsonDecode(prefs.getString(key) ?? '[]');
        if (_disposed || epoch != _epoch) return;
        if (raw is! List) throw const FormatException('Invalid local lists');
        final ids = <String>{};
        lists = List.unmodifiable([
          for (final row in raw)
            if (row is Map &&
                row['id'] is String &&
                row['name'] is String &&
                row['items'] is List &&
                ids.add(row['id']))
              _LocalLibraryList(
                row['id'],
                row['name'],
                List.unmodifiable(
                  (row['items'] as List).whereType<String>().toSet(),
                ),
              ),
        ]);
        ready = true;
      } catch (_) {
        if (!_disposed && epoch == _epoch) error = '本机片单读取失败，请重试';
      }
      if (!_disposed && epoch == _epoch) notifyListeners();
    }();
  }

  void retry() {
    final key = _key, member = _membership;
    if (key == null) return;
    _key = null;
    bind(key.substring('library.local-lists.v1.'.length), member);
  }

  _LocalLibraryList? find(String id) =>
      lists.where((l) => l.id == id).firstOrNull;
  Future<bool> _edit(
    List<_LocalLibraryList> Function(List<_LocalLibraryList>) edit, {
    int? expectedRevision,
  }) {
    final token = _epoch, key = _key;
    final result = Completer<bool>();
    _tail = _tail.then((_) async {
      if (!valid(token) ||
          key == null ||
          expectedRevision != null && expectedRevision != revision) {
        result.complete(false);
        return;
      }
      try {
        final next = edit(lists);
        final names = <String>{};
        for (final list in next) {
          if (list.name.trim().isEmpty ||
              list.name.length > 64 ||
              !names.add(list.name.trim())) {
            throw StateError('同组片单名称不能重复或为空');
          }
        }
        final prefs = await SharedPreferences.getInstance();
        if (!valid(token)) {
          result.complete(false);
          return;
        }
        if (!await prefs.setString(
          key,
          jsonEncode(next.map((l) => l.toJson()).toList()),
        )) {
          await prefs.reload();
          throw StateError('本机片单保存失败，请重试');
        }
        if (!valid(token)) {
          result.complete(false);
          return;
        }
        lists = List.unmodifiable(next);
        revision++;
        error = '';
        notifyListeners();
        result.complete(true);
      } catch (e) {
        if (valid(token)) {
          error = e is StateError ? e.message.toString() : '本机片单保存失败，请重试';
          notifyListeners();
        }
        result.complete(false);
      }
    });
    return result.future;
  }

  Future<String?> create(String name) async {
    final id = 'list-${DateTime.now().microsecondsSinceEpoch}-${_serial++}';
    return await _edit(
          (rows) => [_LocalLibraryList(id, name.trim(), const []), ...rows],
        )
        ? id
        : null;
  }

  Future<bool> rename(String id, String name) => _edit(
    (rows) => [
      for (final l in rows)
        l.id == id ? _LocalLibraryList(l.id, name.trim(), l.items) : l,
    ],
  );
  Future<bool> delete(String id) =>
      _edit((rows) => rows.where((l) => l.id != id).toList());
  Future<bool> membership(String work, Set<String> selected) => _edit(
    (rows) => [
      for (final l in rows)
        l.withItems(
          selected.contains(l.id)
              ? [if (!l.items.contains(work)) work, ...l.items]
              : l.items.where((id) => id != work),
        ),
    ],
  );
  Future<bool> add(String id, Iterable<String> works) => _edit(
    (rows) => [
      for (final l in rows)
        l.id == id
            ? l.withItems(<String>{
                ...works.where((w) => !l.items.contains(w)),
                ...l.items,
              })
            : l,
    ],
  );
  Future<bool> remove(String id, Set<String> works) => _edit(
    (rows) => [
      for (final l in rows)
        l.id == id ? l.withItems(l.items.where((w) => !works.contains(w))) : l,
    ],
  );
  Future<bool> restore(String id, List<String> previous, int expected) => _edit(
    (rows) => [for (final l in rows) l.id == id ? l.withItems(previous) : l],
    expectedRevision: expected,
  );
  @override
  void dispose() {
    _disposed = true;
    _epoch++;
    super.dispose();
  }
}

void _localListMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
Future<String?> _localListName(
  BuildContext context,
  _LocalLibraryLists store, {
  _LocalLibraryList? editing,
}) => showDialog<String>(
  context: context,
  builder: (_) => _LocalNameInput(store: store, editing: editing),
);

class _LocalNameInput extends StatefulWidget {
  const _LocalNameInput({required this.store, this.editing});
  final _LocalLibraryLists store;
  final _LocalLibraryList? editing;
  @override
  State<_LocalNameInput> createState() => _LocalNameInputState();
}

class _LocalNameInputState extends State<_LocalNameInput> {
  late final name = TextEditingController(text: widget.editing?.name ?? '');
  late final token = widget.store.token;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      if (!widget.store.valid(token)) {
        return const AlertDialog(title: Text('片单已变化，请返回'));
      }
      final text = name.text.trim();
      final duplicate = widget.store.lists.any(
        (l) => l.id != widget.editing?.id && l.name == text,
      );
      return AlertDialog(
        title: Text(widget.editing == null ? '新建本机片单' : '重命名本机片单'),
        content: TextField(
          key: const Key('local-list-name'),
          controller: name,
          maxLength: 64,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: '片单名称',
            errorText: duplicate ? '同组已有同名片单' : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: text.isEmpty || duplicate
                ? null
                : () => Navigator.pop(context, text),
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
}

Future<void> _showLocalMembership(
  BuildContext context,
  _LocalLibraryLists store,
  String work,
) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _LocalMembership(store: store, work: work),
  );
}

class _LocalMembership extends StatefulWidget {
  const _LocalMembership({required this.store, required this.work});
  final _LocalLibraryLists store;
  final String work;
  @override
  State<_LocalMembership> createState() => _LocalMembershipState();
}

class _LocalMembershipState extends State<_LocalMembership> {
  late final token = widget.store.token;
  late final initial = widget.store.lists
      .where((l) => l.items.contains(widget.work))
      .map((l) => l.id)
      .toSet();
  late final selected = {...initial};
  bool saving = false;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store, valid = store.valid(token);
      if (!valid) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Text('片单已变化，请返回'),
        );
      }
      final changes = {
        ...initial,
        ...selected,
      }.where((id) => initial.contains(id) != selected.contains(id)).length;
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .65,
        child: Column(
          children: [
            const ListTile(
              title: Text('加入本机片单'),
              subtitle: Text('仅此设备可见，不会同步到房间'),
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: const Text('新建本机片单'),
              onTap: saving
                  ? null
                  : () async {
                      final name = await _localListName(context, store);
                      if (name == null || !store.valid(token)) return;
                      final id = await store.create(name);
                      if (!mounted || !context.mounted || !store.valid(token)) {
                        return;
                      }
                      if (id != null) {
                        setState(() => selected.add(id));
                      } else {
                        _localListMessage(context, store.error);
                      }
                    },
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final l in store.lists)
                    CheckboxListTile(
                      key: ValueKey('local-membership-${l.id}'),
                      title: Text(l.name),
                      value: selected.contains(l.id),
                      subtitle: Text(
                        initial.contains(l.id)
                            ? selected.contains(l.id)
                                  ? '已加入'
                                  : '待移除'
                            : '${l.items.length} 部',
                      ),
                      onChanged: saving
                          ? null
                          : (v) => setState(() {
                              if (v == true) {
                                selected.add(l.id);
                              } else {
                                selected.remove(l.id);
                              }
                            }),
                    ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: changes == 0 || saving
                        ? null
                        : () async {
                            setState(() => saving = true);
                            final ok = await store.membership(
                              widget.work,
                              selected,
                            );
                            if (!context.mounted || !store.valid(token)) return;
                            if (ok) {
                              Navigator.pop(context);
                            } else {
                              setState(() => saving = false);
                              _localListMessage(context, store.error);
                            }
                          },
                    child: Text(saving ? '正在保存…' : '确认更改 $changes 个片单'),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

typedef _LocalGroups = List<SeriesGroup> Function();

class _LocalListsHome extends StatefulWidget {
  const _LocalListsHome({
    required this.store,
    required this.groups,
    required this.onOpen,
  });
  final _LocalLibraryLists store;
  final _LocalGroups groups;
  final ValueChanged<SeriesGroup> onOpen;
  @override
  State<_LocalListsHome> createState() => _LocalListsHomeState();
}

class _LocalListsHomeState extends State<_LocalListsHome> {
  late int token = widget.store.token;
  Future<void> _create() async {
    final name = await _localListName(context, widget.store);
    if (name == null || !mounted || !widget.store.valid(token)) return;
    if (await widget.store.create(name) == null && mounted) {
      _localListMessage(context, widget.store.error);
    }
  }

  Future<void> _menu(_LocalLibraryList list, String action) async {
    final store = widget.store;
    if (action == 'rename') {
      final name = await _localListName(context, store, editing: list);
      if (name == null || !store.valid(token)) return;
      if (!await store.rename(list.id, name) && mounted) {
        _localListMessage(context, store.error);
      }
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text('删除「${list.name}」？'),
          content: const Text('只删除本机片单，保留片库作品、收藏和观看进度。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('删除片单'),
            ),
          ],
        ),
      );
      if (ok != true || !store.valid(token)) return;
      if (!await store.delete(list.id) && mounted) {
        _localListMessage(context, store.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store, valid = store.valid(token);
      final groups = {for (final g in widget.groups()) g.meta.id: g};
      return Scaffold(
        appBar: AppBar(
          title: const Text('本机片单'),
          actions: [
            IconButton(
              tooltip: '新建本机片单',
              onPressed: valid ? _create : null,
              icon: const Icon(Icons.add),
            ),
          ],
        ),
        body: !valid
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(store.error.isNotEmpty ? store.error : '片单已变化，请返回'),
                    if (store.token == token &&
                        !store.ready &&
                        store.error.isNotEmpty)
                      TextButton(
                        onPressed: () {
                          store.retry();
                          setState(() => token = store.token);
                        },
                        child: const Text('重试'),
                      ),
                  ],
                ),
              )
            : store.lists.isEmpty
            ? const Center(child: Text('还没有本机片单，点右上角新建'))
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 32),
                itemCount: store.lists.length,
                itemBuilder: (_, i) {
                  final list = store.lists[i],
                      cover = list.items.isEmpty
                          ? null
                          : groups[list.items.first];
                  return ListTile(
                    key: ValueKey('local-list-${list.id}'),
                    leading: SizedBox(
                      width: 64,
                      height: 44,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: cover == null
                            ? const ColoredBox(
                                color: Color(0xff38395e),
                                child: Icon(
                                  Icons.video_library_outlined,
                                  color: Colors.white70,
                                ),
                              )
                            : _Poster(
                                url: cover.meta.posterUrl,
                                fallbackText: cover.meta.title,
                              ),
                      ),
                    ),
                    title: Text(list.name),
                    subtitle: Text('${list.items.length} 部 · 仅此设备'),
                    trailing: PopupMenuButton<String>(
                      tooltip: '管理本机片单',
                      onSelected: (v) => _menu(list, v),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: 'rename', child: Text('重命名')),
                        PopupMenuItem(value: 'delete', child: Text('删除片单')),
                      ],
                    ),
                    onTap: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => _LocalListDetail(
                          store: store,
                          listId: list.id,
                          groups: widget.groups,
                          onOpen: widget.onOpen,
                        ),
                      ),
                    ),
                  );
                },
              ),
      );
    },
  );
}

class _LocalListDetail extends StatefulWidget {
  const _LocalListDetail({
    required this.store,
    required this.listId,
    required this.groups,
    required this.onOpen,
  });
  final _LocalLibraryLists store;
  final String listId;
  final _LocalGroups groups;
  final ValueChanged<SeriesGroup> onOpen;
  @override
  State<_LocalListDetail> createState() => _LocalListDetailState();
}

class _LocalListDetailState extends State<_LocalListDetail> {
  late final token = widget.store.token;
  bool managing = false, saving = false;
  final selected = <String>{};
  Future<void> _remove() async {
    final store = widget.store,
        previous = List<String>.of(widget.store.find(widget.listId)!.items);
    setState(() => saving = true);
    final ok = await store.remove(widget.listId, selected);
    if (!mounted || !store.valid(token)) return;
    final revision = store.revision;
    setState(() {
      saving = false;
      if (ok) {
        managing = false;
        selected.clear();
      }
    });
    if (!ok) {
      _localListMessage(context, store.error);
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: const Text('已移出本机片单'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () async {
            if (!mounted || !store.valid(token)) return;
            if (!await store.restore(widget.listId, previous, revision) &&
                mounted) {
              _localListMessage(context, '片单已变化，未覆盖后续操作');
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store,
          list = store.find(widget.listId),
          valid = store.valid(token) && list != null;
      if (!valid) {
        return Scaffold(
          appBar: AppBar(title: const Text('本机片单')),
          body: const Center(child: Text('片单已变化，请返回')),
        );
      }
      final groups = {for (final g in widget.groups()) g.meta.id: g};
      return Scaffold(
        appBar: AppBar(
          title: Text(managing ? '已选 ${selected.length} 部' : list.name),
          actions: [
            if (managing) ...[
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                        if (selected.containsAll(list.items)) {
                          selected.clear();
                        } else {
                          selected.addAll(list.items);
                        }
                      }),
                child: Text(selected.containsAll(list.items) ? '取消全选' : '全选'),
              ),
              TextButton(
                onPressed: saving || selected.isEmpty ? null : _remove,
                child: const Text('移出'),
              ),
              TextButton(
                onPressed: saving
                    ? null
                    : () => setState(() {
                        managing = false;
                        selected.clear();
                      }),
                child: const Text('取消'),
              ),
            ] else
              PopupMenuButton<String>(
                tooltip: '本机片单更多',
                onSelected: (action) {
                  if (action == 'add') {
                    Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => _LocalListAdd(
                          store: store,
                          listId: list.id,
                          groups: widget.groups,
                        ),
                      ),
                    );
                  } else {
                    setState(() => managing = true);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'add', child: Text('添加影片')),
                  PopupMenuItem(
                    value: 'remove',
                    enabled: list.items.isNotEmpty,
                    child: const Text('移出影片'),
                  ),
                ],
              ),
          ],
        ),
        body: list.items.isEmpty
            ? const Center(child: Text('片单为空，从右上角更多添加影片'))
            : _LocalFilmsGrid(
                ids: list.items,
                groups: groups,
                managing: managing,
                selected: selected,
                onTap: (id) {
                  if (saving) return;
                  if (managing) {
                    setState(() {
                      if (!selected.remove(id)) selected.add(id);
                    });
                  } else if (groups[id] != null) {
                    widget.onOpen(groups[id]!);
                  } else {
                    _localListMessage(context, '作品已不在本机片库，可在管理中移出');
                  }
                },
                onHold: (id) {
                  if (saving) return;
                  setState(() {
                    managing = true;
                    selected.add(id);
                  });
                },
              ),
      );
    },
  );
}

class _LocalListAdd extends StatefulWidget {
  const _LocalListAdd({
    required this.store,
    required this.listId,
    required this.groups,
  });
  final _LocalLibraryLists store;
  final String listId;
  final _LocalGroups groups;
  @override
  State<_LocalListAdd> createState() => _LocalListAddState();
}

class _LocalListAddState extends State<_LocalListAdd> {
  late final token = widget.store.token;
  final search = TextEditingController(), selected = <String>{};
  String query = '';
  bool saving = false;
  @override
  void initState() {
    super.initState();
    search.addListener(() {
      if (search.value.composing.isCollapsed) {
        setState(() => query = search.text);
      }
    });
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final store = widget.store,
          list = store.find(widget.listId),
          valid = store.valid(token) && list != null;
      if (!valid) {
        return Scaffold(
          appBar: AppBar(title: const Text('添加影片')),
          body: const Center(child: Text('片单已变化，请返回')),
        );
      }
      final groups = {for (final g in widget.groups()) g.meta.id: g};
      final q = TitleQuery(query),
          matches = q.rank(
            groups.values
                .where((g) => q.matches(g.meta.title, g.meta.aliases))
                .toList(),
            (g) => g.meta.title,
          );
      final ids = matches.map((g) => g.meta.id).toList(),
          eligible = matches
              .where((g) => !list.items.contains(g.meta.id))
              .map((g) => g.meta.id)
              .toSet();
      return Scaffold(
        appBar: AppBar(
          title: const Text('添加本机影片'),
          actions: [
            TextButton(
              onPressed: saving || eligible.isEmpty
                  ? null
                  : () => setState(() {
                      if (selected.containsAll(eligible)) {
                        selected.removeAll(eligible);
                      } else {
                        selected.addAll(eligible);
                      }
                    }),
              child: Text(
                eligible.isNotEmpty && selected.containsAll(eligible)
                    ? '取消全选'
                    : '全选',
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: search,
                enabled: !saving,
                decoration: const InputDecoration(hintText: '搜索片名或别名'),
              ),
            ),
            Expanded(
              child: ids.isEmpty
                  ? const Center(child: Text('没有匹配的本机作品'))
                  : _LocalFilmsGrid(
                      ids: ids,
                      groups: groups,
                      managing: true,
                      selected: selected,
                      excluded: list.items.toSet(),
                      onTap: (id) {
                        if (saving || list.items.contains(id)) return;
                        setState(() {
                          if (!selected.remove(id)) selected.add(id);
                        });
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: saving || selected.isEmpty
                        ? null
                        : () async {
                            setState(() => saving = true);
                            final ok = await store.add(list.id, selected);
                            if (!context.mounted || !store.valid(token)) return;
                            if (ok) {
                              Navigator.pop(context);
                            } else {
                              setState(() => saving = false);
                              _localListMessage(context, store.error);
                            }
                          },
                    child: Text(saving ? '正在添加…' : '添加 ${selected.length} 部'),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _LocalFilmsGrid extends StatelessWidget {
  const _LocalFilmsGrid({
    required this.ids,
    required this.groups,
    required this.managing,
    required this.selected,
    required this.onTap,
    this.onHold,
    this.excluded = const {},
  });
  final List<String> ids;
  final Map<String, SeriesGroup> groups;
  final bool managing;
  final Set<String> selected, excluded;
  final ValueChanged<String> onTap;
  final ValueChanged<String>? onHold;
  @override
  Widget build(BuildContext context) => GridView.builder(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: 3,
      crossAxisSpacing: 10,
      mainAxisSpacing: 14,
      mainAxisExtent: MediaQuery.textScalerOf(context).scale(1) > 1.3
          ? 270
          : null,
      childAspectRatio: .56,
    ),
    itemCount: ids.length,
    itemBuilder: (_, i) {
      final id = ids[i],
          g = groups[id],
          picked = selected.contains(id),
          title = g?.meta.title ?? '本机作品已移除';
      return GestureDetector(
        key: ValueKey('local-list-film-$id'),
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(id),
        onLongPress: onHold == null ? null : () => onHold!(id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: picked
                      ? Border.all(color: P.primary, width: 3)
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _Poster(
                        url: g?.meta.posterUrl ?? '',
                        fallbackText: title,
                      ),
                      if (g == null)
                        const ColoredBox(
                          color: Colors.black54,
                          child: Center(
                            child: Text(
                              '作品已移除',
                              style: TextStyle(color: Colors.white),
                            ),
                          ),
                        ),
                      if (managing)
                        Center(
                          child: excluded.contains(id)
                              ? const Chip(label: Text('已加入'))
                              : Icon(
                                  picked
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  color: Colors.white,
                                  size: 30,
                                  shadows: const [
                                    Shadow(color: Colors.black, blurRadius: 4),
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
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: T2.caption,
            ),
            if (g != null)
              Text(
                g.meta.isMovie ? '电影' : '${g.count} 集',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: T2.caption,
              ),
          ],
        ),
      );
    },
  );
}
