import 'dart:io';

import '../auth_service.dart';
import '../room.dart';
import '../live/live_site.dart';
import '../bilibili/bili_service.dart';
import '../bilibili/bili_models.dart';
import '../party_source.dart';
import 'pages/player/controller/player_models.dart';
import 'modules/roads/road_module.dart';

/// A selection-scoped link. Never reuse a resolved URL across room changes.
class RoomInterface {
  static bool shouldUseMedia3(Uri uri, {required bool isAndroid}) =>
      isAndroid &&
      uri.scheme == 'https' &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;

  RoomInterface(this.service, this.snapshot, Iterable<Map> files, {this.sites})
    : files = List.unmodifiable(files),
      scope = service.cacheScope(snapshot);
  final LiveSiteRegistry? sites;
  final AuthService service;
  final Room snapshot;
  final List<Map> files;
  final String? scope;
  int delayMs = 0;
  bool _disposed = false;

  LiveRoomDetail? liveDetail;
  BiliService? _video;
  List<BiliEpisode> _videoEpisodes = const [];
  int _videoIndex = 0;
  bool _switchingVideo = false;
  void dispose() {
    _disposed = true;
    _video?.close();
  }

  Room current({bool control = false}) {
    if (_disposed) throw StateError('播放页已关闭');
    final r = service.room.value;
    if (r == null ||
        r.id != snapshot.id ||
        scope == null ||
        service.cacheScope(snapshot) != scope ||
        service.recovering.value ||
        r.data['generation'] != snapshot.data['generation'] ||
        r.selection != snapshot.selection ||
        r.party?.descriptor != snapshot.party?.descriptor ||
        r.playback['fileId'] != snapshot.playback['fileId']) {
      throw StateError('房间或选集已变化');
    }
    if (control && !service.canControl(r)) throw StateError('无播放权限');
    return r;
  }

  Future<({Road road, int episode})?> loadVideoEpisodes() async {
    final video = current().party?.video;
    if (video == null) return null;
    final client = await _biliClient();
    final detail = await client.detail(bvid: video.bvid);
    current();
    final episodes = detail.episodes;
    final index = episodes.indexWhere((e) => e.matches(video.bvid, video.cid));
    if (index == -1) return null;
    _videoEpisodes = episodes;
    _videoIndex = index + 1;
    return (
      road: Road(
        name: detail.usesSeason ? 'B 站合集' : 'B 站视频',
        data: [for (final e in episodes) 'bili://${e.bvid}/${e.cid}/${e.page}'],
        identifier: [for (final e in episodes) e.title],
      ),
      episode: _videoIndex,
    );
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
    if (!service.canControl(r)) throw const SourceFailure('FORBIDDEN');
    if (roadIndex != 0 || episode < 1 || episode > _videoEpisodes.length) {
      throw RangeError('选集无效');
    }
    if (episode == _videoIndex || _switchingVideo) return;
    final source = PartySource.video(_videoEpisodes[episode - 1].payload);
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

  Road get road => Road(
    name: snapshot.title,
    data: [for (final file in files) file['id'].toString()],
    identifier: [for (final file in files) _episodeLabel(file)],
  );

  String _episodeLabel(Map file) {
    final season = int.tryParse('${file['season']}');
    final episode = int.tryParse('${file['episode']}');
    if (episode != null) {
      final seasonText = season == null || season <= 0 ? '' : '第$season季 · ';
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
    if (roadIndex != 0 || episode < 1 || episode > files.length)
      throw RangeError('选集无效');
    final id = files[episode - 1]['id'];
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
    if (text.isEmpty || text.length > 100)
      throw ArgumentError('弹幕长度应为 1 到 100');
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
  }) async {
    final party = current().party;
    final response = party == null
        ? await _resolveStreamWithRetry()
        : await _resolveParty(party);
    final r = current();
    final origin = service.adminPage;
    final path = response['url'];
    if (origin == null || path is! String || path.isEmpty)
      throw const FormatException();
    final uri = origin.resolve(path);
    final local = response['mode'] == 'same-origin';
    if (uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        (local && uri.origin != origin.origin))
      throw const FormatException();
    final token = local ? service.sessionToken : null;
    if (local && (token == null || token.isEmpty)) {
      throw StateError('登录状态已失效');
    }
    final episode = _videoIndex > 0
        ? _videoIndex
        : files.indexWhere(r.isCurrent) + 1;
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
        if (token != null) 'Authorization': 'Bearer $token',
      },
      adBlockerEnabled: false,
      episodeTitle: r.title,
      referer: '',
      currentRoad: 0,
      pageUrl: origin.origin,
      useMedia3: shouldUseMedia3(uri, isAndroid: Platform.isAndroid),
    );
  }

  Future<Map<String, dynamic>> _resolveParty(PartySource source) async {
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
        mp4Only: !Platform.isAndroid,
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
        ))[source.platform!];
    final room = await site.getRoomDetail(source.roomId!);
    current();
    liveDetail = room;
    final qualities = await site.getPlayQualities(room);
    final preferred = qualities
        .where((q) => q.id == selected?.quality)
        .firstOrNull;
    for (final quality in [
      if (preferred != null) preferred,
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
          error.code != 'OPENLIST_DIRECT_UNAVAILABLE')
        rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 350));
    return service.streamFor(current());
  }
}
