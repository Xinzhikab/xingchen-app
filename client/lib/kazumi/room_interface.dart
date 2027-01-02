import '../kazumi/utils/http_headers.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../auth_service.dart';
import '../room.dart';
import '../room_stream_cache.dart';
import '../live/live_site.dart';
import '../bilibili/bili_service.dart';
import '../bilibili/bili_models.dart';
import '../party_source.dart';
import '../network_sources/network_source_url.dart';
import '../network_sources/network_playback_session.dart';
import '../network_sources/network_playback_activation.dart';
import '../network_sources/network_source_resolver.dart';
import 'pages/player/controller/player_models.dart';

Map<String, String>? _providerDirectHeaders(Object? raw) {
  if (raw is! Map) return null;
  final matches = raw.entries.where(
    (entry) =>
        entry.key is String &&
        (entry.key as String).toLowerCase() == 'user-agent',
  );
  if (matches.length != 1) return null;
  final value = matches.single.value;
  if (value is! String ||
      value.isEmpty ||
      value.length > 512 ||
      value.codeUnits.any((unit) => unit < 0x20 || unit > 0x7e)) {
    return null;
  }
  return Map<String, String>.unmodifiable({'User-Agent': value});
}

typedef RoomEpisodePosition = ({int road, int episode});

/// A selection-scoped link. Never reuse a resolved URL across room changes.
class RoomInterface extends ChangeNotifier {
  static bool shouldUseMedia3(Uri uri, {required bool isAndroid}) =>
      isAndroid &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  RoomInterface(
    this.service,
    this.snapshot,
    Iterable<Map> files, {
    this.sites,
    this.dnsLookup = InternetAddress.lookup,
    NetworkSourceResolver? networkResolver,
  }) : files = List.unmodifiable(files),
       networkResolver = networkResolver ?? NetworkSourceResolver(),
       scope = service.cacheScope(snapshot),
       _origin = service.adminPage?.origin;
  final LiveSiteRegistry? sites;
  final NetworkSourceDnsLookup dnsLookup;
  final NetworkSourceResolver networkResolver;
  final AuthService service;
  final Room snapshot;
  final List<Map> files;
  final String? scope;
  final String? _origin;
  int delayMs = 0;
  bool _disposed = false;

  LiveRoomDetail? liveDetail;
  Future<BiliVideoDetail>? videoDetail;
  BiliService? _video;
  List<BiliEpisodeSection> _videoSections = const [];
  RoomEpisodePosition? _videoPosition;

  late final bool isLive =
      snapshot.playback['isLive'] == true ||
      snapshot.currentFile?['isLive'] == true;
  // Joining a drawer prewarm must leave the full foreground budget intact.
  Duration get resolveTimeout {
    const foreground = Duration(seconds: 25);
    return snapshot.party == null &&
            !isLive &&
            snapshot.currentFile?['provider'] == 'openlist'
        ? foreground + RoomStreamCache.prewarmTimeout
        : foreground;
  }

  static String? workId(Map? file) {
    final id = (file?['work'] ?? file?['workId'])?.toString().trim();
    return id == null || id.isEmpty ? null : id;
  }

  late final _workId = workId(snapshot.currentFile);
  String? _videoSeries;
  String? get seriesKey {
    if (isLive) return null;
    if (snapshot.party?.video != null) return _videoSeries;
    return _workId == null ? null : 'work:$_workId';
  }

  RoomAutoNext? get autoNext {
    final setting = service.room.value?.autoNext;
    return setting?.seriesKey == seriesKey ? setting : null;
  }

  Future<void> setAutoNext(int seconds) {
    final key = seriesKey;
    if (key == null) throw StateError('当前片源缺少剧集信息');
    return service.setRoomAutoNext(
      current(),
      seriesKey: key,
      leadSeconds: seconds,
    );
  }

  late final _fileGroups = _groupFiles();
  NetworkPlaybackSession? get networkSession {
    final r = selectedRoom;
    if (r == null || r.party?.isNetwork != true || !service.canControl(r)) {
      return null;
    }
    return NetworkPlaybackRegistry.instance.lookup(
      scope: scope,
      roomId: r.id,
      roomGeneration: r.data['generation'],
      descriptor: r.party?.descriptor,
    );
  }

