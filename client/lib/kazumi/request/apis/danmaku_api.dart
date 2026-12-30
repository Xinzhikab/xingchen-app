import 'package:dio/dio.dart' show CancelToken;
import 'package:xingchen/kazumi/modules/danmaku/danmaku_ch_convert.dart';
import 'package:xingchen/kazumi/modules/danmaku/danmaku_episode_response.dart';
import 'package:xingchen/kazumi/modules/danmaku/danmaku_module.dart';
import 'package:xingchen/kazumi/modules/danmaku/danmaku_search_response.dart';
import 'package:xingchen/kazumi/request/clients/danmaku_client.dart';
import 'package:xingchen/kazumi/request/config/api_endpoints.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';

class DanmakuApi {
  static final DanmakuClient _client = DanmakuClient.instance;

  static Future<int> getDanDanBangumiIDByBgmBangumiID(int bgmBangumiID) async {
    final path = ApiEndpoints.formatUrl(
      ApiEndpoints.dandanAPIInfoByBgmBangumiId,
      [bgmBangumiID],
    );
    final endPoint = ApiEndpoints.dandanAPIDomain + path;
    final jsonData = await _client.get(endPoint);
    return DanmakuEpisodeResponse.fromJson(jsonData).bangumiId;
  }

  static Future<DanmakuEpisodeResponse> getDanDanEpisodesByDanDanBangumiID(
    int bangumiID, {
    CancelToken? cancelToken,
  }) async {
    final path = ApiEndpoints.dandanAPIInfo + bangumiID.toString();
    final endPoint = ApiEndpoints.dandanAPIDomain + path;
    final jsonData = await _client.get(endPoint, cancelToken: cancelToken);
    return DanmakuEpisodeResponse.fromJson(jsonData);
  }

  // v2 episode search avoids the anime search's 25-result cap.
  // Fetch full episode lists separately; search results can truncate them.
  static Future<DanmakuSearchResponse> searchAnimes(
    String title, {
    CancelToken? cancelToken,
  }) async {
    final endPoint =
        ApiEndpoints.dandanAPIDomain + ApiEndpoints.dandanAPISearchEpisodes;
    final jsonData = await _client.get(
      endPoint,
      cancelToken: cancelToken,
      queryParameters: {'anime': title, 'v2': 'true'},
    );
    return DanmakuSearchResponse.fromJson(jsonData);
  }

  static Future<List<DanmakuEntry>> getDanDanmaku(
    int bangumiID,
    int episode,
  ) async {
    if (bangumiID == 0) {
      return [];
    }
    // Automatic matching relies on an undocumented episode ID convention.
    return _getComments('$bangumiID${episode.toString().padLeft(4, '0')}');
  }

  static Future<List<DanmakuEntry>> getDanDanmakuByEpisodeID(
    int episodeID, {
    CancelToken? cancelToken,
  }) => _getComments(episodeID.toString(), cancelToken: cancelToken);

  static Future<List<DanmakuEntry>> _getComments(
    String episodeID, {
    CancelToken? cancelToken,
  }) async {
    final endPoint =
        '${ApiEndpoints.dandanAPIDomain}${ApiEndpoints.dandanAPIComment}$episodeID';
    final conversion = DanmakuChConvert.fromValue(
      GStorage.getSetting(SettingsKeys.danmakuChConvert),
    );
    final jsonData = await _client.get(
      endPoint,
      cancelToken: cancelToken,
      queryParameters: {
        'withRelated': 'true',
        'chConvert': conversion.value.toString(),
      },
    );
    if (jsonData is! Map || jsonData['success'] == false)
      throw const FormatException();
    return parseComments(jsonData['comments']);
  }

  static List<DanmakuEntry> parseComments(Object? comments) {
    final entries = <DanmakuEntry>[];
    if (comments is! List) return entries;
    for (final item in comments.whereType<Map<String, dynamic>>()) {
      try {
        final entry = DanmakuEntry.fromJson(item);
        if (entry.time.isFinite &&
            entry.time >= 0 &&
            entry.message.trim().isNotEmpty)
          entries.add(entry);
      } catch (_) {
        // Malformed rows must not discard the rest of the episode.
      }
    }
    return entries;
  }
}
