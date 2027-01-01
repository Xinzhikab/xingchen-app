import 'dart:async';

import 'package:xingchen/kazumi/modules/roads/road_module.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/request/core/dio_factory.dart';
import 'package:xingchen/kazumi/request/core/ech_transport.dart';
import 'package:xingchen/kazumi/services/storage/storage.dart';
import 'package:xingchen/kazumi/services/plugin/rule_engine_models.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_resolver_pool.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/kazumi/webview/video/webview_diagnostics.dart';

import 'network_source_models.dart';
import 'network_source_diagnostics.dart';
import 'network_source_url.dart';

export 'package:xingchen/kazumi/modules/roads/road_module.dart' show Road;
export 'package:xingchen/kazumi/services/plugin/rule_engine_models.dart'
    show RuleCancelToken;

typedef NetworkRuleSearcher = Future<PluginSearchResponse> Function(
  Plugin plugin,
  String keyword, {
  RuleCancelToken? cancelToken,
});
typedef NetworkRoadsLoader = Future<List<Road>> Function(
  Plugin plugin,
  String detailUrl, {
  RuleCancelToken? cancelToken,
});
typedef NetworkStreamResolver = Future<VideoSource> Function(
  Plugin plugin,
  String episodeUrl, {
  required Duration timeout,
  RuleCancelToken? cancelToken,
});

class NetworkSourceResolver {
  NetworkSourceResolver({
    NetworkRuleSearcher? searcher,
    NetworkRoadsLoader? roadsLoader,
    this.streamResolver,
    VideoSourceResolverPool Function()? poolFactory,
  }) : _searcher = searcher ?? _search,
       _roadsLoader = roadsLoader ?? _roads,
       _poolFactory = poolFactory ?? VideoSourceResolverPool.new,
       _usesDefaultPool = poolFactory == null;

  final NetworkRuleSearcher _searcher;
  final NetworkRoadsLoader _roadsLoader;
  final NetworkStreamResolver? streamResolver;
  final VideoSourceResolverPool Function() _poolFactory;
  final bool _usesDefaultPool;
  static Future<void>? _storageReady;

  static Future<void> _ensureStorage() => _storageReady ??= (() async {
    try {
      final wasReady = GStorage.isInitialized;
      await GStorage.init();
      if (!wasReady) {
        // Discard clients constructed with cold-start defaults; in-flight
        // requests keep their leases and finish with their original settings.
        DioFactory.reset();
        EchTransport.reset();
      }
    } catch (error) {
      logNetworkSourceFailure('存储初始化', 'Kazumi', error);
      // Read-only network operations can proceed using safe defaults.
    }
  })().whenComplete(() => _storageReady = null);

  /// Results retain rule order; callbacks run in completion order. Cancellation
  /// returns only completed rules and suppresses late callbacks/results.
  Future<List<NetworkRuleSearchState>> searchGroup(
    NetworkSourceGroup group,
    String keyword, {
    String? onlyRuleId,
    RuleCancelToken? cancelToken,
    int maxConcurrency = 4,
    void Function(NetworkRuleSearchState state)? onRuleDone,
  }) async {
    if (maxConcurrency < 1) {
      throw ArgumentError.value(maxConcurrency, 'maxConcurrency', '并发数必须大于零');
    }
    final query = keyword.trim();
    if (query.isEmpty || cancelToken?.isCancelled == true) return [];
    final rules = group.enabledRules
        .where((rule) => onlyRuleId == null || rule.id == onlyRuleId)
        .toList();
    final results = List<NetworkRuleSearchState?>.filled(rules.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < rules.length && cancelToken?.isCancelled != true) {
        final index = next++;
        final rule = rules[index];
        final stopwatch = Stopwatch()..start();
        List<NetworkSearchHit> hits = [];
        Object? error;
        var captcha = false;
        try {
          final response = await _withCancel(
            _searcher(rule.plugin, query, cancelToken: cancelToken),
            cancelToken,
          );
          hits = response.data
              .map(
                (item) => NetworkSearchHit.fromSearchItem(
                  groupId: group.id,
                  rule: rule,
                  item: item,
                ),
              )
              .toList();
        } on NoResultException {
          // An empty result is a successful search, not a site failure.
        } on CaptchaRequiredException catch (cause) {
          error = cause;
          captcha = true;
        } catch (cause) {
          error = cause;
        } finally {
          stopwatch.stop();
        }
        if (cancelToken?.isCancelled == true) return;
        if (error != null) logNetworkSourceFailure('搜片', rule.name, error);
        final state = NetworkRuleSearchState(
          ruleId: rule.id,
          ruleName: rule.name,
          hits: List.unmodifiable(hits),
          error: error,
          captchaRequired: captcha,
          elapsedMs: stopwatch.elapsedMilliseconds,
        );
        results[index] = state;
        onRuleDone?.call(state);
      }
    }

