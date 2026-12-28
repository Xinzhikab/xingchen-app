import 'dart:io';

import '../auth_service.dart';
import '../room.dart';
import 'pages/player/controller/player_models.dart';
import 'modules/roads/road_module.dart';

/// A selection-scoped link. Never reuse a resolved URL across room changes.
class RoomInterface {
  static const _mpvOnlyContainers = <String>{
    'mkv',
    'ts',
    'm2ts',
    'avi',
    'flv',
    'wmv',
    'rmvb',
  };

  static String? externalContainerExtension(Uri uri, [Map? file]) {
    final candidates = <String>[
      uri.path,
      if (file != null) ...[
        '${file['name'] ?? ''}',
        '${file['title'] ?? ''}',
        '${file['fileName'] ?? ''}',
        '${file['originalName'] ?? ''}',
        '${file['path'] ?? ''}',
      ],
    ];
    for (final candidate in candidates) {
      final name = candidate.split('/').last.split('\\').last;
      final dot = name.lastIndexOf('.');
      if (dot < 0 || dot == name.length - 1) continue;
      final extension = name.substring(dot + 1).toLowerCase();
      if (_mpvOnlyContainers.contains(extension)) return extension;
    }
    return null;
  }

  static bool shouldUseWebViewForUri(
    Uri uri, {
    required bool isAndroid,
    required bool isLocal,
    Map? file,
  }) => isAndroid && !isLocal && externalContainerExtension(uri, file) == null;

  RoomInterface(this.service, this.snapshot, Iterable<Map> files)
    : files = List.unmodifiable(files),
      scope = service.cacheScope(snapshot);
  final AuthService service;
  final Room snapshot;
  final List<Map> files;
  final String? scope;
  int delayMs = 0;
  bool _disposed = false;

  void dispose() => _disposed = true;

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
        r.playback['fileId'] != snapshot.playback['fileId']) {
      throw StateError('房间或选集已变化');
    }
    if (control && !service.canControl(r)) throw StateError('无播放权限');
    return r;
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

  Future<PlaybackInitParams> resolve({required int bangumiId}) async {
    final response = await _resolveStreamWithRetry();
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
    final episode = files.indexWhere(r.isCurrent) + 1;
    if (episode == 0) throw StateError('当前影片不在播放列表');
    delayMs = (response['delayMs'] as num?)?.round() ?? 0;
    final seconds =
        ((r.playback['currentTime'] as num?) ?? 0) +
        ((response['delayMs'] as num?) ?? 0) / 1000;
    final container = externalContainerExtension(uri, r.currentFile);
    final useWebView = shouldUseWebViewForUri(
      uri,
      isAndroid: Platform.isAndroid,
      isLocal: local,
      file: r.currentFile,
    );
    return PlaybackInitParams(
      videoUrl: uri.toString(),
      offset: r.playback['isLive'] == true || seconds < 0 ? 0 : seconds.floor(),
      isLocalPlayback: false,
      bangumiId: bangumiId,
      pluginName: '星辰',
      episode: episode,
      danmakuEpisodeNumber: episode,
      httpHeaders: {
        if (local) 'Authorization': 'Bearer ${service.sessionToken}',
      },
      adBlockerEnabled: false,
      episodeTitle: r.title,
      referer: '',
      currentRoad: 0,
      useWebView: useWebView,
      playbackRouteReason: container == null
          ? null
          : '${container.toUpperCase()} 容器，切换 MPV 播放',
    );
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
