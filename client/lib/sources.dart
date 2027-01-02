import 'network_sources/network_favorite_store.dart';
import 'network_sources/network_source_widgets.dart'
    show networkSourceErrorMessage, networkSourceMessage;
import 'network_sources/network_source_group_page.dart';
import 'network_sources/network_source_store.dart';
import 'network_sources/network_source_models.dart';
import 'network_sources/network_source_resolver.dart';
import 'network_sources/network_source_search_page.dart';

import 'dart:convert';

import 'artwork.dart';
import 'kazumi/info/info_page.dart';
import 'local_metadata.dart';
import 'providers.dart';
import 'playback_sheet.dart';

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'auth_service.dart';
import 'room.dart';
import 'library_entry.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'room_drive.dart';
import 'source_list.dart';
import 'theme_pack/theme_pack_manifest.dart';
import 'theme_pack/theme_pack_scope.dart';
import 'theme_pack/theme_pack_widgets.dart';
import 'ui/liquid_glass/controls.dart';
import 'library_work_info.dart';
import 'media_preview.dart';
import 'watch_history.dart';
export 'media_preview.dart';

bool matchesLibraryCategory(int category, {String? pluginType}) {
  if (category == 0) return true;
  final type = switch (pluginType?.trim().toLowerCase()) {
    'movie' || 'film' || '电影' => 1,
    'tv' || 'drama' || 'series' || '剧集' || '电视剧' => 2,
    'anime' || 'animation' || '动漫' || '动画' => 3,
    'documentary' || 'doc' || '纪录片' => 4,
    _ => null,
  };
  return type != null && type == category;
}

List<Map> _files(Room? room) {
  final files = room?.data['files'];
  return files is List ? files.whereType<Map>().toList() : [];
}

List<List<Map>> _movies(List<Map> files) {
  final groups = <Object, List<Map>>{};
  for (final f in files) {
    if (f['isLive'] == true || f['directory'] == true) continue;
    final work = f['work'], episode = f['episodeId'];
    final key = work is String && work.isNotEmpty
        ? ('work', work)
        : episode is String && episode.isNotEmpty
        ? ('episode', episode)
        : Object();
    (groups[key] ??= []).add(f);
  }
  return groups.values.toList();
}

bool _sameJson(Object? a, Object? b) {
  if (a == b) return true;
  if (a is Map && b is Map && a.length == b.length) {
    return a.keys.every((k) => b.containsKey(k) && _sameJson(a[k], b[k]));
  }
  if (a is List && b is List && a.length == b.length) {
    for (var i = 0; i < a.length; i++) {
      if (!_sameJson(a[i], b[i])) return false;
    }
    return true;
  }
  return false;
}

class _LibraryIndex {
  _LibraryIndex(Room room)
    : roomId = room.id,
      generation = room.data['generation'],
      files = room.data['files'],
      groups = _movies(_files(room)) {
    final source = files;
    length = source is List ? source.length : 0;
    for (final (i, group) in groups.indexed) {
      final work = group.first['work'];
      if (work is String) byWork[work] = i;
      for (final file in group) {
        final id = file['id']?.toString();
        if (id != null && id.isNotEmpty) byFile.putIfAbsent(id, () => i);
      }
    }
  }

  final String roomId;
  final Object? generation;
  Object? files;
  late final int length;
  final List<List<Map>> groups;
  final byWork = <String, int>{};
  final byFile = <String, int>{};
  final entries = <List<Map>, (Map, Map?, LibraryEntry)>{};
  final _matches = <LibraryEntry, bool>{};
  String _query = '';

  bool matchesQuery(LibraryEntry entry, String query) {
    if (_query != query) {
      _query = query;
      _matches.clear();
    }
    return _matches.putIfAbsent(entry, () => entry.matches(query));
  }

  bool matches(Room room) {
    // Room.apply shares the immutable files list for playback-only updates.
    // A replacement snapshot may change a middle episode without changing size.
    final next = room.data['files'];
    if (room.id != roomId ||
        room.data['generation'] != generation ||
        (next is List ? next.length : 0) != length ||
        !_sameJson(files, next)) {
      return false;
    }
    files = next;
    return true;
  }

  int? historyIndex(Map row) => row['work'] != null
      ? byWork[row['work']]
      : byFile[row['resourceId']?.toString()];
}

String _name(Map file) =>
    (file['title'] ?? file['originalName'] ?? file['name'] ?? '未命名').toString();
Future<void> _sheet(BuildContext context, String title, List<Widget> rows) =>
    showGlassSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 26),
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 14),
            ...rows,
          ],
        ),
      ),
    );
Future<void> showLive(
  BuildContext context,
  Room? room, {
  required bool preview,
  VoidCallback? openPlayer,
}) async {
  final live = room == null ? <Map>[] : await channels(room);
  if (!context.mounted) return;
  _sheet(context, '直播', [
    if (!preview && room != null && openPlayer != null)
      ListTile(
        leading: const Icon(Icons.live_tv),
        title: const Text('SimpleLive 直播广场'),
        subtitle: const Text('B站 · 虎牙 · 斗鱼 · 抖音'),
        onTap: () {
          Navigator.pop(context);
          openPartyPicker(context, room, openPlayer, live: true);
        },
      ),
    if (preview && room == null)
      const ListTile(
        leading: Icon(Icons.live_tv),
        title: Text('IPTV 示例频道'),
        subtitle: Text('本机预览 · 暂不支持播放'),
      )
    else if (live.isEmpty)
      Text(room == null ? '加入房间后可查看直播频道' : '当前房间暂未开放直播频道'),
    for (final f in live)
      ListTile(
        leading: const Icon(Icons.live_tv),
        title: Text(_name(f)),
        onTap:
            room != null &&
                AuthService.instance.canControl(room) &&
                openPlayer != null
            ? () {
                Navigator.pop(context);
                chooseStream(context, room, f, openPlayer);
              }
            : null,
      ),
  ]);
}

/// Preserve the last rendered catalog across tabs, scoped to one membership.
class LibraryMetadataCache extends ChangeNotifier {
  LibraryMetadataCache({
    SharedPreferences? preferences,
    WatchHistoryStore? watchHistory,
    LocalMetadata? store,
  }) : _preferences = preferences ?? _prepared,
       _store = store ?? LocalMetadata.shared,
       _watchHistory = watchHistory ?? WatchHistoryStore.instance;

  static SharedPreferences? _prepared;
  static Future<void> prepare() async {
    try {
      _prepared = await SharedPreferences.getInstance();
    } catch (_) {
      // The library can still load if preferences are unavailable at startup.
    }
  }

  static const _historyLimit = 30;
  final WatchHistoryStore _watchHistory;
  SharedPreferences? _preferences;
  bool _restoredHistory = false;
  List<Map> _serverHistory = const [];
  List<Map> history = const [];
  String? _scope;
  final LocalMetadata _store;
  _LibraryIndex? _index;
  final _hydrated = <String>{};
  final _lookedUp = <String, String>{};
  Map<String, Map>? _seeds;
  bool _migrated = false;
  final metadata = <String, Map>{};
  final local = <String, Map>{};
  final corrections = <String, Map>{};
  final resolved = <String>{};
  Set<String>? favorites;

  LocalMetadata get store => _store;

  // Use exactly the grid's grouping and order, without mounting a source tab
  // or initiating history, migration or drive requests.
  Iterable<List<Map>> warmupGroups(Room room, String scope) {
    final previous = _index;
    final index = _scope == scope && previous != null && previous.matches(room)
        ? previous
        : _LibraryIndex(room);
    bind(scope, index.byWork.keys.toSet());
    _index = index;
    return index.groups.reversed.take(24);
  }

  Map baseMeta(List<Map> files) {
    final w = files.first['work'];
    return corrections[w]?.isNotEmpty == true
        ? corrections[w]!
        : metadata[w] ?? const {};
  }

  bool accepts(String scope, LibraryEntry entry) {
    if (_scope != scope || _index?.byWork.containsKey(entry.work) != true) {
      return false;
    }
    final base = baseMeta(entry.files);
    return (base.isEmpty && !corrections.containsKey(entry.work)) ||
        LocalMetadata.lookupIdentity(LibraryEntry(entry.files, base)) ==
            LocalMetadata.lookupIdentity(entry);
  }

  void mergeWarmup(String scope, LibraryEntry entry, Map data) {
    final work = entry.work;
    if (work == null || !accepts(scope, entry) || local.containsKey(work)) {
      return;
    }
    local[work] = data;
    _lookedUp[work] = LocalMetadata.lookupIdentity(entry);
    notifyListeners();
  }

  void clear() {
    _scope = null;
    _index = null;
    _hydrated.clear();
    _lookedUp.clear();
    _seeds = null;
    _migrated = false;
    metadata.clear();
    local.clear();
    corrections.clear();
    resolved.clear();
    favorites = null;
    _restoredHistory = false;
    _serverHistory = const [];
    history = const [];
  }

  void bind(String? scope, Set<String> works) {
    if (scope == null || scope != _scope) clear();
    _scope = scope;
    _hydrated.retainAll(works);
    _lookedUp.removeWhere((id, _) => !works.contains(id));
    metadata.removeWhere((id, _) => !works.contains(id));
    corrections.removeWhere((id, _) => !works.contains(id));
    resolved.retainAll(works);
    local.removeWhere((id, _) => !works.contains(id));
    if (scope != null) _restoreHistory(scope);
  }

  static Object? _historyId(Object? id) => switch (id) {
    int() => id,
    String()
        when id.isNotEmpty &&
            id.length <= 160 &&
            !id.contains(RegExp(r'[/\\?&#=]')) &&
            watchDisplayTitle(id, fallback: '') == id =>
      id,
    _ => null,
  };

  static num? _historyNumber(Object? value) =>
      value is num && value.isFinite && value >= 0 ? value : null;

