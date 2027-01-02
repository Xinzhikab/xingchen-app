import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xingchen/auth_service.dart';
import 'package:xingchen/video_log.dart';
import 'package:xingchen/kazumi/modules/search/plugin_search_module.dart';
import 'package:xingchen/kazumi/plugins/plugins.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_resolver_pool.dart';
import 'package:xingchen/kazumi/services/video_source/video_source_service.dart';
import 'package:xingchen/network_sources/network_source_models.dart';
import 'package:xingchen/network_sources/network_source_resolver.dart';

Plugin rule(String name) => Plugin.fromJson({
  'name': name,
  'baseURL': 'https://rules.example',
  'searchURL': 'https://rules.example/search?wd=@keyword',
  'userAgent': 'Synthetic-UA',
  'referer': 'https://refer.example',
  'useLegacyParser': true,
});
NetworkSourceGroup group(int count) => NetworkSourceGroup(
  id: 'group',
  name: '合成组',
  rules: List.generate(
    count,
    (i) => NetworkSourceRule(id: '$i', plugin: rule('规则$i')),
  ),
);
PluginSearchResponse response(Plugin plugin) => PluginSearchResponse(
  pluginName: plugin.name,
  data: [SearchItem(name: '影片', src: 'https://rules.example/detail/1')],
);
const video = VideoSource(
  url: 'https://media.example/movie.m3u8',
  offset: 0,
  type: VideoSourceType.online,
);

Future<NetworkResolvedStream> resolve(
  NetworkSourceResolver resolver, {
  Plugin? plugin,
  String episodeUrl = '/play/2',
  Duration timeout = const Duration(seconds: 20),
  RuleCancelToken? cancelToken,
}) => resolver.resolveStream(
  plugin ?? rule('播放规则'),
  title: '影片',
  detailUrl: 'https://rules.example/detail/1',
  roadIndex: 1,
  roadName: '线路二',
  episodeIndex: 2,
  episodeName: '第三集',
  episodeUrl: episodeUrl,
  timeout: timeout,
  cancelToken: cancelToken,
);

class MemoryLease extends Fake implements VideoSourceResolverLease {
  MemoryLease(this.work);
  final Future<VideoSource> Function() work;
  bool cancelled = false;
  final logs = StreamController<String>.broadcast(sync: true);
  @override
  Stream<String> get onLog => logs.stream;
  @override
  void cancel() => cancelled = true;
  String? url;
  bool? legacy;
  Duration? requestedTimeout;
  @override
  Future<VideoSource> resolve(
    String episodeUrl, {
    required bool useLegacyParser,
    int offset = 0,
    Duration timeout = const Duration(seconds: 30),
  }) {
    url = episodeUrl;
    legacy = useLegacyParser;
    requestedTimeout = timeout;
    return work();
  }
}

class MemoryPool extends Fake implements VideoSourceResolverPool {
  MemoryPool(this.lease, {this.disposal});
  final Future<void> Function()? disposal;
  final MemoryLease? lease;
  final events = <String>[];
  @override
  VideoSourceResolverLease? tryAcquire(String key) {
    events.add('acquire');
    return lease;
  }

  @override
  void release(VideoSourceResolverLease lease) {
    if (!identical(lease, this.lease)) throw StateError('unexpected lease');
    events.add('release');
  }

  @override
  Future<void> dispose() async {
    events.add('dispose');
    await disposal?.call();
  }
}

class BridgePlugin extends Fake implements Plugin {
  RuleCancelToken? searchToken;
  RuleCancelToken? roadsToken;
  String? query;
  String? detail;
  bool? shouldRethrow;
  @override
  String get name => '默认桥接';
  @override
  Future<PluginSearchResponse> queryBangumi(
    String keyword, {
    bool shouldRethrow = false,
    RuleCancelToken? cancelToken,
  }) async {
    query = keyword;
    this.shouldRethrow = shouldRethrow;
    searchToken = cancelToken;
    return response(this);
  }

  @override
  Future<List<Road>> queryChapterRoads(
    String source, {
    RuleCancelToken? cancelToken,
  }) async {
    detail = source;
    roadsToken = cancelToken;
    return [
      Road(name: '线路', data: ['/play/1'], identifier: ['第一集']),
    ];
  }
}