  List<Road> get fileRoads => snapshot.party?.isNetwork == true
      ? networkSession?.roads ??
            [
              Road(
                name: snapshot.title,
                data: [snapshot.party!.descriptor],
                identifier: [snapshot.title],
              ),
            ]
      : _fileRoads;

  late final _fileRoads = List<Road>.unmodifiable([
    for (final group in _fileGroups)
      Road(
        name: _fileGroups.length == 1
            ? snapshot.title
            : _seasonLabel(group.season),
        data: [for (final file in group.files) file['id'].toString()],
        identifier: [
          for (final file in group.files)
            _episodeLabel(file, includeSeason: _fileGroups.length == 1),
        ],
      ),
  ]);

  RoomEpisodePosition get filePosition {
    if (snapshot.party?.isNetwork == true) {
      final session = networkSession;
      return session == null
          ? (road: 0, episode: 1)
          : (road: session.roadIndex, episode: session.episodeIndex + 1);
    }
    return _filePosition;
  }

  late final RoomEpisodePosition _filePosition =
      _findPosition(
        _fileGroups.length,
        (road) => _fileGroups[road].files.indexWhere(snapshot.isCurrent),
      ) ??
      (road: 0, episode: 0);

  RoomEpisodePosition get currentEpisode => _videoPosition ?? filePosition;
  bool _switchingVideo = false;
  RuleCancelToken? _networkCancel;
  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _networkCancel?.cancel();
    _video?.close();
    super.dispose();
  }

  // Public timed comments may finish during socket recovery. They still
  // belong to this exact account, origin, generation and selection.
  Room? get selectedRoom {
    final r = service.room.value;
    if (_disposed ||
        r == null ||
        r.id != snapshot.id ||
        scope == null ||
        service.cacheScope(snapshot) != scope ||
        service.adminPage?.origin != _origin ||
        r.data['generation'] != snapshot.data['generation'] ||
        r.selection != snapshot.selection ||
        r.party?.descriptor != snapshot.party?.descriptor ||
        r.playback['fileId'] != snapshot.playback['fileId']) {
      return null;
    }
    return r;
  }

  Room current({bool control = false}) {
    if (_disposed) throw StateError('播放页已关闭');
    final r = selectedRoom;
    if (r == null || service.recovering.value) {
      throw StateError('房间或选集已变化');
    }
    if (control && !service.canControl(r)) throw StateError('无播放权限');
    return r;
  }

  Future<({List<Road> roads, RoomEpisodePosition position})?>
  loadVideoEpisodes() async {
    final room = current();
    if (room.party?.isNetwork == true) {
      return (roads: fileRoads, position: filePosition);
    }
    final video = room.party?.video;
    if (video == null) return null;
    final client = await _biliClient();
    final detail = await (videoDetail = client.detail(bvid: video.bvid));
    current();
    final sections = detail.episodeSections;
    final position = _findPosition(
      sections.length,
      (road) => sections[road].episodes.indexWhere(
        (episode) => episode.matches(video.bvid, video.cid),
      ),
    );
    if (position == null) return null;
    _videoSections = sections;
    _videoPosition = position;
    // The public detail model has no season ID. Use the collection's first
    // original episode, independent of any locally inserted missing parts.
    final anchor = detail.usesSeason
        ? detail.seasonEpisodes.firstOrNull?.bvid
        : null;
    _videoSeries = 'bili:${anchor ?? video.bvid}';
    notifyListeners();
    return (
      roads: [
        for (final section in sections)
          Road(
            name: sections.length == 1 && detail.usesSeason
                ? 'B 站合集'
                : section.title,
            data: [
              for (final e in section.episodes)
                'bili://${e.bvid}/${e.cid}/${e.page}',
            ],
            identifier: [for (final e in section.episodes) e.title],
          ),
      ],
      position: position,
    );
  }

  static RoomEpisodePosition? _findPosition(
    int count,
    int Function(int road) indexInRoad,
  ) {
    for (var road = 0; road < count; road++) {
      final index = indexInRoad(road);
      if (index >= 0) return (road: road, episode: index + 1);
    }
    return null;
  }

  Future<BiliService> _biliClient() async {
    final auth = service.biliAuth;
    await auth.ready;
    current();
    return _video ??= auth.service();
  }

  Future<void> selectVideoEpisode(
    int episode,
    int roadIndex,
    Future<void> Function(AuthService, Room, PartySource) playParty,
  ) async {
    final r = current();
    if (r.party?.isNetwork == true) {
      await _selectNetworkEpisode(episode, roadIndex, playParty);
      return;
    }
    if (!service.canControl(r)) throw const SourceFailure('FORBIDDEN');
    if (roadIndex < 0 || roadIndex >= _videoSections.length) {
      throw RangeError('选集无效');
    }
    final episodes = _videoSections[roadIndex].episodes;
    if (episode < 1 || episode > episodes.length) {
      throw RangeError('选集无效');
    }
    if ((road: roadIndex, episode: episode) == _videoPosition ||
        _switchingVideo) {
      return;
    }
    final source = PartySource.video(episodes[episode - 1].payload);
    final previous = service.partyChoice;
    final preference =
        previous?.scope == scope && previous?.descriptor == r.party?.descriptor
        ? previous
        : null;
    final nextChoice = preference == null
        ? null
        : (
            scope: scope!,
            descriptor: source.descriptor,
            quality: preference.quality,
            line: preference.line,
          );
    _switchingVideo = true;
    if (nextChoice != null) service.partyChoice = nextChoice;
    try {
      await playParty(service, r, source);
    } catch (_) {
      if (nextChoice != null &&
          service.partyChoice == nextChoice &&
          service.cacheScope(r) == scope &&
          service.room.value?.party?.descriptor == r.party?.descriptor) {
        service.partyChoice = previous;
      }
      rethrow;
    } finally {
      _switchingVideo = false;
    }
  }

  Future<void> _selectNetworkEpisode(
    int episode,
    int roadIndex,
    Future<void> Function(AuthService, Room, PartySource) playParty,
  ) async {
    current(control: true);
    final session = networkSession;
    if (session == null) throw StateError('本机没有该片源的选集信息');
    if (_networkCancel != null ||
        (road: roadIndex, episode: episode) == currentEpisode) {
      return;
    }
    final token = _networkCancel = RuleCancelToken();
    void cancelIfStale() {
      final room = selectedRoom;
      if (room == null ||
          service.recovering.value ||
          !service.canControl(room) ||
          !identical(networkSession, session)) {
        token.cancel();
      }
    }

    service.room.addListener(cancelIfStale);
    service.recovering.addListener(cancelIfStale);
    try {
      final next = await NetworkPlaybackRegistry.instance
          .resolveEpisodeWithSession(
            session,
            roadIndex: roadIndex,
            episodeIndex: episode - 1,
            resolver: networkResolver,
            cancelToken: token,
          );
      cancelIfStale();
      if (token.isCancelled) return;
      final latest = current(control: true);
      // Once broadcasting starts, its confirmed selection is expected to change.
      service.room.removeListener(cancelIfStale);
      service.recovering.removeListener(cancelIfStale);
      await activateNetworkPlayback(
        auth: service,
        room: latest,
        target: next.source,
        session: next.session,
        isCurrent: () =>
            !_disposed &&
            !token.isCancelled &&
            identical(
              NetworkPlaybackRegistry.instance.lookup(
                scope: session.scope,
                roomId: session.roomId,
                roomGeneration: session.roomGeneration,
                descriptor: session.descriptor,
              ),
              session,
            ),
        player: playParty,
      );
    } finally {
      service.room.removeListener(cancelIfStale);
      service.recovering.removeListener(cancelIfStale);
      token.cancel();
      if (identical(_networkCancel, token)) _networkCancel = null;
    }
  }

  List<({int? season, List<Map> files})> _groupFiles() {
    final bySeason = <int?, List<Map>>{};
    for (final file in files) {
      final season = int.tryParse('${file['season']}');
      (bySeason[season] ??= []).add(file);
    }
    if (bySeason.length <= 1) {
      return [(season: bySeason.keys.firstOrNull, files: files)];
    }
    final seasons = bySeason.keys.whereType<int>().toList()..sort();
    return [
      for (final season in seasons) (season: season, files: bySeason[season]!),
      if (bySeason[null] case final ungrouped?)
        (season: null, files: ungrouped),
    ];
  }

  static String _seasonLabel(int? season) => switch (season) {
    null => '未分季',
    0 => '特别篇',
    _ => '第 $season 季',
  };

  static String _episodeLabel(Map file, {required bool includeSeason}) {
    final season = int.tryParse('${file['season']}');
    final episode = int.tryParse('${file['episode']}');
    if (episode != null) {
      final seasonText = includeSeason && season != null && season > 0
          ? '第$season季 · '
          : '';
      return '$seasonText第$episode集';
    }
    return '正片';
  }

  Future<void> select(
    int episode,
    int roadIndex,
    Future<void> Function(Room, Map) playFile,
  ) async {
    final r = current(control: true);
    if (roadIndex < 0 || roadIndex >= _fileGroups.length) {
      throw RangeError('选集无效');
    }
    final group = _fileGroups[roadIndex].files;
    if (episode < 1 || episode > group.length) throw RangeError('选集无效');
    final id = group[episode - 1]['id'];
    final file = r.files
        .where(
          (f) =>
              id != null &&
              f['id'] == id &&
              f['directory'] != true &&
              f['unavailable'] != true,
        )
        .firstOrNull;
    if (file == null) throw StateError('影片不可用');
    if (!r.isCurrent(file)) await playFile(r, file);
  }

  Future<void> send(String message, {required bool chat}) async {
    final text = message.trim();
    if (text.isEmpty || text.length > 100) {
      throw ArgumentError('弹幕长度应为 1 到 100');
    }
    await service.sendDanmaku(
      current(),
      text,
      destination: chat ? 'chat' : 'video',
    );
  }

  int targetPositionMs(Room room, {int elapsedMs = 0}) {
    final playback = room.playback;
    if (playback['isLive'] == true || room.currentFile?['isLive'] == true) {
      return 0;
    }
    final seconds = (playback['currentTime'] as num?) ?? 0;
    final rate = (playback['playbackRate'] as num?) ?? 1;
    final ms =
        (seconds * 1000).round() +
        delayMs +
        (room.isPlaying ? (elapsedMs * rate).round() : 0);
    return ms < 0 ? 0 : ms;
  }

  Future<PlaybackInitParams> resolve({
    required int bangumiId,
    int Function(Room)? startPosition,
    void Function(Object?)? onResolvedFile,
  }) async {
    final party = current().party;
    final response = party == null
        ? await _resolveStreamWithRetry()
        : await _resolveParty(party);
    if (party?.isNetwork == true) {
      final uri = publicNetworkSourceUri(response['url'] as String);
      final host = uri.host.replaceAll(RegExp(r'^\[|\]$'), '');
      final literal = InternetAddress.tryParse(host);
      final addresses = literal == null
          ? await dnsLookup(host).timeout(const Duration(seconds: 15))
          : [literal];
      if (addresses.isEmpty ||
          addresses.any(
            (address) => !(literal == null
                ? isAllowedResolvedNetworkSourceAddress(address)
                : isPublicNetworkSourceAddress(address)),
          )) {
        throw const FormatException('网络片源域名解析到内网或非公共 IP 地址');
      }
    }
    final r = current();
    final origin = service.adminPage;
    final path = response['url'];
    if (origin == null || path is! String || path.isEmpty) {
      throw const FormatException();
    }
    final uri = origin.resolve(path);
    final local = response['mode'] == 'same-origin';
    if ((!const {'http', 'https'}.contains(uri.scheme) ||
            (uri.scheme == 'http' && party?.isNetwork != true)) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (local && uri.origin != origin.origin)) {
      throw const FormatException();
    }
    final token = local ? service.sessionToken : null;
    if (local && (token == null || token.isEmpty)) {
      throw StateError('登录状态已失效');
    }
    onResolvedFile?.call(response['resourceId'] ?? r.playback['fileId']);
    final (road: road, episode: episode) = currentEpisode;
    if (episode == 0) throw StateError('当前影片不在播放列表');
    delayMs = (response['delayMs'] as num?)?.round() ?? 0;
    final isLive =
        r.playback['isLive'] == true || r.currentFile?['isLive'] == true;
    var startMs = isLive ? 0 : startPosition?.call(r) ?? targetPositionMs(r);
    // Only bound the initial open. EOF sync still needs the unbounded room
    // target to distinguish a real rewind from a clock advancing past EOF.
    final duration = r.playback['duration'];
    if (duration is num && duration.isFinite && duration > 0) {
      final endMs = (duration * 1000).floor();
      if (startMs >= endMs) startMs = endMs > 0 ? endMs - 1 : 0;
    }
    return PlaybackInitParams(
      videoUrl: uri.toString(),
      external: party != null,
      audioUrl: party != null ? response['audioUrl'] : null,
      offset: startMs ~/ 1000,
      startPositionMs: startMs,
      autoPlay: r.isPlaying,
      isLive: isLive,
      roomSpeed: isLive
          ? 1
          : (r.playback['playbackRate'] as num?)?.toDouble() ?? 1,
      isLocalPlayback: false,
      bangumiId: bangumiId,
      pluginName: '星辰',
      episode: episode,
      danmakuEpisodeNumber: episode,
      httpHeaders: {
        if (party != null) ...Map<String, String>.from(response['headers']),
        if (party == null && response['mode'] == 'provider-direct')
          ...?_providerDirectHeaders(response['headers']),
        if (token != null) 'Authorization': 'Bearer $token',
      },
      adBlockerEnabled: false,
      episodeTitle: r.title,
      referer: '',
      currentRoad: road,
      pageUrl: origin.origin,
      useMedia3: shouldUseMedia3(uri, isAndroid: Platform.isAndroid),
    );
  }

  Future<Map<String, dynamic>> _resolveParty(PartySource source) async {
    if (source.isNetwork) {
      return {
        'url': source.networkUrl!,
        'headers': {
          'user-agent': getRandomUA(),
          if (source.networkReferer != null) 'referer': source.networkReferer!,
        },
      };
    }
    final auth = service.biliAuth;
    final choice = service.partyChoice;
    final selected =
        choice?.scope == scope && choice?.descriptor == source.descriptor
        ? choice
        : null;
    if (source.video case final video?) {
      final client = await _biliClient();
      final tracks = await client.playSources(
        bvid: video.bvid,
        cid: video.cid,
        mp4Only: !Platform.isAndroid && !Platform.isIOS,
      );
      final track =
          tracks
              .where((t) => t.quality.toString() == selected?.quality)
              .firstOrNull ??
          tracks.first;
      return {
        'url': track.videoUrl,
        'audioUrl': track.audioUrl,
        'headers': track.headers,
      };
    }
    await auth.ready;
    current();
    final site =
        (sites ??
        LiveSiteRegistry.defaults(
          localHeaders: auth.apiHeaders,
          douyinLocalHeaders: service.douyinAuth.apiHeaders,
        ))[source.platform!];
    final room = await site.getRoomDetail(source.roomId!);
    current();
    liveDetail = room;
    final qualities = await site.getPlayQualities(room);
    final preferred = qualities
        .where((q) => q.id == selected?.quality)
        .firstOrNull;
    for (final quality in [
      ?preferred,
      ...qualities.where((q) => q != preferred),
    ]) {
      current();
      try {
        final stream = await site.getPlayUrls(room, quality);
        final lines = stream.urls
            .where((u) => Uri.parse(u).scheme == 'https')
            .toList();
        if (lines.isEmpty) continue;
        final line = selected?.line ?? 0;
        return {
          'url': lines[line >= 0 && line < lines.length ? line : 0],
          'headers': {
            for (final key in ['Referer', 'User-Agent'])
              key: ?stream.headers[key],
          },
        };
      } on LiveException catch (e) {
        if (e.code != LiveError.unavailable) rethrow;
      }
    }
    throw const LiveException(LiveError.unavailable);
  }

  // A new resolve may return a different node. Recheck the room after waiting.
  Future<Map<String, dynamic>> _resolveStreamWithRetry() async {
    try {
      return await service.streamFor(current());
    } on SourceFailure catch (error) {
      if (error.code != 'OPENLIST_DIRECT_UNVERIFIED' &&
          error.code != 'OPENLIST_DIRECT_UNAVAILABLE') {
        rethrow;
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    return service.streamFor(current());
  }
}