  static int? _updatedMs(Object? value) {
    final number = _historyNumber(value);
    if (number != null && number <= 8640000000000000) {
      return number < 100000000000 ? (number * 1000).round() : number.round();
    }
    return value is String && value.length <= 40
        ? DateTime.tryParse(value)?.millisecondsSinceEpoch
        : null;
  }

  static List<Map> _summaries(Iterable<Map> rows) =>
      rows.map(_summary).nonNulls.take(_historyLimit).toList(growable: false);

  static Map? _summary(Map row) {
    final work = _historyId(row['work']);
    final resource = _historyId(row['resourceId'] ?? row['fileId']);
    final seconds = _historyNumber(row['seconds']);
    if ((work == null && resource == null) || seconds == null) return null;
    final episode = _historyId(row['episodeId']);
    final number = _historyNumber(row['episode']);
    final duration = _historyNumber(row['duration']);
    final updated = _updatedMs(row['updatedAt']);
    return <String, Object>{
      'work': ?work,
      'resourceId': ?resource,
      'episodeId': ?episode,
      'episode': ?number,
      'seconds': seconds,
      'duration': ?duration,
      'updatedAt': ?updated,
    };
  }

  void _restoreHistory(String scope) {
    final prefs = _preferences;
    if (prefs == null || _scope != scope) return;
    if (!_restoredHistory) {
      _restoredHistory = true;
      try {
        final raw = prefs.getString('library.history.$scope');
        final rows = raw == null ? null : jsonDecode(raw);
        if (rows is List) _serverHistory = _summaries(rows.whereType<Map>());
      } catch (_) {
        // A damaged summary must not hide the room catalog.
      }
    }
    _mergeHistory(scope);
  }

  void _mergeHistory(String scope) {
    final prefs = _preferences;
    final entries = prefs == null
        ? const <WatchHistoryEntry>[]
        : _watchHistory.roomEntries(prefs, scope);
    Object? key(Map row) => row['work'] == null
        ? ('file', row['resourceId'])
        : ('work', row['work']);
    final remote = {for (final row in _serverHistory.reversed) key(row): row};
    final recent = <Map>[];
    final seen = <Object?>{};
    for (final entry in entries) {
      final row = _summary({
        'work': entry.media.work,
        'resourceId': entry.media.fileId,
        'episodeId': entry.media.episodeId,
        'episode': entry.media.episodeNumber,
        'seconds': entry.positionMs / 1000,
        'duration': entry.durationMs / 1000,
      });
      if (row == null || !seen.add(key(row))) continue;
      final previous = remote[key(row)];
      final updated = previous?['updatedAt'];
      if (updated is int && updated > entry.watchedAtMs) continue;
      remote.remove(key(row));
      recent.add({...row, if (entry.completed) 'completed': true});
      if (recent.length == _historyLimit) break;
    }
    history = List.unmodifiable(
      [
        ...recent,
        for (final row in _serverHistory)
          if (remote.remove(key(row)) != null) row,
      ].take(_historyLimit),
    );
  }

  bool _setServerHistory(String scope, Iterable<Map> rows) {
    _restoredHistory = true;
    final next = _summaries(rows);
    if (_sameJson(_serverHistory, next)) return false;
    _serverHistory = next;
    _mergeHistory(scope);
    return true;
  }

  Future<void> _persistHistory(String scope) async {
    try {
      final prefs = _preferences ?? await SharedPreferences.getInstance();
      if (_scope != scope) return;
      await prefs.setString(
        'library.history.$scope',
        jsonEncode(_serverHistory),
      );
    } catch (_) {
      // The in-memory history still works if disk is unavailable.
    }
  }
}

class SourceTab extends StatefulWidget {
  SourceTab({
    this.libraryCache,
    this.networkSourceController,
    this.networkSourceResolver,
    this.service,
    this.openPlayer,
    this.activity,
    required this.library,
    required this.preview,
    required this.room,
    required this.openLibrary,
    required this.openSources,
    required this.openRoom,
  }) : super(
         key: ValueKey((
           activity,
           (service ?? AuthService.instance).accountScope,
           room?.data['ownerUsername'],
           room?.data['capabilities']?['libraryActivity'],
           library,
           room?.id,
         )),
       );
  final LibraryMetadataCache? libraryCache;
  final NetworkSourceController? networkSourceController;
  final NetworkSourceResolver? networkSourceResolver;
  final AuthService? service;
  final VoidCallback? openPlayer;
  final String? activity;
  final bool library;
  final PreviewRooms? preview;
  final VoidCallback openSources;
  final VoidCallback openRoom;
  final Room? room;
  final VoidCallback openLibrary;
  @override
  State<SourceTab> createState() => _SourceTabState();
}

class _SourceTabState extends State<SourceTab> {
  MediaRoom get room => widget.preview!.current;
  bool get owner => widget.preview!.owner;
  String active = '夸克网盘';
  PreviewDrive get drive => room.drives[active]!;
  int category = 0;
  bool byYear = false, favoritesOnly = false;
  final searchText = TextEditingController();
  bool review = false, busy = false;
  String query = '', error = '';
  List<Map> results = [];
  Timer? debounce;
  int request = 0;
  late final auth = widget.service ?? AuthService.instance;
  late final networkStore =
      widget.networkSourceController ?? NetworkSourceController.instance;
  late final networkResolver =
      widget.networkSourceResolver ?? NetworkSourceResolver();
  RuleCancelToken? _networkSearchCancel;
  String _networkSnapshot = '';
  String get _networkConfiguration => jsonEncode([
    auth.accountScope,
    widget.room == null ? null : auth.cacheScope(widget.room!),
    widget.room?.data['generation'],
    networkStore.accountGeneration,
    networkStore.groups.map((group) => group.toJson()).toList(),
  ]);

  void _cancelNetworkSearch() {
    _networkSearchCancel?.cancel();
    debounce?.cancel();
    request++;
  }

  void _networkFavoritesChanged() {
    if (mounted) setState(() {});
  }

