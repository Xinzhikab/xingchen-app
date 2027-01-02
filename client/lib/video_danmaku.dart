import 'dart:async';
import 'dart:ui';

import 'package:dio/dio.dart' show CancelToken;

import 'bilibili/bili_service.dart';
import 'bilibili/bili_danmaku.dart';
import 'remote_diagnostics.dart';
import 'cupo_matching.dart';
import 'kazumi/modules/danmaku/danmaku_episode_response.dart';
import 'kazumi/modules/danmaku/danmaku_module.dart';
import 'kazumi/request/apis/danmaku_api.dart';
import 'kazumi/utils/dandan_credentials.dart';
import 'live/live_site.dart';
import 'live/live_socket.dart';
import 'party_source.dart';
import 'room.dart';
import 'video_log.dart';

class EpisodeQuery {
  const EpisodeQuery(this.title, this.season, this.episode);
  final String title;
  final int? season, episode;
  String get work => season != null && season! > 1 ? '$title 第$season季' : title;
  String get search => episode == null ? work : '$work 第$episode集';

  static final _season = RegExp(
    r'(?:第\s*([零一二三四五六七八九十\d]+)\s*季|S(?:eason)?\s*(\d{1,2})(?!\d))',
    caseSensitive: false,
  );
  static final _episode = RegExp(
    r'(?:第\s*(\d+)\s*[集话話期]|(?:EP?|集)\s*(\d{1,4})(?!\d))',
    caseSensitive: false,
  );
  static int? _number(RegExpMatch? match) {
    final s = match?[1] ?? match?[2];
    if (s == null) return null;
    final n = int.tryParse(s);
    if (n != null) return n;
    const digits = '零一二三四五六七八九';
    final parts = s.split('十');
    if (parts.length == 2)
      return (parts.first.isEmpty ? 1 : digits.indexOf(parts.first)) * 10 +
          (parts.last.isEmpty ? 0 : digits.indexOf(parts.last));
    return digits.indexOf(s);
  }

  static final _trailingEpisode = RegExp(r'\s*[-–]\s*(\d{1,3})(?=$|[.\s_\[])');

  static int? episodeOf(String name) =>
      _number(_episode.firstMatch(name)) ??
      int.tryParse(_trailingEpisode.firstMatch(name)?[1] ?? '') ??
      int.tryParse(
        RegExp(r'^\s*(\d{1,4})(?:\s|$|[.、:：])').firstMatch(name)?[1] ?? '',
      );

  factory EpisodeQuery.fromFile(Map file) {
    final filename =
        (file['title'] ?? file['name'] ?? file['originalName'] ?? '')
            .toString();
    final work = (file['workTitle'] ?? '').toString().trim();
    final raw = work.isEmpty ? filename : work;
    final info = '$filename $work';
    final season =
        int.tryParse(file['season'].toString()) ??
        _number(_season.firstMatch(info));
    final episode =
        int.tryParse(file['episode'].toString()) ?? episodeOf(filename);
    final title = TitleCleaner.cleanTitle(
      raw
          .replaceFirst(
            RegExp(r'\.(mkv|mp4|avi|ts|mov|m4v|webm)$', caseSensitive: false),
            '',
          )
          .replaceAll(RegExp(r'[._]+'), ' ')
          .split(_episode)
          .first
          .split(_season)
          .first
          .split(_trailingEpisode)
          .first
          .trim(),
    );
    return EpisodeQuery(title, season, episode);
  }

  DanmakuEpisode? match(List<DanmakuEpisode> episodes) {
    if (episode == null) return episodes.length == 1 ? episodes.single : null;
    return episodes
        .where((e) => (e.number ?? episodeOf(e.episodeTitle)) == episode)
        .firstOrNull;
  }

