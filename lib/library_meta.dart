import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'log.dart';
import 'session.dart';

/// 一个「剧」的元数据。对应 Emby/Kodi 的 series 层。
class SeriesMeta {
  SeriesMeta({
    required this.id,
    required this.title,
    this.year = '',
    this.posterUrl = '',
    this.overview = '',
    this.aliases = const [],
    this.tags = const [],
    this.source = 'quark',
    this.sourceId = '',
    this.kind = 'series',
    this.bookmarked = true,
  });

  /// 稳定 id，由标题+年份生成，用于聚合集数
  final String id;
  String title;
  String year;
  String posterUrl;
  String overview;
  final List<String> aliases;
  List<String> tags;

  /// 片源类型：
  ///   · `quark`   —— 夸克网盘（OpenList），集绑定在 quarkPath 上
  ///   · `hongguo` —— 红果短剧，集绑定在 `hongguo:<seriesId>/<vid>` 上
  ///
  /// 为什么要区分：红果的集不是文件路径，取流要走签名+解密，
  /// 播放前还得先上传到服务器。片库页要按来源显示不同角标，
  /// 点播时也要走不同分支。
  String source;

  /// 红果的 seriesId（夸克片源留空）
  String sourceId;

  /// 内容形态：
  ///   · `series` —— 剧集（默认，分集网格）
  ///   · `movie`  —— 电影（单片，点海报直接播，不弹分集面板）
  ///
  /// 为什么需要：之前电影被当成「只有 1 集的剧」，点进去是一张只有
  /// 一个格子的分集面板，体验很怪（用户反馈「导入电影时很麻烦」）。
  String kind;

  /// 是否手动收藏展示在「片库」主列表。
  ///
  /// 夸克剧默认 true；红果剧从搜索页直接点播试看时以 false 写入索引，
  /// 保证首页「继续看 / 最近看的」与房间 6×9 选集/自动连播正常生效，
  /// 但不堆满片库主列表；用户点「收藏」后升级为 true。
  bool bookmarked;

  bool get isHongguo => source == 'hongguo';
  bool get isMovie => kind == 'movie';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'year': year,
        'posterUrl': posterUrl,
        'overview': overview,
        if (aliases.isNotEmpty) 'aliases': aliases,
        'tags': tags,
        'source': source,
        'sourceId': sourceId,
        'kind': kind,
        'bookmarked': bookmarked,
      };

  factory SeriesMeta.fromJson(Map<String, dynamic> j) => SeriesMeta(
        id: (j['id'] ?? '').toString(),
        title: (j['title'] ?? '').toString(),
        year: (j['year'] ?? '').toString(),
        posterUrl: (j['posterUrl'] ?? '').toString(),
        overview: (j['overview'] ?? '').toString(),
        aliases: j['aliases'] is List
            ? (j['aliases'] as List).whereType<String>().map((v) => v.trim())
                .where((v) => v.isNotEmpty).toSet().toList()
            : const [],
        tags: ((j['tags'] as List?) ?? const [])
            .map((e) => e.toString())
            .toList(),
        source: (j['source'] ?? 'quark').toString(),
        sourceId: (j['sourceId'] ?? '').toString(),
        kind: (j['kind'] ?? 'series').toString(),
        // 兼容老版本无此字段的数据：默认视为已收藏
        bookmarked: j['bookmarked'] != false,
      );
}

/// 一集的元数据，绑定到云盘上的一个具体文件路径。
/// 对应 Emby/Kodi 的 episode 层。
class EpisodeMeta {
  EpisodeMeta({
    required this.seriesId,
    required this.quarkPath,
    this.season = 1,
    this.episode = 0,
    this.title = '',
    this.durationSeconds = 0,
    this.watchedSeconds = 0,
    this.lastWatchedAt = 0,
    this.source = 'quark',
    this.vid = '',
    this.cover = '',
  });

  /// 属于哪个剧
  String seriesId;

  /// 唯一键。
  ///   · 夸克：OpenList 的 path（如 /动画/某番/01.mp4）
  ///   · 红果：`hongguo:<seriesId>/<vid>`
  String quarkPath;

  int season;
  int episode;
  String title;
  int durationSeconds;

  /// 已观看秒数（客户端本地记录，不从服务端同步）
  int watchedSeconds;

  /// 最后一次观看时间戳（毫秒）
  int lastWatchedAt;

  /// 片源类型，和 SeriesMeta.source 一致
  String source;

  /// 红果的分集 vid（夸克片源留空）—— 取流时必需
  String vid;

  /// 单集封面（红果有，夸克通常没有）
  String cover;

  bool get isHongguo => source == 'hongguo';

