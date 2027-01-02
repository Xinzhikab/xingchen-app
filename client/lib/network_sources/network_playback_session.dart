import 'dart:async';
import 'dart:convert';

import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/party_source.dart';

import 'network_source_models.dart';
import 'network_source_resolver.dart';

/// Local selection context; never persist or include it in room messages.
///
/// Both indices are zero-based, as in [NetworkSourceResolver]. Convert the
/// episode to one-based when passing it to the player's RoomEpisodePosition.
/// Mutable legacy Plugin/Road objects are defensively copied on input/output.
class NetworkPlaybackSession {
  NetworkPlaybackSession({
    required this.scope,
    required this.roomId,
    required this.roomGeneration,
    required this.descriptor,
    required Plugin plugin,
    required this.title,
    required this.detailUrl,
    this.groupId = '',
    this.groupName = '',
    this.ruleId = '',
    this.ruleName = '',
    required List<Road> roads,
    required this.roadIndex,
    required this.episodeIndex,
  }) : _pluginJson = jsonEncode(NetworkSourceRule.pluginJson(plugin)),
       _roads = _copyRoads(roads) {
    if (!RegExp(r'^net://[0-9a-f]{16}$').hasMatch(descriptor)) {
      throw const FormatException('网络选集上下文需要有效的 net descriptor');
    }
  }

  final Object scope;
  final String roomId;
  final Object? roomGeneration;
  final String descriptor;
  final String title;
  final String detailUrl;
  final String groupId, groupName, ruleId, ruleName;
  final int roadIndex;
  final int episodeIndex;
  // In-memory copies only. A plugin can contain private request configuration.
  final String _pluginJson;
  final List<Road> _roads;

  Plugin get plugin =>
      Plugin.fromJson(jsonDecode(_pluginJson) as Map<String, dynamic>);
  List<Road> get roads => _copyRoads(_roads);

  bool matches({
    required Object? scope,
    required String roomId,
    required Object? roomGeneration,
    required String? descriptor,
  }) =>
      scope != null &&
      this.scope == scope &&
      this.roomId == roomId &&
      this.roomGeneration == roomGeneration &&
      this.descriptor == descriptor;

  bool _hasEpisode(int road, int episode) =>
      road >= 0 &&
      road < _roads.length &&
      episode >= 0 &&
      episode < _roads[road].data.length;

  /// Invalid positions have no label; missing/blank labels use a safe fallback.
  String episodeNameAt(int road, int episode) {
    if (!_hasEpisode(road, episode)) return '';
    final labels = _roads[road].identifier;
    final label = episode < labels.length ? labels[episode].trim() : '';
    return label.isEmpty ? '第 ${episode + 1} 集' : label;
  }

  String? episodeUrlAt(int road, int episode) {
    if (!_hasEpisode(road, episode)) return null;
    final url = _roads[road].data[episode].trim();
    return url.isEmpty ? null : url;
  }

  /// Advance only on the current road; never wrap or switch roads implicitly.
  ({int road, int episode})? nextEpisode() {
    if (episodeUrlAt(roadIndex, episodeIndex) == null ||
        episodeUrlAt(roadIndex, episodeIndex + 1) == null) {
      return null;
    }
    return (road: roadIndex, episode: episodeIndex + 1);
  }

  static List<Road> _copyRoads(List<Road> roads) => List.unmodifiable([
    for (final road in roads)
      Road(
        name: road.name,
        data: List.unmodifiable(road.data),
        identifier: List.unmodifiable(road.identifier),
      ),
  ]);
}

/// One most-recent locally initiated selection, held only in memory.
///
/// The owner must clear on account/room teardown and check the live room's
/// scope, generation, selection and control permission after an async resolve.
/// Resolving alone never records a context or sends a room command.
class NetworkPlaybackRegistry {
  NetworkPlaybackRegistry();

  static final NetworkPlaybackRegistry instance = NetworkPlaybackRegistry();

  NetworkPlaybackSession? _session;

  void record(NetworkPlaybackSession session) => _session = session;

  NetworkPlaybackSession? lookup({
    required Object? scope,
    required String roomId,
    required Object? roomGeneration,
    required String? descriptor,
  }) {
    final session = _session;
    return session != null &&
            session.matches(
              scope: scope,
              roomId: roomId,
              roomGeneration: roomGeneration,
              descriptor: descriptor,
            )
        ? session
        : null;
  }

  void clear() => _session = null;

  void clearForScope(Object? scope) {
    if (scope != null && _session?.scope == scope) clear();
  }

  Future<PartySource> resolveEpisode(
    NetworkPlaybackSession session, {
    required int roadIndex,
    required int episodeIndex,
    required NetworkSourceResolver resolver,
    RuleCancelToken? cancelToken,
  }) async => (await resolveEpisodeWithSession(
    session,
    roadIndex: roadIndex,
    episodeIndex: episodeIndex,
    resolver: resolver,
    cancelToken: cancelToken,
  )).source;

  /// Returns both the validated public source and the matching next snapshot.
  /// Call [record] with the returned session only after room activation succeeds
  /// and the owner revalidates its account/room/selection and permissions.
  Future<({PartySource source, NetworkPlaybackSession session})>
  resolveEpisodeWithSession(
    NetworkPlaybackSession session, {
    required int roadIndex,
    required int episodeIndex,
    required NetworkSourceResolver resolver,
    RuleCancelToken? cancelToken,
  }) async {
    if (!session._hasEpisode(roadIndex, episodeIndex)) {
      throw RangeError('网络片源线路或选集越界');
    }
    final episodeUrl = session.episodeUrlAt(roadIndex, episodeIndex);
    if (episodeUrl == null) throw const FormatException('剧集页 URL 不能为空');
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    final episodeName = session.episodeNameAt(roadIndex, episodeIndex);
    final work = resolver.resolveStream(
      session.plugin,
      title: session.title,
      detailUrl: session.detailUrl,
      roadIndex: roadIndex,
      roadName: session._roads[roadIndex].name,
      episodeIndex: episodeIndex,
      episodeName: episodeName,
      episodeUrl: episodeUrl,
      cancelToken: cancelToken,
    );
    final stream = cancelToken == null
        ? await work
        : await Future.any<NetworkResolvedStream>([
            work,
            cancelToken.whenCancel.then<NetworkResolvedStream>(
              (error) => throw error,
            ),
          ]);
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    final source = PartySource.network(
      url: stream.url,
      title: '${session.title} · $episodeName',
      referer: stream.headers.entries
          .where((entry) => entry.key.toLowerCase() == 'referer')
          .firstOrNull
          ?.value,
    );
    return (
      source: source,
      session: NetworkPlaybackSession(
        scope: session.scope,
        roomId: session.roomId,
        roomGeneration: session.roomGeneration,
        descriptor: source.descriptor,
        plugin: session.plugin,
        title: session.title,
        detailUrl: session.detailUrl,
        groupId: session.groupId,
        groupName: session.groupName,
        ruleId: session.ruleId,
        ruleName: session.ruleName,
        roads: session._roads,
        roadIndex: roadIndex,
        episodeIndex: episodeIndex,
      ),
    );
  }
}