void main() {
  for (final failure in ['timeout', 'error', 'cancel']) {
    test('资源池 $failure 只记录最近六条脱敏阶段且取消不记录', () async {
      NetworkLogController.instance.clear();
      VideoLog.instance.clear();
      final pending = Completer<VideoSource>();
      final lease = MemoryLease(() => pending.future);
      final token = RuleCancelToken();
      final work = resolve(
        NetworkSourceResolver(poolFactory: () => MemoryPool(lease)),
        cancelToken: token,
        timeout: const Duration(milliseconds: 5),
      );
      for (var i = 0; i < 9; i++) {
        lease.logs.add(
          'started loading: https://user:private-pass@stage$i.example/private-path?token=private-token#private-fragment',
        );
      }
      lease.logs.add('Cookie=private-cookie');
      lease.logs.add(
        'HTTP error host=last.example code=403 token=private-token',
      );
      if (failure == 'error')
        pending.completeError(StateError('private-error'));
      if (failure == 'cancel') token.cancel();
      await expectLater(work, throwsA(anything));
      final entries = VideoLog.instance.entries;
      if (failure == 'cancel') {
        expect(entries, isEmpty);
      } else {
        expect(entries, hasLength(1));
        final message = entries.single.message;
        expect(message, isNot(contains('stage3.example')));
        expect(message, contains('stage4.example'));
        expect(message, contains('stage8.example'));
        expect(message, contains('HTTP error host=last.example code=403'));
        expect(message, isNot(contains('private-')));
        expect(message, isNot(contains('?')));
        expect(
          NetworkLogController.instance.entries.map((e) => e.message),
          contains(message),
        );
      }
      expect(lease.logs.hasListener, isFalse);
      lease.logs.add(
        'started loading: https://late.example/?token=private-late',
      );
      if (!pending.isCompleted) pending.complete(video);
      await lease.logs.close();
    });
  }
  for (final extension in ['m3u8', 'mp4', 'mkv', 'flv']) {
    test('明确 $extension 直链即时返回，不创建 WebView 或存储', () async {
      var pools = 0;
      final resolver = NetworkSourceResolver(
        poolFactory: () {
          pools++;
          throw StateError('must not construct');
        },
      );
      final result = await resolve(
        resolver,
        episodeUrl: 'https://media.example/video.$extension?key=synthetic',
      );
      expect(
        result.url,
        'https://media.example/video.$extension?key=synthetic',
      );
      expect(
        result.headers['Referer'] ?? result.headers['referer'],
        'https://refer.example',
      );
      expect(pools, 0);
    });
  }
  test('直链仍拒绝私网、凭据且遵守取消，注入解析器保持原行为', () async {
    final resolver = NetworkSourceResolver(
      poolFactory: () => throw StateError('must not construct'),
    );
    for (final url in [
      'https://127.0.0.1/video.mp4',
      'https://user:pass@media.example/video.m3u8',
    ]) {
      await expectLater(
        resolve(resolver, episodeUrl: url),
        throwsFormatException,
      );
    }
    final cancel = RuleCancelToken()..cancel();
    await expectLater(
      resolve(
        resolver,
        episodeUrl: 'https://media.example/video.mp4',
        cancelToken: cancel,
      ),
      throwsA(anything),
    );
    var calls = 0;
    final injected = NetworkSourceResolver(
      streamResolver: (plugin, url, {required timeout, cancelToken}) async {
        calls++;
        return video;
      },
    );
    await resolve(injected, episodeUrl: 'https://media.example/input.mp4');
    expect(calls, 1);
  });

  test('多源并发受限、逐条实时回调且最终按规则顺序返回', () async {
    final sourceGroup = group(6);
    final pending = List.generate(6, (_) => Completer<PluginSearchResponse>());
    final started = <int>[];
    final completed = <String>[];
    var active = 0;
    var peak = 0;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        expect(keyword, '影片');
        final index = int.parse(plugin.name.substring(2));
        started.add(index);
        active++;
        if (active > peak) peak = active;
        try {
          return await pending[index].future;
        } finally {
          active--;
        }
      },
    );
    final work = resolver.searchGroup(
      sourceGroup,
      ' 影片 ',
      maxConcurrency: 2,
      onRuleDone: (state) => completed.add(state.ruleId),
    );
    expect(started, [0, 1]);
    pending[1].complete(response(sourceGroup.rules[1].plugin));
    await Future<void>.delayed(Duration.zero);
    expect(completed, ['1']);
    expect(started, [0, 1, 2]);
    pending[0].complete(response(sourceGroup.rules[0].plugin));
    for (var i = 2; i < 6; i++) {
      pending[i].complete(response(sourceGroup.rules[i].plugin));
    }
    final states = await work;
    expect(peak, 2);
    expect(states.map((s) => s.ruleId), ['0', '1', '2', '3', '4', '5']);
    expect(completed, hasLength(6));
    final hit = states.first.hits.single;
    expect(hit.groupId, 'group');
    expect(hit.ruleId, '0');
    expect(hit.ruleName, '规则0');
    expect(hit.title, '影片');
    expect(hit.detailUrl, 'https://rules.example/detail/1');
    expect(hit.plugin, same(sourceGroup.rules.first.plugin));
    expect(states.every((s) => s.elapsedMs >= 0), isTrue);
  });

  test('默认并发为 4', () async {
    var active = 0;
    var peak = 0;
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        active++;
        if (active > peak) peak = active;
        await Future<void>.delayed(Duration.zero);
        active--;
        return response(plugin);
      },
    );
    expect(await resolver.searchGroup(group(9), '影片'), hasLength(9));
    expect(peak, 4);
  });

  test('指定单源、禁用规则、空关键词与不存在的规则', () async {
    final requested = <String>[];
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        requested.add(plugin.name);
        return response(plugin);
      },
    );
    final sourceGroup = group(3);
    sourceGroup.rules[0].enabled = false;
    expect(
      await resolver.searchGroup(sourceGroup, '片', onlyRuleId: '1'),
      hasLength(1),
    );
    expect(requested, ['规则1']);
    expect(
      await resolver.searchGroup(sourceGroup, '片', onlyRuleId: '0'),
      isEmpty,
    );
    expect(
      await resolver.searchGroup(sourceGroup, '片', onlyRuleId: 'missing'),
      isEmpty,
    );
    expect(await resolver.searchGroup(sourceGroup, ' '), isEmpty);
    expect(await resolver.searchGroup(group(0), '片'), isEmpty);
    expect(
      () => resolver.searchGroup(sourceGroup, '片', maxConcurrency: 0),
      throwsArgumentError,
    );
  });

  test('普通失败、无结果和验证码互相隔离', () async {
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) async {
        switch (plugin.name) {
          case '规则0':
            throw StateError('synthetic');
          case '规则1':
            throw NoResultException(plugin.name);
          case '规则2':
            throw CaptchaRequiredException(plugin.name);
          default:
            return response(plugin);
        }
      },
    );
    final states = await resolver.searchGroup(group(4), '片');
    expect(states, hasLength(4));
    expect(states[0].error, isA<StateError>());
    expect(states[1].hits, isEmpty);
    expect(states[1].error, isNull);
    expect(states[1].captchaRequired, isFalse);
    expect(states[2].captchaRequired, isTrue);
    expect(states[2].error, isA<CaptchaRequiredException>());
    expect(states[3].hits, hasLength(1));
  });

  test('预先取消不启动任何请求或回调', () async {
    final token = RuleCancelToken()..cancel('synthetic');
    final resolver = NetworkSourceResolver(
      searcher: (_, keyword, {cancelToken}) async => throw StateError('不得调用'),
    );
    final states = await resolver.searchGroup(
      group(3),
      '片',
      cancelToken: token,
      onRuleDone: (_) => fail('不得回调'),
    );
    expect(states, isEmpty);
  });

  test('取消保留已完成结果、停止排队并抑制不合作请求的迟到回调', () async {
    final sourceGroup = group(4);
    final token = RuleCancelToken();
    final hanging = Completer<PluginSearchResponse>();
    final started = <String>[];
    final callbacks = <String>[];
    final resolver = NetworkSourceResolver(
      searcher: (plugin, keyword, {cancelToken}) {
        expect(cancelToken, same(token));
        started.add(plugin.name);
        return plugin.name == '规则0'
            ? Future.value(response(plugin))
            : hanging.future;
      },
    );
    final work = resolver.searchGroup(
      sourceGroup,
      '片',
      maxConcurrency: 1,
      cancelToken: token,
      onRuleDone: (state) => callbacks.add(state.ruleId),
    );
    await Future<void>.delayed(Duration.zero);
    expect(started, ['规则0', '规则1']);
    token.cancel('切换账号');
    final states = await work.timeout(const Duration(seconds: 1));
    expect(states.single.ruleId, '0');
    expect(callbacks, ['0']);
    hanging.complete(response(sourceGroup.rules[1].plugin));
    await Future<void>.delayed(Duration.zero);
    expect(callbacks, ['0']);
    expect(started, hasLength(2));
  });

  test('默认搜索与章节委托现有 Plugin API 并传递取消令牌', () async {
    final plugin = BridgePlugin();
    final sourceGroup = NetworkSourceGroup(
      id: 'g',
      name: '桥接',
      rules: [NetworkSourceRule(id: 'r', plugin: plugin)],
    );
    final token = RuleCancelToken();
    final resolver = NetworkSourceResolver();
    expect(
      await resolver.searchGroup(sourceGroup, '关键词', cancelToken: token),
      hasLength(1),
    );
    expect(plugin.query, '关键词');
    expect(plugin.shouldRethrow, isTrue);
    expect(plugin.searchToken, same(token));
    final roads = await resolver.loadRoads(
      plugin,
      'https://rules.example/detail',
      cancelToken: token,
    );
    expect(roads.single.identifier.single, '第一集');
    expect(plugin.detail, 'https://rules.example/detail');
    expect(plugin.roadsToken, same(token));
  });

  test('章节加载可注入，预取消及途中取消及时生效', () async {
    final pending = Completer<List<Road>>();
    var calls = 0;
    final resolver = NetworkSourceResolver(
      roadsLoader: (_, detailUrl, {cancelToken}) {
        calls++;
        return pending.future;
      },
    );
    final cancelled = RuleCancelToken()..cancel();
    await expectLater(
      resolver.loadRoads(rule('A'), '/detail', cancelToken: cancelled),
      throwsA(anything),
    );
    expect(calls, 0);
    final token = RuleCancelToken();
    final work = resolver.loadRoads(rule('A'), '/detail', cancelToken: token);
    token.cancel();
    await expectLater(work, throwsA(anything));
    pending.complete([]);
  });

  test('流解析规范化剧集 URL，保留完整选集元数据和请求头', () async {
    final plugin = rule('播放规则');
    final resolver = NetworkSourceResolver(
      streamResolver: (received, url, {required timeout, cancelToken}) async {
        expect(received, same(plugin));
        expect(url, 'https://rules.example/play/2');
        expect(timeout, const Duration(seconds: 20));
        return video;
      },
    );
    final stream = await resolve(resolver, plugin: plugin);
    expect(stream.url, video.url);
    expect(stream.headers, {
      'user-agent': 'Synthetic-UA',
      'referer': 'https://refer.example',
    });
    expect(stream.title, '影片');
    expect(stream.episodeName, '第三集');
    expect(stream.ruleName, '播放规则');
    expect(stream.detailUrl, 'https://rules.example/detail/1');
    expect(stream.roadIndex, 1);
    expect(stream.roadName, '线路二');
    expect(stream.episodeIndex, 2);
  });

  test('注入解析器的错误、空结果、超时与非法参数', () async {
    final failure = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) async =>
          throw const VideoSourceNotFoundException(),
    );
    await expectLater(
      resolve(failure),
      throwsA(isA<VideoSourceNotFoundException>()),
    );
    final empty = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) async =>
          const VideoSource(url: '', offset: 0, type: VideoSourceType.online),
    );
    await expectLater(
      resolve(empty),
      throwsA(isA<VideoSourceNotFoundException>()),
    );
    final pending = Completer<VideoSource>();
    final delayed = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) =>
          pending.future,
    );
    await expectLater(
      resolve(delayed, timeout: const Duration(milliseconds: 2)),
      throwsA(isA<VideoSourceTimeoutException>()),
    );
    pending.complete(video);
    await expectLater(resolve(empty, episodeUrl: ''), throwsFormatException);
    await expectLater(
      resolve(empty, timeout: Duration.zero),
      throwsArgumentError,
    );
  });

  test('默认资源池成功后 release 并 dispose', () async {
    final lease = MemoryLease(() async => video);
    final pool = MemoryPool(lease);
    final resolver = NetworkSourceResolver(poolFactory: () => pool);
    expect((await resolve(resolver)).url, video.url);
    expect(lease.url, 'https://rules.example/play/2');
    expect(lease.legacy, isTrue);
    expect(lease.requestedTimeout, const Duration(seconds: 20));
    expect(pool.events, ['acquire', 'release', 'dispose']);
  });

  test('默认资源池失败或获取失败也释放资源', () async {
    final failing = MemoryPool(
      MemoryLease(() async => throw StateError('synthetic')),
    );
    await expectLater(
      resolve(NetworkSourceResolver(poolFactory: () => failing)),
      throwsStateError,
    );
    expect(failing.events, ['acquire', 'release', 'dispose']);
    final unavailable = MemoryPool(null);
    await expectLater(
      resolve(NetworkSourceResolver(poolFactory: () => unavailable)),
      throwsStateError,
    );
    expect(unavailable.events, ['acquire', 'dispose']);
  });

  test('默认资源池超时后 release 并 dispose，无迟到资源滞留', () async {
    final pending = Completer<VideoSource>();
    final pool = MemoryPool(MemoryLease(() => pending.future));
    await expectLater(
      resolve(
        NetworkSourceResolver(poolFactory: () => pool),
        timeout: const Duration(milliseconds: 2),
      ),
      throwsA(isA<VideoSourceTimeoutException>()),
    );
    expect(pool.events, ['acquire', 'release', 'dispose']);
    pending.complete(video);
    await Future<void>.delayed(Duration.zero);
    expect(pool.events, ['acquire', 'release', 'dispose']);
  });
  test('流解析预取消不启动解析器，运行中取消传递并忽略迟到结果', () async {
    var calls = 0;
    final token = RuleCancelToken();
    final pending = Completer<VideoSource>();
    final resolver = NetworkSourceResolver(
      streamResolver: (_, url, {required timeout, cancelToken}) {
        calls++;
        expect(cancelToken, same(token));
        return pending.future;
      },
    );
    await expectLater(
      resolve(resolver, cancelToken: RuleCancelToken()..cancel()),
      throwsA(anything),
    );
    expect(calls, 0);
    final work = resolve(resolver, cancelToken: token);
    token.cancel();
    await expectLater(work, throwsA(same(token.cancelError)));
    pending.complete(video);
    expect(calls, 1);
  });

  for (final cancel in [true, false]) {
    testWidgets('原生 dispose 挂起时${cancel ? '取消' : '超时'}最多清理两秒', (tester) async {
      final pending = Completer<VideoSource>();
      final disposal = Completer<void>();
      final lease = MemoryLease(() => pending.future);
      final pool = MemoryPool(lease, disposal: () => disposal.future);
      final token = RuleCancelToken();
      final work = resolve(
        NetworkSourceResolver(poolFactory: () => pool),
        cancelToken: token,
        timeout: const Duration(milliseconds: 20),
      );
      if (cancel) token.cancel();
      final assertion = expectLater(
        work,
        cancel
            ? throwsA(same(token.cancelError))
            : throwsA(isA<VideoSourceTimeoutException>()),
      );
      await tester.pump(const Duration(milliseconds: 21));
      expect(lease.cancelled, isTrue);
      await tester.pump(const Duration(seconds: 2));
      await assertion;
      expect(pool.events, ['acquire', 'release', 'dispose']);
      disposal.complete();
      pending.complete(video);
      await tester.pump();
    });
  }
}