    await Future.wait(
      List.generate(rules.length.clamp(0, maxConcurrency), (_) => worker()),
    );
    return List.unmodifiable(results.whereType<NetworkRuleSearchState>());
  }

  Future<List<Road>> loadRoads(
    Plugin plugin,
    String detailUrl, {
    RuleCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    try {
      return await _withCancel(
        _roadsLoader(plugin, detailUrl, cancelToken: cancelToken),
        cancelToken,
      );
    } catch (error) {
      if (cancelToken?.isCancelled != true) {
        logNetworkSourceFailure('查选集', plugin.name, error);
      }
      rethrow;
    }
  }

  Future<NetworkResolvedStream> resolveStream(
    Plugin plugin, {
    required String title,
    required String detailUrl,
    required int roadIndex,
    required String roadName,
    required int episodeIndex,
    required String episodeName,
    required String episodeUrl,
    Duration timeout = const Duration(seconds: 20),
    RuleCancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    final fullUrl = plugin.buildFullUrl(episodeUrl);
    if (fullUrl.isEmpty) throw const FormatException('剧集页 URL 不能为空');
    final resolver = streamResolver;
    try {
      final direct =
          resolver == null &&
          RegExp(
            r'\.(m3u8|mp4|mkv|flv)$',
            caseSensitive: false,
          ).hasMatch(Uri.parse(fullUrl).path);
      if (direct && Uri.tryParse(episodeUrl)?.userInfo.isNotEmpty == true) {
        throw const FormatException('不允许带凭据的媒体地址');
      }
      final source = direct
          ? VideoSource(
              url: publicNetworkSourceUri(fullUrl).toString(),
              offset: 0,
              type: VideoSourceType.online,
            )
          : resolver == null
          ? await _resolveWithPool(plugin, fullUrl, timeout, cancelToken)
          : await _withCancel(
              resolver(
                plugin,
                fullUrl,
                timeout: timeout,
                cancelToken: cancelToken,
              ),
              cancelToken,
            ).timeout(
              timeout,
              onTimeout: () => throw VideoSourceTimeoutException(timeout),
            );
      if (source.url.trim().isEmpty) throw const VideoSourceNotFoundException();
      return NetworkResolvedStream(
        url: source.url,
        headers: Map.unmodifiable(plugin.buildHttpHeaders()),
        title: title,
        episodeName: episodeName,
        ruleName: plugin.name,
        detailUrl: detailUrl,
        roadIndex: roadIndex,
        episodeIndex: episodeIndex,
        roadName: roadName,
      );
    } catch (error) {
      if (cancelToken?.isCancelled != true) {
        logNetworkSourceFailure('解析流', plugin.name, error);
      }
      rethrow;
    }
  }

  Future<VideoSource> _resolveWithPool(
    Plugin plugin,
    String url,
    Duration timeout,
    RuleCancelToken? cancelToken,
  ) async {
    if (_usesDefaultPool) {
      await _withCancel(_ensureStorage(), cancelToken);
      if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    }
    // Each request owns its pool, so overlapping episode changes cannot reuse
    // a busy worker and every success/failure/timeout disposes its webview.
    final pool = _poolFactory();
    VideoSourceResolverLease? lease;
    StreamSubscription<String>? logSubscription;
    final stages = <String>[];
    try {
      lease = pool.tryAcquire('network-source');
      if (lease == null) throw StateError('视频解析器不可用');
      logSubscription = lease.onLog.listen((message) {
        final safe = safeWebViewStage(message);
        if (safe == null) return;
        stages.add(safe);
        if (stages.length > 6) stages.removeAt(0);
      });
      return await _withCancel(
        lease.resolve(
          url,
          useLegacyParser: plugin.useLegacyParser,
          timeout: timeout,
        ),
        cancelToken,
      ).timeout(
        timeout,
        onTimeout: () => throw VideoSourceTimeoutException(timeout),
      );
    } catch (_) {
      if (cancelToken?.isCancelled != true) {
        logNetworkSourceStage(
          'WebView · ${stages.isEmpty ? '未收到加载阶段回调' : stages.join(' | ')}',
          plugin.name,
        );
      }
      lease?.cancel();
      rethrow;
    } finally {
      // Broadcast cancellation removes the listener immediately. Do not let
      // asynchronous log cleanup delay the bounded native disposal timer.
      unawaited(logSubscription?.cancel().catchError((Object _) {}));
      try {
        if (lease != null) pool.release(lease);
      } finally {
        // A wedged native WebView must not hold timeout/cancellation open.
        try {
          await pool.dispose().timeout(const Duration(seconds: 2));
        } catch (_) {
          // Cleanup is best effort; preserve the resolution outcome.
        }
      }
    }
  }

  static Future<T> _withCancel<T>(
    Future<T> work,
    RuleCancelToken? token,
  ) async {
    if (token == null) return work;
    final result = await Future.any<T>([
      work,
      token.whenCancel.then<T>((error) => throw error),
    ]);
    if (token.isCancelled) throw token.cancelError!;
    return result;
  }

  static Future<PluginSearchResponse> _search(
    Plugin plugin,
    String keyword, {
    RuleCancelToken? cancelToken,
  }) async {
    await _withCancel(_ensureStorage(), cancelToken);
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    return plugin.queryBangumi(
      keyword,
      shouldRethrow: true,
      cancelToken: cancelToken,
    );
  }

  static Future<List<Road>> _roads(
    Plugin plugin,
    String url, {
    RuleCancelToken? cancelToken,
  }) async {
    await _withCancel(_ensureStorage(), cancelToken);
    if (cancelToken?.isCancelled == true) throw cancelToken!.cancelError!;
    return plugin.queryChapterRoads(url, cancelToken: cancelToken);
  }
}