  Future<List<DanmakuEntry>> dandan(CancelToken cancel) async {
    final found = await DanmakuApi.searchAnimes(work, cancelToken: cancel);
    final matches = found.animes.where((a) {
      final parsed = EpisodeQuery.fromFile({'title': a.animeTitle});
      return TitleCleaner.normalizeKey(parsed.title) ==
              TitleCleaner.normalizeKey(title) &&
          (parsed.season ?? 1) == (season ?? 1);
    });
    if (matches.isEmpty) return [];
    final list = await DanmakuApi.getDanDanEpisodesByDanDanBangumiID(
      matches.first.animeId,
      cancelToken: cancel,
    );
    final target = match(list.episodes);
    if (target == null) return [];
    return DanmakuApi.getDanDanmakuByEpisodeID(
      target.episodeId,
      cancelToken: cancel,
    );
  }

  Future<int?> fallbackCid(BiliService service) async {
    final results = await service.search(search);
    for (final item
        in results
            .where(
              (r) =>
                  TitleCleaner.normalizeKey(r.title)
                      .contains(TitleCleaner.normalizeKey(title)),
            )
            .take(3)) {
      final detail = await service.detail(bvid: item.bvid);
      final candidate = EpisodeQuery.fromFile({'title': detail.title});
      if (candidate.season != null && candidate.season != (season ?? 1))
        continue;
      final pages = detail.pages;
      if (episode == null) return pages.first.cid;
      final part = pages.where((p) => episodeOf(p.part) == episode).firstOrNull;
      if (part != null) return part.cid;
      if (pages.length == 1 && episodeOf(detail.title) == episode)
        return pages.single.cid;
      if (pages.length > 1 && pages.every((p) => episodeOf(p.part) == null)) {
        final page = pages.where((p) => p.page == episode).firstOrNull;
        if (page != null) return page.cid;
      }
    }
    return null;
  }
}

enum VideoLane { library, native, live, none }

VideoLane laneFor(Room room) {
  if (room.party?.video != null) return VideoLane.native;
  if (room.party?.isLive == true) return VideoLane.live;
  if (room.party != null ||
      room.playback['isLive'] == true ||
      room.currentFile?['isLive'] == true ||
      room.currentFile == null)
    return VideoLane.none;
  return VideoLane.library;
}

/// An exclusive producer for one player. Clearing or replacing it invalidates
/// every future completion, even when the underlying transport ignores cancel.
class VideoDanmaku {
  VideoDanmaku({
    required this.clear,
    required this.apply,
    required this.message,
    required this.current,
    required this.bili,
    required this.live,
    this.canvasReady,
    this.position,
    this.positions,
    this.lookup,
    this.configured,
    this.fetchManual,
  });
  final void Function() clear;
  final void Function(List<DanmakuEntry>) apply;
  final void Function(LiveDanmakuMessage) message;
  final bool Function() current;
  final BiliService Function() bili;
  final Future<LiveDanmakuClient?> Function(PartySource) live;
  final bool Function()? canvasReady;
  final Duration Function()? position;
  final Stream<Duration>? positions;
  StreamSubscription<Duration>? _segments;
  Timer? _segmentRetry;
  final _pending = <LiveDanmakuMessage>[];
  int? _session;
  void flushCanvas() {
    if (canvasReady?.call() == false ||
        !current() ||
        _socket == null ||
        _session != RemoteDiagnostics.sessionRevision)
      return;
    for (final event in _pending) {
      message(event);
    }
    _pending.clear();
  }

  final Future<List<DanmakuEntry>> Function(EpisodeQuery, CancelToken)? lookup;
  final Future<List<DanmakuEntry>> Function(int, CancelToken)? fetchManual;
  final bool? configured;
  int _revision = 0;
  StreamSubscription<LiveDanmakuMessage>? _events;
  LiveDanmakuClient? _socket;
  BiliService? _client;
  CancelToken? _cancel;
  int? _locked;
  Object? _selection;