  /// 观看进度 0.0–1.0
  double get watchProgress {
    if (durationSeconds <= 0) return 0;
    return (watchedSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  /// 是否已看完（进度 ≥ 95%）
  bool get isWatched => watchProgress >= 0.95;

  Map<String, dynamic> toJson() => {
        'seriesId': seriesId,
        'quarkPath': quarkPath,
        'season': season,
        'episode': episode,
        'title': title,
        'durationSeconds': durationSeconds,
        'watchedSeconds': watchedSeconds,
        'lastWatchedAt': lastWatchedAt,
        'source': source,
        'vid': vid,
        'cover': cover,
      };

  factory EpisodeMeta.fromJson(Map<String, dynamic> j) => EpisodeMeta(
        seriesId: (j['seriesId'] ?? '').toString(),
        quarkPath: (j['quarkPath'] ?? '').toString(),
        season: (j['season'] as num?)?.toInt() ?? 1,
        episode: (j['episode'] as num?)?.toInt() ?? 0,
        title: (j['title'] ?? '').toString(),
        durationSeconds: (j['durationSeconds'] as num?)?.toInt() ?? 0,
        watchedSeconds: (j['watchedSeconds'] as num?)?.toInt() ?? 0,
        lastWatchedAt: (j['lastWatchedAt'] as num?)?.toInt() ?? 0,
        source: (j['source'] ?? 'quark').toString(),
        vid: (j['vid'] ?? '').toString(),
        cover: (j['cover'] ?? '').toString(),
      );
}

/// 聚合后的一「剧」，片库海报墙的一项。
class SeriesGroup {
  SeriesGroup({required this.meta, required this.episodes});

  final SeriesMeta meta;
  final List<EpisodeMeta> episodes;

  int get count => episodes.length;

  /// 最新一集（集号最大），用于卡片副标题
  EpisodeMeta? get latest {
    if (episodes.isEmpty) return null;
    var best = episodes.first;
    for (final e in episodes) {
      if (e.season > best.season ||
          (e.season == best.season && e.episode > best.episode)) {
        best = e;
      }
    }
    return best;
  }

  /// 「S01E05」式标签
  String get progressLabel {
    final l = latest;
    if (l == null) return '';
    final s = l.season.toString().padLeft(2, '0');
    final e = l.episode.toString().padLeft(2, '0');
    return 'S${s}E$e';
  }

  /// 按季分组。对照 Kazumi：一部剧有很多季时，用 Tab 分开而不是
  /// 把几百集平铺成一个列表。
  ///
  /// 返回按季号升序的 (季号, 该季所有集) 列表。
  List<({int season, List<EpisodeMeta> episodes})> get bySeason {
    final map = <int, List<EpisodeMeta>>{};
    for (final e in episodes) {
      map.putIfAbsent(e.season, () => []).add(e);
    }
    final keys = map.keys.toList()..sort();
    return [
      for (final k in keys)
        (season: k, episodes: map[k]!..sort((a, b) => a.episode.compareTo(b.episode)))
    ];
  }

  /// 季数（有多少个不同的季）
  int get seasonCount => episodes.map((e) => e.season).toSet().length;

  /// 某一季的已看进度 0.0–1.0
  double seasonProgress(int season) {
    final list = episodes.where((e) => e.season == season).toList();
    if (list.isEmpty) return 0;
    final watched = list.where((e) => e.isWatched).length;
    return watched / list.length;
  }
}

/// 片库元数据仓库：把「云盘文件 ↔ 剧集信息」的绑定持久化到本机。
///
/// 设计取向（对照 Emby/Kodi）：
///   - Emby 靠同目录 .nfo 文件 + 命名规则自动刮削；
///   - 这里没有公网刮削源，所以走「显式绑定」：用户手动把某个云盘文件
///     标成「某剧 第 N 季 第 M 集」，绑定关系存本地 JSON。
///   - 只显示有绑定记录的文件——识别不出来的不进货架，这正是需求里
///     「只显示识别出来的」。
///
/// 存储：应用私有目录 /library_meta.json
class LibraryStore extends ChangeNotifier {
  LibraryStore._() {
    // 把「重载」挂到 session 上，避免两个文件互相 import 成环。
    // 服务端推 library-updated 时 session 会回调这里。
    AppSession.I.libraryReloader = reloadFromServer;
    // 同理：播放页标题要用片库刮削后的剧名，session 通过这个回调反查
    AppSession.I.libraryLookup = (String quarkPath) {
      final hit = findByQuarkPath(quarkPath);
      if (hit == null) return null;
      return (
        seriesTitle: hit.series.meta.title,
        episode: hit.episode.episode,
      );
    };
    // 「我们的记录」页需要海报/seriesKey/整季集列表，但 session.dart 不能
    // 反向 import 本文件（循环依赖），所以同样用回调把详情递出去。
    AppSession.I.libraryDetailLookup = (String quarkPath) {
      final hit = findByQuarkPath(quarkPath);
      if (hit == null) return null;
      final m = hit.series.meta;
      return <String, dynamic>{
        'seriesKey': m.id,
        'seriesTitle': m.title,
        'posterUrl': m.posterUrl,
        'source': m.source,
        'sourceId': m.sourceId,
        'episode': hit.episode.episode,
        'episodes': [
          for (final e in hit.series.episodes)
            {'quarkPath': e.quarkPath, 'name': e.title, 'season': e.season, 'episode': e.episode},
        ],
      };
    };
    // 红果：服务端把 fileId 也记成 remote:<vid>，快照补全时要按 vid
    // 反查片库才知道这是红果的哪一集（不能当夸克路径去换直链）。
    AppSession.I.libraryVidLookup = (String vid) {
      final e = episodeByVid(vid);
      if (e == null) return null;
      return (quarkPath: e.quarkPath, title: e.title);
    };
  }
  static final LibraryStore I = LibraryStore._();

  final Map<String, SeriesMeta> _series = {};
  final Map<String, EpisodeMeta> _episodes = {}; // key = quarkPath
  bool _loaded = false;

  bool get loaded => _loaded;
  int get seriesCount => _series.length;
  int get episodeCount => _episodes.length;

  File? _file;

  Future<File> _metaFile() async {
    if (_file != null) return _file!;
    final dir = await getApplicationSupportDirectory();
    _file = File('${dir.path}/library_meta.json');
    return _file!;
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    // 片库同步开启时才从服务端拉共享片库。
    //
    // 默认关闭（AppSession.librarySyncEnabled=false）：服务端没有
    // library-sync 事件，每次都要等 5 秒超时；而且两个人的片库会
    // 互相覆盖（对方的旧缓存推上服务器后被拉回来冲掉自己的）。
    if (AppSession.I.librarySyncEnabled) {
      if (await _loadFromServer()) {
        await repairHongguoFields();
        return;
      }
    }
    await _loadFromDisk();
    // 老数据修复：2.9.x 收藏的红果剧没有 source/vid 字段，
    // 不修的话片库里认不出来、自动连播也找不到剧。
    await repairHongguoFields();
    Log.i('library',
        '片库加载完成: ${_series.length} 剧 / ${_episodes.length} 集');
  }

  /// 强制从服务端重拉（收到 library-updated 时调用）。
  ///
  /// 注意不能走 load()：那个有 `_loaded` 守卫，只跑一次。
  Future<void> reloadFromServer() async {
    if (!AppSession.I.librarySyncEnabled) return;
    if (await _loadFromServer()) {
      notifyListeners();
    }
  }

  /// 从服务端拉片库。成功返回 true。
  ///
  /// 采用**合并**而不是覆盖：服务端返回的剧/集并入本地，本地多出来的
  /// 一律保留。之前是 `_series.clear(); _episodes.clear();` 再填，
  /// 于是对方手机上没同步到的剧会被直接删掉（用户反馈
  /// 「对象之前缓存的同步到了服务器，把我的片库冲了」）。
  Future<bool> _loadFromServer() async {
    try {
      final resp = await AppSession.I.fetchLibrary();
      if (resp['success'] != true) return false;
      final lib = resp['library'];
      if (lib is! Map) return false;

      var addedS = 0;
      var addedE = 0;
      final seriesList = lib['series'];
      if (seriesList is List) {
        for (final e in seriesList) {
          if (e is! Map) continue;
          final m = SeriesMeta.fromJson(Map<String, dynamic>.from(e));
          if (m.id.isEmpty) continue;
          // 本地已有的不覆盖（本地可能刚刮削过，海报更新）
          if (!_series.containsKey(m.id)) {
            _series[m.id] = m;
            addedS++;
          }
        }
      }
      final epList = lib['episodes'];
      if (epList is List) {
        for (final e in epList) {
          if (e is! Map) continue;
          final m = EpisodeMeta.fromJson(Map<String, dynamic>.from(e));
          if (m.quarkPath.isEmpty) continue;
          if (!_episodes.containsKey(m.quarkPath)) {
            _episodes[m.quarkPath] = m;
            addedE++;
          }
        }
      }
      Log.i('library',
          '服务端片库已合并 +$addedS series / +$addedE episodes'
          '（当前共 ${_series.length} / ${_episodes.length}）');
      // 直接写 map 没走 _save()，缓存要手动失效
      invalidateGroupsCache();
      // 顺手存一份本地副本，断网时还能看
      unawaited(_saveToDisk());
      return true;
    } catch (e) {
      Log.i('library', '服务端片库加载失败，退回本地: $e');
      return false;
    }
  }

  /// 从本地 JSON 加载（离线兜底）
  Future<void> _loadFromDisk() async {
    try {
      final f = await _metaFile();
      if (!await f.exists()) return;
      final raw = await f.readAsString();
      if (raw.trim().isEmpty) return;
      final j = jsonDecode(raw);
      if (j is! Map) return;
      final seriesList = j['series'];
      if (seriesList is List) {
        for (final e in seriesList) {
          final m = SeriesMeta.fromJson(
              Map<String, dynamic>.from(e as Map));
          if (m.id.isNotEmpty) _series[m.id] = m;
        }
      }
      final epList = j['episodes'];
      if (epList is List) {
        for (final e in epList) {
          final m = EpisodeMeta.fromJson(
              Map<String, dynamic>.from(e as Map));
          if (m.quarkPath.isNotEmpty) _episodes[m.quarkPath] = m;
        }
      }
      // 迁移：旧版本导入时把「第九季 台配 029 标题」整串存进了 title。
      // 清洗规则改好之后，老数据不会自动变干净，这里统一重洗一遍。
      final migrated = _migrateEpisodeTitles();
      // 直接从磁盘灌进 map，同样没走 _save()
      invalidateGroupsCache();
      Log.i('library',
          '本地片库已加载 ${_series.length} series / ${_episodes.length} episodes'
          '${migrated > 0 ? "（重洗 $migrated 条集标题）" : ""}');
    } catch (e) {
      Log.i('library', 'load failed: $e');
    }
  }

  /// 批量操作期间抑制逐条推送。
  ///
  /// 为什么需要：`_save()` 每次都会 `_pushToServer()` 把**整份片库**
  /// （1600+ 集，约几百 KB）推给服务端。导入目录时每绑定一集就触发一次，
  /// 于是瞬间发出几百个全量推送——socket 排队塞满、服务端处理不过来，
  /// 全部超时（日志：`push failed: 服务器无响应`），导入卡在中途。
  ///
  /// 批量操作时把它置 true，结束时手动调一次 `flushPush()`。
  bool _suppressPush = false;
  bool _suppressNotify = false;
  int _batchDepth = 0;
  bool _diskDirty = false;

  /// 批量操作期间合并磁盘落盘、UI 通知与服务端推送（支持嵌套调用，500 集导入从 500 次写盘降为 1 次）
  void beginBatch() {
    _batchDepth++;
    _suppressPush = true;
    _suppressNotify = true;
  }

  /// 结束批量：最外层批次结束时一次性落盘、通知一次 UI，并推一次最终结果
  Future<void> endBatch() async {
    if (_batchDepth > 0) _batchDepth--;
    if (_batchDepth > 0) return;
    _suppressPush = false;
    _suppressNotify = false;
    if (_diskDirty) {
      _diskDirty = false;
      await _saveToDisk();
    }
    notifyListeners();
    await _pushToServer();
  }

  Future<void> _save() async {
    // 数据变了，O(1) 索引与 groups() 缓存必须立刻失效
    invalidateGroupsCache();
    // 批量导入期间延迟到 endBatch 一次性序列化落盘，消除 O(N^2) 写放大
    if (_batchDepth > 0) {
      _diskDirty = true;
      return;
    }
    await _saveToDisk();
    if (!_suppressNotify) notifyListeners();
    if (!_suppressPush) unawaited(_pushToServer());
  }

  /// 只写本地 JSON
  Future<void> _saveToDisk() async {
    try {
      final f = await _metaFile();
      await f.parent.create(recursive: true);
      final data = {
        'version': 1,
        'series': _series.values.map((e) => e.toJson()).toList(),
        'episodes': _episodes.values.map((e) => e.toJson()).toList(),
      };
      await f.writeAsString(const JsonEncoder.withIndent('  ').convert(data));
    } catch (e) {
      Log.i('library', 'save disk failed: $e');
    }
  }

  /// 把整份片库推到服务端。
  ///
  /// 数据量很小（几百集约几十 KB），直接整份覆盖最简单，不用做增量同步。
  /// 服务端收到后会广播 library-updated，另一台手机据此刷新。
  Future<void> _pushToServer() async {
    // 只有房主推。其他人只读同步——推上去会把房主那份片库冲掉，
    // 而片库是集数面板和「下一集」的唯一数据源。
    if (!AppSession.I.isRoomOwner) return;
    try {
      final resp = await AppSession.I.pushLibrary(
        series: _series.values.map((e) => e.toJson()).toList(),
        episodes: _episodes.values.map((e) => e.toJson()).toList(),
      );
      if (resp['success'] != true) {
        // 错误信息可能在 error 或 message 里，两个都打出来
        Log.i('library',
            'push failed: ${resp['error'] ?? resp['message']} '
            'code=${resp['code']} resp=$resp');
      }
    } catch (e) {
      Log.i('library', 'push failed: $e');
    }
  }

  // ------------------------------------------------------------
  //  剧
  // ------------------------------------------------------------
  List<SeriesMeta> get allSeries => _series.values.toList()
    ..sort((a, b) => a.title.compareTo(b.title));

  SeriesMeta? seriesById(String id) => _series[id];

  /// 新建或更新一个剧。id 由标题+年份生成，同标题同年的归为同一个剧。
  Future<SeriesMeta> upsertSeries({
    required String title,
    String year = '',
    String posterUrl = '',
    String overview = '',
    List<String> tags = const [],
    String kind = '',
  }) async {
    final id = _seriesId(title, year);
    final existing = _series[id];
    if (existing != null) {
      // 注意：空值不能覆盖已有值。
      // 导入流程里用户可能只填了剧名，如果这里无条件写空串，
      // 之前刮削好的海报/简介就被抹掉了——表现为「海报没刷新」。
      existing.title = title.trim();
      if (year.trim().isNotEmpty) existing.year = year.trim();
      if (posterUrl.trim().isNotEmpty) existing.posterUrl = posterUrl.trim();
      if (overview.trim().isNotEmpty) existing.overview = overview.trim();
      if (tags.isNotEmpty) existing.tags = tags;
      // kind 只有明确传入时才改（避免「导入剧集」把已有 movie 标记抹掉）
      if (kind.trim().isNotEmpty) existing.kind = kind.trim();
      await _save();
      return existing;
    }
    final m = SeriesMeta(
      id: id,
      title: title.trim(),
      year: year.trim(),
      posterUrl: posterUrl.trim(),
      overview: overview.trim(),
      tags: tags,
      kind: kind.trim().isEmpty ? 'series' : kind.trim(),
    );
    _series[id] = m;
    await _save();
    return m;
  }

  static String _seriesId(String title, String year) {
    final t = title.trim().toLowerCase().replaceAll(RegExp(r'\s+'), '_');
    return year.trim().isEmpty ? t : '${t}_${year.trim()}';
  }

  // ============================================================
  //  红果短剧收藏
  // ============================================================
  //
  // 为什么单独一组方法：
  //   红果的剧不是「文件目录」，是 seriesId + 一堆 vid。
  //   quarkPath 那个唯一键装不下，所以用 `hongguo:<sid>/<vid>` 当键，
  //   SeriesMeta.source='hongguo' 标记来源，片库页据此显示角标、
  //   点播时走「取流→解密→上传→切播」那条路。

  /// 收藏（或更新）一部红果剧，并把分集一起写进片库。
  ///
  /// [seriesId] 红果的剧 id
  /// [title] 剧名
  /// [cover] 封面
  /// [abstract] 简介
  /// [episodes] 每项 {vid, episode, title, duration, cover}
  ///
  /// 返回这部剧在片库里的 id。
  Future<String> saveHongguoSeries({
    required String seriesId,
    required String title,
    String cover = '',
    String abstract = '',
    List<Map<String, dynamic>> episodes = const [],
    bool? bookmarked,
  }) async {
    final id = 'hg_$seriesId';
    final existing = _series[id];
    if (existing != null) {
      existing.title = title.trim().isEmpty ? existing.title : title.trim();
      if (cover.trim().isNotEmpty) existing.posterUrl = cover.trim();
      if (abstract.trim().isNotEmpty) existing.overview = abstract.trim();
      existing.source = 'hongguo';
      existing.sourceId = seriesId;
      // 显式收藏时升级为 true；试看点播（false）或房间自动补全（null）保留原收藏状态
      if (bookmarked == true) {
        existing.bookmarked = true;
      }
    } else {
      _series[id] = SeriesMeta(
        id: id,
        title: title.trim().isEmpty ? '红果短剧 $seriesId' : title.trim(),
        posterUrl: cover.trim(),
        overview: abstract.trim(),
        source: 'hongguo',
        sourceId: seriesId,
        bookmarked: bookmarked ?? false,
      );
    }

    // 分集：只增不删，避免用户已有的观看进度被覆盖掉
    for (final e in episodes) {
      final vid = (e['vid'] ?? '').toString().trim();
      if (vid.isEmpty) continue;
      final key = 'hongguo:$seriesId/$vid';
      final ep = (e['episode'] as num?)?.toInt() ?? 0;
      final dur = (e['duration'] as num?)?.toInt() ?? 0;
      final old = _episodes[key];
      if (old != null) {
        if (title.trim().isNotEmpty && old.title.isEmpty) old.title = title.trim();
        if (dur > 0) old.durationSeconds = dur;
        final c = (e['cover'] ?? '').toString();
        if (c.isNotEmpty && old.cover.isEmpty) old.cover = c;
      } else {
        _episodes[key] = EpisodeMeta(
          seriesId: id,
          quarkPath: key,
          season: 1,
          episode: ep,
          title: (e['title'] ?? '').toString(),
          durationSeconds: dur,
          source: 'hongguo',
          vid: vid,
          cover: (e['cover'] ?? '').toString(),
        );
      }
    }

    await _save();
    return id;
  }

  /// 这部剧是否已手动收藏进片库主列表
  bool isHongguoFaved(String seriesId) {
    final m = _series['hg_$seriesId'];
    return m != null && m.bookmarked;
  }

  /// 取消红果收藏：从片库主列表隐藏，但保留元数据索引，
  /// 避免首页「继续看 / 最近看的」和房间选集面板因取消收藏而丢海报或集数。
  Future<void> unbookmarkHongguoSeries(String seriesId) async {
    final m = _series['hg_$seriesId'];
    if (m == null || !m.bookmarked) return;
    m.bookmarked = false;
    await _save();
  }

  /// 彻底删除一部红果剧（连同分集一起删）
  Future<void> removeHongguoSeries(String seriesId) async {
    await removeSeries('hg_$seriesId');
  }

  /// 按 quarkPath 找到对应的集（红果的键是 `hongguo:<sid>/<vid>`）
  EpisodeMeta? episodeByHongguoVid(String seriesId, String vid) =>
      _episodes['hongguo:$seriesId/$vid'];

  /// 按 vid 反查红果集（O(1) 哈希索引查找）
  EpisodeMeta? episodeByVid(String vid) {
    final want = vid.trim();
    if (want.isEmpty) return null;
    _ensureIndex();
    return _byVidIndex[want];
  }

  /// 删除一个剧，连同它的所有集绑定
  Future<void> removeSeries(String id) async {
    _series.remove(id);
    _episodes.removeWhere((_, v) => v.seriesId == id);
    invalidateGroupsCache();
    await _save();
  }

  /// 清空整个片库（只清夸克片源，保留红果收藏）。
  ///
  /// 为什么要保留红果：红果的键是 `hongguo:<sid>/<vid>`，不依赖网盘路径，
  /// 清掉要重新搜索收藏，很麻烦。夸克的是文件路径，路径变了就得重来。
  Future<({int series, int episodes})> clearQuarkLibrary() async {
    final beforeS = _series.length;
    final beforeE = _episodes.length;

    _series.removeWhere((_, m) => !m.isHongguo);
    _episodes.removeWhere((k, v) => !v.quarkPath.startsWith('hongguo:'));
    invalidateGroupsCache();

    final removedS = beforeS - _series.length;
    final removedE = beforeE - _episodes.length;
    Log.i('library',
        '清空夸克片库：删除 $removedS 部 / $removedE 集，保留红果 ${_series.length} 部');
    await _save();
    return (series: removedS, episodes: removedE);
  }

  // ------------------------------------------------------------
  //  集
  // ------------------------------------------------------------
  EpisodeMeta? episodeByPath(String quarkPath) => _episodes[quarkPath];

  /// 按播放路径找那一集，容忍媒体前缀差异。
  ///
  /// 三级回退：原样 O(1) → 去前缀 O(1) → 按文件名唯一匹配 O(1)。
  EpisodeMeta? episodeByPlayPath(String playPath, {String mediaPrefix = ''}) {
    if (playPath.isEmpty) return null;
    final direct = _episodes[playPath];
    if (direct != null) return direct;

    // 去掉播放路径里的媒体前缀
    if (mediaPrefix.isNotEmpty) {
      final marker = '/$mediaPrefix/';
      final idx = playPath.indexOf(marker);
      if (idx > 0) {
        final trimmed =
            playPath.substring(0, idx + 1) + playPath.substring(idx + marker.length);
        final hit = _episodes[trimmed];
        if (hit != null) return hit;
      }
    }

    // 按文件名兜底（O(1) 唯一文件名索引：若存在多条同名则返回 null）
    final slash = playPath.lastIndexOf('/');
    final fn = slash >= 0 ? playPath.substring(slash + 1) : playPath;
    if (fn.isEmpty) return null;
    _ensureIndex();
    return _uniqueEpByFileName[fn];
  }

  /// 把某个云盘文件绑成「某剧 第 N 季 第 M 集」。
  /// 同一个文件重复绑定会覆盖旧记录（一个文件只能属于一集）。
  Future<void> bindEpisode({
    required String quarkPath,
    required String seriesId,
    int season = 1,
    int episode = 0,
    String title = '',
    int durationSeconds = 0,
  }) async {
    _episodes[quarkPath] = EpisodeMeta(
      seriesId: seriesId,
      quarkPath: quarkPath,
      season: season,
      episode: episode,
      title: title.trim(),
      durationSeconds: durationSeconds,
    );
    await _save();
  }

  Future<void> unbindEpisode(String quarkPath) async {
    _episodes.remove(quarkPath);
    await _save();
  }

  /// 记录某集的观看进度（客户端本地，不依赖服务端）。
  /// 播放到 95% 以上自动标为已看完。
  Future<void> markWatched(String quarkPath, {
    int? watchedSeconds,
    int? durationSeconds,
  }) async {
    final e = _episodes[quarkPath];
    if (e == null) return;
    if (watchedSeconds != null) e.watchedSeconds = watchedSeconds;
    if (durationSeconds != null) e.durationSeconds = durationSeconds;
    e.lastWatchedAt = DateTime.now().millisecondsSinceEpoch;
    await _save();
  }

  /// 某剧的"下一集"：第一集未看完的集，按季/集排序。
  /// 用于"继续观看"——不是最后一集，而是第一集没看完的。
  EpisodeMeta? nextToWatch(String seriesId) {
    final eps = episodesOf(seriesId);
    for (final e in eps) {
      if (!e.isWatched) return e;
    }
    return null;
  }

  /// 某剧的"最新观看"：最近看过的那集。
  /// 用于详情页的"继续看"按钮——回到上次停下的地方。
  EpisodeMeta? lastWatched(String seriesId) {
    final eps = episodesOf(seriesId);
    EpisodeMeta? best;
    for (final e in eps) {
      if (e.lastWatchedAt <= 0) continue;
      if (best == null || e.lastWatchedAt > best.lastWatchedAt) {
        best = e;
      }
    }
    return best;
  }

  /// 某剧的观看进度（0.0–1.0）：已看完集数 / 总集数
  double seriesProgress(String seriesId) {
    final eps = episodesOf(seriesId);
    if (eps.isEmpty) return 0;
    final watched = eps.where((e) => e.isWatched).length;
    return watched / eps.length;
  }

  // ------------------------------------------------------------
  //  批量导入
  // ------------------------------------------------------------
  /// 视频扩展名白名单。目录导入时只认这些，其余（字幕/封面/nfo）跳过。
  static const Set<String> videoExts = {
    'mp4', 'mkv', 'avi', 'mov', 'ts', 'flv', 'wmv', 'webm',
    'm4v', 'mpg', 'mpeg', 'rmvb', 'rm', '3gp', 'm2ts', 'vob',
  };

  static bool isVideoFile(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return false;
    final ext = name.substring(dot + 1).toLowerCase();
    return videoExts.contains(ext);
  }

  /// 批量导入一个目录：目录里的每个视频文件都绑成同一部剧的一集。
  ///
  /// - 剧名默认取目录名（已去掉字幕组标记、清晰度噪音）
  /// - 季集号从文件名猜，猜不出就按文件名的自然顺序编号
  /// - 已存在的绑定会被更新（重复导入是幂等的）
  ///
  /// 返回 (导入集数, 剧 id)。
  Future<({int count, String seriesId})> importDirectory({
    required String dirPath,
    required List<String> fileNames,
    String? seriesTitle,
    String year = '',
    String posterUrl = '',
    String overview = '',
    String kind = '',
  }) async {
    final title = (seriesTitle ?? guessSeriesTitle(dirPath)).trim();
    if (title.isEmpty) return (count: 0, seriesId: '');

    // 只留视频文件，按名字自然排序（01, 02, ... 10 而不是 1, 10, 2）
    final vids = fileNames.where(isVideoFile).toList()
      ..sort(_naturalCompare);

    // kind：调用方没指定时自动判断——只有一个视频就是电影。
    // 这样「导入电影」不再被当成只有 1 集的剧（用户反馈的麻烦点）。
    final effKind = kind.trim().isNotEmpty
        ? kind.trim()
        : (vids.length == 1 ? 'movie' : 'series');

    final meta = await upsertSeries(
      title: title,
      year: year,
      posterUrl: posterUrl,
      overview: overview,
      kind: effKind,
    );

    // 目录名（用于取季号）。注意要用**真实文件夹名**，不是用户改过的剧名——
    // 剧名可能是「蜡笔小新」，而文件夹是「S01」，季号在文件夹名里。
    final dirName = dirPath.split('/').where((e) => e.trim().isNotEmpty).isEmpty
        ? ''
        : dirPath.split('/').where((e) => e.trim().isNotEmpty).last;

    // 目录名里的集号范围偏移。
    // `第二季（201-400）` 里的 `001.mp4` 实际是第 201 集，
    // 加上偏移才不会和 `第二季（1-200）` 里的 001 撞号。
    final base = episodeBaseOfDir(dirName);

    // 批量导入期间只写本地，结束后统一推一次。
    // 否则每绑定一集就推一次全量片库，几百次全量推送会把 socket 堵死
    // （日志表现：push failed: 服务器无响应，导入卡在 292 集左右不动）。
    beginBatch();
    var seq = 0;
    try {
      for (final name in vids) {
        seq++;
        final path = '${dirPath.endsWith('/') ? dirPath : '$dirPath/'}$name'
            .replaceAll('//', '/');
        // 季号：目录名优先（S01 / 第一季 / 第十季），目录没写才看文件名。
        final guess = guessEpisode(name, parentDir: dirName);
        final parsed = guess?.episode ?? 0;

        // 集号决策：
        //   ① 文件名解析出了集号 → 直接用（694 就是 694）
        //   ② 解析不出 → 序号 + 目录集号范围偏移
        final int episode;
        if (parsed > 0) {
          episode = parsed;
        } else {
          episode = seq + base - 1;
        }

        await bindEpisode(
          quarkPath: path,
          seriesId: meta.id,
          season: guess?.season ?? 1,
          episode: episode,
          title: _cleanEpisodeTitle(name),
        );
      }
    } finally {
      await endBatch();
    }
    Log.i('library',
        'import "$title" → ${vids.length} 集（目录 $dirName，集号偏移 +${base - 1}）');
    return (count: vids.length, seriesId: meta.id);
  }

  /// 从目录名解析集号范围，返回起始集号（1-based）。
  ///
  /// 场景：用户把一季拆成多个目录
  ///   `第二季（1-200）`   → 文件 001..200，起始 1
  ///   `第二季（201-400）` → 文件 001..200，但真实是 201..400
  /// 如果不管范围，两个目录的文件都从 001 开始，同一季里就会出现
  /// 两个 E001、两个 E002…（用户反馈的「怎么有这么多第一集」）。
  ///
  /// 修法：把目录名里的**起始集号**当作偏移基准，文件自己的集号
  /// 加上 (起始-1)。比如 `201-400` 里的 `001.mp4` → 201。
  ///
  /// 认不出范围就返回 1（不偏移）。
  static int episodeBaseOfDir(String dirName) {
    if (dirName.isEmpty) return 1;
    // 1-200 / 001-499 / 201~400（全角半角括号、连字符都认）
    final m = RegExp(
      r'[（(【\[]?\s*(\d{1,4})\s*[-~－—–至]\s*(\d{1,4})\s*[）)】\]]?',
    ).firstMatch(dirName);
    if (m == null) return 1;
    final start = int.tryParse(m.group(1)!) ?? 1;
    final end = int.tryParse(m.group(2)!) ?? 0;
    // 合理范围校验：起始 ≥1，结束 > 起始，跨度不超过 5000
    if (start < 1 || end <= start || end - start > 5000) return 1;
    return start;
  }

  /// 自然排序：把连续数字当数字比，避免 "10" 排在 "2" 前面
  /// 自然序比较（01, 02, 10 而不是 1, 10, 2）。
  /// 扫描器和导入流程都要用，所以公开。
  static int naturalCompare(String a, String b) => _naturalCompare(a, b);

  static int _naturalCompare(String a, String b) {
    final ra = RegExp(r'(\d+)|(\D+)').allMatches(a).toList();
    final rb = RegExp(r'(\d+)|(\D+)').allMatches(b).toList();
    for (var i = 0; i < ra.length && i < rb.length; i++) {
      final x = ra[i].group(0)!;
      final y = rb[i].group(0)!;
      final nx = int.tryParse(x);
      final ny = int.tryParse(y);
      if (nx != null && ny != null) {
        if (nx != ny) return nx.compareTo(ny);
      } else {
        final c = x.toLowerCase().compareTo(y.toLowerCase());
        if (c != 0) return c;
      }
    }
    return ra.length.compareTo(rb.length);
  }

  /// 从文件名提取干净的集标题。
  ///
  /// 目标是把「第七季 台配 001 用保龄球对决…」压成「用保龄球对决…」：
  /// 左侧已经有 S07E01 徽标，标题里再重复季号/语言/集号纯属噪音。
  ///
  /// 清理顺序很重要：先去掉「第X季」这类季标记，再去语言标记，
  /// 最后去开头残留的纯数字集号——否则数字会被语言标记的替换打散。
  static String cleanEpisodeTitle(String fileName) => _cleanEpisodeTitle(fileName);

  static String _cleanEpisodeTitle(String fileName) {
    var s = fileName;
    // 扩展名
    final dot = s.lastIndexOf('.');
    if (dot > 0) s = s.substring(0, dot);

    // 1. 季标记：第七季 / 第10季 / S07 / Season 7
    s = s.replaceAll(RegExp(r'第\s*[一二三四五六七八九十百\d]{1,3}\s*季'), ' ');
    s = s.replaceAll(RegExp(r'[Ss]eason\s*\d{1,2}'), ' ');
    s = s.replaceAll(RegExp(r'(?<![A-Za-z])[Ss]\d{1,2}(?![Ee\d])'), ' ');

    // 2. 显式集标记：第01集 / 第1话 / S07E01 / EP05 / E05
    s = s.replaceAll(
        RegExp(r'[Ss]\d{1,2}[\s._-]*[Ee][Pp]?\d{1,3}'), ' ');
    s = s.replaceAll(RegExp(r'第\s*\d{1,3}\s*[集话話期]'), ' ');
    s = s.replaceAll(RegExp(r'[Ee][Pp]\s*\d{1,3}'), ' ');

    // 3. 语言/版本标记
    s = s.replaceAll(
        RegExp(r'(台配|国语|國語|日语|日語|粤语|粵語|英语|英語|中字|简繁|簡繁|'
            r'简体|繁体|中配|原声|原聲|双语|雙語|无删减|完整版|高清|超清|蓝光)'),
        ' ');

    // 4. 字幕组标记：[xxx] 【xxx】（xxx）
    s = s.replaceAll(RegExp(r'[\[【（(][^\]】）)]*[\]】）)]'), ' ');

    // 5. 技术参数全清：分辨率、编码、位深、音轨、来源、发布组
    s = s.replaceAll(
        RegExp(
          r'\b('
          r'\d{3,4}[pPiI]'           // 1080p 2160p 720P 480i
          r'|[468][kK]'              // 4K 8K
          r'|[xXhH]\.?26[45]'        // x264 x265 h264 h265
          r'|HEVC|AVC|VP9|AV1'       // 编码
          r'|\d{1,2}[- ]?bit'        // 10-bit 8bit
          r'|FLAC|AAC|AC3|DTS|MP3|OGG|Opus|TrueHD|Atmos'  // 音轨
          r'|AISR'                   // AI 修复标记
          r'|WEB[- ]?DL|WEBRip|BluRay|BDRip|BDRIP|DVDRip|HDTV|REMUX|Remux'
          r'|HDR|SDR|DV|DoVi'        // 动态范围
          r'|MKV|MP4|TS|FLV|AVI|MOV'  // 容器格式（万一残留）
          r')\b',
          caseSensitive: false,
        ),
        ' ');

    // 6. 年份单独保留但去掉括号（「(2008)」→「2008」）
    s = s.replaceAll(RegExp(r'[()（）]'), ' ');

    // 7. 开头的纯数字集号（「001 用保龄球对决」→「用保龄球对决」）
    s = s.replaceAll(RegExp(r'^\s*\d{1,4}[\s._\-、.]+'), ' ');

    // 8. 连续的分隔符（....  ----  ____）压成一个空格
    s = s.replaceAll(RegExp(r'[._\-]{2,}'), ' ');
    s = s.replaceAll(RegExp(r'[._\-](?=\s)'), ' ');
    s = s.replaceAll(RegExp(r'(?<=\s)[._\-]'), ' ');

    // 9. 收尾：清标点、压空格
    s = s.replaceAll(RegExp(r'^[\s\-–—_.、]+'), '');
    s = s.replaceAll(RegExp(r'[\s\-–—_.]+$'), '');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();

    return s;
  }

  // ------------------------------------------------------------
  //  剧信息编辑
  // ------------------------------------------------------------
  /// 改剧信息。id 由标题+年份派生，所以改标题会改 id——
  /// 这里要连带把所有集的 seriesId 一起迁过去，否则绑定会变孤儿。
  ///
  /// [keepExisting]：空值是否保留原值。
  ///   - 手动编辑（用户可能真想清空海报）→ false
  ///   - 刮削回写（豆瓣结果常常没海报，不能把已有海报抹掉）→ true
  Future<String> updateSeriesInfo(
    String oldId, {
    required String title,
    String year = '',
    String posterUrl = '',
    String overview = '',
    List<String>? tags,
    bool keepExisting = false,
  }) async {
    final old = _series[oldId];
    if (old == null) return oldId;

    // 先把「最终值」算出来，再按最终值算 id。
    //
    // 之前这里是 `newId = _seriesId(title, year)` 用**传入的** year 算，
    // 但 keepExisting 时实际存的是 old.year——于是 id 和真实数据对不上，
    // 下次按「新标题 + 旧年份」再算又是另一个 id，查不到数据，
    // 表现就是「编辑/刮削保存后界面不刷新、剧名不变」。
    final effTitle = title.trim().isNotEmpty ? title.trim() : old.title;
    final effYear =
        (!keepExisting || year.trim().isNotEmpty) ? year.trim() : old.year;
    final effPoster = (!keepExisting || posterUrl.trim().isNotEmpty)
        ? posterUrl.trim()
        : old.posterUrl;
    final effOverview = (!keepExisting || overview.trim().isNotEmpty)
        ? overview.trim()
        : old.overview;

    final newId = _seriesId(effTitle, effYear);
    if (newId == oldId) {
      // id 没变，直接就地改
      old.title = effTitle;
      old.year = effYear;
      old.posterUrl = effPoster;
      old.overview = effOverview;
      if (tags != null) old.tags = tags;
      Log.i('library', '改剧信息(就地): $oldId → $effTitle ($effYear)');
      await _save();
      return oldId;
    }

    // id 变了：新建一个，把集迁过去，删旧的
    final fresh = SeriesMeta(
      id: newId,
      title: effTitle,
      year: effYear,
      posterUrl: effPoster,
      overview: effOverview,
      tags: tags ?? old.tags,
      // 必须带上来源标记，否则红果剧换 id 后会变成普通夸克剧
      source: old.source,
      sourceId: old.sourceId,
      kind: old.kind,
    );
    _series[newId] = fresh;
    for (final e in _episodes.values) {
      if (e.seriesId == oldId) e.seriesId = newId;
    }
    _series.remove(oldId);
    Log.i('library', '改剧信息(换id): $oldId → $newId「$effTitle」($effYear)');
    await _save();
    return newId;
  }

  /// 只更新海报（刮削后回写用）
  Future<void> updatePoster(String seriesId,
      {required String posterUrl, String overview = '', String year = ''}) async {
    final m = _series[seriesId];
    if (m == null) return;
    if (posterUrl.trim().isNotEmpty) m.posterUrl = posterUrl.trim();
    if (overview.trim().isNotEmpty) m.overview = overview.trim();
    if (year.trim().isNotEmpty) m.year = year.trim();
    await _save();
  }

  /// 把已存库的集标题按当前清洗规则重洗一遍。
  ///
  /// 为什么需要：`title` 是导入时算好存进 JSON 的。清洗规则改进之后，
  /// 老数据不会自动变干净——用户会看到「第九季 台配 029 享受洗澡的乐…」
  /// 这种残留。这里在加载时统一重洗，返回改动的条数。
  int _migrateEpisodeTitles() {
    var changed = 0;
    for (final e in _episodes.values) {
      if (e.title.trim().isEmpty) continue;
      final fileName = e.quarkPath.split('/').last;
      final cleaned = _cleanEpisodeTitle(fileName);
      // 只有当清洗结果确实更短、且非空时才替换，
      // 避免把用户手动改过的标题冲掉。
      if (cleaned != e.title && cleaned.isNotEmpty) {
        // 用户手动改过的标题一般不含季/语言标记，跳过
        final hasNoise = RegExp(
                r'(第\s*[一二三四五六七八九十百\d]{1,3}\s*季|台配|国语|國語|日语|粤语|S\d{1,2}E\d{1,3})')
            .hasMatch(e.title);
        if (hasNoise) {
          e.title = cleaned;
          changed++;
        }
      }
    }
    if (changed > 0) _save();
    return changed;
  }

  /// 强制重洗所有集标题（用户手动触发）。
  /// 和加载时的 _migrateEpisodeTitles 不同，这里不看「有没有噪音」，
  /// 直接把 title 重置为按文件名清洗的结果。
  Future<int> rebuildAllEpisodeTitles() async {
    var changed = 0;
    for (final e in _episodes.values) {
      final fileName = e.quarkPath.split('/').last;
      final cleaned = _cleanEpisodeTitle(fileName);
      if (cleaned.isNotEmpty && cleaned != e.title) {
        e.title = cleaned;
        changed++;
      }
    }
    if (changed > 0) await _save();
    Log.i('library', '强制重洗集标题 $changed 条');
    return changed;
  }

  /// 按「一个文件夹 = 一季」重新归并季号（修复历史脏数据）。
  ///
  /// 背景：早期导入时季号会从文件名取，于是同一个目录里混着
  /// 修复脏的 quarkPath（存量数据清洗）。
  ///
  /// 背景：早期版本导入时把夸克网页 URL（`/https:/pan.quark.cn/list#/list/all/...`）
  /// 当路径存进了片库。这类路径：
  ///   · 拿去 OpenList 列目录/换直链都失败
  ///   · 字幕同目录匹配永远 0 条
  ///   · 播放时靠 `_detectMountRoot` 兜底才能跑，很脆
  ///
  /// 这里把每条集路径过一遍清洗，能救的改写，救不回来的（清洗成空串）
  /// 单独统计出来给用户看。返回 `(fixed, broken)`。
  Future<({int fixed, int broken})> repairDirtyPaths() async {
    var fixed = 0;
    var broken = 0;
    final toRemove = <String>[];

    for (final entry in _episodes.entries.toList()) {
      final raw = entry.value.quarkPath;
      // 红果的键不是文件路径，跳过
      if (raw.startsWith('hongguo:')) continue;
      // 干净的路径不碰
      if (!raw.contains('http') && !raw.contains('#')) continue;

      final cleaned = _cleanPath(raw);
      if (cleaned.isEmpty) {
        broken++;
        toRemove.add(entry.key);
      } else if (cleaned != raw) {
        final e = entry.value;
        _episodes.remove(entry.key);
        e.quarkPath = cleaned;
        _episodes[cleaned] = e;
        fixed++;
      }
    }

    // 救不回来的删掉：留着只会在片库里显示成点不开的空条目
    for (final k in toRemove) {
      _episodes.remove(k);
    }

    if (fixed > 0 || broken > 0) {
      Log.i('library', '路径修复：改写 $fixed 条，无法修复删除 $broken 条');
      await _save();
    }
    return (fixed: fixed, broken: broken);
  }

  /// 把片库路径重映射到真实的 OpenList 挂载点（含中间媒体层）。
  ///
  /// 背景（2026-11-19 实测的真实结构）：
  ///   挂载点 = /https:/pan.quark.cn/list#/list/all/<id>-<name>/<id>-video
  ///   真实文件 = <挂载点>/夸克自动转存测试/video/动漫/蜡笔小新.../01.mp4
  ///   片库路径 = /动漫/蜡笔小新.../01.mp4      ← 少了中间两级！
  ///
  /// 所以重映射 = 挂载点 + 媒体前缀 + 原相对路径。
  ///
  /// [mediaPrefix] 是挂载点到媒体根之间的那几级（如 `夸克自动转存测试/video`），
  /// 由 `AppSession.findMediaPrefix` 探出来。
  Future<({int fixed, int unknown})> remapToMountRoot({
    required String mountRoot,
    String mediaPrefix = '',
    List<String> knownSegments = const [],
  }) async {
    final root = mountRoot.trim();
    if (root.isEmpty) return (fixed: 0, unknown: 0);
    final base =
        root.endsWith('/') ? root.substring(0, root.length - 1) : root;
    final prefix = mediaPrefix.trim();
    final mid = prefix.isEmpty ? '' : '/$prefix';

    var fixed = 0;
    var unknown = 0;
    final newMap = <String, EpisodeMeta>{};

    for (final entry in _episodes.entries) {
      final raw = entry.value.quarkPath;
      // 红果的键不是文件路径，原样保留
      if (raw.startsWith('hongguo:')) {
        newMap[raw] = entry.value;
        continue;
      }

      // 取出「相对媒体根」的部分
      String rel;
      if (raw.startsWith('$base/')) {
        rel = raw.substring(base.length + 1);
      } else if (raw.startsWith('/')) {
        rel = raw.substring(1);
      } else {
        rel = raw;
      }
      // 去掉已经存在的媒体前缀，避免重复
      if (prefix.isNotEmpty && rel.startsWith('$prefix/')) {
        rel = rel.substring(prefix.length + 1);
      }

      if (rel.isEmpty) {
        unknown++;
        newMap[raw] = entry.value;
        continue;
      }

      final fresh = '$base$mid/$rel'.replaceAll('//', '/');
      if (fresh == raw) {
        newMap[raw] = entry.value;
        continue;
      }
      final e = entry.value;
      e.quarkPath = fresh;
      newMap[fresh] = e;
      fixed++;
    }

    if (fixed > 0) {
      _episodes
        ..clear()
        ..addAll(newMap);
      Log.i('library',
          '挂载点重映射：改写 $fixed 条（mount=$base prefix=$prefix），认不出 $unknown 条');
      await _save();
    }
    return (fixed: fixed, unknown: unknown);
  }

  /// 导出前几条路径样本到日志，用于排查前缀问题。
  void logPathSamples({int n = 6}) {
    final keys = _episodes.keys.take(n).toList();
    for (var i = 0; i < keys.length; i++) {
      Log.i('library', '路径样本[$i]: ${keys[i]}');
    }
    Log.i('library', '片库共 ${_episodes.length} 条路径，${_series.length} 部剧');
  }

  /// 轻量路径清洗（不依赖 subtitle_service，避免循环引用）。
  ///
  /// 和 `SubtitleService.cleanQuarkPath` 保持同样的判断逻辑：
  /// 干净路径原样规范化，脏路径尽量救，救不回来返回空串。
  static String _cleanPath(String raw) {
    var p = raw.trim();
    if (p.isEmpty) return '';
    if (!p.contains('http') && !p.contains('#')) {
      p = p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');
      if (!p.startsWith('/')) p = '/$p';
      return p;
    }
    final protoIdx = p.indexOf('http');
    if (protoIdx < 0) return '';
    var url = p.substring(protoIdx);
    if (url.startsWith('https:/') && !url.startsWith('https://')) {
      url = 'https://${url.substring('https:/'.length)}';
    } else if (url.startsWith('http:/') && !url.startsWith('http://')) {
      url = 'http://${url.substring('http:/'.length)}';
    }
    // 夸克网页 URL 里只有 /video/ 之后的部分是可用的路径片段
    final videoIdx = url.indexOf('/video/');
    if (videoIdx < 0) return '';
    p = url.substring(videoIdx + '/video'.length);
    p = p.replaceAll('\\', '/').replaceAll(RegExp(r'/+'), '/');
    if (!p.startsWith('/')) p = '/$p';
    return p;
  }

  /// 「第一季 001」「第二季 001」时会被拆成两季，用户看到一部剧
  /// 有十几季、每季只有几十集。
  ///
  /// 这里按 quarkPath 的父目录分组，每组取目录名里的季号（没有就 1），
  /// 把该组所有集的 season 统一改掉。返回改动条数。
  Future<int> normalizeSeasonsByDirectory() async {
    final byDir = <String, List<EpisodeMeta>>{};
    for (final e in _episodes.values) {
      final idx = e.quarkPath.lastIndexOf('/');
      if (idx <= 0) continue;
      final dir = e.quarkPath.substring(0, idx);
      byDir.putIfAbsent(dir, () => []).add(e);
    }
    beginBatch();
    var changed = 0;
    final report = <String>[];
    try {
    for (final entry in byDir.entries) {
      final dirName = entry.key.split('/').last;
      // 季号只认目录名
      final g = guessEpisode(
        'x.mp4',
        parentDir: dirName,
        seasonFromDirOnly: true,
      );
      final season = g?.season ?? 1;

      // 集号范围偏移：目录名写了 201-400，里面的 001 应该是 201。
      // 但**只有当文件名本身没给出集号时**才加偏移——文件名里已经有
      // 真实集号（「第二季694到…」的 694）就不能再加，否则 694 会变 1193。
      final base = episodeBaseOfDir(dirName);
      final list = entry.value
        ..sort((a, b) => _naturalCompare(
            a.quarkPath.split('/').last, b.quarkPath.split('/').last));
      var n = 0;
      for (final e in list) {
        n++;
        final fileName = e.quarkPath.split('/').last;
        final parsed = guessEpisode(fileName, parentDir: dirName)?.episode ?? 0;
        // 文件名解析得出集号 → 用它；否则用序号 + 偏移
        final newEp = parsed > 0 ? parsed : n + base - 1;
        if (e.season != season || e.episode != newEp) {
          e.season = season;
          e.episode = newEp;
          changed++;
        }
      }
      report.add('[$dirName]→S$season'
          '${base > 1 ? " (${list.length}集, base $base)" : "(${list.length}集)"}');
    }
    } finally {
      await endBatch();
    }
    final probes = ['S10', '第2季']
        .map((t) => '$t=${guessEpisode("x.mp4", parentDir: t, seasonFromDirOnly: true)?.season ?? 0}')
        .join(' ');
    Log.i('library',
        '按目录归一季号 $changed 条 | ${report.join(", ")} | 探针：$probes');
    return changed;
  }

  /// 按目录重新给集号连续编号（修复「很多第一集」）。
  ///
  /// **集号决策优先级**（很重要，别退回「一律 1..N」）：
  ///   ① 文件名能解析出集号 → 用文件名里的（694 就是 694）
  ///   ② 解析不出 → 目录内序号 + 目录名的集号范围偏移
  ///      （`第2季（下）（500-873）` 里第 1 个文件 = 500）
  ///
  /// 之前这里无条件 `e.episode = n`，把 500-873 的偏移抹成 1..199，
  /// 用户看到的「500 集变成第一集」就是这么来的。
  ///
  /// 返回改动条数。
  Future<int> renumberEpisodesByDirectory() async {
    final byDir = <String, List<EpisodeMeta>>{};
    for (final e in _episodes.values) {
      final idx = e.quarkPath.lastIndexOf('/');
      if (idx <= 0) continue;
      final dir = e.quarkPath.substring(0, idx);
      byDir.putIfAbsent(dir, () => []).add(e);
    }
    beginBatch();
    var changed = 0;
    final report = <String>[];
    try {
    for (final entry in byDir.entries) {
      final dirName = entry.key.split('/').last;
      final base = episodeBaseOfDir(dirName);
      // 按文件名自然排序：01, 02, ... 10（不是 1, 10, 2）
      final list = entry.value
        ..sort((a, b) => _naturalCompare(
            a.quarkPath.split('/').last, b.quarkPath.split('/').last));
      var n = 0;
      var firstEp = 0;
      var lastEp = 0;
      for (final e in list) {
        n++;
        final fileName = e.quarkPath.split('/').last;
        // 文件名能解析出集号就用它，否则用序号 + 偏移
        final parsed = guessEpisode(fileName, parentDir: dirName)?.episode ?? 0;
        final target = parsed > 0 ? parsed : n + base - 1;
        if (e.episode != target) {
          e.episode = target;
          changed++;
        }
        if (n == 1) firstEp = target;
        lastEp = target;
      }
      report.add('[$dirName]→$firstEp..$lastEp'
          '${base > 1 ? " (base $base)" : ""}');
    }
    } finally {
      await endBatch();
    }
    Log.i('library',
        '按目录重编集号 $changed 条 | ${report.join(", ")}');
    return changed;
  }

  /// 诊断：找出集号重复的季
  List<String> diagnoseDuplicateEpisodes() {
    final out = <String>[];
    for (final g in groups()) {
      final bySeason = <int, List<EpisodeMeta>>{};
      for (final e in g.episodes) {
        bySeason.putIfAbsent(e.season, () => []).add(e);
      }
      for (final entry in bySeason.entries) {
        final counts = <int, int>{};
        for (final e in entry.value) {
          counts[e.episode] = (counts[e.episode] ?? 0) + 1;
        }
        final dup = counts.entries.where((e) => e.value > 1).toList();
        if (dup.isNotEmpty) {
          final sample = dup.take(5).map((e) => 'E${e.key}×${e.value}').join(',');
          out.add('${g.meta.title} S${entry.key}: ${dup.length} 个重复集号 ($sample)');
        }
      }
    }
    return out;
  }

  /// 按 quarkPath 反查：它属于哪部剧、哪一集（O(1) 两级索引：严格精确匹配优先于文件名回退）。
  ({SeriesGroup series, EpisodeMeta episode})? findByQuarkPath(String quarkPath) {
    final raw = quarkPath.trim();
    if (raw.isEmpty) return null;
    _ensureIndex();
    final exact = _byQuarkPathIndex[raw];
    if (exact != null) return exact;
    final slash = raw.lastIndexOf('/');
    final rawName = slash >= 0 ? raw.substring(slash + 1) : raw;
    if (rawName.isEmpty) return null;
    return _byFileNameIndex[rawName];
  }

  /// 聚合：只返回至少有 1 集绑定的剧。
  /// 没有任何集绑定的剧不进片库——「只显示识别出来的」。
  /// 诊断用：把片库里红果数据的原始状态打出来。
  ///
  /// 排查「红果剧在片库里但 groups() 里看不到」这类问题时用：
  /// 分别看 `_series` 里的红果剧、`_episodes` 里的红果集、
  /// 以及两边 seriesId 是否对得上。
  void debugDumpHongguo() {
    final hgSeries = _series.values.where((m) => m.isHongguo).toList();
    final hgEps = _episodes.values.where((e) => e.isHongguo).toList();
    Log.i('library',
        'RAW: _series=${_series.length} 其中红果=${hgSeries.length} | '
        '_episodes=${_episodes.length} 其中红果=${hgEps.length}');

    // id 以 hg_ 开头的剧（红果剧存在但 source 丢了的情况）
    final hgIdSeries = _series.values.where((m) => m.id.startsWith('hg_')).toList();
    Log.i('library', 'RAW id 以 hg_ 开头的剧=${hgIdSeries.length}');
    for (final m in hgIdSeries.take(3)) {
      final eps = _episodes.values.where((e) => e.seriesId == m.id).toList();
      Log.i('library',
          'RAW hg series: id=${m.id} source="${m.source}" sourceId="${m.sourceId}" '
          '集数=${eps.length}'
          '${eps.isEmpty ? "" : " 首集vid=\"${eps.first.vid}\" 首集source=\"${eps.first.source}\""}');
    }

    // key 以 hongguo: 开头的集（集存在但 source/vid 丢了的情况）
    final hgKeyEps =
        _episodes.values.where((e) => e.quarkPath.startsWith('hongguo:')).toList();
    Log.i('library', 'RAW key 以 hongguo: 开头的集=${hgKeyEps.length}');
    for (final e in hgKeyEps.take(3)) {
      Log.i('library',
          'RAW hg ep: key=${e.quarkPath} seriesId=${e.seriesId} '
          'source="${e.source}" vid="${e.vid}" episode=${e.episode}');
    }
  }

  /// 完整导出片库结构，用来核对「播放的文件到底在不在片库里」。
  ///
  /// 排查「视频对但海报/剧名不对」时，必须看到片库里每部剧的 id 和
  /// 它下面每一集的完整路径——只靠剧名猜是没用的。
  void debugDumpAll() {
    Log.i('library', '===== 片库全量 ${_series.length} 剧 / ${_episodes.length} 集 =====');
    final sorted = _series.values.toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    for (final m in sorted) {
      final eps = _episodes.values.where((e) => e.seriesId == m.id).toList();
      Log.i('library',
          '剧 "${m.title}" id=${m.id} source=${m.source} '
          'poster=${m.posterUrl.isEmpty ? "空" : "有"} 集数=${eps.length}');
      for (final e in eps.take(30)) {
        Log.i('library',
            '    集${e.episode} "${e.title}" path=${e.quarkPath}');
      }
      if (eps.length > 30) Log.i('library', '    …还有 ${eps.length - 30} 集');
    }
    Log.i('library', '===== 片库导出结束 =====');
  }

  /// 修复老数据：给红果剧/集补上缺失的 `source` 和 `vid` 字段。
  ///
  /// 背景：2.9.x 版本收藏红果剧时，`SeriesMeta.source` 和
  /// `EpisodeMeta.source` / `EpisodeMeta.vid` 这几个字段还不存在
  /// （或没赋值），落盘后就是空串。后续版本靠 `source == 'hongguo'`
  /// 判断红果剧，这些老数据就全被当成夸克剧，导致：
  ///   · 片库里看不到红果剧（groups() 里 isHongguo 数为 0）
  ///   · 自动连播找不到剧（_groupByVid 的 isHongguo 过滤直接跳过）
  ///   · 分集面板「首集vid」为空
  ///
  /// 修复依据是**数据本身的结构**，不依赖任何外部信息：
  ///   · 剧：`id` 形如 `hg_<seriesId>` → source='hongguo'，sourceId=<seriesId>
  ///   · 集：`quarkPath` 形如 `hongguo:<sid>/<vid>` → source='hongguo'，vid=<vid>
  ///
  /// 幂等：已经是正确值的不会被改动。返回修复条数。
  Future<({int series, int episodes})> repairHongguoFields() async {
    var fixedS = 0;
    var fixedE = 0;

    for (final m in _series.values) {
      if (!m.id.startsWith('hg_')) continue;
      var changed = false;
      if (m.source != 'hongguo') {
        m.source = 'hongguo';
        changed = true;
      }
      if (m.sourceId.trim().isEmpty) {
        m.sourceId = m.id.substring(3); // 去掉 'hg_'
        changed = true;
      }
      if (changed) fixedS++;
    }

    for (final e in _episodes.values) {
      if (!e.quarkPath.startsWith('hongguo:')) continue;
      var changed = false;
      if (e.source != 'hongguo') {
        e.source = 'hongguo';
        changed = true;
      }
      if (e.vid.trim().isEmpty) {
        final rest = e.quarkPath.substring('hongguo:'.length);
        final slash = rest.indexOf('/');
        if (slash >= 0 && slash + 1 < rest.length) {
          e.vid = rest.substring(slash + 1);
          changed = true;
        }
      }
      if (changed) fixedE++;
    }

    if (fixedS > 0 || fixedE > 0) {
      Log.i('library', '红果字段修复：$fixedS 部剧 / $fixedE 集');
      await _save();
    } else {
      Log.i('library', '红果字段修复：无需修改');
    }
    return (series: fixedS, episodes: fixedE);
  }

  /// groups() 的结果缓存。
  ///
  /// 为什么需要：groups() 每次都要重建 byId、排序每一部剧的集、再排序整表
  /// （2592 集）。首页 _recentSeries 对每条历史记录都调一次（最多 200 次），
  /// 红果分支还要在结果里做双层循环 —— 一次首页渲染就是几十万次比较。
  ///
  /// 失效条件：集数或剧数变化。片库所有写操作最终都走 _save()，
  /// 那里清缓存即可（见 _save）。
  List<SeriesGroup>? _groupsCache;

  /// 清 groups 缓存（片库数据变动时调用）
  final Map<String, SeriesGroup> _groupByIdIndex = {};
  final Map<String, ({SeriesGroup series, EpisodeMeta episode})> _byQuarkPathIndex = {};
  final Map<String, ({SeriesGroup series, EpisodeMeta episode})> _byFileNameIndex = {};
  final Map<String, EpisodeMeta?> _uniqueEpByFileName = {};
  final Map<String, EpisodeMeta> _byVidIndex = {};
  bool _indexDirty = true;

  void invalidateGroupsCache() {
    _groupsCache = null;
    _indexDirty = true;
  }

  /// 测试/基准专用：批量写入剧集并立即刷新 O(1) 索引（不触发磁盘 IO）
  void seedForTest(List<SeriesMeta> seriesList, List<EpisodeMeta> episodeList) {
    _series
      ..clear()
      ..addEntries(seriesList.map((m) => MapEntry(m.id, m)));
    _episodes
      ..clear()
      ..addEntries(episodeList.map((e) => MapEntry(e.quarkPath, e)));
    invalidateGroupsCache();
  }

  void _ensureIndex() {
    if (!_indexDirty && _groupsCache != null) return;
    final byId = <String, List<EpisodeMeta>>{};
    for (final e in _episodes.values) {
      byId.putIfAbsent(e.seriesId, () => []).add(e);
    }
    final out = <SeriesGroup>[];
    _groupByIdIndex.clear();
    _byQuarkPathIndex.clear();
    _byFileNameIndex.clear();
    _uniqueEpByFileName.clear();
    _byVidIndex.clear();

    for (final entry in byId.entries) {
      final meta = _series[entry.key];
      if (meta == null) continue; // 孤儿绑定，跳过
      final eps = entry.value
        ..sort((a, b) => a.season != b.season
            ? a.season.compareTo(b.season)
            : a.episode.compareTo(b.episode));
      out.add(SeriesGroup(meta: meta, episodes: eps));
    }
    out.sort((a, b) {
      final ay = int.tryParse(a.meta.year) ?? 0;
      final by = int.tryParse(b.meta.year) ?? 0;
      if (ay != by) return by.compareTo(ay);
      return a.meta.title.compareTo(b.meta.title);
    });

    for (final g in out) {
      _groupByIdIndex[g.meta.id] = g;
      for (final e in g.episodes) {
        final pair = (series: g, episode: e);
        _byQuarkPathIndex[e.quarkPath] = pair;
        final slash = e.quarkPath.lastIndexOf('/');
        final fn = slash >= 0 ? e.quarkPath.substring(slash + 1) : e.quarkPath;
        if (fn.isNotEmpty) {
          _byFileNameIndex.putIfAbsent(fn, () => pair);
        }
        if (e.vid.isNotEmpty) {
          _byVidIndex.putIfAbsent(e.vid, () => e);
        } else if (slash >= 0 && fn.isNotEmpty) {
          _byVidIndex.putIfAbsent(fn, () => e);
        }
      }
    }
    for (final e in _episodes.values) {
      final slash = e.quarkPath.lastIndexOf('/');
      if (slash >= 0) {
        final fn = e.quarkPath.substring(slash + 1);
        if (fn.isNotEmpty) {
          if (_uniqueEpByFileName.containsKey(fn)) {
            _uniqueEpByFileName[fn] = null; // 冲突哨兵：多条同名无法唯一确定
          } else {
            _uniqueEpByFileName[fn] = e;
          }
        }
      }
    }

    _groupsCache = out;
    _indexDirty = false;
  }

  List<SeriesGroup> groups() {
    _ensureIndex();
    return _groupsCache!;
  }

  /// 片库主列表可见的剧：过滤掉未手动收藏的红果试看元数据
  /// （试看剧仍留在 groups() / episodeByVid() 索引中，供首页历史与房间选集使用）。
  List<SeriesGroup> bookmarkedGroups() =>
      groups().where((g) => g.meta.bookmarked).toList();

  /// 某剧的所有集，按季/集排序（O(1) 索引直出）
  List<EpisodeMeta> episodesOf(String seriesId) {
    _ensureIndex();
    final g = _groupByIdIndex[seriesId];
    if (g != null) return List<EpisodeMeta>.of(g.episodes);
    return const [];
  }

  // ------------------------------------------------------------
  //  批量自动识别
  // ------------------------------------------------------------
  /// 从文件名/路径猜季集号。返回 null 表示认不出来。
  ///
  /// 支持常见形态：
  ///   S01E05 / s1e5 / 第01集 / 第1话 / EP05 / [05] / 01.mp4
  ///   以及中文季号：「第十季 台配 009」「第2季 05」「Season 3 EP05」
  ///
  /// [seasonFromDirOnly]：目录没季号时是否也不看文件名（强制归第 1 季）。
  ///
  /// **季号优先级：目录名 > 文件名。**
  ///
  /// 为什么目录优先：用户按季分了文件夹（S01 / S02 / 第一季…），但文件名里
  /// 的季号经常和文件夹对不上——台配版的分季编号和原版不一样，
  /// 比如 S01 里的文件写着「第二季 001」。旧逻辑先信文件名，于是同一个
  /// 文件夹被拆成两季。目录名是用户亲手分的，比文件名可靠。
  ///
  /// 目录名没有季号时才回退看文件名（扁平结构：一部剧一个文件夹，
  /// 季号只写在文件名里）。这时传 seasonFromDirOnly: true 可以强制
  /// 全部归第 1 季（「一个文件夹统一为一季」）。
  static final RegExp _reCnSeason =
      RegExp(r'第\s*([一二两三四五六七八九十百\d]{1,3})\s*季');
  static final RegExp _reEnSeason =
      RegExp(r'(?:[Ss]eason\s*|(?<![A-Za-z])[Ss])(\d{1,2})(?![Ee\d])');
  static final RegExp _reSE = RegExp(r'[Ss](\d{1,2})[\s._-]*[Ee][Pp]?(\d{1,3})');
  static final RegExp _reCnEp = RegExp(r'第\s*(\d{1,3})\s*[集话話期]');
  static final RegExp _reEpTag = RegExp(r'[Ee][Pp]?\s*(\d{1,3})');
  static final RegExp _reStandaloneNum =
      RegExp(r'(?:^|[\s._\-\[])(\d{1,3})(?:\]|\s|$)');
  static final RegExp _reStripSeasonEn = RegExp(r'[Ss]eason\s*\d{1,2}');
  static final RegExp _reStripSeasonS =
      RegExp(r'(?<![A-Za-z])[Ss]\d{1,2}(?![Ee\d])');
  static final RegExp _reLeadSep = RegExp(r'^[\s\-–—_·.、()（）\[\]【】]+');
  static final RegExp _reLeadDigits = RegExp(r'^(\d{1,4})');

  static ({int season, int episode})? guessEpisode(
    String fileName, {
    String? parentDir,
    bool seasonFromDirOnly = false,
  }) {
    int seasonOf(String s) {
      final cn = _reCnSeason.firstMatch(s);
      if (cn != null) {
        final raw = cn.group(1)!;
        final n = int.tryParse(raw) ?? cnToInt(raw);
        if (n > 0) return n;
      }
      final en = _reEnSeason.firstMatch(s);
      if (en != null) {
        final n = int.tryParse(en.group(1)!) ?? 0;
        if (n > 0) return n;
      }
      return 0;
    }

    var name = fileName;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);

    final dirSeason = (parentDir != null && parentDir.isNotEmpty)
        ? seasonOf(parentDir)
        : 0;
    int season;
    if (dirSeason > 0) {
      season = dirSeason;
    } else if (!seasonFromDirOnly) {
      season = seasonOf(name);
    } else {
      season = 0;
    }
    final baseSeason = season > 0 ? season : 1;

    var m = _reSE.firstMatch(name);
    if (m != null) {
      return (
        season: dirSeason > 0
            ? dirSeason
            : (int.tryParse(m.group(1)!) ?? baseSeason),
        episode: int.tryParse(m.group(2)!) ?? 0,
      );
    }
    m = _reCnEp.firstMatch(name);
    if (m != null) {
      return (season: baseSeason, episode: int.tryParse(m.group(1)!) ?? 0);
    }
    m = _reEpTag.firstMatch(name);
    if (m != null) {
      return (season: baseSeason, episode: int.tryParse(m.group(1)!) ?? 0);
    }
    final firstNum = _reStandaloneNum.firstMatch(name);
    if (firstNum != null) {
      return (
        season: baseSeason,
        episode: int.tryParse(firstNum.group(1)!) ?? 0,
      );
    }
    {
      var stripped = name
          .replaceAll(_reCnSeason, '')
          .replaceAll(_reStripSeasonEn, '')
          .replaceAll(_reStripSeasonS, '');
      stripped = stripped.replaceAll(_reLeadSep, '');
      final head = _reLeadDigits.firstMatch(stripped);
      if (head != null) {
        final v = int.tryParse(head.group(1)!) ?? 0;
        if (v > 0 && !(v >= 1900 && v <= 2100)) {
          return (season: baseSeason, episode: v);
        }
      }
    }
    if (dirSeason > 0) {
      return (season: dirSeason, episode: 0);
    }
    return null;
  }

  /// 中文数字转 int（严格双射「一/两」..「九十九」→ 1..99，任何畸形串均返回 0）
  static int cnToInt(String s) {
    const digits = {
      '一': 1, '二': 2, '两': 2, '三': 3, '四': 4, '五': 5,
      '六': 6, '七': 7, '八': 8, '九': 9,
    };
    final t = s.trim();
    if (t.isEmpty) return 0;
    if (t == '十') return 10;
    if (t.contains('十')) {
      final parts = t.split('十');
      if (parts.length != 2) return 0; // 拒绝 "二十十" 等畸形串
      final tensRaw = parts[0];
      final onesRaw = parts[1];
      final int tens;
      if (tensRaw.isEmpty) {
        tens = 1;
      } else {
        final d = digits[tensRaw];
        if (d == null) return 0; // 拒绝 "a十三" 等非法前缀
        tens = d;
      }
      final int ones;
      if (onesRaw.isEmpty) {
        ones = 0;
      } else {
        final d = digits[onesRaw];
        if (d == null) return 0; // 拒绝非法后缀
        ones = d;
      }
      return tens * 10 + ones;
    }
    return digits[t] ?? 0;
  }

  /// 从路径猜剧名：取文件所在目录名，去掉常见后缀噪音。
  static String guessSeriesTitle(String quarkPath) {
    final parts =
        quarkPath.split('/').where((e) => e.trim().isNotEmpty).toList();
    if (parts.isEmpty) return '';
    // 有上级目录就用目录名（/动画/某番/01.mp4 → 某番）
    final dir = parts.length >= 2 ? parts[parts.length - 2] : parts.last;
    return _cleanSeriesName(dir);
  }

  /// 把文件夹名清洗成「可能的剧名」。
  ///
  /// 和 _cleanSeriesName 的区别：这个会**识别纯季号文件夹**并返回空串。
  ///
  /// 场景：用户按季分了文件夹 `S01` / `S02` / `第二季`，
  /// 这些名字里没有任何剧名信息。如果直接拿去搜 TMDB，
  /// 搜出来全是无关的「某某 S02」——用户反馈的「相关性为 0」就是这么来的。
  /// 返回空串，界面上的剧名输入框就是空的，提示用户填真实剧名。
  static String cleanFolderName(String folder) {
    final raw = folder.trim();
    if (raw.isEmpty) return '';
    // 整个名字就是个季号 → 没有剧名信息
    final seasonOnly = RegExp(
      r'^(第\s*[一二三四五六七八九十百\d]{1,3}\s*季'
      r'|[Ss]eason\s*\d{1,2}'
      r'|[Ss]\d{1,2}'
      r'|Season\s*\d{1,2})$',
      caseSensitive: false,
    );
    if (seasonOnly.hasMatch(raw)) return '';
    // 去掉季号、集号范围、语言标记后看还剩什么
    var s = _cleanSeriesName(raw);
    // 去掉残留的季/集范围：1-200、（001-499）、第2季 等
    s = s.replaceAll(RegExp(r'[（(【\[][^）)】\]]*[）)】\]]'), ' ');
    s = s.replaceAll(
        RegExp(r'第?\s*[一二三四五六七八九十百\d]{1,3}\s*[季集話话期]'), ' ');
    s = s.replaceAll(RegExp(r'[Ss]eason\s*\d{1,2}', caseSensitive: false), ' ');
    s = s.replaceAll(
        RegExp(r'(?<![A-Za-z])[Ss]\d{1,2}(?![Ee\d])', caseSensitive: false), ' ');
    s = s.replaceAll(RegExp(r'[\d\-~－—–]+'), ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    // 清完只剩 1 个字（或空）→ 认为是纯季号，没剧名
    if (s.length <= 1) return '';
    return s;
  }

  static String _cleanSeriesName(String raw) {
    var s = raw;
    s = s.replaceAll(RegExp(r'[\[【（(][^\]】）)]*[\]】）)]'), ' ');
    // 去掉清晰度/编码/语言等噪音词
    s = s.replaceAll(
        RegExp(r'\b(1080p|2160p|720p|4k|8k|hevc|avc|x264|x265|h264|h265|aac|flac|web-?dl|bluray|bdrip|hdr|dv|remux|简繁|简体|繁体|中字|台配|国配|日语|粤语)\b',
            caseSensitive: false),
        ' ');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }
}