  void _networkSourcesChanged() {
    if (!mounted) return;
    final snapshot = _networkConfiguration;
    if (_networkSnapshot == snapshot) return;
    _networkSnapshot = snapshot;
    _cancelNetworkSearch();
    results = [];
    busy = false;
    error = '';
    final seq = request;
    // A bind can notify synchronously during initState/didUpdateWidget.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || request != seq) return;
      search(query);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _networkReady = Future.value();
  void _bindNetworkSources() {
    if (widget.preview != null) return;
    final active = auth.room.value;
    final scope = active == null ? null : auth.cacheScope(active);
    if (scope == null || active == null) {
      if (networkStore.accountScope != null) {
        _networkReady = networkStore.bind(null);
      }
      _networkSourcesChanged();
      return;
    }
    _networkSourcesChanged();
    if (!networkStore.isBoundTo(scope, active.id, active.data['generation'])) {
      _networkReady = networkStore.bindRoom(
        cacheScope: scope,
        roomId: active.id,
        roomGeneration: active.data['generation'],
        request: (fields, {write = false}) =>
            auth.networkGroupsRequest(active, fields, write: write),
        canManage: () =>
            auth.cacheScope(active) == scope &&
            auth.canManageDrive &&
            !auth.recovering.value,
      );
    } else {
      // A socket update can arrive while this tab is unmounted. Keep the
      // cached snapshot visible and refresh when the tab is attached again.
      if (networkStore.takeRoomRefreshPending()) {
        unawaited(
          networkStore.refresh(afterPending: true).catchError((Object _) {}),
        );
      }
    }
  }

  void _networkRecoveryChanged() {
    if (auth.recovering.value || auth.room.value == null) return;
    final active = auth.room.value!;
    final scope = auth.cacheScope(active);
    _bindNetworkSources();
    // bindRoom may restore a cached snapshot without fetching. Recovery must
    // still reconcile with the server, even when no room snapshot was sent.
    unawaited(
      _networkReady
          .then((_) {
            if (mounted &&
                !auth.recovering.value &&
                networkStore.isBoundTo(
                  scope,
                  active.id,
                  active.data['generation'],
                )) {
              _refreshNetworkGroups();
            }
          })
          .catchError((Object _) {}),
    );
  }

  void _refreshNetworkGroups() {
    if (!mounted || !networkStore.isRoomBound) return;
    unawaited(
      networkStore.refresh(afterPending: true).catchError((Object _) {}),
    );
  }

  Future<void> _manualRefreshNetworkGroups() async {
    try {
      await networkStore.refresh(afterPending: true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(networkSourceErrorMessage(error))),
        );
      }
    }
  }

  void _openNetworkGroup(NetworkSourceGroup group) {
    if (!mounted ||
        (!networkStore.isBoundTo(
          auth.cacheScope(widget.room!),
          widget.room?.id,
          widget.room?.data['generation'],
        )) ||
        networkStore.isLoading) {
      return;
    }
    final snapshot = widget.room;
    final sourceRoute = ModalRoute.of(context);
    final navigator = Navigator.of(context);
    final generation = networkStore.accountGeneration;
    final account = auth.accountScope;
    bool current() =>
        mounted &&
        account != null &&
        account == auth.accountScope &&
        generation == networkStore.accountGeneration &&
        snapshot != null &&
        auth.cacheScope(snapshot) != null;
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => NetworkSourceGroupPage(
          groupId: group.id,
          controller: networkStore,
          auth: auth,
          room: snapshot,
          isAccountCurrent: current,
          openPlayer: () {
            if (!current()) return;
            navigator.popUntil((route) => route == sourceRoute);
            (widget.openPlayer ?? widget.openRoom)();
          },
        ),
      ),
    );
  }

  Future<void> _createNetworkGroup() async {
    final account = auth.accountScope;
    final generation = networkStore.accountGeneration;
    await _networkReady;
    bool current() =>
        mounted &&
        account != null &&
        account == auth.accountScope &&
        networkStore.isBoundTo(
          auth.cacheScope(widget.room!),
          widget.room?.id,
          widget.room?.data['generation'],
        ) &&
        networkStore.accountGeneration == generation;
    if (!mounted ||
        !current() ||
        !auth.canManageDrive ||
        auth.recovering.value) {
      return;
    }
    final group = await showNetworkSourceGroupNameDialog(
      context,
      controller: networkStore,
      isAccountCurrent: current,
    );
    if (!current() || group == null) return;
    _openNetworkGroup(group);
  }

  bool get demo => sourcePreviewBuild && widget.room == null;
  bool get network => demo
      ? owner && room.rules.isNotEmpty
      : auth.canSearchAnime || auth.canManageDrive || _hasRoomNetworkRules;
  bool get _hasRoomNetworkRules {
    final snapshot = widget.room;
    final scope = snapshot == null ? null : auth.cacheScope(snapshot);
    return scope != null &&
        networkStore.isBoundTo(
          scope,
          snapshot!.id,
          snapshot.data['generation'],
        ) &&
        networkStore.groups.any((group) => group.enabledCount > 0);
  }

  bool browsing = false;
  static const blue = Color(0xff3163ce);
  Color get _muted => Theme.of(context).colorScheme.onSurfaceVariant;
  static const examples = [
    {'title': '葬送的芙莉莲', 'year': '2023'},
    {'title': '夏目友人帐', 'year': '2008'},
  ];
  late final catalog = widget.libraryCache ?? LibraryMetadataCache();
  Map<String, Map> get corrections => catalog.corrections;
  Map<String, Map> get metadata => catalog.metadata;
  bool loadingMetadata = false;
  int libraryRead = 0;
  final _automaticLookups = <String, Map>{};
  void scheduleLookup(LibraryEntry entry) {
    final work = entry.work;
    if (work == null || catalog._scope == null) return;
    final meta = _baseMeta(entry.files);
    if (identical(_automaticLookups[work], meta)) return;
    _automaticLookups[work] = meta;
    final base = LibraryEntry(entry.files, meta);
    if (LocalMetadata.titleOf(base) == null) return;
    if (catalog._lookedUp[work] == LocalMetadata.lookupIdentity(base)) return;
    final read = libraryRead;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && read == libraryRead) {
        unawaited(fetchLocal(entry));
      }
    });
  }

  bool awaitingDetails(LibraryEntry item) =>
      loadingMetadata &&
      item.work != null &&
      item.meta.isEmpty &&
      !catalog.resolved.contains(item.work);

  // Keep the line height without presenting a guessed category as final.
  String caption(LibraryEntry item) =>
      awaitingDetails(item) ? ' ' : item.caption;

  Set<String> get saved => catalog.favorites ?? const <String>{};
  List<Map> get history => catalog.history;
  bool _matchesHistory(LibraryEntry entry, Map row) => row['work'] != null
      ? entry.work == row['work']
      : row['resourceId'] != null &&
            entry.files.any((file) => file['id'] == row['resourceId']);
  Future<void>? loadingFavorites;
  bool savingFavorite = false;
  bool favoriteReadFailed = false;
  bool get hasCatalog {
    final caps = widget.room?.data['capabilities'];
    return caps is Map && caps['libraryActivity'] == true;
  }

  // Keep the original device-local key, including server, account, room and owner.
  Future<void> loadFavorites(String scope) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted ||
          auth.cacheScope(widget.room!) != scope ||
          catalog._scope != scope) {
        return;
      }
      final keys =
          prefs.getStringList('library.local.$scope') ?? const <String>[];
      setState(() {
        catalog.favorites = keys.toSet();
        favoriteReadFailed = false;
      });
    } catch (_) {
      if (mounted && catalog._scope == scope) {
        setState(() => favoriteReadFailed = true);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    _bindNetworkSources();
    networkStore.addListener(_networkSourcesChanged);
    NetworkFavoriteStore.instance.addListener(_networkFavoritesChanged);
    auth.signedIn.addListener(_bindNetworkSources);
    auth.room.addListener(_bindNetworkSources);
    auth.recovering.addListener(_networkRecoveryChanged);
    auth.networkGroupsRevision.addListener(_refreshNetworkGroups);
    favoritesOnly = widget.activity == "我的收藏";
    catalog._watchHistory.addListener(_progressChanged);
    catalog.addListener(_warmupChanged);
    if (widget.library && widget.room != null) {
      readLibrary();
    }
  }

  @override
  void didUpdateWidget(SourceTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindNetworkSources();
    if (!widget.library || widget.room == null) return;
    if (auth.cacheScope(widget.room!) != catalog._scope ||
        catalog._index?.matches(widget.room!) != true) {
      readLibrary();
    }
  }

  late _LibraryIndex _index;

  void _progressChanged() {
    final current = widget.room;
    if (!widget.library || current == null) return;
    final scope = auth.cacheScope(current);
    if (scope == null || catalog._scope != scope) return;
    setState(() => catalog._mergeHistory(scope));
  }

  Future<void> readLibrary() async {
    if (!mounted) return;
    final current = widget.room!;
    final scope = auth.cacheScope(current);
    final previous = catalog._index;
    _index =
        scope != null &&
            catalog._scope == scope &&
            previous != null &&
            previous.matches(current)
        ? previous
        : _LibraryIndex(current);
    final works = _index.byWork.keys.toSet();
    final readId = ++libraryRead;
    _automaticLookups.clear();
    bool valid() =>
        mounted &&
        libraryRead == readId &&
        catalog._scope == scope &&
        auth.cacheScope(current) == scope;
    catalog.bind(scope, works);
    catalog._index = _index;
    final pending = works.difference(catalog._hydrated);
    loadingMetadata = scope != null && pending.isNotEmpty;
    if (scope == null) return;
    if (catalog._preferences == null) {
      unawaited(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          if (!valid()) return;
          setState(() {
            catalog._preferences = prefs;
            catalog._restoreHistory(scope);
          });
        } catch (_) {
          // A cold cache must not block the library.
        }
      }());
    }
    if (hasCatalog) unawaited(_readHistory(current, scope, valid));
    final store = catalog._store;
    if (catalog.favorites == null) loadingFavorites = loadFavorites(scope);
    if (pending.isNotEmpty) {
      await _hydrate(scope, pending, valid);
      if (!valid()) return;
    }
    // A tab switch can interrupt the one-time server migration after local
    // hydration. Resume that request without repeating local reads.
    final missing = catalog._migrated
        ? <String>{}
        : works.difference(metadata.keys.toSet());
    if (!hasCatalog || missing.isEmpty) {
      if (loadingMetadata) {
        setState(() {
          loadingMetadata = false;
          catalog.resolved.addAll(works);
        });
      }
      return;
    }
    final migrated = <String, Map>{};
    final cursors = <String>{};
    final seen = <String>{};
    String? after;
    try {
      do {
        final result = await auth.libraryRequest(current, {
          'op': 'search',
          'after': ?after,
        });
        if (!valid()) return;
        final items = (result['items'] as List).whereType<Map>();
        setState(() {
          for (final m in items) {
            final id = m['uid'];
            if (id is String && works.contains(id)) {
              if (missing.contains(id)) {
                metadata[id] = m;
                migrated[id] = m;
              }
              seen.add(id);
            }
          }
        });
        after = result['next'] as String?;
      } while (after != null && cursors.add(after));
      if (after == null && valid()) {
        for (final id in missing.difference(seen)) {
          migrated[id] = const {};
        }
        await store.seed(scope, migrated);
        if (valid()) {
          catalog._migrated = true;
          catalog._seeds = {...?catalog._seeds, ...migrated};
        }
      }
    } catch (_) {
      // The room snapshot remains available when enrichment is offline.
    } finally {
      if (valid()) {
        setState(() {
          loadingMetadata = false;
          catalog.resolved.addAll(works);
        });
      }
    }
  }

  Future<void> _hydrate(
    String scope,
    Set<String> pending,
    bool Function() valid,
  ) async {
    final store = catalog._store;
    if (catalog._seeds == null) {
      try {
        final migrated = await store.migrated(scope);
        final seeds = await store.seeds(scope);
        if (!valid()) return;
        catalog._migrated = migrated;
        catalog._seeds = seeds;
      } catch (_) {
        /* The catalog remains usable without a database. */
      }
    }
    if (!valid()) return;
    final seeds = catalog._seeds;
    for (final w in pending) {
      if (seeds?[w] case final seed?) metadata.putIfAbsent(w, () => seed);
    }
    var matchesRead = false;
    try {
      final prefs =
          catalog._preferences ?? await SharedPreferences.getInstance();
      if (!valid()) return;
      for (final w in pending) {
        final raw = prefs.getString('match.$scope.$w');
        corrections.remove(w);
        if (raw == null) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) corrections[w] = decoded;
        } on FormatException {
          // A damaged correction should not hide the remaining works.
        }
      }
      matchesRead = true;
      setState(() {});
    } catch (_) {
      /* Catalog access does not depend on local storage. */
    }
    if (!valid()) return;
    try {
      final entries = pending.map(
        (w) => baseEntry(_index.groups[_index.byWork[w]!]),
      );
      // snapshot queries every row in the scope. Use indexed single-work
      // reads for additions to a catalog that has already been hydrated.
      final snapshot = <String, Map>{};
      if (catalog._hydrated.isEmpty) {
        snapshot.addAll(await store.snapshot(scope, entries));
      } else {
        for (final entry in entries) {
          final data = await store.cached(scope, entry);
          if (!valid()) return;
          if (data != null) snapshot[entry.work!] = data;
        }
      }
      if (!valid()) return;
      for (final row in snapshot.entries) {
        catalog.local.putIfAbsent(row.key, () => row.value);
      }
      if (matchesRead && seeds != null) catalog._hydrated.addAll(pending);
    } catch (_) {
      /* A cold cache must not block the library. */
    }
  }

  Future<void> _readHistory(
    Room room,
    String scope,
    bool Function() valid,
  ) async {
    try {
      final result = await auth.libraryRequest(room, {
        'op': 'history',
        'scope': 'personal',
      });
      final rows = result['items'];
      if (!valid() || rows is! List) return;
      if (!catalog._setServerHistory(scope, rows.whereType<Map>())) return;
      setState(() {});
      await catalog._persistHistory(scope);
    } catch (_) {
      // Keep showing the last local snapshot when the server is unavailable.
    }
  }

  Future<bool> toggleSaved(LibraryEntry item, String scope) async {
    final previous = saved.contains(item.key);
    bool current() =>
        mounted &&
        catalog._scope == scope &&
        auth.cacheScope(widget.room!) == scope;
    if (!current() || savingFavorite) return previous;
    savingFavorite = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!current()) return previous;
      final key = 'library.local.$scope';
      final keys = (prefs.getStringList(key) ?? const <String>[]).toSet();
      if (previous) {
        keys.remove(item.key);
      } else {
        keys.add(item.key);
      }
      try {
        if (!await prefs.setStringList(key, keys.toList())) {
          throw StateError('保存失败');
        }
      } catch (_) {
        // SharedPreferences updates its memory copy before the disk write.
        await prefs.reload();
        rethrow;
      }
      if (current()) setState(() => catalog.favorites = keys);
      return !previous;
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('本机收藏未保存，请重试')));
      }
      return previous;
    } finally {
      savingFavorite = false;
    }
  }

  Map _baseMeta(List<Map> files) => catalog.baseMeta(files);

  LibraryEntry baseEntry(List<Map> files) =>
      LibraryEntry(files, _baseMeta(files));

  LibraryEntry displayEntry(List<Map> files) {
    final base = _baseMeta(files);
    final local = catalog.local[files.first['work']];
    final cached = _index.entries[files];
    if (cached != null &&
        identical(cached.$1, base) &&
        identical(cached.$2, local)) {
      return cached.$3;
    }
    final merged = {...base, ...?local};
    // Older manual corrections can be displayed before local details arrive.
    if (local == null && base['doubanId'] != null && base['title'] is String) {
      final original = LibraryEntry(
        files,
        metadata[files.first['work']] ?? base,
      );
      merged['title'] = LocalMetadata.displayTitle(original, base['title']);
    }
    for (final slot in ['poster', 'backdrop']) {
      final original = base[slot];
      if (original != null && original.toString().isNotEmpty) {
        merged['fallback${slot[0].toUpperCase()}${slot.substring(1)}'] =
            original;
      }
    }
    final entry = LibraryEntry(files, merged);
    if (cached != null) _index._matches.remove(cached.$3);
    _index.entries[files] = (base, local, entry);
    return entry;
  }

  Timer? _localUpdate;
  void _applyLocal(String work, Map data) {
    if (_sameJson(catalog.local[work], data)) return;
    catalog.local[work] = data;
    _warmupChanged();
  }

  void _warmupChanged() {
    if (!widget.library) return;
    _localUpdate ??= Timer(const Duration(milliseconds: 80), () {
      _localUpdate = null;
      if (mounted) setState(() {});
    });
  }

  Future<Map?> fetchLocal(LibraryEntry entry, {bool force = false}) async {
    final r = widget.room!;
    final scope = auth.cacheScope(r);
    final work = entry.work;
    if (scope == null || work == null) return null;
    final base = baseEntry(entry.files);
    final read = libraryRead;
    bool valid() =>
        mounted &&
        libraryRead == read &&
        auth.cacheScope(r) == scope &&
        catalog._scope == scope &&
        identical(_baseMeta(entry.files), base.meta);
    final store = catalog._store;
    try {
      if (catalog.local[work] == null && !catalog._hydrated.contains(work)) {
        final disk = await store.cached(scope, base);
        if (!valid()) return null;
        if (disk != null && catalog.local[work] == null) {
          _applyLocal(work, disk);
        }
      }
      final data = await store.resolve(
        scope,
        base,
        force: force,
        current: valid,
      );
      if (valid() && data != null) {
        catalog._lookedUp[work] = LocalMetadata.lookupIdentity(base);
        _applyLocal(work, data);
      }
      return valid() ? data : null;
    } catch (_) {
      if (force) rethrow;
      return null;
    }
  }

  Future<void> correct(LibraryEntry item) async {
    final r = widget.room!, scope = auth.cacheScope(r);
    if (scope == null) return;
    try {
      final query = await showWorkMatchSearch(context);
      if (query == null || !mounted || query.trim().isEmpty) return;
      final results = await LocalMetadata.shared.provider.search(
        query,
        LocalMetadata.kind(item),
      );
      if (!mounted || auth.cacheScope(r) != scope) return;
      final selection = await showGlassSheet<Map>(
        context: context,
        builder: (c) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(
                title: Text('选择作品'),
                subtitle: Text('只更改本机展示，不移动房间文件或观看记录'),
              ),
              for (final m in results)
                ListTile(
                  title: Text(m['title']),
                  subtitle: Text([m['year'], '豆瓣'].join(' · ')),
                  onTap: () => Navigator.pop(c, m),
                ),
              ListTile(
                title: const Text('恢复房间匹配'),
                onTap: () => Navigator.pop(c, {}),
              ),
            ],
          ),
        ),
      );
      if (!mounted || selection == null || auth.cacheScope(r) != scope) return;
      final chosen = {
        ...selection,
        if (selection['title'] case final String title)
          'title': LocalMetadata.displayTitle(item, title),
      };
      final store = await SharedPreferences.getInstance();
      final key = 'match.$scope.${item.key}';
      if (chosen.isEmpty) {
        await store.remove(key);
      } else {
        await store.setString(key, jsonEncode(chosen));
      }
      if (mounted && auth.cacheScope(r) == scope) {
        setState(() {
          corrections[item.key] = chosen;
          catalog.local.remove(item.key);
          catalog._lookedUp.remove(item.key);
        });
        await fetchLocal(item, force: true);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('豆瓣资料暂不可用，请稍后重试')));
      }
    }
  }

  Future<void> openEntry(LibraryEntry item) async {
    if (item.sample != null) {
      detail(item.sample!);
      return;
    }
    final scope = auth.cacheScope(widget.room!);
    if (scope != null && catalog.favorites == null) {
      await (favoriteReadFailed ? loadFavorites(scope) : loadingFavorites);
      if (!mounted ||
          auth.cacheScope(widget.room!) != scope ||
          ModalRoute.of(context)?.isCurrent == false) {
        return;
      }
    }
    final starred = saved.contains(item.key);
    final roomAtOpen = widget.room!;
    bool currentRoom() =>
        mounted &&
        widget.room != null &&
        widget.room!.id == roomAtOpen.id &&
        auth.cacheScope(widget.room!) == scope;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => InfoPage(
          item: item,
          room: roomAtOpen,
          initiallySaved: starred,
          favorite: scope == null || catalog.favorites == null
              ? null
              : () => toggleSaved(item, scope),
          lookup: scope != null && item.work != null
              ? (force) async =>
                    currentRoom() ? await fetchLocal(item, force: force) : null
              : null,
          correct: scope != null && item.work != null
              ? () {
                  if (currentRoom()) correct(item);
                }
              : null,
          playback: (page, entry) => !currentRoom()
              ? const Center(child: Text('房间已变更，请重新选择'))
              : PlaybackSheet(
                  item: entry,
                  room: roomAtOpen,
                  favorite: null,
                  personal: history
                      .where((row) => _matchesHistory(item, row))
                      .firstOrNull,
                  refresh: () {
                    Navigator.pop(page);
                    if (mounted) readLibrary();
                  },
                  onPlay: () {
                    Navigator.pop(page);
                    if (currentRoom()) (widget.openPlayer ?? widget.openRoom)();
                  },
                ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    auth.signedIn.removeListener(_bindNetworkSources);
    auth.room.removeListener(_bindNetworkSources);
    auth.recovering.removeListener(_networkRecoveryChanged);
    auth.networkGroupsRevision.removeListener(_refreshNetworkGroups);
    networkStore.removeListener(_networkSourcesChanged);
    NetworkFavoriteStore.instance.removeListener(_networkFavoritesChanged);
    catalog._watchHistory.removeListener(_progressChanged);
    catalog.removeListener(_warmupChanged);
    _localUpdate?.cancel();
    _cancelNetworkSearch();
    searchText.dispose();
    super.dispose();
  }

  Future<void> online(String text, int seq, RuleCancelToken token) async {
    final snapshot = widget.room!;
    final account = auth.accountScope;
    final scope = auth.cacheScope(snapshot);
    bool current() =>
        mounted &&
        request == seq &&
        !token.isCancelled &&
        scope != null &&
        account == auth.accountScope &&
        auth.cacheScope(snapshot) == scope &&
        widget.room?.id == snapshot.id &&
        widget.room?.data['generation'] == snapshot.data['generation'];
    await _networkReady;
    if (!current()) return;
    final generation = networkStore.accountGeneration;
    bool valid() => current() && generation == networkStore.accountGeneration;
    final groups = _hasRoomNetworkRules
        ? [
            for (final group in networkStore.groups)
              group.copyWith(
                rules: group.enabledRules
                    .where(
                      (rule) => matchesLibraryCategory(
                        category,
                        pluginType: rule.plugin.type,
                      ),
                    )
                    .toList(),
              ),
          ]
        : <NetworkSourceGroup>[];
    final grouped = <Map>[];
    final legacy = <Map>[];
    final hitKeys = <(String, String, String)>{};
    var succeeded = false;
    var failed = false;
    String title(Map row) => _name(row).trim().toLowerCase();
    void publish() {
      if (!valid()) return;
      final titles = grouped.map(title).toSet();
      final seen = <(String, String, String)>{};
      setState(() {
        results = [
          ...grouped,
          for (final row in legacy)
            if (!titles.contains(title(row)) &&
                seen.add((title(row), '${row['source']}', '${row['id']}')))
              row,
        ];
      });
    }

    Future<void> oldSearch(Future<List<Map>> Function() fetch) async {
      try {
        final rows = await fetch();
        if (!valid()) return;
        succeeded = true;
        legacy.addAll(rows);
        publish();
      } catch (_) {
        failed = true;
      }
    }

    await Future.wait([
      for (final group in groups)
        networkResolver
            .searchGroup(
              group,
              text,
              cancelToken: token,
              onRuleDone: (state) {
                if (!valid()) return;
                succeeded = succeeded || state.error == null;
                failed = failed || state.error != null;
                for (final hit in state.hits) {
                  if (!hitKeys.add((hit.groupId, hit.ruleId, hit.detailUrl))) {
                    continue;
                  }
                  grouped.add({
                    'title': hit.title,
                    'source': '${group.name} · ${hit.ruleName}',
                    'networkHit': hit,
                  });
                }
                if (state.hits.isNotEmpty) publish();
              },
            )
            .then<void>((_) {})
            .catchError((Object _) {
              failed = true;
            }),
      if (category == 0 && auth.canManageDrive)
        oldSearch(() => ruleResults(auth, snapshot, text)),
      if ((category == 0 || category == 3) && auth.canSearchAnime)
        oldSearch(
          () async => ((await auth.anime(query: text))['items'] as List)
              .whereType<Map>()
              .toList(),
        ),
    ]);
    if (valid() && grouped.isEmpty && legacy.isEmpty && failed && !succeeded) {
      throw StateError('查询失败');
    }
  }

  void search(String value) {
    _cancelNetworkSearch();
    final seq = request;
    final text = value.trim();
    final token = _networkSearchCancel = RuleCancelToken();
    setState(() {
      query = text;
      results = [];
      error = '';
      // Wait for the cold room bind even before a member's rules arrive.
      busy =
          text.isNotEmpty &&
          !favoritesOnly &&
          (demo
              ? network
              : widget.room != null && auth.cacheScope(widget.room!) != null);
    });
    if (!busy) return;
    debounce = Timer(const Duration(milliseconds: 450), () async {
      bool current() => mounted && request == seq && !token.isCancelled;
      try {
        if (demo) {
          final list = examples
              .where((e) => e['title']!.contains(text))
              .toList();
          if (current()) setState(() => results = list);
        } else {
          await online(text, seq, token);
        }
      } catch (_) {
        if (current() && results.isEmpty) {
          setState(() => error = '查询失败，点此重试');
        }
      } finally {
        if (current()) setState(() => busy = false);
      }
    });
  }

  void _openNetworkHit(NetworkSearchHit hit, {bool favorite = false}) {
    final snapshot = widget.room;
    if (snapshot == null ||
        (!favorite &&
            !results.any((row) => identical(row['networkHit'], hit)))) {
      return;
    }
    final account = auth.accountScope;
    final scope = auth.cacheScope(snapshot);
    final generation = networkStore.accountGeneration;
    bool current() =>
        mounted &&
        account != null &&
        scope != null &&
        auth.accountScope == account &&
        auth.cacheScope(snapshot) == scope &&
        generation == networkStore.accountGeneration &&
        networkStore.isBoundTo(scope, snapshot.id, snapshot.data['generation']);
    if (!current()) return;
    final navigator = Navigator.of(context);
    final sourceRoute = ModalRoute.of(context);
    navigator.push<void>(
      MaterialPageRoute(
        builder: (_) => NetworkSourceEpisodesPage(
          hit: hit,
          controller: networkStore,
          resolver: networkResolver,
          auth: auth,
          room: snapshot,
          isAccountCurrent: current,
          openPlayer: () {
            if (!current()) return;
            navigator.popUntil((route) => route == sourceRoute);
            (widget.openPlayer ?? widget.openRoom)();
          },
        ),
      ),
    );
  }

  void _openNetworkFavorite(NetworkFavoriteEntry entry) {
    final favorites = NetworkFavoriteStore.instance;
    if (!favorites.available ||
        !favorites.isBoundTo(auth.accountScope) ||
        !favorites.contains(entry.key)) {
      return;
    }
    final match = entry.resolveRule(networkStore.groups);
    if (match == null) {
      networkSourceMessage(
        context,
        entry.hasDisabledRule(networkStore.groups)
            ? '当前房间已停用片源「${entry.ruleName}」，请先在片源分组中启用'
            : '当前房间未导入片源「${entry.ruleName}」，请先在片源分组中导入',
      );
      return;
    }
    _openNetworkHit(entry.toSearchHit(match.group, match.rule), favorite: true);
  }

  Future<void> episodes(Map item) async {
    if (item['networkHit'] case final NetworkSearchHit hit) {
      _openNetworkHit(hit);
      return;
    }
    if (item['ruleId'] != null) {
      await chooseStream(
        context,
        widget.room!,
        item,
        widget.openPlayer ?? widget.openRoom,
      );
      return;
    }
    _cancelNetworkSearch();
    final seq = request;
    setState(() {
      busy = true;
      error = '';
    });
    try {
      final list = demo
          ? ['第 01 集', '第 02 集', '第 03 集']
          : (await auth.anime(series: item['id'].toString()))['episodes']
                as List;
      if (!mounted || seq != request) return;
      _sheet(context, _name(item), [
        Text(demo ? '分集示例 · 暂不支持播放' : '选择分集搜索已授权片源'),
        if (list.isEmpty) const Text('没有可用分集'),
        for (final e in list)
          ListTile(
            title: Text(e.toString()),
            onTap: demo || !auth.canManageDrive
                ? null
                : () {
                    Navigator.pop(context);
                    searchText.text = [_name(item), e].join(' ');
                    search(searchText.text);
                  },
          ),
      ]);
    } catch (_) {
      if (mounted && seq == request) error = '分集查询失败，点此重新搜索';
    } finally {
      if (mounted && seq == request) setState(() => busy = false);
    }
  }

  Widget label(String t) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 14),
    child: Text(
      t,
      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
    ),
  );
  Widget action(String t, VoidCallback? onTap) => FilledButton(
    style: FilledButton.styleFrom(
      backgroundColor: blue,
      foregroundColor: Colors.white,
      minimumSize: const Size(0, 48),
    ),
    onPressed: onTap,
    child: Text(t),
  );
  Future<void> bind(String name) async {
    final yes = await showGlassDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('体验绑定$name'),
        content: const Text('本机示例仅用于体验选片和匹配流程，不访问真实网盘，不向房间共享文件。关闭应用进程后清空。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('模拟绑定'),
          ),
        ],
      ),
    );
    if (mounted && yes == true) {
      setState(() {
        active = name;
        room.sources.add(name);
        room.drives[name] = PreviewDrive();
        browsing = true;
      });
    }
  }

  void back() {
    setState(() {
      if (review) {
        review = false;
      } else if (drive.path.isNotEmpty) {
        final p = drive.path;
        drive.path = p.substring(0, p.lastIndexOf('/', p.length - 2) + 1);
      } else {
        browsing = false;
      }
    });
  }

  Widget row(String entry) {
    final folder = entry.endsWith('/');
    final group = drive.files
        .where((f) => folder ? f.startsWith(entry) : f == entry)
        .toList();
    final n = group.where(drive.selected.contains).length;
    void toggle() => setState(() => drive.toggle(group));
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 14, right: 6),
      leading: Icon(
        folder ? Icons.folder_rounded : Icons.smart_display_rounded,
        size: 34,
        color: folder ? const Color(0xffffbf49) : blue,
      ),
      title: Text(
        entry.substring(drive.path.length, entry.length - (folder ? 1 : 0)),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(
        folder
            ? '${group.length} 个视频'
            : drive.imported.contains(entry)
            ? '已导入'
            : entry.split('.').last.toUpperCase(),
        style: TextStyle(fontSize: 12, color: _muted),
      ),
      onTap: folder ? () => setState(() => drive.path = entry) : toggle,
      trailing: Checkbox(
        shape: const CircleBorder(),
        tristate: true,
        value: n == 0
            ? false
            : n == group.length
            ? true
            : null,
        onChanged: (_) => toggle(),
      ),
    );
  }

  void resolve(String file) {
    _sheet(context, '确认匹配 · $file', [
      for (final t in ['英雄 · 2002 · 电影', '英雄 · 2019 · 电影'])
        ListTile(
          title: Text(t),
          onTap: () {
            Navigator.pop(context);
            setState(() => drive.matches[file] = t);
          },
        ),
      TextButton(
        onPressed: () {
          Navigator.pop(context);
          setState(() {
            drive.selected.remove(file);
            if (drive.selected.isEmpty) review = false;
          });
        },
        child: const Text('跳过这个文件'),
      ),
    ]);
  }

  Widget picker() {
    final d = drive;
    final missing = d.selected.any((f) => d.title(f).isEmpty);
    final count = d.selected.length;
    return Column(
      children: [
        if (!review)
          box([
            ListTile(
              leading: cloud,
              title: Text(
                active,
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              subtitle: const Text('星辰影库 · 示例'),
              trailing: IconButton(
                tooltip: '网盘管理',
                onPressed: driveOptions,
                icon: const Icon(Icons.more_horiz),
              ),
            ),
          ]),
        Row(
          children: [
            if (review || d.path.isNotEmpty)
              IconButton(
                onPressed: back,
                icon: const Icon(Icons.arrow_back_ios_new, size: 18),
              ),
            Expanded(
              child: Text(
                review
                    ? '确认导入 · ${room.id}'
                    : d.path.isEmpty
                    ? '全部文件'
                    : d.path,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (!review)
              TextButton(
                onPressed: () => setState(() => d.toggle(d.files)),
                child: Text(d.files.every(d.selected.contains) ? '取消全选' : '全选'),
              ),
          ],
        ),
        Expanded(
          child: ListView(
            key: ValueKey((review, d.path)),
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            children: [
              box([
                if (review)
                  for (final file in d.selected)
                    ListTile(
                      title: Text(
                        d.title(file).isEmpty ? '请选择正确的影片' : d.title(file),
                      ),
                      subtitle: Text(file),
                      trailing: file == '英雄.mp4'
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: '移除',
                              icon: const Icon(Icons.close),
                              onPressed: () => setState(() {
                                d.selected.remove(file);
                                if (d.selected.isEmpty) review = false;
                              }),
                            ),
                      onTap: file == '英雄.mp4' ? () => resolve(file) : null,
                    )
                else
                  for (final entry in d.entries) row(entry),
              ]),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '示例文件和匹配结果仅保存在本次体验中',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: _muted),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: EdgeInsets.only(
            bottom: 12 + MediaQuery.paddingOf(context).bottom,
            top: 6,
          ),
          child: Row(
            children: [
              Expanded(child: Text('已选 $count 个文件')),
              action(
                !review
                    ? '匹配影片信息'
                    : missing
                    ? '确认「英雄」'
                    : '导入示例片库',
                count == 0
                    ? null
                    : () {
                        if (!review) {
                          setState(() => review = true);
                          return;
                        }
                        if (missing) {
                          resolve('英雄.mp4');
                          return;
                        }
                        room.ingest(active);
                        widget.openLibrary();
                      },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget library({bool compact = false}) {
    final all = demo
        ? room.items.values.map(LibraryEntry.example).toList()
        : _index.groups.map(displayEntry).toList(growable: false);
    LibraryEntry? fromHistory(Map row) {
      final i = demo ? null : _index.historyIndex(row);
      return i == null ? null : all[i];
    }

    if (widget.activity == '观看历史') {
      return ListView(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        children: [
          if (compact) ...[
            _tabHeader(compact: true),
            const SizedBox(height: 12),
          ],
          label('观看历史'),
          if (history.isEmpty) const ListTile(title: Text('当前房间暂无观看记录')),
          for (final h in history)
            if (fromHistory(h) case final item?)
              ListTile(
                title: Text(item.title),
                subtitle: Text('已观看 ${h["seconds"] ?? 0} 秒'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => openEntry(item),
              ),
        ],
      );
    }
    final films = all.reversed
        .where(
          (f) =>
              (query.isEmpty ||
                  (demo ? f.matches(query) : _index.matchesQuery(f, query))) &&
              (category == 0 || f.genre == category) &&
              (!favoritesOnly ||
                  (demo
                      ? room.favorites[owner]!.contains(f.sample!.id)
                      : saved.contains(f.key))),
        )
        .toList();
    final favoriteStore = NetworkFavoriteStore.instance;
    final networkFavorites =
        favoritesOnly &&
            !demo &&
            favoriteStore.available &&
            favoriteStore.isBoundTo(auth.accountScope)
        ? favoriteStore
              .search(query)
              .where(
                (entry) => matchesLibraryCategory(
                  category,
                  pluginType:
                      entry
                          .resolveRule(networkStore.groups)
                          ?.rule
                          .plugin
                          .type ??
                      entry.ruleType,
                ),
              )
              .toList()
        : <NetworkFavoriteEntry>[];
    final playback = widget.room?.playback;
    final activeIndex = demo
        ? null
        : _index.byFile[playback?['fileId']?.toString()];
    final active = activeIndex == null ? null : all[activeIndex];
    Map? last;
    LibraryEntry? resume = demo
        ? all.where((f) => f.sample!.id == room.resume).firstOrNull
        : active;
    if (!demo && active == null) {
      for (final row in history) {
        if (row['completed'] == true ||
            row['seconds'] is! num ||
            row['seconds'] <= 0) {
          continue;
        }
        resume = fromHistory(row);
        if (resume != null) {
          last = row;
          break;
        }
      }
    }
    final seconds = active != null
        ? (playback == null ? null : playback['currentTime'])
        : (last == null ? null : last['seconds']);
    final duration = active != null
        ? (playback?['duration'])
        : last?['duration'];
    if (byYear) films.sort((a, b) => b.year.compareTo(a.year));
    final searchBg = ThemePackScope.resolve(context).colors['searchBg'];
    final searchField = TextField(
      controller: searchText,
      onChanged: search,
      maxLength: 64,
      textInputAction: TextInputAction.search,
      decoration: InputDecoration(
        filled: searchBg == null ? null : true,
        fillColor: searchBg,
        counterText: '',
        prefixIcon: const Icon(Icons.search),
        hintText: favoritesOnly
            ? '搜索我的收藏'
            : network
            ? '搜索片库和网络片源'
            : '搜索片库',
      ),
    );
    final resultsView = CustomScrollView(
      key: compact ? null : ValueKey(query),
      scrollCacheExtent: const ScrollCacheExtent.pixels(640),
      slivers: [
        if (compact) ...[
          SliverToBoxAdapter(child: _tabHeader(compact: true)),
          const SliverToBoxAdapter(child: SizedBox(height: 12)),
          SliverToBoxAdapter(child: searchField),
        ],
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              filters(),
              if (category == 0 &&
                  query.isEmpty &&
                  !favoritesOnly &&
                  resume != null)
                hero(
                  resume,
                  seconds is num ? seconds : 0,
                  duration is num ? duration : 0,
                  active == null ? (last?['resourceId']) : null,
                ),
              Row(
                children: [
                  Expanded(
                    child: label(
                      favoritesOnly
                          ? '我的收藏'
                          : query.isNotEmpty
                          ? '房间片库'
                          : byYear
                          ? '按年份排列'
                          : '最近添加',
                    ),
                  ),
                  TextButton(
                    onPressed: () => setState(() => byYear = !byYear),
                    child: Text(byYear ? '最近添加' : '按年份'),
                  ),
                ],
              ),
              if (favoritesOnly && !demo && catalog.favorites == null)
                if (favoriteReadFailed || auth.cacheScope(widget.room!) == null)
                  const ListTile(title: Text('暂时无法读取本机收藏'))
                else
                  const SizedBox.shrink()
              else if (favoritesOnly &&
                  !demo &&
                  films.isEmpty &&
                  networkFavorites.isEmpty)
                box([
                  const ThemePackEmptyIllustration(fallback: SizedBox.shrink()),
                  ListTile(
                    title: Text(
                      query.isNotEmpty || category != 0
                          ? '没有匹配的收藏'
                          : '当前房间还没有可显示的收藏',
                    ),
                    subtitle: const Text('在影片详情页或网络剧集选集/播放页点击爱心，收藏仅保存在本机。'),
                  ),
                ])
              else if (films.isEmpty && networkFavorites.isEmpty)
                box([
                  const ThemePackEmptyIllustration(fallback: SizedBox.shrink()),
                  ListTile(
                    title: Text(
                      favoritesOnly
                          ? '还没有收藏'
                          : all.isEmpty
                          ? '房间片库还是空的'
                          : '没有匹配的影片',
                    ),
                    subtitle: TextButton(
                      onPressed: widget.openSources,
                      child: const Text('前往片源'),
                    ),
                  ),
                ]),
            ],
          ),
        ),
        if (films.isNotEmpty &&
            (!favoritesOnly || demo || catalog.favorites != null))
          posters(films),
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (networkFavorites.isNotEmpty) ...[
                label('网络剧集'),
                box([
                  for (final entry in networkFavorites)
                    ListTile(
                      key: ValueKey(('network-favorite', entry.key)),
                      leading: const Icon(Icons.movie_outlined),
                      title: Text(entry.title),
                      subtitle: Text('网络 · ${entry.ruleName}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: '取消收藏',
                            icon: const Icon(
                              Icons.favorite_rounded,
                              color: Color(0xffff758b),
                            ),
                            onPressed: () async {
                              final generation = favoriteStore.generation;
                              final saved = await favoriteStore.removeByKey(
                                entry.key,
                              );
                              if (!mounted ||
                                  generation != favoriteStore.generation) {
                                return;
                              }
                              networkSourceMessage(
                                context,
                                saved ? '已取消收藏' : '保存失败，请重试',
                              );
                            },
                          ),
                          const Icon(Icons.chevron_right),
                        ],
                      ),
                      onTap: () => _openNetworkFavorite(entry),
                    ),
                ]),
              ],
              if (network && query.isNotEmpty && !favoritesOnly) ...[
                label(demo ? '网络 · ${room.rules.join(' / ')} 示例' : '网络片源'),
                if (busy) const LinearProgressIndicator(),
                if (error.isNotEmpty)
                  TextButton(
                    onPressed: () => search(query),
                    child: Text(error),
                  ),
                if (!busy && error.isEmpty && results.isEmpty)
                  const Text('未找到相关影片'),
                if (results.isNotEmpty)
                  box([
                    for (final item in results)
                      ListTile(
                        title: Text(_name(item)),
                        subtitle: Text(
                          (item['source'] ?? item['year'] ?? '').toString(),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => episodes(item),
                      ),
                  ]),
              ],
              SizedBox(
                height:
                    40 +
                    MediaQuery.paddingOf(context).bottom +
                    MediaQuery.viewInsetsOf(context).bottom,
              ),
            ],
          ),
        ),
      ],
    );
    if (compact) return resultsView;
    return Column(
      children: [
        searchField,
        Expanded(child: resultsView),
      ],
    );
  }

  Widget _tabTitle(String title) => Text(
    title,
    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 27),
  );

  Widget noRoomState() => LayoutBuilder(
    builder: (context, viewport) {
      final bottom =
          24 +
          MediaQuery.paddingOf(context).bottom +
          MediaQuery.viewInsetsOf(context).bottom;
      return SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottom),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            // Keep a compact minimum content height, then add the dock inset
            // as scrollable space so short landscape views can always reveal
            // the action without placing it under the floating dock.
            minHeight: 320,
          ),
          // The title scrolls as well, leaving room for the action even when
          // the dock and system insets take up most of a short viewport.
          child: IntrinsicHeight(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _tabTitle(widget.library ? '片库' : '片源'),
                const SizedBox(height: 12),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(28, 24, 28, 0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.meeting_room_outlined,
                          size: 48,
                          color: _muted,
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '加入房间后查看房间片源和片库',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '片源、影片和播放状态会随当前房间同步',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: _muted),
                        ),
                        const SizedBox(height: 14),
                        OutlinedButton(
                          onPressed: widget.openRoom,
                          child: const Text('前往房间'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  Widget filters() {
    final colors = Theme.of(context).colorScheme;
    final tokens = ThemePackScope.resolve(context).colors;
    final selected =
        tokens.containsKey('primary') || tokens.containsKey('seed');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          for (final (i, t) in categories.indexed)
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: i == categories.length - 1 ? 0 : 5,
                ),
                child: Material(
                  color: i == category
                      ? (selected ? colors.primary : blue)
                      : tokens['chipBg'] ?? colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () {
                      if (category == i) return;
                      category = i;
                      search(query);
                    },
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 9),
                        child: Text(
                          t,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: i == category
                                ? (selected ? colors.onPrimary : Colors.white)
                                : tokens['chipText'] ?? colors.onSurfaceVariant,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget art(
    LibraryEntry f,
    Widget child, {
    Object? resourceId,
    double radius = 15,
    bool wide = false,
  }) {
    if (f.sample == null) scheduleLookup(f);
    Widget fallbackBuilder(BuildContext context) {
      const scenes = [0, 2, 3, 4, 5, 6, 7, 8, 9, 11, 12, 13];
      final seed = f.title.runes.fold<int>(
        0,
        (h, c) => (31 * h + c) & 0x7fffffff,
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            'assets/media/${scenes[seed % scenes.length]}.jpg',
            fit: BoxFit.cover,
            cacheWidth: 342,
          ),
          _posterTitle(f),
        ],
      );
    }

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (f.sample != null)
            Image.asset(f.sample!.image, fit: BoxFit.cover)
          else if (wide)
            PlaybackArtwork(
              resourceId: resourceId,
              room: widget.room!,
              entry: f,
              fallback: const ColoredBox(color: Color(0xff172D68)),
            )
          else
            Artwork(
              room: widget.room!,
              entry: f,
              slot: 'poster',
              fallback: Builder(builder: fallbackBuilder),
            ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x15082142),
                  Color(0x05082142),
                  Color(0xe2091835),
                ],
              ),
            ),
          ),
          DefaultTextStyle(
            style: DefaultTextStyle.of(context).style
                .copyWith(color: Colors.white, fontSize: 13),
            child: child,
          ),
        ],
      ),
    );
  }

  Widget hero(LibraryEntry f, num seconds, num duration, Object? resourceId) =>
      GestureDetector(
        onTap: () => openEntry(f),
        child: SizedBox(
          height: 166,
          child: art(
            f,
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  pill(demo || seconds > 0 ? '继续观看' : '房间当前影片'),
                  const Spacer(),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          f.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const CircleAvatar(
                        backgroundColor: Colors.white,
                        child: Icon(Icons.play_arrow, color: blue),
                      ),
                    ],
                  ),
                  Text(
                    demo
                        ? (f.sample!.id == 0
                              ? '第 3 集 · 剩余 26 分钟'
                              : '电影 · 剩余 48 分钟')
                        : seconds > 0
                        ? '已观看 ${seconds ~/ 60} 分 ${seconds.toInt() % 60} 秒'
                        : caption(f),
                  ),
                  const SizedBox(height: 10),
                  if (demo || duration > 0)
                    LinearProgressIndicator(
                      value: demo
                          ? room.progress
                          : (seconds / duration).clamp(0.0, 1.0),
                      backgroundColor: Colors.white30,
                      color: const Color(0xff8dc3ff),
                    ),
                ],
              ),
            ),
            radius: 22,
            wide: true,
            resourceId: resourceId,
          ),
        ),
      );
  Widget pill(String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0x99142542),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(text, style: const TextStyle(fontSize: 11)),
  );
  Widget _posterTitle(LibraryEntry f) => Positioned(
    left: 5,
    right: 5,
    bottom: 12,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: ExcludeSemantics(
        child: RichText(
          text: TextSpan(
            text: f.title,
            style: DefaultTextStyle.of(context).style.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 18,
              letterSpacing: 1,
            ),
          ),
        ),
      ),
    ),
  );
  Widget posters(List<LibraryEntry> films) => SliverLayoutBuilder(
    builder: (c, size) {
      final cols = (size.crossAxisExtent / 112).round().clamp(2, 6);
      final w = (size.crossAxisExtent - 10 * (cols - 1)) / cols;
      final extra = MediaQuery.textScalerOf(c).scale(14) * 3.3 + 14;
      return SliverGrid.builder(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: cols,
          crossAxisSpacing: 10,
          mainAxisSpacing: 12,
          mainAxisExtent: w * 1.38 + extra,
        ),
        itemCount: films.length,
        itemBuilder: (context, index) {
          final f = films[index];
          return RepaintBoundary(
            child: SizedBox(
              width: w,
              child: InkWell(
                onTap: () => openEntry(f),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      height: w * 1.38,
                      child: art(
                        f,
                        Stack(
                          children: [
                            if (f.files.length != 1 || !awaitingDetails(f))
                              Positioned(
                                right: 6,
                                top: 6,
                                child: pill(f.badge),
                              ),
                            if (demo) _posterTitle(f),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      f.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    Text(
                      caption(f),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    },
  );
  void detail(Film film) {
    final fav = room.favorites[owner]!;
    _sheet(context, film.title, [
      Text('${film.year} · ${categories[film.genre]} · 示例房间 ${room.id}'),
      TextButton.icon(
        icon: Icon(
          fav.contains(film.id) ? Icons.favorite : Icons.favorite_border,
        ),
        label: Text(fav.contains(film.id) ? '取消收藏' : '收藏'),
        onPressed: () {
          Navigator.pop(context);
          setState(() {
            if (!fav.remove(film.id)) fav.add(film.id);
          });
        },
      ),
      label('选择播放版本'),
      for (final s in film.sources)
        ListTile(
          leading: sourceIcon(s),
          title: Text(s),
          subtitle: Text(s == film.sources.first ? '4K · 原声' : '1080P · 国语'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () {
            Navigator.pop(context);
            setState(() => room.nomination = '${film.title} · $s');
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('已提交到示例房间 ${room.id} 的待选列表')),
            );
          },
        ),
      for (final file in film.files) Text('${file.$1} · ${file.$2}'),
      const SizedBox(height: 14),
      const Text('本机预览仅模拟选片，不播放视频。'),
    ]);
  }

  void driveOptions() {
    _sheet(context, active, [
      ListTile(
        title: Text(drive.subscribed ? '取消订阅' : '订阅电视剧文件夹'),
        subtitle: const Text('模拟订阅状态，不会自动扫描真实网盘'),
        onTap: () {
          Navigator.pop(context);
          setState(() => drive.subscribed = !drive.subscribed);
        },
      ),
      ListTile(
        title: const Text('断开示例'),
        subtitle: const Text('移除此网盘及仅来自该网盘的示例资源'),
        onTap: () {
          Navigator.pop(context);
          setState(() {
            room.drives.remove(active);
            room.sources.remove(active);
            room.items.removeWhere((id, f) {
              f.sources.remove(active);
              f.files.removeWhere((p) => p.$1 == active);
              return f.sources.isEmpty;
            });
            for (final set in room.favorites.values) {
              set.removeWhere((id) => !room.items.containsKey(id));
            }
            if (!room.items.containsKey(room.resume)) room.resume = null;
            room.nomination = null;
            browsing = false;
          });
        },
      ),
    ]);
  }

  void open(String s, {bool resume = false}) {
    if (!owner) {
      widget.openLibrary();
      return;
    }
    if (cloudNames.contains(s)) {
      if (!room.drives.containsKey(s)) {
        bind(s);
        return;
      }
      setState(() {
        active = s;
        browsing = true;
        review = resume;
      });
      return;
    }
    final exists = room.sources.contains(s), on = room.enabled(s);
    _sheet(context, s, [
      Text('仅影响示例房间 ${room.id}'),
      const SizedBox(height: 14),
      action(
        !exists
            ? '添加并启用'
            : on
            ? '停用'
            : '启用',
        () {
          Navigator.pop(context);
          setState(() {
            if (!exists) room.sources.add(s);
            if (on) {
              room.disabled.add(s);
            } else {
              room.disabled.remove(s);
            }
          });
        },
      ),
      if (exists)
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            setState(() {
              room.sources.remove(s);
              room.disabled.remove(s);
            });
          },
          child: const Text('移除示例片源'),
        ),
    ]);
  }

  Future<void> addSource(BuildContext anchor) async {
    const groups = {
      '网盘': cloudNames,
      '网络': ['Kazumi', 'TVBox'],
      '直播': ['IPTV', '地方频道'],
    };
    final choice = await showSourceMenu(
      anchor,
      network: true,
      live: true,
      preview: groups,
      networkGroups: false,
    );
    if (!mounted || choice == null) return;
    final group = const {'drive': '网盘', 'network': '网络', 'live': '直播'}[choice]!;
    await _sheet(context, '选择$group', [
      for (final s in groups[group]!)
        ListTile(
          leading: sourceIcon(s),
          title: Text(s),
          subtitle: Text(
            room.sources.contains(s) ? '已添加 · 管理' : '添加到示例房间 ${room.id}',
          ),
          onTap: () {
            Navigator.pop(context);
            open(s);
          },
        ),
    ]);
  }

  Widget realSources(Room current) => ListenableBuilder(
    listenable: networkStore,
    builder: (_, _) => _realSources(current),
  );

  Widget _realSources(Room current) {
    final files = _files(current);
    void openBili() => openPartyPicker(
      context,
      current,
      widget.openPlayer ?? widget.openRoom,
      live: false,
      serviceOverride: auth,
    );
    void openDouyin() => openDouyinPicker(
      context,
      current,
      widget.openPlayer ?? widget.openRoom,
      serviceOverride: auth,
    );
    void openLive() => showLive(
      context,
      current,
      preview: false,
      openPlayer: widget.openPlayer ?? widget.openRoom,
    );
    final channels = files.where((f) => f['isLive'] == true).length;
    final count = _movies(files).length;
    return ValueListenableBuilder<bool>(
      valueListenable: auth.recovering,
      builder: (context, recovering, _) {
        final manager = auth.canManageDrive && !recovering;
        final rows = [
          ListenableBuilder(
            listenable: auth.biliAuth,
            builder: (_, _) {
              final bili = auth.biliAuth;
              return sourceRow(
                sourceIcon('哔哩哔哩'),
                '哔哩哔哩',
                '本机保存 · ${bili.nickname ?? '扫码解锁原画'} · 链接解析观看',
                bili.isLoggedIn ? '已绑定' : '未登录',
                openBili,
              );
            },
          ),
          ListenableBuilder(
            listenable: auth.douyinAuth,
            builder: (_, _) {
              final douyin = auth.douyinAuth;
              return sourceRow(
                sourceIcon('抖音'),
                '抖音',
                '本机保存 · ${douyin.nickname ?? '登录解锁片源'} · 链接解析观看',
                douyin.isLoggedIn ? '已绑定' : '未登录',
                openDouyin,
              );
            },
          ),
          if (networkStore.isBoundTo(
                auth.cacheScope(current),
                current.id,
                current.data['generation'],
              ) &&
              !networkStore.isLoading)
            for (final group in networkStore.groups)
              sourceRow(
                sourceIcon('Kazumi'),
                group.name,
                '网络片源分组 · ${group.enabledCount}/${group.ruleCount} 个源启用',
                group.ruleCount == 0 ? '待导入' : '${group.ruleCount} 个源',
                () => _openNetworkGroup(group),
              ),
          if (auth.canSearchAnime && !recovering)
            sourceRow(
              sourceIcon('Kazumi'),
              'Kazumi',
              '网络 · 片库搜索',
              '已启用',
              widget.openLibrary,
            ),
          if (channels > 0)
            sourceRow(
              sourceIcon('直播'),
              '直播',
              '直播 · $channels 个频道',
              '已启用',
              () => showLive(
                context,
                current,
                preview: false,
                openPlayer: widget.openPlayer,
              ),
            ),
        ];
        if (manager) {
          return RoomDrive(
            key: ValueKey((auth.isDriveOwner, auth.cacheScope(current))),
            cacheScope: auth.cacheScope(current),
            roomId: current.id,
            owner: auth.isDriveOwner,
            isCurrent: () =>
                auth.cacheScope(current) != null && auth.canManageDrive,
            request: (fields) => auth.driveRequest(current, fields),
            otherSources: rows,
            openLibrary: widget.openLibrary,
            network: true,
            openNetworkGroupCreate: _createNetworkGroup,
            refreshNetworkGroups: _manualRefreshNetworkGroups,
            mounts:
                auth.canControl(current) &&
                    current.data['capabilities']?['sourceV2'] == true
                ? () => browseMount(context, current, widget.openLibrary)
                : null,
            openLive: openLive,
            openBili: openBili,
          );
        }
        return Column(
          children: [
            Row(
              children: [
                const Text(
                  '片源',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 27),
                ),
                const Spacer(),
                if (!recovering)
                  IconButton(
                    tooltip: '刷新网络片源分组',
                    onPressed: _manualRefreshNetworkGroups,
                    icon: const Icon(Icons.refresh),
                  ),
                if (!recovering)
                  addSourceButton((anchor) async {
                    final choice = await showSourceMenu(
                      anchor,
                      network: auth.canManageDrive,
                      live: true,
                      party: true,
                      drive: manager,
                    );
                    if (!context.mounted ||
                        !anchor.mounted ||
                        auth.cacheScope(current) == null) {
                      return;
                    }
                    if (choice == 'bili') {
                      openBili();
                    } else if (choice == 'drive' && auth.canControl(current)) {
                      browseMount(context, current, widget.openLibrary);
                    } else if (choice == 'network') {
                      if (manager) {
                        await _createNetworkGroup();
                      } else if (context.mounted) {
                        networkSourceMessage(context, '需房主或管理员权限');
                      }
                    } else if (choice == 'live') {
                      openLive();
                    }
                  }),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: [
                  sourceList(
                    rows,
                    recovering ? '正在重连' : '成员只读',
                    emptyHint: count == 0 ? '等待房主添加片源' : '已导入的影片可在片库查看',
                  ),
                  if (count > 0)
                    TextButton(
                      onPressed: widget.openLibrary,
                      child: Text('查看房间片库 · $count 部影片'),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget sources() {
    final pending = room.drives.entries.where(
      (e) => e.value.selected.isNotEmpty,
    );
    return ListView(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      children: [
        sourceList(
          [
            for (final s in room.sources)
              sourceRow(
                sourceIcon(s),
                s,
                cloudNames.contains(s)
                    ? (owner
                          ? (room.drives[s]!.subscribed
                                ? '网盘 · 已订阅 1 个文件夹'
                                : '网盘 · 手动导入')
                          : '网盘 · 共享已导入影片')
                    : ['Kazumi', 'TVBox'].contains(s)
                    ? '网络 · 片库搜索'
                    : '直播 · 房间频道',
                cloudNames.contains(s)
                    ? '已绑定'
                    : room.enabled(s)
                    ? '已启用'
                    : '已停用',
                () => open(s),
              ),
          ],
          owner ? '房主管理' : '成员只读',
          emptyHint: owner ? '点击右上角 ＋ 添加' : '等待房主添加片源',
        ),
        if (owner && pending.isNotEmpty) ...[
          label('继续导入'),
          for (final e in pending)
            Card(
              color: const Color(0xfffff6e5),
              elevation: 0,
              child: ListTile(
                leading: const Icon(Icons.schedule, color: Color(0xff995815)),
                title: Text(
                  '${e.key} · ${e.value.selected.length} 项待确认',
                  style: const TextStyle(
                    color: Color(0xff995815),
                    fontSize: 14,
                  ),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(e.key, resume: true),
              ),
            ),
        ],
        const SizedBox(height: 12),
        Text(
          '本机示例 · 只有确认导入的影片才对成员可见。关闭进程后重置。',
          style: TextStyle(color: _muted, fontSize: 12),
        ),
        const SizedBox(height: 50),
      ],
    );
  }

  void switchRoom() {
    final preview = widget.preview!;
    void change(MediaRoom target, bool asOwner) {
      Navigator.pop(context);
      debounce?.cancel();
      request++;
      searchText.clear();
      setState(() {
        preview.current = target;
        preview.owner = asOwner;
        category = 0;
        byYear = false;
        favoritesOnly = false;
        query = '';
        error = '';
        busy = false;
        results = [];
        review = false;
        browsing = false;
      });
    }

    _sheet(context, '切换示例房间', [
      for (final r in preview.rooms)
        ListTile(
          title: Text(r.id),
          subtitle: Text('${r.sources.length} 个片源 · ${r.items.length} 部作品'),
          trailing: room == r ? const Icon(Icons.check, color: blue) : null,
          onTap: () => change(r, owner),
        ),
      const Divider(),
      TextButton(
        onPressed: () => change(room, !owner),
        child: Text(owner ? '切换为成员视角' : '切换为房主视角'),
      ),
      if (room.nomination != null) Text('待选影片 · ${room.nomination}'),
    ]);
  }

  Widget _tabHeader({bool compact = false}) {
    final title = _tabTitle(
      widget.library
          ? '片库'
          : browsing
          ? '选择文件'
          : '片源',
    );
    return Row(
      children: [
        if (browsing)
          IconButton(
            tooltip: '返回片源列表',
            onPressed: () => setState(() {
              review = false;
              browsing = false;
            }),
            icon: const Icon(Icons.arrow_back),
          ),
        // Keep the action visible with large text in a narrow split screen.
        Expanded(
          child: compact
              ? SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: title,
                )
              : title,
        ),
        if ((demo || widget.room != null) && !browsing) ...[
          if (demo)
            IconButton(
              tooltip: '切换示例房间',
              onPressed: switchRoom,
              icon: const Icon(Icons.swap_horiz_rounded),
            ),
          if (widget.library)
            IconButton.filled(
              tooltip: '我的收藏',
              style: IconButton.styleFrom(
                backgroundColor: Theme.of(context)
                    .colorScheme
                    .secondaryContainer,
                foregroundColor: Theme.of(context)
                    .colorScheme
                    .onSecondaryContainer,
              ),
              onPressed: () {
                favoritesOnly = !favoritesOnly;
                category = 0;
                searchText.clear();
                search('');
              },
              icon: Icon(
                favoritesOnly ? Icons.favorite : Icons.favorite_border,
              ),
            )
          else if (owner)
            addSourceButton(addSource),
        ],
      ],
    );
  }

  Widget _libraryPage() => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxHeight >= 420) {
        return Column(
          children: [
            _tabHeader(),
            const SizedBox(height: 12),
            Expanded(
              child: KeyedSubtree(
                key: ValueKey(widget.room?.id),
                child: library(),
              ),
            ),
          ],
        );
      }
      return library(compact: true);
    },
  );

  @override
  Widget build(BuildContext context) => ThemePackBackground(
    slot: widget.library ? ThemeAssetSlot.libraryBg : ThemeAssetSlot.sourceBg,
    child: _content(),
  );

  Widget _content() => PopScope(
    canPop: !browsing,
    onPopInvokedWithResult: (popped, result) {
      if (!popped && browsing) back();
    },
    child: SafeArea(
      bottom: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: !demo && widget.room == null
            ? noRoomState()
            : !widget.library && widget.room != null
            ? realSources(widget.room!)
            : widget.library && widget.room != null
            ? _libraryPage()
            : Column(
                children: [
                  _tabHeader(),
                  const SizedBox(height: 12),
                  Expanded(
                    child: KeyedSubtree(
                      key: ValueKey(demo ? (room.id, owner) : widget.room?.id),
                      child: widget.library
                          ? library()
                          : browsing
                          ? picker()
                          : sources(),
                    ),
                  ),
                ],
              ),
      ),
    ),
  );
}