  void stop() {
    _revision++;
    unawaited(_segments?.cancel());
    _segments = null;
    _segmentRetry?.cancel();
    _segmentRetry = null;
    _pending.clear();
    _cancel?.cancel();
    _cancel = null;
    unawaited(_events?.cancel());
    _events = null;
    unawaited(_socket?.close());
    _socket = null;
    _client?.close();
    _client = null;
    clear();
  }

  Future<bool> load(Room room, {int? manual}) async {
    stop();
    final revision = _revision;
    final session = RemoteDiagnostics.sessionRevision;
    bool active() =>
        revision == _revision &&
        session == RemoteDiagnostics.sessionRevision &&
        current();
    final identity = (
      room.id,
      room.data['generation'],
      room.selection,
      room.playback['fileId'],
      room.party?.descriptor,
    );
    if (identity != _selection) _locked = null;
    _selection = identity;
    if (!active()) return false;
    final lane = laneFor(room);
    if (lane == VideoLane.none) return false;
    final cancel = _cancel = CancelToken();
    void report(String reason, [Object? error]) {
      if (!active()) return;
      if (error == null) {
        VideoLog.instance.add('视频弹幕 · $reason');
      } else {
        VideoLog.instance.addFailure('视频弹幕 · $reason', error);
      }
    }

    List<DanmakuEntry> convert(List<BiliDanmakuItem> rows) => [
      for (final row in rows)
        DanmakuEntry(
          message: row.text,
          time: row.timeSeconds,
          type: row.mode,
          color: Color(0xff000000 | row.color),
          source: 'BiliBili',
        ),
    ];
    Future<List<DanmakuEntry>> native(BiliService client, int cid) async {
      int index() => (position?.call().inSeconds ?? 0) ~/ 360 + 1;
      bool terminal(Object error) =>
          error == BiliDanmaku.wireLimitError ||
          error == BiliDanmaku.expandedLimitError;
      int? requested;
      List<BiliDanmakuItem>? rows;
      try {
        rows = await client.danmaku(
          cid,
          fallbackSegment: () => requested = index(),
        );
      } catch (error) {
        if (requested == null || positions == null || terminal(error)) rethrow;
        report('B站分段加载', error);
      }
      if (!active()) return const [];
      if (positions == null) return convert(rows!);

      // Null denotes the XML snapshot, zero means no window is loaded.
      final snapshot = requested == null ? rows : null;
      final covered = <int>{
        if (snapshot != null)
          for (final row in snapshot) row.timeSeconds ~/ 360 + 1,
      };
      int? targetIndex() {
        final next = index();
        return covered.contains(next) ? null : next;
      }

      int? loaded = rows == null ? 0 : requested;
      int? failed;
      var retries = 0, loading = false;
      late final Future<void> Function() refresh;
      void backoff(int target, {bool stop = false}) {
        failed = target;
        if (stop || retries >= 2) return;
        _segmentRetry = Timer(Duration(seconds: 1 << retries++), () {
          if (!active()) return;
          _segmentRetry = null;
          failed = null;
          unawaited(refresh());
        });
      }

      Future<List<BiliDanmakuItem>> fetchCurrent() async {
        while (active()) {
          final target = targetIndex();
          if (target == null) {
            loaded = null;
            return snapshot!;
          }
          try {
            final next = await client.danmakuSegment(cid, target);
            if (!active() || target != targetIndex()) continue;
            loaded = target;
            retries = 0;
            report('B站分段加载成功 (${next.length} 条)');
            return next;
          } catch (error) {
            if (!active() || target != targetIndex()) continue;
            report('B站分段加载', error);
            backoff(target, stop: terminal(error));
            break;
          }
        }
        return const [];
      }

      // Only one download at a time. Moving to another window cancels backoff.
      refresh = () async {
        if (!active() || loading) return;
        final target = targetIndex();
        if (failed != null) {
          if (failed == target) return;
          _segmentRetry?.cancel();
          _segmentRetry = null;
          failed = null;
          retries = 0;
        }
        if (loaded == target) return;
        loading = true;
        loaded = 0;
        clear();
        try {
          final next = await fetchCurrent();
          if (active() && loaded == targetIndex()) apply(convert(next));
        } finally {
          loading = false;
        }
      };
      if (rows == null && requested == targetIndex()) {
        backoff(requested!);
      } else if (loaded != targetIndex()) {
        loaded = 0;
        rows = await fetchCurrent();
      }
      if (!active()) return const [];
      _segments = positions!.listen((_) => unawaited(refresh()));
      return convert(rows ?? const []);
    }

    var stage = lane.name;
    try {
      List<DanmakuEntry> entries = [];
      switch (lane) {
        case VideoLane.none:
          return false;
        case VideoLane.live:
          final party = room.party!;
          final platform = party.platform!.name;
          stage = '直播连接($platform)';
          report('直播连接开始($platform)');
          final socket = await live(party);
          if (socket == null) {
            report('暂不支持该平台直播弹幕($platform)');
            return false;
          }
          if (!active()) {
            await socket.close();
            return false;
          }
          _socket = socket;
          _session = session;
          var first = true, failed = false;
          if (socket is LiveSocket) {
            socket.onAuthenticated = () => report('直播鉴权成功($platform)');
          }
          _events = socket.messages.listen(
            (event) {
              if (!active()) return;
              if (first) {
                first = false;
                report('收到首条直播弹幕($platform)');
              }
              if (canvasReady?.call() == false) {
                if (_pending.length >= 20) _pending.removeAt(0);
                _pending.add(event);
                return;
              }
              flushCanvas();
              message(event);
            },
            onError: (Object error) {
              failed = true;
              report(stage, error);
            },
            onDone: () {
              if (!failed) report('直播连接已关闭($platform)');
            },
          );
          await socket.connect();
          return active() && !failed;
        case VideoLane.native:
          stage = 'B站原生加载';
          report('B站原生加载开始');
          entries = await native(_client = bili(), room.party!.video!.cid);
        case VideoLane.library:
          final id = manual ?? _locked;
          if (id != null) {
            stage = '手动匹配';
            entries =
                await (fetchManual?.call(id, cancel) ??
                    DanmakuApi.getDanDanmakuByEpisodeID(
                      id,
                      cancelToken: cancel,
                    ));
            if (!active()) return false;
            if (entries.isNotEmpty) _locked = id;
            break;
          }
          final query = EpisodeQuery.fromFile(room.currentFile!);
          if (query.title.isEmpty) {
            report('缺少作品名');
            return false;
          }
          if (configured ??
              dandanCredentials.values.every((v) => v.trim().isNotEmpty)) {
            try {
              entries =
                  await (lookup?.call(query, cancel) ?? query.dandan(cancel));
              if (entries.isEmpty) report('弹弹play 未匹配，尝试 B站');
            } catch (e) {
              report('弹弹play · 改试 B站', e);
            }
          } else {
            report('未配置弹弹play，尝试 B站');
          }
          if (!active()) return false;
          if (entries.isEmpty) {
            stage = 'B站兜底匹配';
            final client = _client = bili();
            final cid = await query.fallbackCid(client);
            if (!active()) return false;
            if (cid == null) {
              report('B站未匹配分集');
              return false;
            }
            stage = 'B站兜底拉取';
            entries = await native(client, cid);
          }
      }
      if (!active()) return false;
      if (entries.isEmpty) {
        report(lane == VideoLane.native ? 'B站原生暂无弹幕' : '本集暂无弹幕');
        return false;
      }
      apply(entries);
      if (lane == VideoLane.native) report('B站原生加载成功 (${entries.length} 条)');
      if (stage == 'B站兜底拉取') report('B站兜底加载成功');
      return true;
    } catch (error) {
      report(stage, error);
      if (manual != null && active()) rethrow;
      return false;
    }
  }
}
